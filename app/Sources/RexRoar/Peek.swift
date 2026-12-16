import AppKit
import RexRoarCore

/// A small window showing the end of an agent's pane, with a reply box and a few keys,
/// so you can answer it without going there. It types only when you click or press Return.
final class PeekPanel: NSObject, NSWindowDelegate {
    private(set) var row: Row
    private let panel: NSPanel
    private let screen = NSTextView()
    private let reply = NSTextField()
    private let folder = NSButton()
    private let copy = NSButton()
    /// Says when typing into the pane failed.
    private let note = NSTextField(labelWithString: "")
    private var refresh: Timer?
    /// A capture still running. The next waits for it.
    private var loading = false
    private let onJump: (Row) -> Void
    var onClose: (() -> Void)?

    /// Quick keys: what the button says and the `rex send-key` name.
    static let keys: [(String, String)] = [("1", "1"), ("2", "2"), ("3", "3"), ("y", "y"), ("n", "n"), ("Return", "enter"), ("Esc", "escape")]

    init(row: Row, title: String, onJump: @escaping (Row) -> Void) {
        self.row = row
        self.onJump = onJump
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        super.init()
        panel.title = title
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.setFrameAutosaveName("RexRoarPeek")
        build()
    }

    private func build() {
        screen.isEditable = false
        screen.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        screen.textContainerInset = NSSize(width: 6, height: 6)
        let scroll = NSScrollView()
        scroll.documentView = screen
        scroll.hasVerticalScroller = true
        screen.autoresizingMask = [.width]
        screen.isVerticallyResizable = true

        reply.placeholderString = "Reply, then Return to send it"
        let send = NSButton(title: "Send", target: self, action: #selector(sendReply))
        send.keyEquivalent = "\r"
        let replyRow = NSStackView(views: [reply, send])

        var keyButtons: [NSView] = [NSTextField(labelWithString: "Press:")]
        for (index, key) in Self.keys.enumerated() {
            let button = NSButton(title: key.0, target: self, action: #selector(pressKey))
            button.tag = index
            button.bezelStyle = .rounded
            button.controlSize = .small
            keyButtons.append(button)
        }
        let keyRow = NSStackView(views: keyButtons)

        let go = NSButton(title: "Go to Pane", target: self, action: #selector(jump))
        for (button, title, action) in [
            (folder, "Open Folder", #selector(openFolder)), (copy, "Copy Path", #selector(copyPath)),
        ] {
            button.title = title
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
        }
        note.textColor = .systemRed
        let actions = NSStackView(views: [go, folder, copy, note])

        let stack = NSStackView(views: [scroll, keyRow, replyRow, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = NSView()
        panel.contentView!.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
            stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor),
            stack.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20),
            replyRow.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
    }

    func show() {
        // A remote agent's folder is on another machine: its path can be copied, not opened.
        folder.isEnabled = row.cwd != nil && row.host == nil
        copy.isEnabled = row.cwd != nil
        if !panel.isVisible { panel.center() }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(reply)
        load()
        refresh?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.load() }
        RunLoop.main.add(timer, forMode: .common)
        refresh = timer
    }

    /// Shows another agent in the same window.
    func show(_ row: Row, title: String) {
        // A half-typed reply was meant for the last agent.
        if row.block_id != self.row.block_id { reply.stringValue = "" }
        self.row = row
        panel.title = title
        show()
    }

    /// The end of the pane, unwrapped, as plain text.
    private func load() {
        guard !loading else { return }
        loading = true
        let row = row
        DispatchQueue.global().async {
            // `rex capture` has no option for the last lines only, so it sends the scrollback.
            let data = rex(["--timeout", "3s", "capture", "-s", row.session_id, "-b", row.block_id, "--trim", "--unwrap"], host: row.host)
            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? "Can't read this pane. It may have closed."
            let tail = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(60).joined(separator: "\n")
            DispatchQueue.main.async {
                self.loading = false
                guard self.row.block_id == row.block_id, self.screen.string != tail else { return }
                self.screen.string = tail
                self.screen.scrollToEndOfDocument(nil)
            }
        }
    }

    /// Runs each command in order and stops at the first that fails, so a lost reply
    /// isn't followed by a bare Enter. `failed` runs on the main thread if one did.
    private func type(_ args: [[String]], failed: (() -> Void)? = nil) {
        let row = row
        note.stringValue = ""
        DispatchQueue.global().async {
            let ok = args.allSatisfy { command in
                rex(["--timeout", "5s", command[0], "-s", row.session_id, "-b", row.block_id] + command.dropFirst(), host: row.host) != nil
            }
            DispatchQueue.main.async {
                if !ok {
                    self.note.stringValue = "Couldn't type into the pane. It may have closed."
                    failed?()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.load() }
        }
    }

    /// Return with nothing typed does nothing: an Enter at a prompt picks its default, so
    /// that takes the Return button. A pasted line break would act as Enter too, so it
    /// becomes a space.
    @objc private func sendReply() {
        let text = reply.stringValue.components(separatedBy: .newlines).joined(separator: " ")
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        reply.stringValue = ""
        type([["send", "--", text], ["send-key", "enter"]]) { [weak self] in
            if self?.reply.stringValue.isEmpty == true { self?.reply.stringValue = text }
        }
    }

    @objc private func pressKey(_ sender: NSButton) {
        type([["send-key", Self.keys[sender.tag].1]])
    }

    @objc private func jump() {
        panel.close()
        onJump(row)
    }

    @objc private func openFolder() {
        guard let cwd = row.cwd else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: cwd))
    }

    @objc private func copyPath() {
        guard let cwd = row.cwd else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cwd, forType: .string)
    }

    func windowWillClose(_ notification: Notification) {
        refresh?.invalidate()
        refresh = nil
        onClose?()
    }
}
