import AppKit

/// A button that works on the first click, although Tote is never the active app.
private final class BarButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Five small bars that move with the voice.
private final class Meter: NSView {
    private var levels = [CGFloat](repeating: 0, count: 5)
    override var intrinsicContentSize: NSSize { NSSize(width: 23, height: 18) }
    func add(_ v: Float) {
        levels.removeFirst()
        levels.append(CGFloat(min(1, v * 9)))
        needsDisplay = true
    }
    func reset() { levels = levels.map { _ in 0 }; needsDisplay = true }
    override func draw(_ r: NSRect) {
        NSColor.systemRed.setFill()
        for (i, l) in levels.enumerated() {
            let h = 4 + l * (bounds.height - 4)
            NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * 5, y: (bounds.height - h) / 2, width: 3, height: h), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}

/// The bar's background: a click anywhere outside its buttons counts, a drag moves the bar.
private final class Surface: NSVisualEffectView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }
    override func mouseDown(with event: NSEvent) {
        let before = window?.frame.origin
        window?.performDrag(with: event)
        guard let now = window?.frame.origin, let before else { return }
        if abs(now.x - before.x) < 3, abs(now.y - before.y) < 3 { onClick?() }
    }
}

/// The small floating bar. It never takes focus away from the app being typed in, and can be dragged anywhere.
final class Bar {
    private let panel: NSPanel
    private let meter = Meter()
    private let icon = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let button = BarButton(title: "", target: nil, action: nil)
    private let closeButton = BarButton(title: "", target: nil, action: nil)
    private var action: (() -> Void)?
    private var hideTimer: Timer?
    private var place: NSPoint? // bottom centre, once the user has dragged the bar
    /// The user clicked the cross.
    var onClose: (() -> Void)?
    /// The user clicked anywhere else on the bar while it was listening.
    var onFinish: (() -> Void)?
    private var isLive = false

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let back = Surface()
        back.onClick = { [weak self] in if self?.isLive == true { self?.onFinish?() } }
        back.material = .hudWindow
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 20
        back.layer?.cornerCurve = .continuous
        back.layer?.masksToBounds = true
        panel.contentView = back

        label.font = .systemFont(ofSize: 13)
        label.isSelectable = false
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12)
        button.target = self
        button.action = #selector(clicked)
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "Stop now"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)

        let row = NSStackView(views: [meter, icon, label, hint, button, closeButton])
        row.spacing = 10
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        back.addSubview(row)
        for v in [meter, icon, hint, button, closeButton] as [NSView] {
            v.setContentHuggingPriority(.required, for: .horizontal)
            v.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: back.leadingAnchor), row.trailingAnchor.constraint(equalTo: back.trailingAnchor),
            row.topAnchor.constraint(equalTo: back.topAnchor), row.bottomAnchor.constraint(equalTo: back.bottomAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            row.heightAnchor.constraint(greaterThanOrEqualTo: label.heightAnchor, constant: 24),
        ])
    }

    /// `words`: only the newest few, on one line, when they cannot go into a text box.
    func listening(words: String = "") {
        let flat = words.replacingOccurrences(of: "\n", with: " ")
        var tail = String(flat.suffix(46))
        if flat.count > 46 { tail = "…" + (tail.firstIndex(of: " ").map { String(tail[tail.index(after: $0)...]) } ?? tail) }
        show(tail.isEmpty ? "Listening" : tail, hint: tail.isEmpty ? "F5 or click to finish" : "", live: true)
    }

    func level(_ value: Float) { meter.add(value) }

    func working() { show("Finishing…", symbol: "waveform") }

    func message(_ s: String, seconds: Double = 4) { show(s, symbol: "info.circle", seconds: seconds) }

    /// Text that had nowhere to go: stays until copied or closed (or a minute passes).
    func result(_ s: String, seconds: Double = 60) {
        show(s.count > 220 ? s.prefix(220) + "…" : s, symbol: "text.quote", button: "Copy", action: { [weak self] in
            Paster.copy(s)
            self?.button.title = "Copied"
            self?.hide(after: 0.8)
        }, seconds: seconds)
    }

    func learned(_ heard: String, _ meant: String, undo: @escaping () -> Void) {
        show("Learned: “\(heard)” → “\(meant)”", symbol: "lightbulb", button: "Undo", action: { [weak self] in
            undo()
            self?.hide()
        }, seconds: 6)
    }

    private func show(_ s: String, hint h: String = "", symbol: String? = nil, button b: String? = nil,
                      action a: (() -> Void)? = nil, live: Bool = false, seconds: Double? = nil) {
        hideTimer?.invalidate()
        hideTimer = nil
        if live, meter.isHidden || !panel.isVisible { meter.reset() }
        isLive = live
        meter.isHidden = !live
        icon.isHidden = live
        icon.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        icon.contentTintColor = .secondaryLabelColor
        label.stringValue = s
        label.maximumNumberOfLines = live ? 1 : 5
        hint.stringValue = h
        hint.isHidden = h.isEmpty
        button.title = b ?? ""
        button.isHidden = b == nil
        action = a
        let natural = ceil((s as NSString).size(withAttributes: [.font: label.font!]).width) + 6
        label.preferredMaxLayoutWidth = min(natural, 340)
        label.invalidateIntrinsicContentSize()
        panel.contentView!.layoutSubtreeIfNeeded()
        let size = panel.contentView!.fittingSize
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        if panel.isVisible { place = moved() ?? place }
        var at = NSPoint(x: area.midX, y: area.minY + 12)
        if let place, NSScreen.screens.contains(where: { $0.visibleFrame.contains(place) }) { at = place }
        let frame = NSRect(x: (at.x - size.width / 2).rounded(), y: at.y, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        shown = panel.frame
        panel.orderFrontRegardless()
        if let seconds { hide(after: seconds) }
    }

    private var shown = NSRect.zero
    /// Where the bar was dragged to, if it is not where it was put.
    private func moved() -> NSPoint? {
        panel.frame.origin == shown.origin ? nil : NSPoint(x: panel.frame.midX, y: panel.frame.minY)
    }

    private func hide(after seconds: Double) {
        hideTimer?.invalidate()
        hideTimer = .scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.hide() }
    }

    @objc private func clicked() { action?() }

    @objc private func closeClicked() {
        hide()
        onClose?()
    }

    func hide() {
        hideTimer?.invalidate()
        if panel.isVisible { place = moved() ?? place }
        panel.orderOut(nil)
    }
}
