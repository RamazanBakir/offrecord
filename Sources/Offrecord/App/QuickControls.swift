import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Global ⌃⌥R hotkey (Carbon, works while other apps are frontmost).
final class GlobalHotKey {
    nonisolated(unsafe) private static var action: (() -> Void)?
    private var reference: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        GlobalHotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { GlobalHotKey.action?() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4D_4E_54_53), id: 1) // "MNTS"
        RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &reference)
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
    }
}

/// When the floating recording bar is shown.
enum FloatingBarMode: String, CaseIterable, Identifiable {
    case always
    /// Only while the main window is not in front (it has its own controls).
    case background
    case never

    var id: String { rawValue }

    var title: String {
        switch self {
        case .always: L("Always")
        case .background: L("When Offrecord is in the background")
        case .never: L("Never")
        }
    }

    static var saved: FloatingBarMode {
        FloatingBarMode(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.floatingBar) ?? "") ?? .background
    }
}

/// What a left click on the menu bar icon does.
enum MenuBarClick: String, CaseIterable, Identifiable {
    case toggleRecording
    case showMenu

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggleRecording: L("Starts or stops recording")
        case .showMenu: L("Opens the menu")
        }
    }

    static var saved: MenuBarClick {
        MenuBarClick(rawValue: UserDefaults.standard.string(forKey: SettingsKeys.menuBarClick) ?? "") ?? .toggleRecording
    }
}

/// Menu bar item: left click starts/stops (or opens the menu, see settings), right
/// click shows the menu. Also shows and hides the floating recording bar.
@MainActor
final class QuickControls: NSObject {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: RecordingPanel?
    private var timer: Timer?

    init(model: AppModel) {
        self.model = model
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let secondary = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if secondary || MenuBarClick.saved == .showMenu {
            showMenu()
        } else {
            model.toggleRecording()
        }
    }

    private func refresh() {
        guard let button = item.button else { return }
        let recorder = model.recorder
        switch recorder.phase {
        case .recording:
            button.image = symbol(recorder.isPaused ? "pause.circle.fill" : "record.circle.fill", color: recorder.isPaused ? .systemOrange : .systemRed)
            button.title = " " + recorder.elapsed.clockString
        case .preparing, .finishing:
            button.image = symbol("hourglass", color: nil)
            button.title = ""
        case .idle:
            button.image = symbol("waveform.circle", color: nil)
            button.title = ""
        }
        button.toolTip = switch (MenuBarClick.saved, recorder.isRecording) {
        case (.showMenu, _): "Offrecord"
        case (.toggleRecording, true): L("Click to stop (⌃⌥R)")
        case (.toggleRecording, false): L("Click to start recording (⌃⌥R)")
        }

        if shouldShowPanel {
            if panel == nil { panel = RecordingPanel(model: model) }
            panel?.fitWidth()
            panel?.orderFrontRegardless()
        } else if let panel {
            panel.orderOut(nil)
            if !recorder.isActive { self.panel = nil }
        }
    }

    private var shouldShowPanel: Bool {
        guard model.recorder.isActive, !model.floatingBarHidden else { return false }
        switch FloatingBarMode.saved {
        case .always: return true
        case .never: return false
        case .background: return !Self.mainWindowInFront
        }
    }

    /// The main window is the frontmost thing the user looks at.
    private static var mainWindowInFront: Bool {
        guard NSApp.isActive, let window = NSApp.windows.first(where: { $0.title == "Offrecord" && $0.canBecomeMain }) else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    private func symbol(_ name: String, color: NSColor?) -> NSImage? {
        var config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        if let color { config = config.applying(.init(paletteColors: [color])) }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Offrecord")?.withSymbolConfiguration(config)
        image?.isTemplate = color == nil
        return image
    }

    private func showMenu() {
        let menu = NSMenu()
        let recorder = model.recorder
        if recorder.isRecording {
            let status = recorder.isPaused ? L("Paused") : recorder.elapsed.clockString
            let header = NSMenuItem(title: [status, recorder.meta?.title].compactMap { $0 }.joined(separator: " · "), action: nil, keyEquivalent: "")
            header.image = symbol(recorder.isPaused ? "pause.circle.fill" : "record.circle.fill", color: recorder.isPaused ? .systemOrange : .systemRed)
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(action(L("Stop recording  ⌃⌥R"), symbol: "stop.fill") { [model] in model.stop() })
            menu.addItem(action(recorder.isPaused ? L("Resume") : L("Pause"), symbol: recorder.isPaused ? "play.fill" : "pause.fill") { [model] in
                model.recorder.togglePause()
            })
            menu.addItem(action(L("Mark important moment"), symbol: "star") { [model] in model.recorder.addBookmark() })
            if recorder.canChangeScreen {
                menu.addItem(action(L("Change screen…"), symbol: "rectangle.on.rectangle") { [model] in model.changeScreen() })
            }
            menu.addItem(.separator())
            menu.addItem(action(L("Show live transcript"), symbol: "text.bubble") { [model] in model.showLiveRecording() })
            if model.floatingBarHidden || FloatingBarMode.saved == .never {
                menu.addItem(action(L("Show floating bar"), symbol: "capsule") { [model] in
                    model.floatingBarHidden = false
                    if FloatingBarMode.saved == .never {
                        UserDefaults.standard.set(FloatingBarMode.background.rawValue, forKey: SettingsKeys.floatingBar)
                    }
                })
            } else {
                menu.addItem(action(L("Hide floating bar"), symbol: "eye.slash") { [model] in model.floatingBarHidden = true })
            }
        } else if !recorder.isActive {
            for mode in RecordMode.allCases {
                menu.addItem(action(L("Record: %@", mode.title), symbol: mode == .computer ? "video" : "person.2") { [model] in model.start(mode) })
            }
        }
        let recent = model.store.sessions.prefix(5)
        if !recent.isEmpty {
            menu.addItem(.separator())
            let submenu = NSMenu()
            for record in recent {
                let title = "\(record.meta.title) — \(record.meta.startedAt.formatted(date: .abbreviated, time: .shortened))"
                submenu.addItem(action(title) { [model] in model.openRecording(record.id) })
            }
            let recentItem = NSMenuItem(title: L("Recent recordings"), action: nil, keyEquivalent: "")
            recentItem.submenu = submenu
            menu.addItem(recentItem)
        }
        menu.addItem(.separator())
        menu.addItem(action(L("Open Offrecord")) { [model] in model.openMainWindow() })
        menu.addItem(action(L("Settings…")) { [model] in model.openAppSettings() })
        menu.addItem(action(L("Quit")) { NSApp.terminate(nil) })
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func action(_ title: String, symbol name: String? = nil, _ handler: @escaping () -> Void) -> NSMenuItem {
        let menuItem = ClosureMenuItem(title: title, handler: handler)
        if let name { menuItem.image = NSImage(systemSymbolName: name, accessibilityDescription: nil) }
        return menuItem
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}

// MARK: - Floating panel

/// Small always-on-top bar shown while recording, above every app and Space.
/// It can be dragged anywhere; the position is remembered.
final class RecordingPanel: NSPanel {
    static let fullWidth: CGFloat = 600
    static let compactWidth: CGFloat = 236
    static let height: CGFloat = 52

    @MainActor
    init(model: AppModel) {
        let width = UserDefaults.standard.bool(forKey: SettingsKeys.floatingBarCompact) ? Self.compactWidth : Self.fullWidth
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: Self.height),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false

        let host = NSHostingView(rootView: RecordingPill().environment(model))
        host.autoresizingMask = [.width, .height]
        host.frame = contentRect(forFrameRect: frame)
        contentView = host

        setFrameTopCenter(Self.savedTopCenter ?? Self.defaultTopCenter)
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.savePosition() }
        }
    }

    // Allows typing a note without activating the app.
    override var canBecomeKey: Bool { true }

    /// Matches the width to the compact setting, keeping the bar centred where it was.
    @MainActor
    func fitWidth() {
        let width = UserDefaults.standard.bool(forKey: SettingsKeys.floatingBarCompact) ? Self.compactWidth : Self.fullWidth
        guard abs(frame.width - width) > 0.5 else { return }
        let center = NSPoint(x: frame.midX, y: frame.maxY)
        setFrame(NSRect(x: center.x - width / 2, y: center.y - Self.height, width: width, height: Self.height), display: true)
    }

    @MainActor
    private func setFrameTopCenter(_ point: NSPoint) {
        var origin = NSPoint(x: point.x - frame.width / 2, y: point.y - frame.height)
        // Keep it reachable when the display it was on is gone or smaller.
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - frame.width)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - frame.height)
        }
        setFrameOrigin(origin)
    }

    @MainActor
    private func savePosition() {
        UserDefaults.standard.set([frame.midX, frame.maxY], forKey: SettingsKeys.floatingBarPosition)
    }

    /// Puts the bar back at the top centre of the current display.
    @MainActor
    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: SettingsKeys.floatingBarPosition)
        setFrameTopCenter(Self.defaultTopCenter)
    }

    private static var savedTopCenter: NSPoint? {
        guard let values = UserDefaults.standard.array(forKey: SettingsKeys.floatingBarPosition) as? [Double], values.count == 2 else { return nil }
        let point = NSPoint(x: values[0], y: values[1])
        return NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(point) } ? point : nil
    }

    private static var defaultTopCenter: NSPoint {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.midX, y: visible.maxY - 12)
    }
}

struct RecordingPill: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKeys.floatingBarCompact) private var compact = false
    @State private var note = ""

    private var recorder: RecordingController { model.recorder }

    var body: some View {
        HStack(spacing: 10) {
            switch recorder.phase {
            case .recording:
                timer
                if !compact {
                    if recorder.remoteSideSilent {
                        Image(systemName: "speaker.slash.fill")
                            .foregroundStyle(.orange)
                            .help(L("No sound from the other side"))
                    } else {
                        LevelBars(levels: recorder.levels, hasRemote: recorder.meta?.options.systemAudio == true)
                    }
                    TextField(L("Take a note, Enter…"), text: $note)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            recorder.addNote(note)
                            note = ""
                        }
                } else {
                    Spacer(minLength: 0)
                }
                iconButton(recorder.isPaused ? "play.fill" : "pause.fill", help: recorder.isPaused ? L("Resume") : L("Pause")) {
                    recorder.togglePause()
                }
                if !compact {
                    iconButton("star", help: L("Important moment")) { recorder.addBookmark() }
                }
                Button {
                    model.stop()
                } label: {
                    if compact {
                        Image(systemName: "stop.fill")
                    } else {
                        Label(L("Stop"), systemImage: "stop.fill")
                            .font(.callout.weight(.semibold))
                    }
                }
                .buttonStyle(StopButtonStyle())
                .help(L("Stop recording (⌃⌥R)"))
                barMenu
            case .preparing(let status), .finishing(let status):
                ProgressView().controlSize(.small)
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            case .idle:
                EmptyView()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
    }

    /// Dot and time; a click opens the live transcript.
    private var timer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 7) {
                Circle().fill(recorder.isPaused ? .orange : .red).frame(width: 9, height: 9)
                Text(recorder.isPaused ? L("Paused") : recorder.elapsed.clockString)
                    .font(.body.monospacedDigit().weight(.semibold))
                    .fixedSize()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.showLiveRecording() }
        .help(L("Show live transcript"))
    }

    private var barMenu: some View {
        Menu {
            Button(compact ? L("Show note field and meters") : L("Make smaller")) { compact.toggle() }
            Button(L("Show live transcript")) { model.showLiveRecording() }
            if recorder.canChangeScreen {
                Button(L("Change screen…")) { model.changeScreen() }
            }
            Divider()
            Button(L("Move back to the top")) {
                (NSApp.windows.first { $0 is RecordingPanel } as? RecordingPanel)?.resetPosition()
            }
            Button(L("Hide for this recording")) { model.floatingBarHidden = true }
            Button(L("Floating bar settings…")) { model.openAppSettings() }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("More"))
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

/// Red stop button that stays red when the bar is not the key window
/// (system prominent buttons turn grey there, and this panel rarely is key).
struct StopButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.red.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}
