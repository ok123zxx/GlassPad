import Foundation
import CoreGraphics
import AppKit
import Darwin

/// Native macOS continuous Dock Swipe driver (matches Apple Magic Trackpad 1:1 Space sliding on macOS 27).
private final class DockSwipeDriver {
    static let shared = DockSwipeDriver()

    private typealias IOHIDEventCreateFn = @convention(c) (CFAllocator?, UInt32, UInt64, UInt32) -> UnsafeMutableRawPointer?
    private typealias IOHIDEventSetIntFn = @convention(c) (UnsafeMutableRawPointer, UInt32, CFIndex) -> Void
    private typealias IOHIDEventSetDoubleFn = @convention(c) (UnsafeMutableRawPointer, UInt32, Double) -> Void
    private typealias IOHIDEventSetPhaseFn = @convention(c) (UnsafeMutableRawPointer, UInt16) -> Void
    private typealias IOHIDEventAppendFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, UInt32) -> Void
    private typealias SLEventSetIOHIDEventFn = @convention(c) (CGEvent, UnsafeMutableRawPointer) -> Void

    private let createEvent: IOHIDEventCreateFn?
    private let setInt: IOHIDEventSetIntFn?
    private let setDouble: IOHIDEventSetDoubleFn?
    private let setPhase: IOHIDEventSetPhaseFn?
    private let appendEvent: IOHIDEventAppendFn?
    private let setIOHIDEvent: SLEventSetIOHIDEventFn?

    let isAvailable: Bool

    private init() {
        let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

        if let iokit = iokit, let skylight = skylight,
           let pCreate = dlsym(iokit, "IOHIDEventCreate"),
           let pInt = dlsym(iokit, "IOHIDEventSetIntegerValue"),
           let pDouble = dlsym(iokit, "IOHIDEventSetDoubleValue"),
           let pPhase = dlsym(iokit, "IOHIDEventSetPhase"),
           let pAppend = dlsym(iokit, "IOHIDEventAppendEvent"),
           let pSet = dlsym(skylight, "SLEventSetIOHIDEvent") {
            self.createEvent = unsafeBitCast(pCreate, to: IOHIDEventCreateFn.self)
            self.setInt = unsafeBitCast(pInt, to: IOHIDEventSetIntFn.self)
            self.setDouble = unsafeBitCast(pDouble, to: IOHIDEventSetDoubleFn.self)
            self.setPhase = unsafeBitCast(pPhase, to: IOHIDEventSetPhaseFn.self)
            self.appendEvent = unsafeBitCast(pAppend, to: IOHIDEventAppendFn.self)
            self.setIOHIDEvent = unsafeBitCast(pSet, to: SLEventSetIOHIDEventFn.self)
            self.isAvailable = true
        } else {
            self.createEvent = nil
            self.setInt = nil
            self.setDouble = nil
            self.setPhase = nil
            self.appendEvent = nil
            self.setIOHIDEvent = nil
            self.isAvailable = false
        }
    }

    func post(phase: UInt16, progress: Double, velocity: Double) {
        guard isAvailable,
              let createEvent = createEvent,
              let setInt = setInt,
              let setDouble = setDouble,
              let setPhase = setPhase,
              let appendEvent = appendEvent,
              let setIOHIDEvent = setIOHIDEvent else { return }

        let kTypeDockSwipe: UInt32 = 23
        let kTypeVelocity: UInt32 = 9
        let kFieldMotion: UInt32 = (23 << 16) | 1
        let kFieldProgress: UInt32 = (23 << 16) | 2
        let kFieldFlavor: UInt32 = (23 << 16) | 5
        let kFieldVelX: UInt32 = (9 << 16) | 0
        let kFieldVelY: UInt32 = (9 << 16) | 1
        let kMotionHorizontal: CFIndex = 1
        let kFlavorDockPrimary: CFIndex = 3
        let kPhaseEnded: UInt16 = 4
        let kPhaseCancelled: UInt16 = 8

        let ts = mach_absolute_time()
        guard let swipe = createEvent(kCFAllocatorDefault, kTypeDockSwipe, ts, 0) else { return }
        defer { Unmanaged<AnyObject>.fromOpaque(swipe).release() }

        setPhase(swipe, phase)
        setInt(swipe, kFieldMotion, kMotionHorizontal)
        setInt(swipe, kFieldFlavor, kFlavorDockPrimary)
        setDouble(swipe, kFieldProgress, progress)

        if phase == kPhaseEnded || phase == kPhaseCancelled {
            if let speed = createEvent(kCFAllocatorDefault, kTypeVelocity, ts, 0) {
                setDouble(speed, kFieldVelX, velocity)
                setDouble(speed, kFieldVelY, velocity)
                appendEvent(swipe, speed, 0)
                Unmanaged<AnyObject>.fromOpaque(speed).release()
            }
        }

        if let cgEvent = CGEvent(source: nil),
           let dockControlType = CGEventType(rawValue: 30) {
            cgEvent.type = dockControlType
            setIOHIDEvent(cgEvent, swipe)
            cgEvent.post(tap: .cgSessionEventTap)
        }
    }

    // Native CoreDock notifications (Mission Control / App Exposé / Show Desktop — works regardless of hotkeys)
    private typealias CoreDockSendNotificationFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    private static let sendDockNotificationFn: CoreDockSendNotificationFn? = {
        guard let lib = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let sym = dlsym(lib, "CoreDockSendNotification") else {
            return nil
        }
        return unsafeBitCast(sym, to: CoreDockSendNotificationFn.self)
    }()

    func sendCoreDockNotification(_ name: String) -> Bool {
        guard let fn = Self.sendDockNotificationFn else { return false }
        fn(name as CFString, nil)
        return true
    }
}

/// High-precision relative trackpad & multi-touch gesture engine.
/// Runs directly on the dedicated HID callback thread for sub-millisecond latency.
final class TrackpadEngine {
    private enum GestureState {
        case idle
        case singlePending(startTime: Double, startX: Double, startY: Double, id: Int, maxTravelMM: Double, movedCursor: Bool)
        case singleMoving(id: Int)
        case dragging(mode: DragMode, anchorID: Int, startTime: Double, accDXMM: Double, accDYMM: Double)
        case twoPending(
            startTime: Double,
            frames: Int,
            id0: Int,
            s0x: Double,
            s0y: Double,
            id1: Int,
            s1x: Double,
            s1y: Double,
            startCentroidX: Double,
            startCentroidY: Double,
            startDistMM: Double,
            maxTravelMM: Double
        )
        case twoScrolling
        case twoPinching(lastDistMM: Double, lastStepDistMM: Double)
        case threePending(startTime: Double, lastThreeTime: Double, frames: Int, accDXMM: Double, accDYMM: Double)
        case threeSpaceSwiping(accDXMM: Double, lastProgress: Double, velocity: Double, lastMoveTime: Double)
        case threeSwiped
        case fourPending(startTime: Double, lastFourTime: Double, frames: Int, accDXMM: Double, accDYMM: Double)
        case fourSwiped
        case settling(until: Double)
    }

    private enum DragMode {
        case doubleTap
        case threeFinger
    }

    private struct TrackedPoint {
        var x: Double
        var y: Double
        var timestamp: Double
        var smoothVX: Double = 0
        var smoothVY: Double = 0
    }

    private struct PendingClickUp {
        let upType: CGEventType
        let button: CGMouseButton
        let position: CGPoint
        let clickState: Int64
        let token: UInt64
    }

    private let eventSource: CGEventSource?
    private let dryRun: Bool

    private var state: GestureState = .idle
    private var prevContacts: [Int: TrackedPoint] = [:]
    private var prevActiveCount: Int = 0
    private var prevCentroid: (x: Double, y: Double)? = nil
    private var prevTimestamp: Double = 0

    private enum DockOverlayState {
        case none
        case missionControl
        case appExpose
        case showDesktop
    }

    // Per-touch-session guards (reset only when ALL fingers lift to 0)
    private var peakFingersInTouch: Int = 0
    private var allowTwoFingerTapInTouch: Bool = false
    private var pendingTwoFingerTapDeadline: Double = 0
    private var isNativeMagnifying: Bool = false
    private var dockOverlay: DockOverlayState = .none
    private var lastDockOverlayChangeTime: Double = 0

    // Sub-pixel cursor accumulator
    private var cursorPos: CGPoint = .zero
    private var hasCursorPos: Bool = false
    private var lastPostedPos: CGPoint = .zero

    // Click / Double-tap tracking (with realistic 22ms click-hold so AppKit never drops clicks!)
    private var lastTapTime: Double = 0
    private var lastTapPos: CGPoint = .zero
    private var lastTapPadX: Double = -1
    private var lastTapPadY: Double = -1
    private var clickStreak: Int64 = 1
    private var isLeftButtonDown: Bool = false
    private var pendingClickUp: PendingClickUp? = nil
    private var clickTokenSeq: UInt64 = 0

    // Two-finger scroll inertia & timed event queue
    private struct ScrollSample {
        let timestamp: Double
        let dxPx: Double
        let dyPx: Double
    }
    private var scrollSamples: [ScrollSample] = []
    private var scrollVelX: Double = 0 // pixels/sec (active momentum velocity)
    private var scrollVelY: Double = 0
    private var scrollRemX: Double = 0
    private var scrollRemY: Double = 0
    private var pendingInertiaVelX: Double = 0
    private var pendingInertiaVelY: Double = 0
    private var pendingInertiaDeadline: Double = 0
    private var isScrollPhaseActive: Bool = false
    private var isMomentumPhaseActive: Bool = false
    private var inertiaTimer: DispatchSourceTimer?
    private let asyncQueue = DispatchQueue(label: "com.glasspad.app.async", qos: .userInteractive)
    private let stateLock = NSLock()

    // Callback for UI telemetry & test harnesses
    var onGestureEvent: ((String) -> Void)?
    var onSpikeFiltered: ((Double) -> Void)?
    var onScrollPosted: ((Int32, Int32, Int64, Int64) -> Void)?
    var onMagnifyPosted: ((Double, Int64) -> Void)?
    var enableInertiaInDryRun: Bool = false

    init(dryRun: Bool = false) {
        self.dryRun = dryRun
        self.eventSource = dryRun ? nil : CGEventSource(stateID: .hidSystemState)
    }

    deinit {
        reset()
    }

    func reset() {
        stateLock.lock()
        defer { stateLock.unlock() }
        stopInertiaLocked()
        clearPendingInertiaLocked()
        scrollSamples.removeAll()
        endScrollPhaseIfNeededLocked()
        flushPendingClickUpLocked()
        cancelSpaceSwipeIfActiveLocked()
        endNativeMagnifyIfNeededLocked()
        releaseLeftButtonIfNeededLocked()
        state = .idle
        prevContacts.removeAll()
        prevActiveCount = 0
        prevCentroid = nil
        peakFingersInTouch = 0
        allowTwoFingerTapInTouch = false
        pendingTwoFingerTapDeadline = 0
        hasCursorPos = false
    }

    func process(frame: TouchFrame, settings: TrackpadSettings, enabled: Bool) {
        stateLock.lock()
        defer { stateLock.unlock() }

        let now = frame.timestamp
        let dt = prevTimestamp > 0 ? max(0.001, min(now - prevTimestamp, 0.1)) : 0.008
        prevTimestamp = now

        if !enabled {
            stopInertiaLocked()
            clearPendingInertiaLocked()
            scrollSamples.removeAll()
            endScrollPhaseIfNeededLocked()
            flushPendingClickUpLocked()
            cancelSpaceSwipeIfActiveLocked()
            endNativeMagnifyIfNeededLocked()
            releaseLeftButtonIfNeededLocked()
            state = .idle
            prevContacts.removeAll()
            prevActiveCount = 0
            prevCentroid = nil
            peakFingersInTouch = 0
            allowTwoFingerTapInTouch = false
            pendingTwoFingerTapDeadline = 0
            return
        }

        let contacts = frame.activeContacts
        let count = contacts.count

        // Touching the pad immediately cancels scroll momentum, just like Apple Magic Trackpad
        if count > 0 {
            stopInertiaLocked()
            if count > peakFingersInTouch {
                peakFingersInTouch = count
            }
            if peakFingersInTouch >= 3 {
                // Once 3+ fingers participate in a touch, NEVER allow 2-finger right-click on lift!
                allowTwoFingerTapInTouch = false
                pendingTwoFingerTapDeadline = 0
            }
        }

        // All fingers lifted -> finalize touch session
        if count == 0 {
            handleAllLiftedLocked(now: now, settings: settings)
            prevContacts.removeAll()
            prevActiveCount = 0
            prevCentroid = nil
            peakFingersInTouch = 0
            allowTwoFingerTapInTouch = false
            pendingTwoFingerTapDeadline = 0
            return
        }

        // Once a 3F/4F swipe has already fired, stay locked until ALL fingers lift to 0!
        if case .threeSwiped = state {
            updatePrevContactsLocked(contacts, now: now)
            prevActiveCount = count
            return
        }
        if case .fourSwiped = state {
            updatePrevContactsLocked(contacts, now: now)
            prevActiveCount = count
            return
        }

        // Continuous 1:1 native Space Swipe in progress!
        if case .threeSpaceSwiping(let accX, let lastProg, let vel, let lastMoveT) = state {
            if count >= 2 {
                let (dX, _) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
                let newAccX = accX + dX
                let fullMM = max(75.0, min(110.0, settings.effectiveWidthMM * 0.56))
                let sign = settings.naturalSpaceSwipe ? 1.0 : -1.0
                let newProg = min(max((newAccX * sign) / fullMM, -1.0), 1.0)
                var newVel = vel
                var newMoveT = lastMoveT
                let dtMove = now - lastMoveT
                if newProg != lastProg {
                    if dtMove > 0.001 {
                        let instV = (newProg - lastProg) / dtMove
                        newVel = 0.6 * instV + 0.4 * vel
                    }
                    newMoveT = now
                    if !dryRun {
                        DockSwipeDriver.shared.post(phase: 2, progress: newProg, velocity: 0) // Changed
                    }
                }
                state = .threeSpaceSwiping(accDXMM: newAccX, lastProgress: newProg, velocity: newVel, lastMoveTime: newMoveT)
            } else {
                // Dropped to 1 finger -> finish space swipe smoothly and lock until all lift!
                finishSpaceSwipeLocked(progress: lastProg, velocity: vel, lastMoveTime: lastMoveT, now: now)
                state = .threeSwiped
            }
            updatePrevContactsLocked(contacts, now: now)
            prevActiveCount = count
            return
        }

        // KEY SENSITIVITY FIX:
        // During a fast 3-finger or 4-finger flick, 1 finger often lifts early (3->2->1) while the
        // remaining fingers carry 60-70% of the swipe! Keep accumulating per-contact deltas smoothly!
        if case .threePending(let t0, let last3T, let frames, let accX, let accY) = state,
           settings.threeFingerMode == .spacesAndMissionControl,
           count >= 1 && count <= 3 && (now - last3T) <= 0.10 {
            let (dX, dY) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
            let newAccX = accX + dX
            let newAccY = accY + dY
            let nextLast3T = (count == 3) ? now : last3T
            let nextFrames = frames + 1
            let distMM = hypot(newAccX, newAccY)

            // Horizontal continuous Dock Swipe engages crisply at >= 5.0 mm when clearly horizontal!
            if nextFrames >= 2 && count >= 2 && abs(newAccX) >= 5.0 && abs(newAccX) > abs(newAccY) * 1.3 && DockSwipeDriver.shared.isAvailable {
                beginContinuousSpaceSwipeLocked(accDXMM: newAccX, now: now, settings: settings)
                updatePrevContactsLocked(contacts, now: now)
                prevActiveCount = count
                return
            }

            if nextFrames >= 2 && distMM >= settings.threeFingerThresholdMM {
                if fireThreeFingerSwipeLocked(dxMM: newAccX, dyMM: newAccY, now: now, settings: settings) {
                    state = .threeSwiped
                    updatePrevContactsLocked(contacts, now: now)
                    prevActiveCount = count
                    return
                }
            }

            state = .threePending(startTime: t0, lastThreeTime: nextLast3T, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
            updatePrevContactsLocked(contacts, now: now)
            prevActiveCount = count
            return
        }

        if case .fourPending(let t0, let last4T, let frames, let accX, let accY) = state,
           count >= 1 && (now - last4T) <= 0.12 {
            let (dX, dY) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
            let newAccX = accX + dX
            let newAccY = accY + dY
            let nextLast4T = (count >= 4) ? now : last4T
            let nextFrames = frames + 1
            let distMM = hypot(newAccX, newAccY)

            // 4-finger horizontal also drives native 1:1 continuous Space sliding!
            if nextFrames >= 2 && count >= 2 && abs(newAccX) >= 5.0 && abs(newAccX) > abs(newAccY) * 1.3 && DockSwipeDriver.shared.isAvailable {
                beginContinuousSpaceSwipeLocked(accDXMM: newAccX, now: now, settings: settings)
                updatePrevContactsLocked(contacts, now: now)
                prevActiveCount = count
                return
            }

            if nextFrames >= 2 && distMM >= settings.threeFingerThresholdMM {
                if fireFourFingerSwipeLocked(dxMM: newAccX, dyMM: newAccY, now: now, settings: settings) {
                    state = .fourSwiped
                    updatePrevContactsLocked(contacts, now: now)
                    prevActiveCount = count
                    return
                }
            }

            state = .fourPending(startTime: t0, lastFourTime: nextLast4T, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
            updatePrevContactsLocked(contacts, now: now)
            prevActiveCount = count
            return
        }

        // Handle other finger-count drops cleanly (e.g. 2->1 scroll end, 3F drag end)
        if count < prevActiveCount {
            handleFingerCountDropLocked(newCount: count, now: now, settings: settings)
            updatePrevContactsLocked(contacts, now: now)
            prevActiveCount = count
            return
        }

        // If inside settling window, briefly ignore stray post-gesture motion
        if case .settling(let until) = state {
            if now < until {
                updatePrevContactsLocked(contacts, now: now)
                prevActiveCount = count
                return
            } else {
                pendingTwoFingerTapDeadline = 0
                state = .idle
            }
        }

        // Route by active finger count
        switch count {
        case 1:
            handleOneFingerLocked(contact: contacts[0], now: now, dt: dt, settings: settings)
        case 2:
            handleTwoFingersLocked(c0: contacts[0], c1: contacts[1], now: now, dt: dt, settings: settings)
        case 3:
            handleThreeFingersLocked(contacts: contacts, now: now, dt: dt, settings: settings)
        default:
            handleFourPlusFingersLocked(contacts: contacts, now: now, settings: settings)
        }

        updatePrevContactsLocked(contacts, now: now)
        prevActiveCount = count
    }

    /// Computes average frame-to-frame delta (in mm) across ONLY fingers present in both frames.
    /// Zero centroid jump when a finger lifts mid-swipe!
    private func averageTrackedDeltaMM(contacts: [TouchContact], settings: TrackpadSettings) -> (Double, Double) {
        let wMM = settings.effectiveWidthMM
        let hMM = settings.effectiveHeightMM
        var sumX = 0.0
        var sumY = 0.0
        var matched = 0
        for c in contacts {
            if let prev = prevContacts[c.id] {
                let dx = (c.x - prev.x) * wMM
                let dy = (c.y - prev.y) * hMM
                if hypot(dx, dy) <= settings.maxJumpMM {
                    sumX += dx
                    sumY += dy
                    matched += 1
                }
            }
        }
        guard matched > 0 else { return (0, 0) }
        return (sumX / Double(matched), sumY / Double(matched))
    }

    // MARK: - Staggered Finger Liftoff Guard

    private func handleFingerCountDropLocked(newCount: Int, now: Double, settings: TrackpadSettings) {
        switch state {
        case .dragging(.threeFinger, _, _, _, _):
            if newCount <= 1 {
                releaseLeftButtonIfNeededLocked()
                state = .settling(until: now + 0.07)
            }

        case .twoScrolling:
            if newCount == 1 {
                let (vx, vy) = computeScrollLaunchVelocityLocked(now: now)
                scrollSamples.removeAll()
                endScrollPhaseIfNeededLocked()
                if hypot(vx, vy) > 120.0 {
                    // Defer momentum until the trailing finger finishes lifting (avoids killing inertia on 2->1->0)
                    pendingInertiaVelX = vx
                    pendingInertiaVelY = vy
                    pendingInertiaDeadline = now + 0.11
                } else {
                    clearPendingInertiaLocked()
                }
                state = .settling(until: now + 0.05)
            }

        case .twoPinching:
            endNativeMagnifyIfNeededLocked()
            state = .settling(until: now + 0.07)

        case .twoPending(let t0, let frames, _, _, _, _, _, _, _, _, _, let maxTravel):
            let held = now - t0
            if newCount == 1 && peakFingersInTouch == 2 && allowTwoFingerTapInTouch &&
                settings.twoFingerRightClick && frames >= 3 && held >= 0.020 && held < 0.25 && maxTravel < 5.0 {
                pendingTwoFingerTapDeadline = now + 0.075
            } else {
                pendingTwoFingerTapDeadline = 0
            }
            state = .settling(until: now + 0.055)

        default:
            state = .settling(until: now + 0.06)
        }
    }

    // MARK: - All Lifted

    private func handleAllLiftedLocked(now: Double, settings: TrackpadSettings) {
        endNativeMagnifyIfNeededLocked()

        // Deferred 2-finger tap (when 2 fingers lifted ~10-50ms apart)
        if pendingTwoFingerTapDeadline > 0 && now <= pendingTwoFingerTapDeadline &&
            peakFingersInTouch == 2 && allowTwoFingerTapInTouch && settings.twoFingerRightClick {
            pendingTwoFingerTapDeadline = 0
            performRightClickLocked()
            onGestureEvent?("双指轻点（右键）")
            state = .idle
            return
        }
        pendingTwoFingerTapDeadline = 0

        switch state {
        case .singlePending(let t0, let sx, let sy, _, let maxTravel, _):
            let held = now - t0
            if peakFingersInTouch == 1 && settings.tapToClick && held >= 0.014 && held < 0.22 && maxTravel < 3.5 {
                performLeftClickLocked(now: now, padX: sx, padY: sy)
                onGestureEvent?(clickStreak > 1 ? "轻点左键 ×\(clickStreak)" : "单指轻点（左键）")
            }

        case .dragging:
            releaseLeftButtonIfNeededLocked()
            onGestureEvent?("结束拖拽")

        case .twoPending(let t0, let frames, _, _, _, _, _, _, _, _, _, let maxTravel):
            let held = now - t0
            if peakFingersInTouch == 2 && allowTwoFingerTapInTouch && settings.twoFingerRightClick &&
                frames >= 3 && held >= 0.020 && held < 0.25 && maxTravel < 5.0 {
                performRightClickLocked()
                onGestureEvent?("双指轻点（右键）")
            }

        case .twoScrolling:
            let (vx, vy) = computeScrollLaunchVelocityLocked(now: now)
            scrollSamples.removeAll()
            clearPendingInertiaLocked()
            endScrollPhaseIfNeededLocked()
            startInertiaLocked(vx: vx, vy: vy, settings: settings)

        case .threeSpaceSwiping(_, let lastProg, let vel, let lastMoveT):
            clearPendingInertiaLocked()
            finishSpaceSwipeLocked(progress: lastProg, velocity: vel, lastMoveTime: lastMoveT, now: now)

        case .threePending(let t0, _, let frames, let accX, let accY):
            // Fast flick fallback on final liftoff!
            if settings.threeFingerMode == .spacesAndMissionControl && frames >= 3 {
                let distMM = hypot(accX, accY)
                let dur = max(now - t0, 0.015)
                let fastFlickMin = max(5.5, settings.threeFingerThresholdMM * 0.65)
                if distMM >= fastFlickMin && (distMM / dur) >= 55.0 {
                    _ = fireThreeFingerSwipeLocked(dxMM: accX, dyMM: accY, now: now, settings: settings)
                }
            }

        case .fourPending(let t0, _, let frames, let accX, let accY):
            if frames >= 2 {
                let distMM = hypot(accX, accY)
                let dur = max(now - t0, 0.015)
                let fastFlickMin = max(5.5, settings.threeFingerThresholdMM * 0.65)
                if distMM >= fastFlickMin && (distMM / dur) >= 50.0 {
                    _ = fireFourFingerSwipeLocked(dxMM: accX, dyMM: accY, now: now, settings: settings)
                }
            }

        default:
            releaseLeftButtonIfNeededLocked()
        }

        if pendingInertiaDeadline > 0 {
            let vx = pendingInertiaVelX
            let vy = pendingInertiaVelY
            let deadline = pendingInertiaDeadline
            clearPendingInertiaLocked()
            if now <= deadline {
                startInertiaLocked(vx: vx, vy: vy, settings: settings)
            }
        }
        state = .idle
    }

    // MARK: - 1 Finger (Sub-mm responsive pointer + tap + double-tap-drag)

    private func handleOneFingerLocked(contact: TouchContact, now: Double, dt: Double, settings: TrackpadSettings) {
        endScrollPhaseIfNeededLocked()
        let wMM = settings.effectiveWidthMM
        let hMM = settings.effectiveHeightMM

        switch state {
        case .idle:
            state = .singlePending(startTime: now, startX: contact.x, startY: contact.y, id: contact.id, maxTravelMM: 0, movedCursor: false)

        case .singlePending(let t0, let sx, let sy, let id, var maxTravel, var movedCursor):
            if id != contact.id {
                state = .singleMoving(id: contact.id)
                return
            }
            let travelMM = hypot((contact.x - sx) * wMM, (contact.y - sy) * hMM)
            if travelMM > maxTravel { maxTravel = travelMM }

            let tapGap = t0 - lastTapTime
            let padDistFromLastTapMM = lastTapPadX >= 0
                ? hypot((sx - lastTapPadX) * wMM, (sy - lastTapPadY) * hMM)
                : Double.greatestFiniteMagnitude
            let isDoubleTapDragEligible = settings.doubleTapToDrag
                && tapGap >= 0.055 && tapGap <= 0.19
                && padDistFromLastTapMM <= 10.0

            // Start moving cursor responsively after just 0.55 mm (zero sticky deadzone!)
            if travelMM > 0.55 {
                if travelMM > 1.2 {
                    clearPendingInertiaLocked()
                }
                if isDoubleTapDragEligible {
                    if travelMM > 2.2 {
                        flushPendingClickUpLocked()
                        pressLeftButtonLocked()
                        state = .dragging(mode: .doubleTap, anchorID: contact.id, startTime: now, accDXMM: 0, accDYMM: 0)
                        onGestureEvent?("轻点拖拽中")
                        applyPointerDeltaLocked(contact: contact, dt: dt, settings: settings, dragging: true)
                        return
                    }
                } else {
                    applyPointerDeltaLocked(contact: contact, dt: dt, settings: settings, dragging: false)
                    movedCursor = true
                }
            }

            if travelMM > 3.5 || (now - t0) > 0.21 {
                state = .singleMoving(id: contact.id)
            } else {
                state = .singlePending(startTime: t0, startX: sx, startY: sy, id: id, maxTravelMM: maxTravel, movedCursor: movedCursor)
            }

        case .singleMoving(let id):
            clearPendingInertiaLocked()
            if id == contact.id {
                applyPointerDeltaLocked(contact: contact, dt: dt, settings: settings, dragging: false)
            } else {
                state = .singleMoving(id: contact.id)
            }

        case .dragging(let mode, let anchorID, let startT, let ax, let ay):
            if mode == .doubleTap && anchorID == contact.id {
                applyPointerDeltaLocked(contact: contact, dt: dt, settings: settings, dragging: true)
            } else if mode == .threeFinger {
                releaseLeftButtonIfNeededLocked()
                state = .singleMoving(id: contact.id)
            } else {
                state = .dragging(mode: mode, anchorID: contact.id, startTime: startT, accDXMM: ax, accDYMM: ay)
            }

        default:
            releaseLeftButtonIfNeededLocked()
            state = .singleMoving(id: contact.id)
        }
    }

    private func applyPointerDeltaLocked(contact: TouchContact, dt: Double, settings: TrackpadSettings, dragging: Bool) {
        guard let prev = prevContacts[contact.id] else { return }
        let dxMM = (contact.x - prev.x) * settings.effectiveWidthMM
        let dyMM = (contact.y - prev.y) * settings.effectiveHeightMM
        let distMM = hypot(dxMM, dyMM)

        if distMM > settings.maxJumpMM {
            onSpikeFiltered?(distMM)
            return
        }
        // Suppress sub-40-micron capacitive rest noise so holding a finger still never floods mouseMoved
        if distMM < 0.035 { return }

        let speedMMPerSec = distMM / max(dt, 0.002)
        let t = min(max((speedMMPerSec - 8.0) / 34.0, 0.0), 1.0)
        let minAlpha = max(0.24, 1.0 - settings.antiJitterStrength * 0.72)
        let alpha = minAlpha + t * (0.98 - minAlpha)

        let filtDX = alpha * dxMM + (1.0 - alpha) * prev.smoothVX
        let filtDY = alpha * dyMM + (1.0 - alpha) * prev.smoothVY

        let baseGain = 7.4 * settings.pointerSpeed
        let accel = 1.0 + settings.pointerAcceleration * min(speedMMPerSec / 85.0, 2.6)
        let moveX = filtDX * baseGain * accel
        let moveY = filtDY * baseGain * accel

        moveCursorByLocked(dx: moveX, dy: moveY, dragging: dragging)

        if var p = prevContacts[contact.id] {
            p.smoothVX = filtDX
            p.smoothVY = filtDY
            prevContacts[contact.id] = p
        }
    }

    // MARK: - 2 Fingers (Tap Right-Click, Scroll + Inertia, Pinch Zoom)

    private func handleTwoFingersLocked(c0: TouchContact, c1: TouchContact, now: Double, dt: Double, settings: TrackpadSettings) {
        releaseLeftButtonIfNeededLocked()
        let wMM = settings.effectiveWidthMM
        let hMM = settings.effectiveHeightMM

        let cx = (c0.x + c1.x) * 0.5
        let cy = (c0.y + c1.y) * 0.5
        let distMM = hypot((c0.x - c1.x) * wMM, (c0.y - c1.y) * hMM)

        switch state {
        case .twoPending(let t0, let frames, let id0, let s0x, let s0y, let id1, let s1x, let s1y, let scx, let scy, let sDist, var maxTravel):
            let cMoveMM = hypot((cx - scx) * wMM, (cy - scy) * hMM)
            let dDiffMM = distMM - sDist
            if cMoveMM > maxTravel { maxTravel = cMoveMM }

            // Match individual finger displacement vectors by Contact ID to separate pinch from parallel scroll
            let p0 = (c0.id == id0) ? c0 : (c1.id == id0 ? c1 : c0)
            let p1 = (c1.id == id1) ? c1 : (c0.id == id1 ? c0 : c1)
            let v0x = (p0.x - s0x) * wMM
            let v0y = (p0.y - s0y) * hMM
            let v1x = (p1.x - s1x) * wMM
            let v1y = (p1.y - s1y) * hMM
            let len0 = hypot(v0x, v0y)
            let len1 = hypot(v1x, v1y)
            let cosAngle: Double = (len0 > 0.4 && len1 > 0.4)
                ? ((v0x * v1x + v0y * v1y) / (len0 * len1))
                : 0.0

            // Opposing-finger pinch triggers crisply at >= 2.2mm; thumb-anchored/asymmetric pinch at >= 2.8mm
            let isOpposingPinch = abs(dDiffMM) >= 2.2 && cosAngle < -0.25
            let isAnchoredPinch = abs(dDiffMM) >= 2.8 && abs(dDiffMM) > cMoveMM * 1.05 && cosAngle < 0.45
            let isPinchAmbiguous = settings.pinchToZoom && abs(dDiffMM) >= 0.8 && abs(dDiffMM) >= cMoveMM * 0.85 && cosAngle < 0.5

            if settings.pinchToZoom && (isOpposingPinch || isAnchoredPinch) {
                allowTwoFingerTapInTouch = false
                clearPendingInertiaLocked()
                scrollSamples.removeAll()
                if settings.nativeSmoothZoom {
                    beginNativeMagnifyLocked()
                } else {
                    sendZoomStepLocked(zoomIn: dDiffMM > 0)
                }
                state = .twoPinching(lastDistMM: distMM, lastStepDistMM: distMM)
                onGestureEvent?(dDiffMM > 0 ? "双指放大" : "双指缩小")
            } else if cMoveMM > (isPinchAmbiguous ? 3.2 : 1.1) {
                allowTwoFingerTapInTouch = false
                clearPendingInertiaLocked()
                scrollSamples.removeAll()
                state = .twoScrolling
                beginScrollPhaseIfNeededLocked()
                applyScrollLocked(cx: cx, cy: cy, now: now, dt: dt, settings: settings)
            } else {
                state = .twoPending(
                    startTime: t0,
                    frames: frames + 1,
                    id0: id0,
                    s0x: s0x,
                    s0y: s0y,
                    id1: id1,
                    s1x: s1x,
                    s1y: s1y,
                    startCentroidX: scx,
                    startCentroidY: scy,
                    startDistMM: sDist,
                    maxTravelMM: maxTravel
                )
            }

        case .twoScrolling:
            applyScrollLocked(cx: cx, cy: cy, now: now, dt: dt, settings: settings)

        case .twoPinching(let lastDist, let lastStepDist):
            if settings.nativeSmoothZoom {
                // Linear millimeter scaling avoids log(d2/d1)'s 1/d blow-up on zoom-out and weakness on
                // zoom-in (especially when adjacent fingers split late at ~20-25mm and top out around ~45mm).
                // Only advance lastDistMM once accumulated zoom crosses 0.4% so slow 152Hz pinches never drop!
                let deltaMM = distMM - lastDist
                let rawDelta = deltaMM >= 0 ? (deltaMM / 17.0) : (deltaMM / 28.0)
                if abs(rawDelta) >= 0.004 {
                    let clamped = max(-0.22, min(0.22, rawDelta))
                    postNativeMagnifyLocked(magnification: clamped, phase: 2)
                    state = .twoPinching(lastDistMM: distMM, lastStepDistMM: lastStepDist)
                } else {
                    state = .twoPinching(lastDistMM: lastDist, lastStepDistMM: lastStepDist)
                }
            } else {
                let step = distMM - lastStepDist
                if abs(step) >= 7.0 {
                    let zoomIn = step > 0
                    sendZoomStepLocked(zoomIn: zoomIn)
                    onGestureEvent?(zoomIn ? "双指放大" : "双指缩小")
                    state = .twoPinching(lastDistMM: distMM, lastStepDistMM: distMM)
                } else {
                    state = .twoPinching(lastDistMM: lastDist, lastStepDistMM: lastStepDist)
                }
            }

        case .idle:
            clearPendingInertiaLocked()
            scrollSamples.removeAll()
            allowTwoFingerTapInTouch = (peakFingersInTouch == 2)
            state = .twoPending(
                startTime: now,
                frames: 1,
                id0: c0.id,
                s0x: c0.x,
                s0y: c0.y,
                id1: c1.id,
                s1x: c1.x,
                s1y: c1.y,
                startCentroidX: cx,
                startCentroidY: cy,
                startDistMM: distMM,
                maxTravelMM: 0
            )

        case .singlePending(let t0, _, _, _, let singleTravel, _):
            clearPendingInertiaLocked()
            scrollSamples.removeAll()
            allowTwoFingerTapInTouch = (peakFingersInTouch == 2 && (now - t0) < 0.085 && singleTravel < 2.5)
            state = .twoPending(
                startTime: now,
                frames: 1,
                id0: c0.id,
                s0x: c0.x,
                s0y: c0.y,
                id1: c1.id,
                s1x: c1.x,
                s1y: c1.y,
                startCentroidX: cx,
                startCentroidY: cy,
                startDistMM: distMM,
                maxTravelMM: 0
            )

        default:
            clearPendingInertiaLocked()
            scrollSamples.removeAll()
            allowTwoFingerTapInTouch = false
            state = .twoPending(
                startTime: now,
                frames: 1,
                id0: c0.id,
                s0x: c0.x,
                s0y: c0.y,
                id1: c1.id,
                s1x: c1.x,
                s1y: c1.y,
                startCentroidX: cx,
                startCentroidY: cy,
                startDistMM: distMM,
                maxTravelMM: 0
            )
        }

        prevCentroid = (cx, cy)
    }

    private func applyScrollLocked(cx: Double, cy: Double, now: Double, dt: Double, settings: TrackpadSettings) {
        guard let prevC = prevCentroid else { return }
        let dxMM = (cx - prevC.x) * settings.effectiveWidthMM
        let dyMM = (cy - prevC.y) * settings.effectiveHeightMM
        let stepMM = hypot(dxMM, dyMM)
        if stepMM > settings.maxJumpMM {
            onSpikeFiltered?(stepMM)
            return
        }
        // Ignore stationary 2-finger micro-tremor so overlay scrollbars never flicker while holding still
        if stepMM < 0.075 {
            return
        }

        let dir: Double = settings.naturalScrolling ? 1.0 : -1.0
        let gain = 11.0 * settings.scrollSpeed
        let pxX = dxMM * gain * dir
        let pxY = dyMM * gain * dir

        let finalX = abs(pxX) > abs(pxY) * 0.45 ? pxX : 0
        let finalY = abs(pxY) > abs(pxX) * 0.35 ? pxY : 0

        if abs(finalX) >= 0.6 || abs(finalY) >= 0.6 {
            beginScrollPhaseIfNeededLocked()
            postScrollPixelsLocked(dx: Int32(finalX.rounded()), dy: Int32(finalY.rounded()), scrollPhase: 2, momentumPhase: 0)
            scrollSamples.append(ScrollSample(timestamp: now, dxPx: finalX, dyPx: finalY))
            let cutoff = now - 0.085
            if let firstValid = scrollSamples.firstIndex(where: { $0.timestamp >= cutoff }) {
                if firstValid > 0 {
                    scrollSamples.removeFirst(firstValid)
                }
            } else {
                scrollSamples.removeAll()
            }
        }
    }

    // MARK: - 3 Fingers (Spaces / Mission Control OR Three-Finger Drag)

    private func handleThreeFingersLocked(contacts: [TouchContact], now: Double, dt: Double, settings: TrackpadSettings) {
        clearPendingInertiaLocked()
        endScrollPhaseIfNeededLocked()
        endNativeMagnifyIfNeededLocked()
        allowTwoFingerTapInTouch = false

        let cx = contacts.reduce(0.0) { $0 + $1.x } / Double(contacts.count)
        let cy = contacts.reduce(0.0) { $0 + $1.y } / Double(contacts.count)

        switch state {
        case .dragging(.threeFinger, let anchorID, let startT, let ax, let ay):
            let (dxMM, dyMM) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
            let distMM = hypot(dxMM, dyMM)
            if distMM > 0.02 {
                let speed = distMM / max(dt, 0.002)
                let gain = 7.4 * settings.pointerSpeed * (1.0 + settings.pointerAcceleration * min(speed / 90.0, 2.0))
                moveCursorByLocked(dx: dxMM * gain, dy: dyMM * gain, dragging: true)
            }
            state = .dragging(mode: .threeFinger, anchorID: anchorID, startTime: startT, accDXMM: ax + dxMM, accDYMM: ay + dyMM)

        case .threePending(let t0, _, let frames, let accX, let accY):
            let (dxMM, dyMM) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
            let newAccX = accX + dxMM
            let newAccY = accY + dyMM
            let distMM = hypot(newAccX, newAccY)
            let nextFrames = frames + 1

            if settings.threeFingerMode == .drag {
                // Brief 35ms / 2.2mm grace window so a slightly late 4th finger (pinky) isn't hijacked by 3F drag!
                if (now - t0 >= 0.035 && distMM > 1.4) || distMM > 2.6 {
                    flushPendingClickUpLocked()
                    pressLeftButtonLocked()
                    state = .dragging(mode: .threeFinger, anchorID: contacts[0].id, startTime: t0, accDXMM: newAccX, accDYMM: newAccY)
                    onGestureEvent?("三指拖移中")
                } else {
                    state = .threePending(startTime: t0, lastThreeTime: now, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
                }
            } else {
                if nextFrames >= 2 && abs(newAccX) >= 5.0 && abs(newAccX) > abs(newAccY) * 1.3 && DockSwipeDriver.shared.isAvailable {
                    beginContinuousSpaceSwipeLocked(accDXMM: newAccX, now: now, settings: settings)
                } else if nextFrames >= 2 && distMM >= settings.threeFingerThresholdMM {
                    if fireThreeFingerSwipeLocked(dxMM: newAccX, dyMM: newAccY, now: now, settings: settings) {
                        state = .threeSwiped
                    } else {
                        state = .threePending(startTime: t0, lastThreeTime: now, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
                    }
                } else {
                    state = .threePending(startTime: t0, lastThreeTime: now, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
                }
            }

        case .threeSpaceSwiping, .threeSwiped:
            break

        default:
            releaseLeftButtonIfNeededLocked()
            state = .threePending(startTime: now, lastThreeTime: now, frames: 1, accDXMM: 0, accDYMM: 0)
        }

        prevCentroid = (cx, cy)
    }

    private func beginContinuousSpaceSwipeLocked(accDXMM: Double, now: Double, settings: TrackpadSettings) {
        stopInertiaLocked()
        releaseLeftButtonIfNeededLocked()
        endNativeMagnifyIfNeededLocked()

        let fullMM = max(75.0, min(110.0, settings.effectiveWidthMM * 0.56))
        let sign = settings.naturalSpaceSwipe ? 1.0 : -1.0
        let prog = min(max((accDXMM * sign) / fullMM, -1.0), 1.0)
        if !dryRun {
            DockSwipeDriver.shared.post(phase: 1, progress: 0, velocity: 0)    // Began
            DockSwipeDriver.shared.post(phase: 2, progress: prog, velocity: 0) // Changed
        }
        state = .threeSpaceSwiping(accDXMM: accDXMM, lastProgress: prog, velocity: 0, lastMoveTime: now)
    }

    private func finishSpaceSwipeLocked(progress: Double, velocity: Double, lastMoveTime: Double, now: Double) {
        let v = ((now - lastMoveTime) > 0.15) ? 0.0 : velocity
        let onwardSpeed = progress >= 0 ? v : -v
        let flickedOnward = onwardSpeed >= 0.25 && abs(progress) >= 0.04
        let flickedBack = onwardSpeed <= -0.50
        let switches = !flickedBack && (flickedOnward || abs(progress) >= 0.22)

        if !dryRun {
            // Phase 4 = Ended (commit switch), Phase 8 = Cancelled (spring back)
            DockSwipeDriver.shared.post(phase: switches ? 4 : 8, progress: progress, velocity: v)
        }
        let label = peakFingersInTouch >= 4 ? "四指连续滑" : "三指连续滑"
        if switches {
            dockOverlay = .none
            onGestureEvent?(progress < 0 ? "\(label) → 右侧桌面" : "\(label) → 左侧桌面")
        } else {
            onGestureEvent?("\(label)（回弹取消）")
        }
    }

    private func cancelSpaceSwipeIfActiveLocked() {
        if case .threeSpaceSwiping(_, let prog, _, _) = state {
            if !dryRun {
                DockSwipeDriver.shared.post(phase: 8, progress: prog, velocity: 0)
            }
            state = .idle
        }
    }

    /// Expire tracked overlay state if the user likely dismissed it via click/keyboard/time.
    private func effectiveDockOverlay(now: Double) -> DockOverlayState {
        if dockOverlay != .none && (now - lastDockOverlayChangeTime) > 10.0 {
            dockOverlay = .none
        }
        return dockOverlay
    }

    private func performVerticalDockGestureLocked(up: Bool, downAction: FourFingerDownAction, fingerLabel: String, now: Double) {
        let current = effectiveDockOverlay(now: now)
        if up {
            switch current {
            case .appExpose:
                triggerAppExposeLocked()
                dockOverlay = .none
                lastDockOverlayChangeTime = now
                onGestureEvent?("\(fingerLabel)上滑 → 退出应用窗口")
            case .showDesktop:
                triggerShowDesktopLocked()
                dockOverlay = .none
                lastDockOverlayChangeTime = now
                onGestureEvent?("\(fingerLabel)上滑 → 退出显示桌面")
            case .missionControl:
                // Already in Mission Control: keep open cleanly rather than awkwardly fighting
                triggerMissionControlLocked()
                dockOverlay = .none
                lastDockOverlayChangeTime = now
                onGestureEvent?("\(fingerLabel)上滑 → 切换调度中心")
            case .none:
                triggerMissionControlLocked()
                dockOverlay = .missionControl
                lastDockOverlayChangeTime = now
                onGestureEvent?("\(fingerLabel)上滑 → 调度中心")
            }
        } else {
            switch current {
            case .missionControl:
                // Exactly like Apple Magic Trackpad: swiping DOWN inside Mission Control cleanly closes it!
                triggerMissionControlLocked()
                dockOverlay = .none
                lastDockOverlayChangeTime = now
                onGestureEvent?("\(fingerLabel)下滑 → 退出调度中心")
            case .appExpose:
                triggerAppExposeLocked()
                dockOverlay = .none
                lastDockOverlayChangeTime = now
                onGestureEvent?("\(fingerLabel)下滑 → 退出应用窗口")
            case .showDesktop:
                triggerShowDesktopLocked()
                dockOverlay = .none
                lastDockOverlayChangeTime = now
                onGestureEvent?("\(fingerLabel)下滑 → 退出显示桌面")
            case .none:
                switch downAction {
                case .appExpose:
                    triggerAppExposeLocked()
                    dockOverlay = .appExpose
                    lastDockOverlayChangeTime = now
                    onGestureEvent?("\(fingerLabel)下滑 → 应用程序窗口")
                case .showDesktop:
                    triggerShowDesktopLocked()
                    dockOverlay = .showDesktop
                    lastDockOverlayChangeTime = now
                    onGestureEvent?("\(fingerLabel)下滑 → 显示桌面")
                }
            }
        }
    }

    @discardableResult
    private func fireThreeFingerSwipeLocked(dxMM: Double, dyMM: Double, now: Double, settings: TrackpadSettings) -> Bool {
        if abs(dxMM) > abs(dyMM) * 1.1 {
            let swipeRight = dxMM > 0
            let goRightSpace = settings.naturalSpaceSwipe ? !swipeRight : swipeRight
            sendSpaceSwitchLocked(toRight: goRightSpace)
            dockOverlay = .none
            let fingerDir = swipeRight ? "三指右滑" : "三指左滑"
            let spaceDir = goRightSpace ? "右侧桌面" : "左侧桌面"
            onGestureEvent?("\(fingerDir) → \(spaceDir)")
            return true
        } else if abs(dyMM) > abs(dxMM) * 1.1 {
            performVerticalDockGestureLocked(up: dyMM < 0, downAction: .appExpose, fingerLabel: "三指", now: now)
            return true
        }
        return false
    }

    // MARK: - 4+ Fingers

    private func handleFourPlusFingersLocked(contacts: [TouchContact], now: Double, settings: TrackpadSettings) {
        clearPendingInertiaLocked()
        endScrollPhaseIfNeededLocked()
        endNativeMagnifyIfNeededLocked()
        releaseLeftButtonIfNeededLocked()
        allowTwoFingerTapInTouch = false
        let cx = contacts.reduce(0.0) { $0 + $1.x } / Double(contacts.count)
        let cy = contacts.reduce(0.0) { $0 + $1.y } / Double(contacts.count)

        switch state {
        case .dragging(.threeFinger, _, let startT, let accX, let accY) where (now - startT) < 0.11:
            // Late 4th finger landed right after 3F drag began -> cancel drag & seamlessly become 4F swipe!
            releaseLeftButtonIfNeededLocked()
            let (dxMM, dyMM) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
            let newAccX = accX + dxMM
            let newAccY = accY + dyMM
            let distMM = hypot(newAccX, newAccY)
            if abs(newAccX) >= 5.0 && abs(newAccX) > abs(newAccY) * 1.3 && DockSwipeDriver.shared.isAvailable {
                beginContinuousSpaceSwipeLocked(accDXMM: newAccX, now: now, settings: settings)
            } else if distMM >= settings.threeFingerThresholdMM {
                if fireFourFingerSwipeLocked(dxMM: newAccX, dyMM: newAccY, now: now, settings: settings) {
                    state = .fourSwiped
                } else {
                    state = .fourPending(startTime: startT, lastFourTime: now, frames: 3, accDXMM: newAccX, accDYMM: newAccY)
                }
            } else {
                state = .fourPending(startTime: startT, lastFourTime: now, frames: 3, accDXMM: newAccX, accDYMM: newAccY)
            }

        case .threePending(let t0, _, let frames, let accX, let accY):
            // Seamlessly carry over 3-finger motion when 4th finger lands slightly later!
            let (dxMM, dyMM) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
            let newAccX = accX + dxMM
            let newAccY = accY + dyMM
            let distMM = hypot(newAccX, newAccY)
            let nextFrames = frames + 1
            if nextFrames >= 2 && abs(newAccX) >= 5.0 && abs(newAccX) > abs(newAccY) * 1.3 && DockSwipeDriver.shared.isAvailable {
                beginContinuousSpaceSwipeLocked(accDXMM: newAccX, now: now, settings: settings)
            } else if nextFrames >= 2 && distMM >= settings.threeFingerThresholdMM {
                if fireFourFingerSwipeLocked(dxMM: newAccX, dyMM: newAccY, now: now, settings: settings) {
                    state = .fourSwiped
                } else {
                    state = .fourPending(startTime: t0, lastFourTime: now, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
                }
            } else {
                state = .fourPending(startTime: t0, lastFourTime: now, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
            }

        case .fourPending(let t0, _, let frames, let accX, let accY):
            let (dxMM, dyMM) = averageTrackedDeltaMM(contacts: contacts, settings: settings)
            let newAccX = accX + dxMM
            let newAccY = accY + dyMM
            let distMM = hypot(newAccX, newAccY)
            let nextFrames = frames + 1
            if nextFrames >= 2 && abs(newAccX) >= 5.0 && abs(newAccX) > abs(newAccY) * 1.3 && DockSwipeDriver.shared.isAvailable {
                beginContinuousSpaceSwipeLocked(accDXMM: newAccX, now: now, settings: settings)
            } else if nextFrames >= 2 && distMM >= settings.threeFingerThresholdMM {
                if fireFourFingerSwipeLocked(dxMM: newAccX, dyMM: newAccY, now: now, settings: settings) {
                    state = .fourSwiped
                } else {
                    state = .fourPending(startTime: t0, lastFourTime: now, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
                }
            } else {
                state = .fourPending(startTime: t0, lastFourTime: now, frames: nextFrames, accDXMM: newAccX, accDYMM: newAccY)
            }
        case .threeSpaceSwiping, .fourSwiped:
            break
        default:
            state = .fourPending(startTime: now, lastFourTime: now, frames: 1, accDXMM: 0, accDYMM: 0)
        }

        prevCentroid = (cx, cy)
    }

    @discardableResult
    private func fireFourFingerSwipeLocked(dxMM: Double, dyMM: Double, now: Double, settings: TrackpadSettings) -> Bool {
        if abs(dxMM) > abs(dyMM) * 1.1 {
            let swipeRight = dxMM > 0
            let goRightSpace = settings.naturalSpaceSwipe ? !swipeRight : swipeRight
            sendSpaceSwitchLocked(toRight: goRightSpace)
            dockOverlay = .none
            onGestureEvent?(goRightSpace ? "四指滑动 → 右侧桌面" : "四指滑动 → 左侧桌面")
            return true
        } else if abs(dyMM) > abs(dxMM) * 1.1 {
            performVerticalDockGestureLocked(up: dyMM < 0, downAction: settings.fourFingerDownAction, fingerLabel: "四指", now: now)
            return true
        }
        return false
    }

    // MARK: - Scroll Inertia

    private func clearPendingInertiaLocked() {
        pendingInertiaVelX = 0
        pendingInertiaVelY = 0
        pendingInertiaDeadline = 0
    }

    private func computeScrollLaunchVelocityLocked(now: Double) -> (Double, Double) {
        guard let last = scrollSamples.last else { return (0, 0) }
        // If fingers paused still on the glass for > 75ms before lifting, stop cleanly without inertia
        if (now - last.timestamp) > 0.075 {
            return (0, 0)
        }
        let cutoff = last.timestamp - 0.065
        let recent = scrollSamples.filter { $0.timestamp >= cutoff }
        guard !recent.isEmpty else { return (0, 0) }

        var sumX = 0.0
        var sumY = 0.0
        for s in recent {
            sumX += s.dxPx
            sumY += s.dyPx
        }
        let span = max((last.timestamp - recent[0].timestamp) + 0.0066, 0.014)
        return (sumX / span, sumY / span)
    }

    private func startInertiaLocked(vx: Double, vy: Double, settings: TrackpadSettings) {
        guard settings.scrollInertia && (!dryRun || enableInertiaInDryRun) else { return }
        let rawSpeed = hypot(vx, vy)
        guard rawSpeed > 120.0 else {
            stopInertiaLocked()
            return
        }

        let maxSpeed = 7500.0
        let scale = rawSpeed > maxSpeed ? (maxSpeed / rawSpeed) : 1.0
        let initVX = vx * scale
        let initVY = vy * scale

        // Stop any previous momentum BEFORE loading new launch velocity (so stopInertiaLocked never wipes initVX/initVY)
        stopInertiaLocked()
        scrollVelX = initVX
        scrollVelY = initVY
        scrollRemX = 0
        scrollRemY = 0

        let tickInterval = 0.012 // ~83 Hz smooth coasting
        let decay = exp(-tickInterval / 0.24) // Apple-like smooth exponential tail (~0.951 per 12ms tick)
        var firstTick = true

        let emitTickLocked: () -> Bool = { [weak self] in
            guard let self = self else { return false }
            if !firstTick {
                self.scrollVelX *= decay
                self.scrollVelY *= decay
            }
            if hypot(self.scrollVelX, self.scrollVelY) < 32.0 {
                self.stopInertiaLocked()
                return false
            }
            self.scrollRemX += self.scrollVelX * tickInterval
            self.scrollRemY += self.scrollVelY * tickInterval
            let stepX = Int32(self.scrollRemX.rounded(.towardZero))
            let stepY = Int32(self.scrollRemY.rounded(.towardZero))
            self.scrollRemX -= Double(stepX)
            self.scrollRemY -= Double(stepY)

            if stepX != 0 || stepY != 0 {
                let mPhase: Int64 = firstTick ? 1 : 2 // Begin = 1, Continue = 2
                firstTick = false
                self.isMomentumPhaseActive = true
                self.postScrollPixelsLocked(dx: stepX, dy: stepY, scrollPhase: 0, momentumPhase: mPhase)
            }
            return true
        }

        // Emit momentum Begin immediately for zero-gap handoff from scrollPhase=Ended
        if !emitTickLocked() { return }

        let timer = DispatchSource.makeTimerSource(queue: asyncQueue)
        timer.schedule(deadline: .now() + .milliseconds(12), repeating: .milliseconds(12), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            guard self.inertiaTimer === timer else { return }
            _ = emitTickLocked()
        }
        inertiaTimer = timer
        timer.resume()
    }

    private func stopInertiaLocked() {
        inertiaTimer?.cancel()
        inertiaTimer = nil
        if isMomentumPhaseActive {
            isMomentumPhaseActive = false
            postScrollPixelsLocked(dx: 0, dy: 0, scrollPhase: 0, momentumPhase: 3) // End = 3
        }
        scrollVelX = 0
        scrollVelY = 0
        scrollRemX = 0
        scrollRemY = 0
    }

    private func beginScrollPhaseIfNeededLocked() {
        flushPendingClickUpLocked()
        guard !isScrollPhaseActive else { return }
        isScrollPhaseActive = true
        postScrollPixelsLocked(dx: 0, dy: 0, scrollPhase: 1, momentumPhase: 0) // Began = 1
    }

    private func endScrollPhaseIfNeededLocked() {
        guard isScrollPhaseActive else { return }
        isScrollPhaseActive = false
        postScrollPixelsLocked(dx: 0, dy: 0, scrollPhase: 4, momentumPhase: 0) // Ended = 4
    }

    // MARK: - Contact History Helper

    private func updatePrevContactsLocked(_ contacts: [TouchContact], now: Double) {
        var next: [Int: TrackedPoint] = [:]
        for c in contacts {
            let old = prevContacts[c.id]
            next[c.id] = TrackedPoint(
                x: c.x,
                y: c.y,
                timestamp: now,
                smoothVX: old?.smoothVX ?? 0,
                smoothVY: old?.smoothVY ?? 0
            )
        }
        prevContacts = next
    }

    // MARK: - CoreGraphics Event Dispatch (Multi-Display Safe)

    private func currentCursorLocationLocked() -> CGPoint {
        if dryRun { return cursorPos }
        let actual = CGEvent(source: nil)?.location ?? .zero
        if !hasCursorPos || hypot(actual.x - lastPostedPos.x, actual.y - lastPostedPos.y) > 3.0 {
            cursorPos = actual
            hasCursorPos = true
        }
        return cursorPos
    }

    private func clampToActiveDisplays(_ pt: CGPoint) -> CGPoint {
        if dryRun { return pt }
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        if displayCount == 0 { return pt }

        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displays, &displayCount)

        var rects: [CGRect] = []
        for i in 0..<Int(displayCount) {
            let b = CGDisplayBounds(displays[i])
            if b.contains(pt) {
                return pt
            }
            rects.append(b)
        }

        var best = pt
        var bestDistSq = Double.greatestFiniteMagnitude
        for r in rects {
            let cx = min(max(pt.x, r.minX), r.maxX - 1)
            let cy = min(max(pt.y, r.minY), r.maxY - 1)
            let dSq = (pt.x - cx) * (pt.x - cx) + (pt.y - cy) * (pt.y - cy)
            if dSq < bestDistSq {
                bestDistSq = dSq
                best = CGPoint(x: cx, y: cy)
            }
        }
        return best
    }

    private func moveCursorByLocked(dx: Double, dy: Double, dragging: Bool) {
        guard !dryRun else { return }
        // Always finish any pending tap mouseUp at its original click position BEFORE moving the cursor,
        // otherwise moving within the click-hold window turns a normal single click into an unwanted drag!
        if !dragging && pendingClickUp != nil {
            flushPendingClickUpLocked()
        }
        let cur = currentCursorLocationLocked()
        let rawTarget = CGPoint(x: cur.x + dx, y: cur.y + dy)
        let clamped = clampToActiveDisplays(rawTarget)
        cursorPos = clamped

        // Only emit CGEvent when pointer moved meaningfully (>= 0.35 pt) to avoid 152Hz 0-delta hover/cursor flicker
        if hypot(clamped.x - lastPostedPos.x, clamped.y - lastPostedPos.y) < 0.35 {
            return
        }
        lastPostedPos = clamped

        let type: CGEventType = dragging ? .leftMouseDragged : .mouseMoved
        if let ev = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: clamped, mouseButton: .left) {
            ev.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
            ev.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
            ev.post(tap: .cghidEventTap)
        }
    }

    /// Posts mouseDown immediately and releases mouseUp after 22ms (AppKit drops ~10% of 0ms clicks).
    private func postTimedClickLocked(downType: CGEventType, upType: CGEventType, button: CGMouseButton, at pos: CGPoint, clickState: Int64) {
        guard !dryRun else { return }
        flushPendingClickUpLocked()

        if let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: pos, mouseButton: button) {
            down.setIntegerValueField(.mouseEventClickState, value: clickState)
            down.post(tap: .cghidEventTap)
        }

        clickTokenSeq &+= 1
        let token = clickTokenSeq
        pendingClickUp = PendingClickUp(upType: upType, button: button, position: pos, clickState: clickState, token: token)

        asyncQueue.asyncAfter(deadline: .now() + .milliseconds(22)) { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            if self.pendingClickUp?.token == token {
                self.flushPendingClickUpLocked()
            }
        }
    }

    private func flushPendingClickUpLocked() {
        guard let pending = pendingClickUp else { return }
        pendingClickUp = nil
        guard !dryRun else { return }
        if let up = CGEvent(mouseEventSource: nil, mouseType: pending.upType, mouseCursorPosition: pending.position, mouseButton: pending.button) {
            up.setIntegerValueField(.mouseEventClickState, value: pending.clickState)
            up.post(tap: .cghidEventTap)
        }
    }

    private func performLeftClickLocked(now: Double, padX: Double, padY: Double) {
        dockOverlay = .none
        let pos = currentCursorLocationLocked()
        let doubleInterval = NSEvent.doubleClickInterval
        if (now - lastTapTime) <= doubleInterval && hypot(pos.x - lastTapPos.x, pos.y - lastTapPos.y) < 14.0 {
            clickStreak = min(clickStreak + 1, 3)
        } else {
            clickStreak = 1
        }
        lastTapTime = now
        lastTapPos = pos
        lastTapPadX = padX
        lastTapPadY = padY

        postTimedClickLocked(downType: .leftMouseDown, upType: .leftMouseUp, button: .left, at: pos, clickState: clickStreak)
    }

    private func pressLeftButtonLocked() {
        guard !isLeftButtonDown else { return }
        isLeftButtonDown = true
        guard !dryRun else { return }
        let pos = currentCursorLocationLocked()
        if let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: pos, mouseButton: .left) {
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            down.post(tap: .cghidEventTap)
        }
    }

    private func releaseLeftButtonIfNeededLocked() {
        guard isLeftButtonDown else { return }
        isLeftButtonDown = false
        guard !dryRun else { return }
        let pos = currentCursorLocationLocked()
        if let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: pos, mouseButton: .left) {
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            up.post(tap: .cghidEventTap)
        }
    }

    private func performRightClickLocked() {
        let pos = currentCursorLocationLocked()
        postTimedClickLocked(downType: .rightMouseDown, upType: .rightMouseUp, button: .right, at: pos, clickState: 1)
    }

    private func postScrollPixelsLocked(dx: Int32, dy: Int32, scrollPhase: Int64 = 2, momentumPhase: Int64 = 0) {
        onScrollPosted?(dx, dy, scrollPhase, momentumPhase)
        guard !dryRun else { return }
        if let ev = CGEvent(scrollWheelEvent2Source: eventSource, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) {
            ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            ev.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase)
            ev.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
            ev.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Native Smooth Trackpad Magnify (CGEvent Type 29)

    private func beginNativeMagnifyLocked() {
        flushPendingClickUpLocked()
        endScrollPhaseIfNeededLocked()
        guard !isNativeMagnifying else { return }
        isNativeMagnifying = true
        postNativeMagnifyLocked(magnification: 0, phase: 1) // Began
    }

    private func endNativeMagnifyIfNeededLocked() {
        guard isNativeMagnifying else { return }
        isNativeMagnifying = false
        postNativeMagnifyLocked(magnification: 0, phase: 4) // Ended
    }

    private func postNativeMagnifyLocked(magnification: Double, phase: Int64) {
        onMagnifyPosted?(magnification, phase)
        guard !dryRun else { return }
        let pos = currentCursorLocationLocked()
        guard let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pos, mouseButton: .left) else { return }
        if let gestureType = CGEventType(rawValue: 29) {
            ev.type = gestureType
        }
        ev.flags = []
        for rawField: UInt32 in [113, 114, 116, 118] {
            if let f = CGEventField(rawValue: rawField) {
                ev.setDoubleValueField(f, value: magnification)
            }
        }
        if let f50 = CGEventField(rawValue: 50) { ev.setIntegerValueField(f50, value: 248) }
        if let f101 = CGEventField(rawValue: 101) { ev.setIntegerValueField(f101, value: 4) }
        if let f110 = CGEventField(rawValue: 110) { ev.setIntegerValueField(f110, value: 8) }
        if let f132 = CGEventField(rawValue: 132) { ev.setIntegerValueField(f132, value: phase) }
        ev.post(tap: .cghidEventTap)
    }

    // MARK: - System Shortcuts (Spaces, Mission Control, App Exposé, Zoom Fallback)

    private func triggerMissionControlLocked() {
        guard !dryRun else { return }
        if DockSwipeDriver.shared.sendCoreDockNotification("com.apple.expose.awake") {
            return
        }
        let appPath = "/System/Applications/Mission Control.app"
        if FileManager.default.fileExists(atPath: appPath) {
            let url = URL(fileURLWithPath: appPath)
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
            }
        } else {
            sendControlArrowLocked(keyCode: 126)
        }
    }

    private func triggerAppExposeLocked() {
        guard !dryRun else { return }
        if DockSwipeDriver.shared.sendCoreDockNotification("com.apple.expose.front.awake") {
            return
        }
        sendControlArrowLocked(keyCode: 125)
    }

    private func triggerShowDesktopLocked() {
        guard !dryRun else { return }
        if DockSwipeDriver.shared.sendCoreDockNotification("com.apple.showdesktop.awake") {
            return
        }
        sendKeyComboWithModifiersLocked(keyCode: 103, flags: [])
    }

    private func sendSpaceSwitchLocked(toRight: Bool) {
        guard !dryRun else { return }
        sendControlArrowLocked(keyCode: toRight ? 124 : 123)
    }

    private func sendControlArrowLocked(keyCode: CGKeyCode) {
        // Dispatch cleanly with NULL event source & brief realistic hold (6ms / 16ms / 6ms)
        // so macOS WindowServer never drops a 0-microsecond Control+Arrow symbolic hotkey!
        asyncQueue.async {
            let ctrlKey: CGKeyCode = 59 // kVK_Control
            let arrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]

            if let cDown = CGEvent(keyboardEventSource: nil, virtualKey: ctrlKey, keyDown: true) {
                cDown.flags = .maskControl
                cDown.post(tap: .cghidEventTap)
            }
            usleep(6000)
            if let aDown = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true) {
                aDown.flags = arrowFlags
                aDown.post(tap: .cghidEventTap)
            }
            usleep(16000)
            if let aUp = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) {
                aUp.flags = arrowFlags
                aUp.post(tap: .cghidEventTap)
            }
            usleep(6000)
            if let cUp = CGEvent(keyboardEventSource: nil, virtualKey: ctrlKey, keyDown: false) {
                cUp.flags = []
                cUp.post(tap: .cghidEventTap)
            }
        }
    }

    private func sendZoomStepLocked(zoomIn: Bool) {
        sendKeyComboWithModifiersLocked(keyCode: zoomIn ? 24 : 27, flags: .maskCommand)
    }

    private func sendKeyComboWithModifiersLocked(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard !dryRun else { return }
        asyncQueue.async {
            let modMap: [(CGEventFlags, CGKeyCode)] = [
                (.maskControl, 59),
                (.maskAlternate, 58),
                (.maskShift, 56),
                (.maskCommand, 55)
            ]

            var curFlags: CGEventFlags = []
            for (flag, code) in modMap where flags.contains(flag) {
                curFlags.insert(flag)
                if let md = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) {
                    md.flags = curFlags
                    md.post(tap: .cghidEventTap)
                }
            }
            usleep(4000)
            if let kd = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
               let ku = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) {
                kd.flags = flags
                ku.flags = flags
                kd.post(tap: .cghidEventTap)
                usleep(12000)
                ku.post(tap: .cghidEventTap)
            }
            usleep(4000)
            for (flag, code) in modMap.reversed() where flags.contains(flag) {
                curFlags.remove(flag)
                if let mu = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
                    mu.flags = curFlags
                    mu.post(tap: .cghidEventTap)
                }
            }
        }
    }
}
