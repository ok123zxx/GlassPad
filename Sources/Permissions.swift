import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.hid

struct PermissionState: Equatable {
    var inputMonitoringGranted: Bool
    var accessibilityGranted: Bool

    var canReadHID: Bool { inputMonitoringGranted }
    var canControlCursor: Bool { inputMonitoringGranted && accessibilityGranted }
}

enum PermissionsHelper {
    static func check() -> PermissionState {
        let hidOK = (IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted)
        let cgOK = CGPreflightListenEventAccess()
        let axOK = AXIsProcessTrusted()
        return PermissionState(inputMonitoringGranted: hidOK || cgOK, accessibilityGranted: axOK)
    }

    static func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            openInputMonitoringSettings()
        }
    }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            openAccessibilitySettings()
        }
    }

    static func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}
