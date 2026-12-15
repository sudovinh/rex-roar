import AppKit

/// A small see-through window that carries the critter along the menu bar while it is out
/// of its slot. It sits just above the menu bar. Clicking the critter sends it home.
final class Walker {
    var onClick: () -> Void = {}

    private let panel: NSPanel
    private let view = ClickView()

    /// `clickable` is false for the prey, which lets clicks through to the menu bar.
    init(clickable: Bool = true) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        // On every desktop, never in the window cycle.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = !clickable
        view.imageScaling = .scaleNone
        view.onClick = { [weak self] in self?.onClick() }
        panel.contentView = view
    }

    /// Shows `image` with its bottom-left corner at `origin`, in screen points.
    func show(_ image: NSImage, at origin: NSPoint) {
        view.image = image
        panel.setFrame(NSRect(origin: origin, size: image.size), display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
    }
}

private final class ClickView: NSImageView {
    var onClick: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick() }
}
