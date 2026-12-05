import AppKit

/// `--floating-bar-test`: opens the floating recording bar off a preview recording
/// and checks width, remembered position and recovery from a missing display.
/// Restores the user's bar settings afterwards.
@MainActor
enum FloatingBarTest {
    static func run() {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print(condition ? "  PASS" : "  FAIL", label)
            if !condition { failures += 1 }
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        let defaults = UserDefaults.standard
        let keys = [SettingsKeys.floatingBarCompact, SettingsKeys.floatingBarPosition]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        keys.forEach(defaults.removeObject)

        let model = AppModel.shared
        model.recorder.loadPreviewState()
        guard let screen = NSScreen.main?.visibleFrame else { print("no display"); return }

        print("== Placement")
        var panel = RecordingPanel(model: model)
        panel.orderFrontRegardless()
        check(abs(panel.frame.midX - screen.midX) < 1 && abs(panel.frame.maxY - (screen.maxY - 12)) < 1, "starts at the top centre")
        check(panel.frame.width == RecordingPanel.fullWidth, "full width by default")

        print("== Compact")
        defaults.set(true, forKey: SettingsKeys.floatingBarCompact)
        let center = panel.frame.midX
        panel.fitWidth()
        check(panel.frame.width == RecordingPanel.compactWidth && abs(panel.frame.midX - center) < 1, "shrinks around its centre")
        defaults.set(false, forKey: SettingsKeys.floatingBarCompact)
        panel.fitWidth()
        check(panel.frame.width == RecordingPanel.fullWidth, "grows back")

        print("== Remembered position")
        let moved = NSPoint(x: screen.minX + 400, y: screen.minY + 300)
        panel.setFrameOrigin(moved)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        panel.orderOut(nil)
        panel = RecordingPanel(model: model)
        check(abs(panel.frame.minX - moved.x) < 1 && abs(panel.frame.minY - moved.y) < 1, "reopens where it was dragged")
        panel.resetPosition()
        check(abs(panel.frame.midX - screen.midX) < 1, "move back to the top")

        print("== Display gone")
        defaults.set([-50_000.0, -50_000.0], forKey: SettingsKeys.floatingBarPosition)
        panel.orderOut(nil)
        panel = RecordingPanel(model: model)
        check(screen.contains(panel.frame), "falls back to a visible place")
        panel.orderOut(nil)

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
    }
}
