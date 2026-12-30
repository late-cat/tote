import AppKit

/// What appears when Tote is opened from Applications or Spotlight: how to use it, and its settings.
final class SettingsWindow: NSObject, NSWindowDelegate {
    struct Option { let title: String, isOn: () -> Bool, toggle: () -> Void }

    private let window: NSWindow
    private let status = NSTextField(wrappingLabelWithString: "")
    private let languages = NSPopUpButton()
    private var boxes: [NSButton] = []
    private let options: [Option]
    private let choices: [(title: String, code: String)]
    private let language: () -> String
    private let pick: (String) -> Void
    private let statusText: () -> String
    private let openApps: () -> Void

    init(options: [Option], choices: [(title: String, code: String)], language: @escaping () -> String,
         pick: @escaping (String) -> Void, status statusText: @escaping () -> String, openApps: @escaping () -> Void) {
        self.options = options
        self.choices = choices
        self.language = language
        self.pick = pick
        self.statusText = statusText
        self.openApps = openApps
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 400),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = "Tote"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 72).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let name = NSTextField(labelWithString: "Tote")
        name.font = .systemFont(ofSize: 22, weight: .semibold)
        status.alignment = .center
        status.textColor = .secondaryLabelColor
        status.preferredMaxLayoutWidth = 340

        languages.addItems(withTitles: choices.map(\.title))
        languages.target = self
        languages.action = #selector(picked)
        let languageRow = NSStackView(views: [NSTextField(labelWithString: "Language"), languages])
        boxes = options.enumerated().map { i, o in
            let b = NSButton(checkboxWithTitle: o.title, target: self, action: #selector(toggled))
            b.tag = i
            return b
        }
        let settings = NSStackView(views: [languageRow] + boxes)
        settings.orientation = .vertical
        settings.alignment = .leading
        settings.spacing = 9
        settings.setCustomSpacing(14, after: languageRow)

        let apps = NSButton(title: "Allowed Apps…", target: self, action: #selector(showApps))
        let quit = NSButton(title: "Quit Tote", target: NSApp, action: #selector(NSApplication.terminate))
        let buttons = NSStackView(views: [apps, quit])
        let note = NSTextField(labelWithString: "Tote keeps running in the menu bar when you close this window.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .tertiaryLabelColor

        let all = NSStackView(views: [icon, name, status, settings, buttons, note])
        all.orientation = .vertical
        all.alignment = .centerX
        all.spacing = 8
        all.setCustomSpacing(20, after: status)
        all.setCustomSpacing(20, after: settings)
        all.setCustomSpacing(14, after: buttons)
        all.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(all)
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: content.topAnchor, constant: 36),
            all.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            all.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 32),
            all.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -32),
        ])
        window.contentView = content
    }

    private func refresh() {
        status.stringValue = statusText()
        if let i = choices.firstIndex(where: { $0.code == language() }) { languages.selectItem(at: i) }
        for (b, o) in zip(boxes, options) { b.state = o.isOn() ? .on : .off }
    }

    func show() {
        refresh()
        window.setContentSize(window.contentView!.fittingSize)
        if !window.isVisible { window.center() }
        NSApp.setActivationPolicy(.regular) // in the Dock while the window is open
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Log.write("window: opened, visible \(window.isVisible)")
    }

    func windowDidBecomeKey(_ n: Notification) { refresh() }
    func windowWillClose(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Log.write("window: closed")
    }

    @objc private func picked() { pick(choices[languages.indexOfSelectedItem].code) }
    @objc private func toggled(_ b: NSButton) { options[b.tag].toggle(); refresh() }
    @objc private func showApps() { openApps() }

    /// The menus a Mac app has at the top of the screen, for ⌘W and ⌘Q.
    static func mainMenu() -> NSMenu {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        sub("Tote", [NSMenuItem(title: "About Tote", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""), .separator(),
                     NSMenuItem(title: "Quit Tote", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")])
        sub("Window", [NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
                       NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")])
        return main
    }
}
