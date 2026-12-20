import Foundation
import IOKit
import IOKit.hid

/// Dedicated-thread USB HID driver for ILITEK-TP (0x222a:0x0001).
/// Handles exclusive Seize, hot-plugging, 0x04 10-point + 0x05 fallback parsing,
/// live telemetry, idle ghost-touch tests, and raw capture log export.
final class HIDController {
    private let targetVendorID = 0x222a
    private let targetProductID = 0x0001
    private let targetUsagePage = 13 // Digitizers
    private let targetUsage = 4      // Touch Screen

    private let engine = TrackpadEngine()
    private let lock = NSLock()

    // Shared config protected by lock
    private var _mode: OperatingMode = .monitor
    private var _settings: TrackpadSettings = .load()
    private var _snapshot = TelemetrySnapshot()

    // Dedicated HID thread + RunLoop
    private var hidThread: Thread?
    private var hidRunLoop: CFRunLoop?
    private var manager: IOHIDManager?
    private var activeDevice: IOHIDDevice?
    private var isDeviceOpen = false
    private var isSeized = false
    private let reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 512)
    private let certBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 260)
    private var certRetryCount: Int = 0
    private var certPendingReportID: CFIndex = 0x06
    private var certRetryTimer: CFRunLoopTimer? = nil

    // Telemetry & timing state (accessed on HID thread / under lock)
    private var frameTimes: [Double] = []
    private var lastFrameTime: Double = 0
    private var lastSinglePos: (id: Int, x: Double, y: Double)? = nil

    // Raw log recording
    private var recordEndTime: Double = 0
    private var recordStartTime: Double = 0
    private var recordFileHandle: FileHandle? = nil
    private var recordPath: String? = nil
    private var recordedFrameCount: Int = 0
    let logsDirectoryURL: URL

    // Idle ghost-touch check
    private var ghostCheckEndTime: Double = 0
    private var ghostCheckEvents: Int = 0

    init() {
        if let envDir = ProcessInfo.processInfo.environment["GLASSPAD_LOG_DIR"], !envDir.isEmpty {
            self.logsDirectoryURL = URL(fileURLWithPath: envDir)
        } else {
            let libraryLogs = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/GlassPad", isDirectory: true)
            self.logsDirectoryURL = libraryLogs
        }
        try? FileManager.default.createDirectory(at: self.logsDirectoryURL, withIntermediateDirectories: true)

        engine.onGestureEvent = { [weak self] name in
            guard let self = self else { return }
            self.lock.lock()
            self._snapshot.lastGestureName = name
            self._snapshot.lastGestureTime = Self.monotonicNow()
            self.lock.unlock()
        }

        engine.onSpikeFiltered = { [weak self] _ in
            guard let self = self else { return }
            self.lock.lock()
            self._snapshot.spikeFilteredCount += 1
            self.lock.unlock()
        }
    }

    deinit {
        stop()
        reportBuffer.deallocate()
        certBuffer.deallocate()
    }

    static func monotonicNow() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
    }

    // MARK: - Public Controls (Thread-Safe)

    func start() {
        guard hidThread == nil else { return }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            guard let self = self else { return }
            self.hidRunLoop = CFRunLoopGetCurrent()
            ready.signal()
            self.setupHIDManagerOnHIDThread()
            // Keep runloop alive cleanly with a periodic maintenance timer (handles recording/ghost-check timers & Hz decay)
            var timerContext = CFRunLoopTimerContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )
            let timer = CFRunLoopTimerCreate(
                kCFAllocatorDefault,
                CFAbsoluteTimeGetCurrent() + 0.1,
                0.1,
                0,
                0,
                { _, info in
                    guard let info = info else { return }
                    let ctrl = Unmanaged<HIDController>.fromOpaque(info).takeUnretainedValue()
                    ctrl.maintenanceTickOnHIDThread()
                },
                &timerContext
            )
            if let timer = timer {
                CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
            }
            CFRunLoopRun()
        }
        thread.name = "com.glasspad.app.hid"
        thread.qualityOfService = Foundation.QualityOfService.userInteractive
        self.hidThread = thread
        thread.start()
        ready.wait()
    }

    func stop() {
        performOnHIDThread(sync: true) { [weak self] in
            guard let self = self else { return }
            self.finishRecordingOnHIDThread()
            self.engine.reset()
            self.closeDeviceOnHIDThread()
            if let mgr = self.manager, let rl = self.hidRunLoop {
                IOHIDManagerUnscheduleFromRunLoop(mgr, rl, CFRunLoopMode.defaultMode.rawValue)
            }
            self.manager = nil
            if let rl = self.hidRunLoop {
                CFRunLoopStop(rl)
            }
        }
        hidThread = nil
        hidRunLoop = nil
    }

    func setMode(_ newMode: OperatingMode) {
        lock.lock()
        _mode = newMode
        lock.unlock()

        performOnHIDThread { [weak self] in
            guard let self = self else { return }
            self.engine.reset()
            if newMode == .paused {
                self.closeDeviceOnHIDThread()
            } else {
                if !self.isDeviceOpen {
                    self.tryScanAndOpenOnHIDThread()
                }
            }
        }
    }

    func updateSettings(_ newSettings: TrackpadSettings) {
        lock.lock()
        _settings = newSettings
        lock.unlock()
    }

    func reconnect() {
        performOnHIDThread { [weak self] in
            guard let self = self else { return }
            self.engine.reset()
            self.closeDeviceOnHIDThread()
            self.tryScanAndOpenOnHIDThread()
        }
    }

    func triggerMultiTouchHandshake() {
        performOnHIDThread { [weak self] in
            guard let self = self, let dev = self.activeDevice, self.isDeviceOpen else { return }
            self.enableMultiTouchModeOnHIDThread(dev)
        }
    }

    func resetCounters() {
        lock.lock()
        _snapshot.peakFingers = 0
        _snapshot.totalFrames = 0
        _snapshot.rid04Count = 0
        _snapshot.rid05Count = 0
        _snapshot.rid03Count = 0
        _snapshot.otherRidCount = 0
        _snapshot.maxSingleStepMM = 0
        _snapshot.spikeFilteredCount = 0
        _snapshot.trails.removeAll()
        _snapshot.rawPreviewLines.removeAll()
        _snapshot.lastGestureName = "—"
        lock.unlock()
    }

    func startRecording(durationSeconds: Double = 15.0) {
        performOnHIDThread { [weak self] in
            self?.beginRecordingOnHIDThread(durationSeconds: durationSeconds)
        }
    }

    func stopRecording() {
        performOnHIDThread { [weak self] in
            self?.finishRecordingOnHIDThread()
        }
    }

    func startIdleGhostCheck(durationSeconds: Double = 8.0) {
        performOnHIDThread { [weak self] in
            guard let self = self else { return }
            let now = Self.monotonicNow()
            self.ghostCheckEndTime = now + durationSeconds
            self.ghostCheckEvents = 0
            self.lock.lock()
            self._snapshot.idleGhostCheckActive = true
            self._snapshot.idleGhostRemainingSec = durationSeconds
            self._snapshot.idleGhostEvents = 0
            self._snapshot.lastIdleGhostResult = nil
            self.lock.unlock()
        }
    }

    func snapshot() -> TelemetrySnapshot {
        lock.lock()
        let copy = _snapshot
        lock.unlock()
        return copy
    }

    // MARK: - HID Thread Helpers

    private func performOnHIDThread(sync: Bool = false, _ block: @escaping () -> Void) {
        guard let rl = hidRunLoop else { return }
        if sync {
            let sem = DispatchSemaphore(value: 0)
            CFRunLoopPerformBlock(rl, CFRunLoopMode.defaultMode.rawValue) {
                block()
                sem.signal()
            }
            CFRunLoopWakeUp(rl)
            _ = sem.wait(timeout: .now() + 2.0)
        } else {
            CFRunLoopPerformBlock(rl, CFRunLoopMode.defaultMode.rawValue) {
                block()
            }
            CFRunLoopWakeUp(rl)
        }
    }

    private func setupHIDManagerOnHIDThread() {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = mgr

        let match: [String: Any] = [
            kIOHIDVendorIDKey as String: targetVendorID,
            kIOHIDProductIDKey as String: targetProductID,
            kIOHIDDeviceUsagePageKey as String: targetUsagePage,
            kIOHIDDeviceUsageKey as String: targetUsage
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context = context else { return }
            let ctrl = Unmanaged<HIDController>.fromOpaque(context).takeUnretainedValue()
            ctrl.onDeviceMatchedOnHIDThread(device)
        }, ctx)

        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context = context else { return }
            let ctrl = Unmanaged<HIDController>.fromOpaque(context).takeUnretainedValue()
            ctrl.onDeviceRemovedOnHIDThread(device)
        }, ctx)

        if let rl = hidRunLoop {
            IOHIDManagerScheduleWithRunLoop(mgr, rl, CFRunLoopMode.defaultMode.rawValue)
        }
        // IMPORTANT: Do NOT call IOHIDManagerOpen(mgr, kIOHIDOptionsTypeNone)!
        // Opening the manager non-seized breaks kIOHIDOptionsTypeSeizeDevice on AppleUserHIDEventDriver
        // and lets macOS leak raw Digitizer events (causing cursor & scrollbar flickering).

        tryScanAndOpenOnHIDThread()
    }

    private func tryScanAndOpenOnHIDThread() {
        guard let mgr = manager else { return }
        if let devs = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>, let first = devs.first {
            onDeviceMatchedOnHIDThread(first)
        } else {
            lock.lock()
            _snapshot.deviceConnected = false
            _snapshot.seized = false
            _snapshot.deviceName = "未检测到 ILITEK-TP (0x222a:0x0001)"
            lock.unlock()
        }
    }

    private func onDeviceMatchedOnHIDThread(_ device: IOHIDDevice) {
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "ILITEK-TP"
        let vid = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int) ?? targetVendorID
        let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int) ?? targetProductID

        lock.lock()
        let currentMode = _mode
        _snapshot.deviceConnected = true
        _snapshot.deviceName = product
        _snapshot.vendorID = vid
        _snapshot.productID = pid
        lock.unlock()

        if currentMode == .paused {
            return
        }

        if isDeviceOpen && activeDevice === device {
            return
        }

        closeDeviceOnHIDThread()
        openDeviceOnHIDThread(device)
    }

    private func onDeviceRemovedOnHIDThread(_ device: IOHIDDevice) {
        if activeDevice === device {
            engine.reset()
            closeDeviceOnHIDThread()
        }
        lock.lock()
        _snapshot.deviceConnected = false
        _snapshot.seized = false
        _snapshot.activeContacts = []
        _snapshot.currentHz = 0
        _snapshot.deviceName = "ILITEK-TP 已断开连接"
        lock.unlock()
    }

    private func openDeviceOnHIDThread(_ device: IOHIDDevice) {
        let seizeOpt = IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
        let rc = IOHIDDeviceOpen(device, seizeOpt)
        if rc != kIOReturnSuccess {
            let errText: String
            if rc == kIOReturnNotPermitted {
                errText = "需要「输入监控」权限 (0xe00002e2)。请点击上方按钮授权，授权后点击「重新连接」或重启 GlassPad。"
            } else if rc == kIOReturnExclusiveAccess {
                errText = "设备已被其他程序独占 (0xe00002c5)，请关闭 TouchMyMac 或其他测试工具后重试。"
            } else {
                errText = String(format: "打开设备失败 (0x%08x)", rc)
            }
            lock.lock()
            _snapshot.seized = false
            _snapshot.lastError = errText
            lock.unlock()
            return
        }

        activeDevice = device
        isDeviceOpen = true
        isSeized = true

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(
            device,
            reportBuffer,
            512,
            { context, result, _, _, reportID, report, reportLength in
                guard let context = context, result == kIOReturnSuccess, reportLength > 0 else { return }
                let ctrl = Unmanaged<HIDController>.fromOpaque(context).takeUnretainedValue()
                ctrl.handleReportOnHIDThread(reportID: reportID, bytes: report, length: reportLength)
            },
            ctx
        )

        if let rl = hidRunLoop {
            IOHIDDeviceScheduleWithRunLoop(device, rl, CFRunLoopMode.defaultMode.rawValue)
        }

        lock.lock()
        _snapshot.seized = true
        _snapshot.lastError = nil
        lock.unlock()

        // Wake Windows-certified controllers (like ILITEK 2511) out of legacy 0x05 mouse mode into 10-point 0x04 mode!
        enableMultiTouchModeOnHIDThread(device)
    }

    private func cancelCertTimerOnHIDThread() {
        if let t = certRetryTimer {
            CFRunLoopTimerInvalidate(t)
            certRetryTimer = nil
        }
    }

    private func findFeatureElement(_ device: IOHIDDevice, usagePage: UInt32, usage: UInt32) -> IOHIDElement? {
        guard let arr = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else {
            return nil
        }
        for el in arr {
            if IOHIDElementGetType(el) == kIOHIDElementTypeFeature &&
                IOHIDElementGetUsagePage(el) == usagePage &&
                IOHIDElementGetUsage(el) == usage {
                return el
            }
        }
        return nil
    }

    private func enableMultiTouchModeOnHIDThread(_ device: IOHIDDevice) {
        cancelCertTimerOnHIDThread()
        certRetryCount = 0
        var parts: [String] = []

        // 1. Standard HID Digitizer Device Mode (0x0d:0x52) = 2 (Multi-Input), if present
        if let modeEl = findFeatureElement(device, usagePage: 0x0d, usage: 0x52),
           IOHIDElementGetLogicalMax(modeEl) >= 2 {
            let val = IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, modeEl, 0, 2)
            let rc = IOHIDDeviceSetValue(device, modeEl, val)
            parts.append(rc == kIOReturnSuccess ? "Mode=OK" : String(format: "Mode=0x%x", rc))
        }

        // 2. Read Contact Count Maximum Feature Report (0x0d:0x55, Report ID 0x02 on ILITEK 2511)
        let contactMaxRID: CFIndex
        if let maxEl = findFeatureElement(device, usagePage: 0x0d, usage: 0x55) {
            contactMaxRID = CFIndex(IOHIDElementGetReportID(maxEl))
        } else {
            contactMaxRID = 0x02
        }
        var maxBuf = [UInt8](repeating: 0, count: 2)
        maxBuf[0] = UInt8(contactMaxRID & 0xff)
        var maxLen: CFIndex = 2
        let rcMax = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, contactMaxRID, &maxBuf, &maxLen)
        if rcMax == kIOReturnSuccess {
            let maxVal = maxLen >= 2 ? Int(maxBuf[1]) : Int(maxBuf[0])
            parts.append(String(format: "0x%02x=OK(max=%d)", contactMaxRID, maxVal))
        } else {
            parts.append(String(format: "0x%02x=0x%x", contactMaxRID, rcMax))
        }

        // 3. Read Windows THQA Device Certification Status Feature Report (0xff00:0xc5, Report ID 0x06, 256B on ILITEK 2511)
        // This is the exact handshake Windows performs that switches ILITEK/ELAN panels from 0x05 mouse to 0x04 multi-touch!
        if let certEl = findFeatureElement(device, usagePage: 0xff00, usage: 0xc5) {
            certPendingReportID = CFIndex(IOHIDElementGetReportID(certEl))
        } else {
            certPendingReportID = 0x06
        }

        let prefixStatus = parts.joined(separator: " · ")
        lock.lock()
        _snapshot.handshakeStatus = "\(prefixStatus) · 读取0x\(String(format: "%02x", certPendingReportID))中…"
        lock.unlock()

        attemptCertFeatureReadOnHIDThread(device: device, prefixStatus: prefixStatus)
    }

    private func attemptCertFeatureReadOnHIDThread(device: IOHIDDevice, prefixStatus: String) {
        certRetryCount += 1
        certBuffer.initialize(repeating: 0, count: 260)
        certBuffer[0] = UInt8(certPendingReportID & 0xff)
        var len: CFIndex = 257

        // Synchronous GetReport on our dedicated HID thread (try 257B with reportID prefix, fallback 256B)
        var rc = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, certPendingReportID, certBuffer, &len)
        if rc != kIOReturnSuccess {
            certBuffer.initialize(repeating: 0, count: 260)
            certBuffer[0] = UInt8(certPendingReportID & 0xff)
            len = 256
            rc = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, certPendingReportID, certBuffer, &len)
        }
        if rc == kIOReturnSuccess {
            lock.lock()
            _snapshot.handshakeStatus = String(format: "%@ · 0x%02x=OK(%dB) ✅", prefixStatus, certPendingReportID, len)
            lock.unlock()
            return
        }

        if certRetryCount < 6 {
            lock.lock()
            _snapshot.handshakeStatus = String(format: "%@ · 0x%02x重试(%d/6, 0x%x)", prefixStatus, certPendingReportID, certRetryCount, rc)
            lock.unlock()
            // Schedule non-blocking retry on HID run loop
            cancelCertTimerOnHIDThread()
            let fireTime = CFAbsoluteTimeGetCurrent() + 0.4
            let t = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, fireTime, 0, 0, 0) { [weak self] _ in
                guard let self = self, let active = self.activeDevice, self.isDeviceOpen else { return }
                self.certRetryTimer = nil
                self.attemptCertFeatureReadOnHIDThread(device: active, prefixStatus: prefixStatus)
            }
            if let t = t, let rl = hidRunLoop {
                certRetryTimer = t
                CFRunLoopAddTimer(rl, t, .defaultMode)
            }
        } else {
            lock.lock()
            _snapshot.handshakeStatus = String(format: "%@ · 0x%02x失败(0x%x)", prefixStatus, certPendingReportID, rc)
            lock.unlock()
        }
    }

    private func closeDeviceOnHIDThread() {
        cancelCertTimerOnHIDThread()
        if let dev = activeDevice, isDeviceOpen {
            if let rl = hidRunLoop {
                IOHIDDeviceUnscheduleFromRunLoop(dev, rl, CFRunLoopMode.defaultMode.rawValue)
            }
            IOHIDDeviceClose(dev, IOOptionBits(isSeized ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone))
        }
        activeDevice = nil
        isDeviceOpen = false
        isSeized = false

        lock.lock()
        _snapshot.seized = false
        _snapshot.activeContacts = []
        _snapshot.currentHz = 0
        lock.unlock()
    }

    // MARK: - HID Report Parsing

    private func handleReportOnHIDThread(reportID: UInt32, bytes: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        let now = Self.monotonicNow()

        lock.lock()
        let currentMode = _mode
        let currentSettings = _settings
        lock.unlock()

        // Strip leading report ID byte when macOS includes it in buffer
        var offset = 0
        var payloadLen = Int(length)
        if payloadLen >= 1 && UInt32(bytes[0]) == reportID &&
            ((reportID == 4 && payloadLen == 64) || (reportID == 5 && payloadLen == 6)) {
            offset = 1
            payloadLen -= 1
        }

        var activeContacts: [TouchContact] = []
        var populatedSlots: [TouchContact] = []
        var contactCountField = 0
        var scanTime: UInt32 = 0

        if reportID == 4 && payloadLen >= 55 {
            contactCountField = Int(bytes[offset + 54])
            scanTime = UInt32(bytes[offset + 50])
                | (UInt32(bytes[offset + 51]) << 8)
                | (UInt32(bytes[offset + 52]) << 16)
                | (UInt32(bytes[offset + 53]) << 24)

            var seenIDs = Set<Int>()
            for slot in 0..<10 {
                let base = offset + slot * 5
                let flags = bytes[base]
                let cid = Int(flags & 0x3F)
                let tip = ((flags >> 6) & 1) != 0
                let rawX = Int(bytes[base + 1]) | (Int(bytes[base + 2]) << 8)
                let rawY = Int(bytes[base + 3]) | (Int(bytes[base + 4]) << 8)

                if tip || slot < min(contactCountField, 10) || flags != 0 || rawX != 0 || rawY != 0 {
                    let (nx, ny) = currentSettings.transform(rawX: rawX, rawY: rawY)
                    let c = TouchContact(id: cid, slot: slot, rawX: rawX, rawY: rawY, x: nx, y: ny, tip: tip)
                    populatedSlots.append(c)
                    if tip && !seenIDs.contains(cid) {
                        seenIDs.insert(cid)
                        activeContacts.append(c)
                    }
                }
            }
        } else if reportID == 5 && payloadLen >= 5 {
            let btn = bytes[offset]
            let tip = (btn & 0x01) != 0
            let rawX = Int(bytes[offset + 1]) | (Int(bytes[offset + 2]) << 8)
            let rawY = Int(bytes[offset + 3]) | (Int(bytes[offset + 4]) << 8)
            let (nx, ny) = currentSettings.transform(rawX: rawX, rawY: rawY)
            let c = TouchContact(id: 0, slot: 0, rawX: rawX, rawY: rawY, x: nx, y: ny, tip: tip)
            populatedSlots.append(c)
            if tip { activeContacts.append(c) }
            contactCountField = tip ? 1 : 0
        }

        let frame = TouchFrame(
            timestamp: now,
            reportID: reportID,
            contactCountField: contactCountField,
            scanTime: scanTime,
            activeContacts: activeContacts,
            populatedSlots: populatedSlots
        )

        // Drive trackpad engine immediately (sub-ms path!)
        if reportID == 4 || reportID == 5 {
            engine.process(frame: frame, settings: currentSettings, enabled: currentMode == .trackpad)
        }

        // Update Hz window
        frameTimes.append(now)
        while let first = frameTimes.first, now - first > 0.6 {
            frameTimes.removeFirst()
        }
        let hz: Double
        if frameTimes.count >= 2, let first = frameTimes.first, now - first > 0.005 {
            hz = Double(frameTimes.count - 1) / (now - first)
        } else {
            hz = 0
        }
        lastFrameTime = now

        // Track single-finger max step for diagnostics
        var stepMM: Double = 0
        if activeContacts.count == 1 {
            let c = activeContacts[0]
            if let prev = lastSinglePos, prev.id == c.id {
                stepMM = hypot(
                    (c.x - prev.x) * currentSettings.effectiveWidthMM,
                    (c.y - prev.y) * currentSettings.effectiveHeightMM
                )
            }
            lastSinglePos = (c.id, c.x, c.y)
        } else {
            lastSinglePos = nil
        }

        // Idle ghost check
        if ghostCheckEndTime > 0 && now <= ghostCheckEndTime {
            if !activeContacts.isEmpty || reportID == 5 {
                ghostCheckEvents += 1
            }
        }

        // Format compact preview line
        let summary = formatPreviewLine(frame: frame, rawBytes: bytes, length: Int(length))

        // Write raw log if recording
        if recordEndTime > 0 {
            if now <= recordEndTime {
                writeRecordLineOnHIDThread(frame: frame, relT: now - recordStartTime, rawBytes: bytes, length: Int(length))
            } else {
                finishRecordingOnHIDThread()
            }
        }

        // Update UI snapshot
        lock.lock()
        _snapshot.totalFrames += 1
        switch reportID {
        case 4: _snapshot.rid04Count += 1
        case 5: _snapshot.rid05Count += 1
        case 3: _snapshot.rid03Count += 1
        default: _snapshot.otherRidCount += 1
        }
        if activeContacts.count > _snapshot.peakFingers {
            _snapshot.peakFingers = activeContacts.count
        }
        if stepMM > _snapshot.maxSingleStepMM {
            _snapshot.maxSingleStepMM = stepMM
        }
        _snapshot.activeContacts = activeContacts
        _snapshot.currentHz = hz

        // Append trails & prune old points (> 0.6s)
        for c in activeContacts {
            var list = _snapshot.trails[c.id] ?? []
            list.append(TrailPoint(x: c.x, y: c.y, timestamp: now))
            if list.count > 45 { list.removeFirst(list.count - 45) }
            _snapshot.trails[c.id] = list
        }
        for key in Array(_snapshot.trails.keys) {
            if var list = _snapshot.trails[key] {
                list.removeAll { now - $0.timestamp > 0.55 }
                if list.isEmpty {
                    _snapshot.trails.removeValue(forKey: key)
                } else {
                    _snapshot.trails[key] = list
                }
            }
        }

        _snapshot.rawPreviewLines.append(summary)
        if _snapshot.rawPreviewLines.count > 10 {
            _snapshot.rawPreviewLines.removeFirst(_snapshot.rawPreviewLines.count - 10)
        }
        if ghostCheckEndTime > 0 {
            _snapshot.idleGhostEvents = ghostCheckEvents
        }
        lock.unlock()
    }

    private func maintenanceTickOnHIDThread() {
        let now = Self.monotonicNow()

        // Decay Hz and trails when idle
        if now - lastFrameTime > 0.45 {
            frameTimes.removeAll()
            lock.lock()
            _snapshot.currentHz = 0
            for key in Array(_snapshot.trails.keys) {
                if var list = _snapshot.trails[key] {
                    list.removeAll { now - $0.timestamp > 0.55 }
                    if list.isEmpty { _snapshot.trails.removeValue(forKey: key) }
                    else { _snapshot.trails[key] = list }
                }
            }
            lock.unlock()
        }

        // Recording countdown
        if recordEndTime > 0 {
            let rem = recordEndTime - now
            if rem <= 0 {
                finishRecordingOnHIDThread()
            } else {
                lock.lock()
                _snapshot.recordingRemainingSec = rem
                _snapshot.recordedFrames = recordedFrameCount
                lock.unlock()
            }
        }

        // Idle ghost check countdown
        if ghostCheckEndTime > 0 {
            let rem = ghostCheckEndTime - now
            if rem <= 0 {
                let events = ghostCheckEvents
                ghostCheckEndTime = 0
                lock.lock()
                _snapshot.idleGhostCheckActive = false
                _snapshot.idleGhostRemainingSec = 0
                _snapshot.idleGhostEvents = events
                _snapshot.lastIdleGhostResult = (events == 0)
                    ? "✅ 静置 8 秒零误触，无幽灵报点"
                    : "⚠️ 静置期间捕获到 \(events) 帧异常报点（建议检查接地/绝缘）"
                lock.unlock()
            } else {
                lock.lock()
                _snapshot.idleGhostRemainingSec = rem
                _snapshot.idleGhostEvents = ghostCheckEvents
                lock.unlock()
            }
        }
    }

    // MARK: - Raw Log Recording

    private func beginRecordingOnHIDThread(durationSeconds: Double) {
        finishRecordingOnHIDThread()
        try? FileManager.default.createDirectory(at: logsDirectoryURL, withIntermediateDirectories: true)

        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let fname = "capture_\(df.string(from: Date())).log"
        let fileURL = logsDirectoryURL.appendingPathComponent(fname)
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: fileURL) else { return }

        lock.lock()
        let s = _settings
        let hs = _snapshot.handshakeStatus
        lock.unlock()

        let header = """
        # GlassPad Raw HID Capture
        # Date: \(Date())
        # Handshake: \(hs)
        # PhysicalMM: \(s.physicalWidthMM)x\(s.physicalHeightMM) rot=\(s.rotation.rawValue) flipX=\(s.flipX) flipY=\(s.flipY)
        # Format: t=<sec> rid=<hex> len=<bytes> cc=<n> scan=<u32> active=<n> [slot:id,tip,(rawX,rawY)]

        """
        if let data = header.data(using: .utf8) {
            try? fh.write(contentsOf: data)
        }

        let now = Self.monotonicNow()
        recordFileHandle = fh
        recordPath = fileURL.path
        recordStartTime = now
        recordEndTime = now + durationSeconds
        recordedFrameCount = 0

        lock.lock()
        _snapshot.isRecording = true
        _snapshot.recordingRemainingSec = durationSeconds
        _snapshot.recordedFrames = 0
        lock.unlock()
    }

    private func writeRecordLineOnHIDThread(frame: TouchFrame, relT: Double, rawBytes: UnsafeMutablePointer<UInt8>, length: Int) {
        guard let fh = recordFileHandle else { return }
        var line = String(format: "t=%.4f rid=0x%02x len=%d cc=%d scan=%u active=%d",
                          relT, frame.reportID, length, frame.contactCountField, frame.scanTime, frame.activeContacts.count)
        for c in frame.populatedSlots {
            line += String(format: " [s%d:id=%d,tip=%d,(%d,%d)]", c.slot, c.id, c.tip ? 1 : 0, c.rawX, c.rawY)
        }
        if frame.populatedSlots.isEmpty && length > 0 {
            let hex = (0..<min(length, 24)).map { String(format: "%02x", rawBytes[$0]) }.joined()
            line += " raw=\(hex)"
        }
        line += "\n"
        if let data = line.data(using: .utf8) {
            try? fh.write(contentsOf: data)
        }
        recordedFrameCount += 1
    }

    private func finishRecordingOnHIDThread() {
        guard let fh = recordFileHandle else { return }
        try? fh.close()
        recordFileHandle = nil
        recordEndTime = 0

        // Also update latest_capture.log for easy inspection
        if let src = recordPath {
            let latestURL = logsDirectoryURL.appendingPathComponent("latest_capture.log")
            try? FileManager.default.removeItem(at: latestURL)
            try? FileManager.default.copyItem(atPath: src, toPath: latestURL.path)
        }

        let savedPath = recordPath
        let count = recordedFrameCount
        lock.lock()
        _snapshot.isRecording = false
        _snapshot.recordingRemainingSec = 0
        _snapshot.recordedFrames = count
        _snapshot.lastLogPath = savedPath
        lock.unlock()
    }

    private func formatPreviewLine(frame: TouchFrame, rawBytes: UnsafeMutablePointer<UInt8>, length: Int) -> String {
        if frame.reportID == 4 || frame.reportID == 5 {
            if frame.activeContacts.isEmpty {
                return String(format: "rid=0x%02x  抬手 (cc=%d)", frame.reportID, frame.contactCountField)
            }
            let pts = frame.activeContacts.map { "ID\($0.id)(\($0.rawX),\($0.rawY))" }.joined(separator: " ")
            return String(format: "rid=0x%02x  %d指  %@", frame.reportID, frame.activeContacts.count, pts)
        } else {
            let hex = (0..<min(length, 10)).map { String(format: "%02x", rawBytes[$0]) }.joined(separator: " ")
            return String(format: "rid=0x%02x  len=%d  %@", frame.reportID, length, hex)
        }
    }
}
