import AppKit

/// Choose how Face Unlock looks. Everything is in view at once: hover and a character moves, click and it's saved and
/// plays its unlock beside the grid. The arrow keys flip through them.
final class PickerView: NSView {
    private static let columns = 5, tile: CGFloat = 86, gap: CGFloat = 8, margin: CGFloat = 20, side: CGFloat = 280

    private let stage = Backdrop()
    private let styles = NSSegmentedControl(labels: UnlockStyle.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private var extras: [NSButton] = [], tiles: [FaceTile] = []
    private var run = 0

    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init() {
        let rows = CGFloat((UnlockFace.allCases.count + Self.columns - 1) / Self.columns)
        let grid = CGSize(width: CGFloat(Self.columns) * (Self.tile + Self.gap) - Self.gap, height: rows * (Self.tile + Self.gap) - Self.gap)
        super.init(frame: CGRect(x: 0, y: 0, width: Self.margin * 3 + Self.side + grid.width, height: Self.margin * 2 + grid.height))

        stage.frame = CGRect(x: Self.margin, y: Self.margin, width: Self.side, height: grid.height - 84)
        stage.setAccessibilityElement(true)
        stage.setAccessibilityRole(.image)
        addSubview(stage)

        (styles.target, styles.action, styles.segmentDistribution, styles.controlSize) = (self, #selector(pickStyle), .fillEqually, .large)
        styles.frame = CGRect(x: Self.margin, y: stage.frame.maxY + 14, width: Self.side, height: 30)
        styles.setAccessibilityLabel("Where it appears")
        addSubview(styles)

        for (i, extra) in UnlockFace.Extra.allCases.enumerated() {
            let button = NSButton(checkboxWithTitle: extra.rawValue, target: self, action: #selector(pickExtra))
            button.tag = i
            button.toolTip = "For Smiley and the people"
            button.frame = CGRect(x: Self.margin + 40 + CGFloat(i) * 110, y: styles.frame.maxY + 14, width: 100, height: 22)
            extras.append(button)
            addSubview(button)
        }
        for (i, face) in UnlockFace.allCases.enumerated() {
            let tile = FaceTile(face)
            (tile.target, tile.action) = (self, #selector(pickFace))
            tile.frame = CGRect(x: Self.margin * 2 + Self.side + CGFloat(i % Self.columns) * (Self.tile + Self.gap),
                                y: Self.margin + CGFloat(i / Self.columns) * (Self.tile + Self.gap), width: Self.tile, height: Self.tile)
            tiles.append(tile)
            addSubview(tile)
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() { if window != nil { play() } }

    // MARK: Choosing

    @objc private func pickStyle() { choose { UnlockStyle.chosen = UnlockStyle.allCases[self.styles.selectedSegment] } }

    @objc private func pickExtra(_ button: NSButton) {
        choose { UnlockFace.Extra.allCases[button.tag].isOn = button.state == .on }
        tiles.filter(\.face.takesExtras).forEach { $0.draw() }
    }

    @objc private func pickFace(_ tile: FaceTile) { pick(tile.face) }

    private func pick(_ face: UnlockFace) {
        choose {
            UnlockFace.chosen = face
            if UnlockStyle.chosen == .notch { UnlockStyle.chosen = .centre }   // the notch has no character
        }
        if !still { tiles.first { $0.face == face }?.character.cheer() }
    }

    private func choose(_ change: () -> Void) {
        change()
        refresh()
        play()
    }

    override func keyDown(with event: NSEvent) {
        let steps: [UInt16: Int] = [123: -1, 124: 1, 125: Self.columns, 126: -Self.columns], all = UnlockFace.allCases
        guard let step = steps[event.keyCode], let now = all.firstIndex(of: .chosen) else { return super.keyDown(with: event) }
        if all.indices.contains(now + step) { pick(all[now + step]) }
    }

    override func cancelOperation(_ sender: Any?) { window?.close() }

    private func refresh() {
        let style = UnlockStyle.chosen
        styles.selectedSegment = UnlockStyle.allCases.firstIndex(of: style)!
        for (button, extra) in zip(extras, UnlockFace.Extra.allCases) {
            button.state = extra.isOn ? .on : .off
            button.isEnabled = style != .notch && UnlockFace.chosen.takesExtras
        }
        for tile in tiles {
            tile.isChosen = tile.face == .chosen && style != .notch
            tile.alphaValue = style == .notch ? 0.5 : 1
        }
        stage.setAccessibilityLabel(style == .notch ? "Preview: padlock at the notch" : "Preview: \(UnlockFace.chosen.rawValue), \(style.title)")
    }

    // MARK: Preview

    /// One whole unlock, by the same views the lock screen uses. It ends on the happy character and stays there.
    private func play() {
        run += 1
        let expected = run, style = UnlockStyle.chosen, scale = window?.backingScaleFactor ?? 2
        stage.subviews.forEach { $0.removeFromSuperview() }
        let view: UnlockView = style == .notch ? IslandView(notch: 110, height: 34, scale: scale, still: still)
            : CentreView(.chosen, soft: style == .soft, scale: scale, still: still)
        let size = view.frame.size
        view.frame.origin = CGPoint(x: (stage.bounds.width - size.width) / 2, y: style == .notch ? 0 : (stage.bounds.height - size.height) / 2)
        stage.addSubview(view)
        if style != .notch {   // shrunk about its middle to fit the stage
            let anchor = view.root.anchorPoint, x = (0.5 - anchor.x) * size.width, y = (0.5 - anchor.y) * size.height
            view.root.sublayerTransform = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), 0.62, 0.62, 1), -x, -y, 0)
        }
        view.set(.scanning)
        for (delay, state) in [(1.4, UnlockView.State.recognised), (2.2, .unlocked)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                if self?.run == expected { view.set(state) }
            }
        }
    }
}

/// Stands in for your wallpaper, light and dark at once, so Disc and Blur can be told apart.
private final class Backdrop: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).addClip()
        NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.72, blue: 0.55, alpha: 1), NSColor(srgbRed: 0.62, green: 0.47, blue: 0.68, alpha: 1),
                            NSColor(srgbRed: 0.24, green: 0.32, blue: 0.6, alpha: 1)])?.draw(in: bounds, angle: 60)
    }

    override func viewDidMoveToWindow() {
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
    }
}

/// One character in the grid. A real button, so VoiceOver and the keyboard work.
private final class FaceTile: NSButton {
    let face: UnlockFace
    private(set) var character: FaceLayers
    private let label: NSTextField
    private var hovering = false { didSet { tint() } }
    var isChosen = false { didSet { tint(); setAccessibilityValue(isChosen) } }

    init(_ face: UnlockFace) {
        self.face = face
        character = FaceLayers(face)
        label = NSTextField(labelWithString: face.rawValue)
        super.init(frame: .zero)
        (title, isBordered, wantsLayer) = ("", false, true)
        layer?.cornerRadius = 14
        (label.font, label.alignment) = (.systemFont(ofSize: 11, weight: .medium), .center)
        label.setAccessibilityElement(false)
        addSubview(label)
        setAccessibilityLabel(face.rawValue)
        setAccessibilityRole(.radioButton)
        draw()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Again when glasses or a beard are put on or taken off.
    func draw() {
        character.layer.removeFromSuperlayer()
        character = FaceLayers(face)
        character.layer.sharpen(2)
        character.layer.transform = CATransform3DMakeScale(0.5, 0.5, 1)
        layer?.addSublayer(character.layer)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        label.frame = CGRect(x: 0, y: bounds.height - 20, width: bounds.width, height: 15)
        character.layer.position = CGPoint(x: bounds.midX, y: 37)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }   // the name is part of the button

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { character.hello() }
    }

    override func mouseExited(with event: NSEvent) { hovering = false }

    private func tint() {
        layer?.backgroundColor = CGColor(gray: 1, alpha: isChosen ? 0.16 : hovering ? 0.11 : 0.05)
        layer?.borderColor = CGColor(srgbRed: 0.62, green: 0.88, blue: 0.98, alpha: 1)
        layer?.borderWidth = isChosen ? 2 : 0
        label.textColor = isChosen ? .white : NSColor(white: 1, alpha: 0.7)
    }
}
