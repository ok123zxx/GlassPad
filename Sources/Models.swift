import Foundation

enum OperatingMode: String, CaseIterable, Identifiable {
    case monitor = "monitor"
    case trackpad = "trackpad"
    case paused = "paused"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monitor: return "监测模式（隔离）"
        case .trackpad: return "妙控板模式"
        case .paused: return "已暂停"
        }
    }

    var shortTitle: String {
        switch self {
        case .monitor: return "监测"
        case .trackpad: return "妙控板"
        case .paused: return "暂停"
        }
    }

    var subtitle: String {
        switch self {
        case .monitor: return "已接管设备并屏蔽系统绝对鼠标，安全查看实时触点、采样率与日志"
        case .trackpad: return "已接管设备，将玻璃转换为相对定位 Mac 妙控板（支持多指手势）"
        case .paused: return "已释放设备，交回 macOS 默认处理"
        }
    }

    var symbolName: String {
        switch self {
        case .monitor: return "waveform.path.ecg.rectangle"
        case .trackpad: return "hand.point.up.left.fill"
        case .paused: return "pause.circle"
        }
    }
}

enum RotationOption: Int, CaseIterable, Identifiable, Codable {
    case deg0 = 0
    case deg90 = 90
    case deg180 = 180
    case deg270 = 270

    var id: Int { rawValue }
    var label: String { "\(rawValue)°" }
}

enum ThreeFingerMode: String, CaseIterable, Identifiable, Codable {
    case spacesAndMissionControl = "spaces"
    case drag = "drag"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .spacesAndMissionControl: return "切换桌面 / 调度中心"
        case .drag: return "三指拖移（模拟左键拖拽）"
        }
    }
}

enum FourFingerDownAction: String, CaseIterable, Identifiable, Codable {
    case showDesktop = "desktop"
    case appExpose = "expose"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .showDesktop: return "显示桌面"
        case .appExpose: return "应用程序窗口"
        }
    }
}

struct TrackpadSettings: Codable, Equatable {
    // 8.4-inch 4:3 glass active area is ~171 x 128 mm (user can adjust for 16" or other sizes)
    var physicalWidthMM: Double = 171.0
    var physicalHeightMM: Double = 128.0
    var rotation: RotationOption = .deg0
    var flipX: Bool = false
    var flipY: Bool = false

    var pointerSpeed: Double = 1.65
    var pointerAcceleration: Double = 0.65
    var tapToClick: Bool = true
    var doubleTapToDrag: Bool = false
    var twoFingerRightClick: Bool = true
    var naturalScrolling: Bool = true
    var scrollSpeed: Double = 1.5
    var scrollInertia: Bool = true
    var pinchToZoom: Bool = true
    var nativeSmoothZoom: Bool = true
    var threeFingerMode: ThreeFingerMode = .spacesAndMissionControl
    var threeFingerThresholdMM: Double = 8.5
    var naturalSpaceSwipe: Bool = true
    var fourFingerDownAction: FourFingerDownAction = .appExpose

    // Filtering
    var antiJitterStrength: Double = 0.30
    var maxJumpMM: Double = 28.0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        physicalWidthMM = try c.decodeIfPresent(Double.self, forKey: .physicalWidthMM) ?? 171.0
        physicalHeightMM = try c.decodeIfPresent(Double.self, forKey: .physicalHeightMM) ?? 128.0
        rotation = try c.decodeIfPresent(RotationOption.self, forKey: .rotation) ?? .deg0
        flipX = try c.decodeIfPresent(Bool.self, forKey: .flipX) ?? false
        flipY = try c.decodeIfPresent(Bool.self, forKey: .flipY) ?? false
        pointerSpeed = try c.decodeIfPresent(Double.self, forKey: .pointerSpeed) ?? 1.65
        pointerAcceleration = try c.decodeIfPresent(Double.self, forKey: .pointerAcceleration) ?? 0.65
        tapToClick = try c.decodeIfPresent(Bool.self, forKey: .tapToClick) ?? true
        doubleTapToDrag = try c.decodeIfPresent(Bool.self, forKey: .doubleTapToDrag) ?? false
        twoFingerRightClick = try c.decodeIfPresent(Bool.self, forKey: .twoFingerRightClick) ?? true
        naturalScrolling = try c.decodeIfPresent(Bool.self, forKey: .naturalScrolling) ?? true
        scrollSpeed = try c.decodeIfPresent(Double.self, forKey: .scrollSpeed) ?? 1.5
        scrollInertia = try c.decodeIfPresent(Bool.self, forKey: .scrollInertia) ?? true
        pinchToZoom = try c.decodeIfPresent(Bool.self, forKey: .pinchToZoom) ?? true
        nativeSmoothZoom = try c.decodeIfPresent(Bool.self, forKey: .nativeSmoothZoom) ?? true
        threeFingerMode = try c.decodeIfPresent(ThreeFingerMode.self, forKey: .threeFingerMode) ?? .spacesAndMissionControl
        threeFingerThresholdMM = try c.decodeIfPresent(Double.self, forKey: .threeFingerThresholdMM) ?? 8.5
        naturalSpaceSwipe = try c.decodeIfPresent(Bool.self, forKey: .naturalSpaceSwipe) ?? true
        fourFingerDownAction = try c.decodeIfPresent(FourFingerDownAction.self, forKey: .fourFingerDownAction) ?? .appExpose
        antiJitterStrength = try c.decodeIfPresent(Double.self, forKey: .antiJitterStrength) ?? 0.30
        maxJumpMM = try c.decodeIfPresent(Double.self, forKey: .maxJumpMM) ?? 28.0
    }

    var effectiveWidthMM: Double {
        (rotation == .deg90 || rotation == .deg270) ? physicalHeightMM : physicalWidthMM
    }

    var effectiveHeightMM: Double {
        (rotation == .deg90 || rotation == .deg270) ? physicalWidthMM : physicalHeightMM
    }

    func transform(rawX: Int, rawY: Int, logicalMax: Double = 16384.0) -> (Double, Double) {
        var nx = min(max(Double(rawX) / logicalMax, 0.0), 1.0)
        var ny = min(max(Double(rawY) / logicalMax, 0.0), 1.0)

        let rx: Double
        let ry: Double
        switch rotation {
        case .deg0:
            rx = nx; ry = ny
        case .deg90:
            rx = 1.0 - ny; ry = nx
        case .deg180:
            rx = 1.0 - nx; ry = 1.0 - ny
        case .deg270:
            rx = ny; ry = 1.0 - nx
        }

        nx = flipX ? (1.0 - rx) : rx
        ny = flipY ? (1.0 - ry) : ry
        return (nx, ny)
    }

    private static let storageKey = "com.glasspad.app.settings.v1"

    static func load() -> TrackpadSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(TrackpadSettings.self, from: data) else {
            return TrackpadSettings()
        }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct TouchContact: Identifiable, Equatable {
    let id: Int       // Contact ID (0..63)
    let slot: Int     // Slot index (0..9)
    let rawX: Int
    let rawY: Int
    let x: Double     // Transformed normalized 0..1
    let y: Double     // Transformed normalized 0..1
    let tip: Bool
}

struct TouchFrame {
    let timestamp: Double
    let reportID: UInt32
    let contactCountField: Int
    let scanTime: UInt32
    let activeContacts: [TouchContact]
    let populatedSlots: [TouchContact]
}

struct TrailPoint: Equatable {
    let x: Double
    let y: Double
    let timestamp: Double
}

struct TelemetrySnapshot {
    var deviceConnected: Bool = false
    var deviceName: String = "未检测到 ILITEK-TP"
    var vendorID: Int = 0
    var productID: Int = 0
    var seized: Bool = false
    var handshakeStatus: String = "未握手"
    var lastError: String? = nil

    var activeContacts: [TouchContact] = []
    var trails: [Int: [TrailPoint]] = [:]

    var currentHz: Double = 0
    var peakFingers: Int = 0
    var totalFrames: Int = 0
    var rid04Count: Int = 0
    var rid05Count: Int = 0
    var rid03Count: Int = 0
    var otherRidCount: Int = 0

    var maxSingleStepMM: Double = 0
    var spikeFilteredCount: Int = 0
    var idleGhostCheckActive: Bool = false
    var idleGhostRemainingSec: Double = 0
    var idleGhostEvents: Int = 0
    var lastIdleGhostResult: String? = nil

    var lastGestureName: String = "—"
    var lastGestureTime: Double = 0

    var isRecording: Bool = false
    var recordingRemainingSec: Double = 0
    var recordedFrames: Int = 0
    var lastLogPath: String? = nil

    var rawPreviewLines: [String] = []
}
