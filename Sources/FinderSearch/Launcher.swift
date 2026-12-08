import AppKit
import Carbon
import SwiftUI

struct BrowserWindowRequest: Codable, Hashable {
    let id: UUID
    let query: String?

    init(query: String? = nil) {
        id = UUID()
        self.query = query
    }
}

@MainActor final class FinderSearchDelegate: NSObject, NSApplicationDelegate {
    let launcher = LauncherController()

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.applyActivationPolicy(showDockIcon: UserDefaults.standard.bool(forKey: BrowserPreferences.dockIconKey))
    }

    static func applyActivationPolicy(showDockIcon: Bool) {
        NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        launcher.registerHotKey()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@MainActor final class LauncherController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let applications: LauncherApplications
    var openInBrowser: ((String) -> Void)?

    private let model: LauncherModel
    private let field = EditingTextField()
    private lazy var panel = makePanel()
    private var isPresented = false
    private var hotKey: LauncherHotKey?

    override init() {
        let applications = LauncherApplications()
        self.applications = applications
        model = LauncherModel(engine: Engine(), applications: applications)
        super.init()
    }

    func registerHotKey() {
        guard hotKey == nil else { return }
        hotKey = LauncherHotKey { [weak self] in self?.toggle() }
        if hotKey == nil { NSLog("FinderSearch could not register Option-Space.") }
    }

    func toggle() {
        if isPresented {
            dismiss()
            return
        }
        isPresented = true
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(
                x: frame.midX - LauncherView.width / 2, y: frame.maxY - frame.height * 0.21))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(field)
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss()
    }

    func controlTextDidChange(_ notification: Notification) {
        model.search(field.stringValue)
    }

    private func dismiss() {
        guard isPresented else { return }
        isPresented = false
        panel.orderOut(nil)
        model.search("")
        field.stringValue = ""
    }

    private func open(_ result: LauncherResult) {
        guard model.results.contains(where: { $0.id == result.id }) else { return }
        if NSWorkspace.shared.open(result.hit.url) {
            dismiss()
        } else {
            model.reportOpenFailure(result)
        }
    }

    private func showAll() {
        let query = model.query
        guard !query.isEmpty, let openInBrowser else { return }
        dismiss()
        openInBrowser(query)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let key = Int(event.keyCode)
        if modifiers == .command {
            if key == kVK_Return || key == kVK_ANSI_KeypadEnter {
                showAll()
                return true
            }
            if key == kVK_ANSI_R, let selection = model.selected {
                dismiss()
                NSWorkspace.shared.activateFileViewerSelecting([selection.hit.url])
                return true
            }
        }
        guard modifiers.isEmpty else { return false }
        switch key {
        case kVK_Escape: dismiss()
        case kVK_UpArrow: model.moveSelection(by: -1)
        case kVK_DownArrow: model.moveSelection(by: 1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let selection = model.selected { open(selection) }
        default: return false
        }
        return true
    }

    private func makePanel() -> LauncherPanel {
        let panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.inputHeight),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.title = "FinderSearch Launcher"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.onKey = { [weak self] event in self?.handleKey(event) ?? false }

        field.placeholderString = "Search apps and files"
        field.setAccessibilityLabel("Search apps and files")
        field.font = .systemFont(ofSize: 22)
        field.focusRingType = .none
        field.isBordered = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.delegate = self

        let host = NSHostingView(rootView: LauncherView(
            model: model,
            field: field,
            open: { [weak self] in self?.open($0) },
            showAll: { [weak self] in self?.showAll() },
            resize: { [weak panel] height in
                guard let panel else { return }
                let top = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
                panel.setContentSize(NSSize(width: LauncherView.width, height: height))
                panel.setFrameTopLeftPoint(top)
            }))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }
}

private final class LauncherPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // Let an active input method consume its own navigation and submit keys.
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true,
            onKey?(event) == true
        { return }
        super.sendEvent(event)
    }
}

/// Register one system hotkey without monitoring other applications' keyboard input.
private final class LauncherHotKey {
    private static let identifier = EventHotKeyID(signature: 0x46534C52, id: 1)
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @MainActor () -> Void

    @MainActor init?(action: @escaping @MainActor () -> Void) {
        self.action = action
        let target = GetApplicationEventTarget()
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                identifier.signature == LauncherHotKey.identifier.signature,
                identifier.id == LauncherHotKey.identifier.id
            else { return OSStatus(eventNotHandledErr) }
            if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                let hotKey = Unmanaged<LauncherHotKey>.fromOpaque(context).takeUnretainedValue()
                DispatchQueue.main.async { hotKey.action() }
            }
            return noErr
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return nil }
        guard RegisterEventHotKey(
            UInt32(kVK_Space), UInt32(optionKey), Self.identifier, target,
            UInt32(kEventHotKeyExclusive), &registration) == noErr
        else { return nil }
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
