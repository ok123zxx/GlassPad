import Foundation

/// Offline gesture regression harness.
/// Usage:
///   swiftc -swift-version 5 -parse-as-library -framework AppKit -framework CoreGraphics \
///     Sources/Models.swift Sources/TrackpadEngine.swift tools/replay_test.swift -o build/replay_test
///   ./build/replay_test <path/to/capture.log> [--drag]
@main
enum ReplayTest {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            fputs("Usage: replay_test <capture.log> [--drag]\n", stderr)
            exit(1)
        }

        let logPath = args[1]
        var settings = TrackpadSettings()
        if args.contains("--drag") {
            settings.threeFingerMode = .drag
        }

        let engine = TrackpadEngine(dryRun: true)
        var events: [(Double, String)] = []
        var currentT: Double = 0
        engine.onGestureEvent = { name in
            events.append((currentT, name))
        }

        let content = try String(contentsOfFile: logPath, encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"\[s(\d+):id=(\d+),tip=(\d+),\((\d+),(\d+)\)\]"#)

        var frameCount = 0
        for line in content.split(separator: "\n") {
            if line.hasPrefix("#") || line.isEmpty { continue }
            let s = String(line)
            let parts = s.split(separator: " ")
            guard parts.count >= 6 else { continue }
            let t = Double(parts[0].split(separator: "=")[1]) ?? 0
            let cc = Int(parts[3].split(separator: "=")[1]) ?? 0
            currentT = t

            var active: [TouchContact] = []
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in matches {
                let slot = Int(ns.substring(with: m.range(at: 1))) ?? 0
                let cid = Int(ns.substring(with: m.range(at: 2))) ?? 0
                let tip = (Int(ns.substring(with: m.range(at: 3))) ?? 0) != 0
                let rx = Int(ns.substring(with: m.range(at: 4))) ?? 0
                let ry = Int(ns.substring(with: m.range(at: 5))) ?? 0
                let (nx, ny) = settings.transform(rawX: rx, rawY: ry)
                if tip {
                    active.append(TouchContact(id: cid, slot: slot, rawX: rx, rawY: ry, x: nx, y: ny, tip: true))
                }
            }
            let frame = TouchFrame(
                timestamp: t,
                reportID: 4,
                contactCountField: cc,
                scanTime: 0,
                activeContacts: active,
                populatedSlots: active
            )
            engine.process(frame: frame, settings: settings, enabled: true)
            frameCount += 1
        }

        print("Replayed \(frameCount) frames from \(logPath) (threeFingerMode=\(settings.threeFingerMode.rawValue))")
        print("Triggered \(events.count) gesture events:")
        for (t, name) in events {
            print(String(format: "  t=%6.3f  %@", t, name))
        }
        let rightClicks = events.filter { $0.1.contains("右键") }.count
        let leftClicks = events.filter { $0.1.contains("左键") }.count
        print("SUMMARY: total=\(events.count), right_clicks=\(rightClicks), left_clicks=\(leftClicks)")
    }
}
