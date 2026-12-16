import Carbon

/// One system-wide hotkey, through Carbon, which needs no permission.
final class HotKey {
    /// The choices in Settings → Global Hotkey, with Carbon's key code and modifiers.
    static let choices: [(name: String, key: UInt32, modifiers: UInt32)] = [
        ("Off", 0, 0),
        ("⌃⌥⌘J", UInt32(kVK_ANSI_J), UInt32(controlKey | optionKey | cmdKey)),
        ("⌃⌥J", UInt32(kVK_ANSI_J), UInt32(controlKey | optionKey)),
        ("⌃⌥⌘R", UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey | cmdKey)),
    ]

    private static var action: (() -> Void)?
    private static var installed = false
    private var ref: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        HotKey.action = action
        guard !HotKey.installed else { return }
        HotKey.installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Registers choice `index`, replacing the last. Returns false if another app has it.
    @discardableResult
    func use(_ index: Int) -> Bool {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard index > 0, index < HotKey.choices.count else { return true }
        let choice = HotKey.choices[index]
        let id = EventHotKeyID(signature: OSType(0x5258_5252), id: 1)  // "RXRR"
        return RegisterEventHotKey(choice.key, choice.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
