import SwiftUI
import AppKit

@MainActor
final class AppViewModel: ObservableObject {
    @Published var mode: OperatingMode
    @Published var settings: TrackpadSettings = .load()
    @Published var permissions: PermissionState
    @Published var telemetry: TelemetrySnapshot = TelemetrySnapshot()

    let hidController = HIDController()
    private var uiTimer: Timer?
    private var isPanelVisible: Bool = false

    var onModeChanged: ((OperatingMode) -> Void)?

    init() {
        let perms = PermissionsHelper.check()
        let initialMode: OperatingMode = perms.accessibilityGranted ? .trackpad : .monitor
        self.permissions = perms
        self.mode = initialMode
        hidController.updateSettings(settings)
        hidController.setMode(initialMode)
    }

    func start() {
        hidController.start()
        refreshPermissions()
    }

    /// Starts 30fps SwiftUI telemetry polling ONLY while the control panel window is visible,
    /// keeping background idle CPU near 0% when hidden in the menu bar tray.
    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        if visible {
            refreshPermissions()
            telemetry = hidController.snapshot()
            if uiTimer == nil {
                uiTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self = self, self.isPanelVisible else { return }
                        self.telemetry = self.hidController.snapshot()
                    }
                }
            }
        } else {
            uiTimer?.invalidate()
            uiTimer = nil
        }
    }

    func shutdown() {
        isPanelVisible = false
        uiTimer?.invalidate()
        uiTimer = nil
        hidController.stop()
    }

    func setMode(_ newMode: OperatingMode) {
        if newMode == .trackpad {
            refreshPermissions()
            if !permissions.accessibilityGranted {
                PermissionsHelper.requestAccessibility()
            }
        }
        mode = newMode
        hidController.setMode(newMode)
        onModeChanged?(newMode)
    }

    func updateSettings(_ mutate: (inout TrackpadSettings) -> Void) {
        mutate(&settings)
        settings.save()
        hidController.updateSettings(settings)
    }

    func resetSettings() {
        settings = TrackpadSettings()
        settings.save()
        hidController.updateSettings(settings)
    }

    func refreshPermissions() {
        permissions = PermissionsHelper.check()
    }

    func reconnect() {
        refreshPermissions()
        hidController.reconnect()
    }

    func triggerMultiTouchHandshake() {
        hidController.triggerMultiTouchHandshake()
    }

    func resetCounters() {
        hidController.resetCounters()
    }

    func toggleRecording() {
        if telemetry.isRecording {
            hidController.stopRecording()
        } else {
            hidController.startRecording(durationSeconds: 15.0)
        }
    }

    func startGhostCheck() {
        hidController.startIdleGhostCheck(durationSeconds: 8.0)
    }

    func openLogsFolder() {
        let url = hidController.logsDirectoryURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}

struct ContentView: View {
    @ObservedObject var vm: AppViewModel

    private let fingerColors: [Color] = [
        .cyan, .green, .orange, .pink, .purple,
        .yellow, .mint, .indigo, .red, .teal
    ]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if !vm.permissions.canControlCursor || vm.telemetry.lastError != nil {
                permissionAndErrorBanner
                Divider()
            }

            HStack(spacing: 0) {
                leftMonitorPane
                    .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                rightSettingsPane
                    .frame(width: 340)
            }
        }
        .frame(minWidth: 880, minHeight: 650)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.refreshPermissions()
        }
    }

    // MARK: - Top Header Bar

    private var headerBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.and.hand.point.up.left.filled")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("GlassPad")
                        .font(.headline)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 7, height: 7)
                        Text(statusLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            Picker("运行模式", selection: Binding(
                get: { vm.mode },
                set: { vm.setMode($0) }
            )) {
                ForEach(OperatingMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 400)

            Button {
                vm.triggerMultiTouchHandshake()
            } label: {
                Label("唤醒多指", systemImage: "hand.raised.fingers.spread")
            }
            .buttonStyle(.bordered)
            .disabled(!vm.telemetry.seized)
            .help("发送 Windows 认证 Feature Report (0x02 / 0x06) 唤醒 10 点多指模式")

            Button {
                vm.reconnect()
            } label: {
                Label("重连", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .help("重新扫描并尝试独占连接 ILITEK-TP")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var statusDotColor: Color {
        if !vm.telemetry.deviceConnected { return .gray }
        if vm.mode == .paused { return .orange }
        return vm.telemetry.seized ? .green : .red
    }

    private var statusLabel: String {
        if !vm.telemetry.deviceConnected {
            return vm.telemetry.deviceName
        }
        if vm.mode == .paused {
            return "\(vm.telemetry.deviceName) · 已释放"
        }
        if vm.telemetry.seized {
            return "\(vm.telemetry.deviceName) · 已独占接管"
        }
        return "\(vm.telemetry.deviceName) · 未接管"
    }

    // MARK: - Permission & Error Banner

    private var permissionAndErrorBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                permissionChip(
                    title: "输入监控 (读触控数据)",
                    granted: vm.permissions.inputMonitoringGranted,
                    onRequest: {
                        PermissionsHelper.requestInputMonitoring()
                    },
                    onOpenSettings: { PermissionsHelper.openInputMonitoringSettings() }
                )

                permissionChip(
                    title: "辅助功能 (控制光标与手势)",
                    granted: vm.permissions.accessibilityGranted,
                    onRequest: {
                        PermissionsHelper.requestAccessibility()
                    },
                    onOpenSettings: { PermissionsHelper.openAccessibilitySettings() }
                )

                Spacer()

                Button("在访达中显示 App") {
                    PermissionsHelper.revealAppInFinder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("可把 GlassPad.app 直接拖进系统设置列表，或在系统设置点「+」从「应用程序」选择")

                Button("刷新状态") {
                    vm.reconnect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if let err = vm.telemetry.lastError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.09))
    }

    private func permissionChip(title: String, granted: Bool, onRequest: @escaping () -> Void, onOpenSettings: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? .green : .red)
            Text(title)
                .font(.caption.weight(.medium))
            if !granted {
                Button("去授权") {
                    onRequest()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(granted ? Color.green.opacity(0.35) : Color.red.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Left Pane: Live Canvas + Telemetry + Diagnostics

    private var leftMonitorPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Mode hint + handshake status + current gesture pill
            HStack {
                Text("多指握手: \(vm.telemetry.handshakeStatus)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                HStack(spacing: 6) {
                    Text("最近手势:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(vm.telemetry.lastGestureName)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                }
            }

            // Live 10-Finger Glass Touch Canvas
            touchCanvas
                .frame(maxWidth: .infinity, minHeight: 290, maxHeight: .infinity)

            // 4 Metrics Cards
            HStack(spacing: 10) {
                metricCard(
                    title: "实时报告率",
                    value: vm.telemetry.currentHz > 0 ? String(format: "%.0f Hz", vm.telemetry.currentHz) : "0 Hz",
                    sub: "总帧数 \(vm.telemetry.totalFrames)"
                )
                metricCard(
                    title: "当前 / 峰值手指",
                    value: "\(vm.telemetry.activeContacts.count) / \(vm.telemetry.peakFingers) 指",
                    sub: "支持 10 点识别"
                )
                metricCard(
                    title: "协议分布",
                    value: "04: \(vm.telemetry.rid04Count)",
                    sub: "05鼠标: \(vm.telemetry.rid05Count) · 03: \(vm.telemetry.rid03Count)"
                )
                metricCard(
                    title: "稳定性 / 跳点",
                    value: String(format: "%.1f mm", vm.telemetry.maxSingleStepMM),
                    sub: "已滤除跳点: \(vm.telemetry.spikeFilteredCount)"
                )
            }

            // Diagnostic Actions Bar
            HStack(spacing: 10) {
                Button {
                    vm.startGhostCheck()
                } label: {
                    if vm.telemetry.idleGhostCheckActive {
                        Label(String(format: "静置检测中 %.1fs (误触 %d)", vm.telemetry.idleGhostRemainingSec, vm.telemetry.idleGhostEvents), systemImage: "hand.raised.fill")
                    } else {
                        Label("静置幽灵检测 (8秒)", systemImage: "hand.raised")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(vm.telemetry.idleGhostCheckActive || !vm.telemetry.seized)

                Button {
                    vm.toggleRecording()
                } label: {
                    if vm.telemetry.isRecording {
                        Label(String(format: "停止录制 (%.1fs · %d帧)", vm.telemetry.recordingRemainingSec, vm.telemetry.recordedFrames), systemImage: "stop.circle.fill")
                    } else {
                        Label("录制 15 秒抓包日志", systemImage: "record.circle")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(vm.telemetry.isRecording ? .red : .blue)
                .disabled(!vm.telemetry.seized)

                Button {
                    vm.openLogsFolder()
                } label: {
                    Label("日志目录", systemImage: "folder")
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("清零统计") {
                    vm.resetCounters()
                }
                .buttonStyle(.bordered)
            }

            if let ghostRes = vm.telemetry.lastIdleGhostResult {
                Text(ghostRes)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ghostRes.hasPrefix("✅") ? Color.green.opacity(0.12) : Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            if let logPath = vm.telemetry.lastLogPath, !vm.telemetry.isRecording {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.fill").foregroundStyle(.secondary)
                    Text("已保存抓包日志（\(vm.telemetry.recordedFrames) 帧）：\(URL(fileURLWithPath: logPath).lastPathComponent)（并同步写入 latest_capture.log）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            // Raw Frame Preview Console
            VStack(alignment: .leading, spacing: 4) {
                Text("实时原始报点预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if vm.telemetry.rawPreviewLines.isEmpty {
                            Text("触摸玻璃即可看到实时 HID 数据帧（已隔离，不会乱动光标）…")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        } else {
                            ForEach(Array(vm.telemetry.rawPreviewLines.suffix(6).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 98)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            }
        }
        .padding(16)
    }

    private var touchCanvas: some View {
        let aspect = max(0.4, min(2.5, vm.settings.effectiveWidthMM / max(1.0, vm.settings.effectiveHeightMM)))
        return GeometryReader { geo in
            let availW = geo.size.width
            let availH = geo.size.height
            let padW = min(availW, availH * aspect)
            let padH = padW / aspect

            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.11), Color(white: 0.16)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(vm.telemetry.seized ? Color.blue.opacity(0.55) : Color.gray.opacity(0.35), lineWidth: 1.5)
                    )

                Canvas { context, size in
                    // Draw subtle 4x3 grid
                    var gridPath = Path()
                    for i in 1..<4 {
                        let x = size.width * CGFloat(i) / 4.0
                        gridPath.move(to: CGPoint(x: x, y: 0))
                        gridPath.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for j in 1..<3 {
                        let y = size.height * CGFloat(j) / 3.0
                        gridPath.move(to: CGPoint(x: 0, y: y))
                        gridPath.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(gridPath, with: .color(.white.opacity(0.07)), lineWidth: 1)

                    // Draw motion trails
                    for (cid, points) in vm.telemetry.trails where points.count >= 2 {
                        let col = fingerColors[abs(cid) % fingerColors.count]
                        var trail = Path()
                        for (idx, pt) in points.enumerated() {
                            let p = CGPoint(x: pt.x * size.width, y: pt.y * size.height)
                            if idx == 0 { trail.move(to: p) } else { trail.addLine(to: p) }
                        }
                        context.stroke(trail, with: .color(col.opacity(0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }

                    // Draw active touch circles
                    for c in vm.telemetry.activeContacts {
                        let col = fingerColors[abs(c.id) % fingerColors.count]
                        let center = CGPoint(x: c.x * size.width, y: c.y * size.height)
                        let outer = CGRect(x: center.x - 20, y: center.y - 20, width: 40, height: 40)
                        let inner = CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)
                        context.fill(Path(ellipseIn: outer), with: .color(col.opacity(0.25)))
                        context.stroke(Path(ellipseIn: outer), with: .color(col), lineWidth: 2)
                        context.fill(Path(ellipseIn: inner), with: .color(col))

                        let label = Text("ID\(c.id)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                        context.draw(label, at: CGPoint(x: center.x, y: center.y - 28))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))

                // Corner markers to make orientation tuning effortless
                VStack {
                    HStack {
                        Text("左上 (0,0)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                        Spacer()
                        Text(String(format: "%.0f × %.0f mm · 旋转 %@", vm.settings.effectiveWidthMM, vm.settings.effectiveHeightMM, vm.settings.rotation.label))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    if vm.telemetry.activeContacts.isEmpty {
                        Text(vm.telemetry.seized ? "在玻璃上滑动，检查方向、多指点数与采样率" : "等待设备独占连接…")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.42))
                    }
                    Spacer()
                    HStack {
                        Spacer()
                        Text("右下 (16384,16384)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                .padding(10)
            }
            .frame(width: padW, height: padH)
            .position(x: availW / 2, y: availH / 2)
        }
    }

    private func metricCard(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.07), lineWidth: 1))
    }

    // MARK: - Right Pane: Orientation & Trackpad Tuning

    private var rightSettingsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsSection("摆放方向与物理尺寸") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("旋转角度（对齐桌面的朝向）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("旋转", selection: Binding(
                            get: { vm.settings.rotation },
                            set: { val in vm.updateSettings { $0.rotation = val } }
                        )) {
                            ForEach(RotationOption.allCases) { opt in
                                Text(opt.label).tag(opt)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        HStack {
                            Toggle("左右翻转", isOn: Binding(
                                get: { vm.settings.flipX },
                                set: { v in vm.updateSettings { $0.flipX = v } }
                            ))
                            Spacer()
                            Toggle("上下翻转", isOn: Binding(
                                get: { vm.settings.flipY },
                                set: { v in vm.updateSettings { $0.flipY = v } }
                            ))
                        }

                        Divider()

                        Text("玻璃尺寸预设（保证横竖移动 1:1 不变形）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button("8.4寸 4:3") {
                                vm.updateSettings {
                                    $0.physicalWidthMM = 171
                                    $0.physicalHeightMM = 128
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("16寸 16:10") {
                                vm.updateSettings {
                                    $0.physicalWidthMM = 345
                                    $0.physicalHeightMM = 215
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                settingsSection("指针手感与电容防抖") {
                    sliderRow(
                        label: "指针灵敏度",
                        valueText: String(format: "%.2fx", vm.settings.pointerSpeed),
                        value: Binding(
                            get: { vm.settings.pointerSpeed },
                            set: { v in vm.updateSettings { $0.pointerSpeed = v } }
                        ),
                        range: 0.5...3.5
                    )
                    sliderRow(
                        label: "高速加速度（跨双屏）",
                        valueText: String(format: "%.2f", vm.settings.pointerAcceleration),
                        value: Binding(
                            get: { vm.settings.pointerAcceleration },
                            set: { v in vm.updateSettings { $0.pointerAcceleration = v } }
                        ),
                        range: 0.0...1.5
                    )
                    sliderRow(
                        label: "慢速防抖平滑",
                        valueText: String(format: "%.0f%%", vm.settings.antiJitterStrength * 100),
                        value: Binding(
                            get: { vm.settings.antiJitterStrength },
                            set: { v in vm.updateSettings { $0.antiJitterStrength = v } }
                        ),
                        range: 0.0...1.0
                    )
                    sliderRow(
                        label: "异常跳点过滤阈值",
                        valueText: String(format: "%.0f mm", vm.settings.maxJumpMM),
                        value: Binding(
                            get: { vm.settings.maxJumpMM },
                            set: { v in vm.updateSettings { $0.maxJumpMM = v } }
                        ),
                        range: 10.0...60.0
                    )
                }

                settingsSection("点击与多指手势") {
                    Toggle("单指轻点左键", isOn: Binding(
                        get: { vm.settings.tapToClick },
                        set: { v in vm.updateSettings { $0.tapToClick = v } }
                    ))
                    Toggle("双击按住拖拽（已用三指拖移时建议关闭）", isOn: Binding(
                        get: { vm.settings.doubleTapToDrag },
                        set: { v in vm.updateSettings { $0.doubleTapToDrag = v } }
                    ))
                    Toggle("双指轻点右键", isOn: Binding(
                        get: { vm.settings.twoFingerRightClick },
                        set: { v in vm.updateSettings { $0.twoFingerRightClick = v } }
                    ))

                    Divider()

                    Toggle("自然滚动方向", isOn: Binding(
                        get: { vm.settings.naturalScrolling },
                        set: { v in vm.updateSettings { $0.naturalScrolling = v } }
                    ))
                    Toggle("双指惯性滚动", isOn: Binding(
                        get: { vm.settings.scrollInertia },
                        set: { v in vm.updateSettings { $0.scrollInertia = v } }
                    ))
                    sliderRow(
                        label: "双指滚动速度",
                        valueText: String(format: "%.2fx", vm.settings.scrollSpeed),
                        value: Binding(
                            get: { vm.settings.scrollSpeed },
                            set: { v in vm.updateSettings { $0.scrollSpeed = v } }
                        ),
                        range: 0.4...3.5
                    )
                    Toggle("双指捏合缩放", isOn: Binding(
                        get: { vm.settings.pinchToZoom },
                        set: { v in vm.updateSettings { $0.pinchToZoom = v } }
                    ))
                    if vm.settings.pinchToZoom {
                        Toggle("原生丝滑缩放（关闭则改用 ⌘+/⌘-）", isOn: Binding(
                            get: { vm.settings.nativeSmoothZoom },
                            set: { v in vm.updateSettings { $0.nativeSmoothZoom = v } }
                        ))
                        .font(.caption)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("三指手势功能")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("三指模式", selection: Binding(
                            get: { vm.settings.threeFingerMode },
                            set: { v in vm.updateSettings { $0.threeFingerMode = v } }
                        )) {
                            ForEach(ThreeFingerMode.allCases) { m in
                                Text(m.label).tag(m)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()

                        Toggle("自然切桌面方向（左滑去右侧桌面）", isOn: Binding(
                            get: { vm.settings.naturalSpaceSwipe },
                            set: { v in vm.updateSettings { $0.naturalSpaceSwipe = v } }
                        ))
                        .font(.caption)

                        sliderRow(
                            label: "三/四指滑动触发距离（越小越灵敏）",
                            valueText: String(format: "%.1f mm", vm.settings.threeFingerThresholdMM),
                            value: Binding(
                                get: { vm.settings.threeFingerThresholdMM },
                                set: { v in vm.updateSettings { $0.threeFingerThresholdMM = v } }
                            ),
                            range: 5.0...22.0
                        )

                        HStack {
                            Text("四指下滑（正常桌面）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Picker("四指下滑", selection: Binding(
                                get: { vm.settings.fourFingerDownAction },
                                set: { v in vm.updateSettings { $0.fourFingerDownAction = v } }
                            )) {
                                ForEach(FourFingerDownAction.allCases) { act in
                                    Text(act.label).tag(act)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 170)
                        }
                    }
                }

                HStack {
                    Button("恢复默认参数") {
                        vm.resetSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func settingsSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.07), lineWidth: 1))
        }
    }

    private func sliderRow(label: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }
}
