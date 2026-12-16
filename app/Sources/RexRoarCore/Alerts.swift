import Foundation

/// Someone is at the Mac: it is unlocked and had input within the last minute. Without
/// that, a pane on screen isn't being watched.
public func present(idle: TimeInterval, locked: Bool) -> Bool {
    !locked && idle < 60
}
