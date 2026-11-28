/// An edit made against values that someone else has changed since they
/// were shown (in another window, the web app, the desktop app). Nothing of
/// the edit is applied; the message says what changed.
///
/// A subclass of [IllegalArgumentException], as in Java, so code that
/// catches refused values catches it too.
public final class Conflict: IllegalArgumentException, @unchecked Sendable {}
