import TNLibrary
import TNModel

/// What the app says about a lock, and what there is to tap under it.
struct LockFace: Equatable {
    enum Act: Equatable {
        case go(OwnerWay)
        /// Everything but what is locked.
        case without
        case cancel
    }

    struct Choice: Equatable {
        let title: String
        var icon: Icon?
        let act: Act
    }

    let icon: Icon
    let title: String
    let words: String
    /// The likeliest first.
    let choices: [Choice]
    /// Whether how long it stays open is chosen here too.
    var hasAgain = false

    /// The app's own window: the lock going on, or the question asked again
    /// after `fault`.
    init(_ request: LockRequest, after fault: OwnerAnswer?, owner: OwnerKind) {
        let cancel = Choice(title: "Cancel", act: .cancel)
        guard owner != .none, fault != .noPasscode else {
            icon = .passcode
            title = request.what == .lock ? "Set a passcode first" : LockWords.title(for: request)
            words = LockWords.noPasscode(isLocked: request.what != .lock)
            choices = [Choice(title: "OK", act: .cancel)]
            return
        }
        title = LockWords.title(for: request)
        if request.what == .lock {
            icon = .lock
            words = "A lock keeps people who use this iPad out of it, but exports and backups of it aren't locked."
            choices = [Choice(title: "Lock", act: .go(.any)), cancel]
            hasAgain = true
            return
        }
        icon = owner.icon
        words = LockWords.words(for: request, after: fault, owner: owner)
        let out = if case .export = request.what { [Choice(title: "Leave them out", act: .without)] } else { [Choice]() }
        choices = LockWords.ways(for: owner) + out + [cancel]
        hasAgain = request.what == .open
    }

    /// Over the notebook called `name`, whose way out is Home.
    init(over name: String, after fault: OwnerAnswer?, owner: OwnerKind) {
        let request = LockRequest(what: .open, name: name), isClosed = owner == .none || fault == .noPasscode
        icon = isClosed ? .passcode : owner.icon
        title = LockWords.title(for: request)
        words = isClosed ? LockWords.noPasscode(isLocked: true) : LockWords.words(for: request, after: fault, owner: owner)
        choices = isClosed ? [Choice(title: "Try again", act: .go(.any))] : LockWords.ways(for: owner)
    }
}

enum LockWords {
    /// Why nobody is asked, while everything on this iPad is on another screen.
    static let onScreen = "Locked notebooks stay closed while the other screen shows everything."

    /// Under the system's own question, which names the app.
    static func reason(for request: LockRequest) -> String {
        switch request.what {
        case .open: "Open \(request.name)"
        case .lock, .stayOpen: "Keep locked notebooks open longer"
        case .takeOff: "Remove the lock from \(request.name)"
        case .delete(1): "Delete \(request.name)"
        case .delete(let count): "Delete \(count) locked notebooks"
        case .export(let count): "Export \(notebooks(count))"
        }
    }

    static func title(for request: LockRequest) -> String {
        switch request.what {
        case .open, .delete(1): "\(request.name) is locked"
        case .lock: "Lock \(request.name)?"
        case .takeOff: "Remove the lock from \(request.name)?"
        case .delete(let count), .export(let count): count == 1 ? "1 notebook is locked" : "\(count) notebooks are locked"
        case .stayOpen: "Keep locked notebooks open longer?"
        }
    }

    private static func notebooks(_ count: Int) -> String { count == 1 ? "1 locked notebook" : "\(count) locked notebooks" }

    /// What to do, after what went wrong, if something did.
    static func words(for request: LockRequest, after fault: OwnerAnswer?, owner: OwnerKind) -> String {
        let toDo = switch request.what {
        case .open: "to open it"
        case .lock, .stayOpen: "to change this"
        case .takeOff: "to remove it"
        case .delete(let count): count == 1 ? "to delete it" : "to delete them"
        case .export(let count): count == 1 ? "to export it. It won't be locked in the file" : "to export them. They won't be locked in the file"
        }
        return switch owner {
        case .face(isOff: true): "Face ID can't be used now. Enter your passcode \(toDo)."
        case .touch(isOff: true): "Touch ID can't be used now. Enter your passcode \(toDo)."
        case .face where fault == .failed: "Face ID didn't recognize you. Try again, or enter your passcode \(toDo)."
        case .touch where fault == .failed: "Touch ID didn't recognize you. Try again, or enter your passcode \(toDo)."
        case .face: "Look at your iPad \(toDo)."
        case .touch: "Use Touch ID \(toDo)."
        case .passcode, .none: "Enter your passcode \(toDo)."
        }
    }

    static func noPasscode(isLocked: Bool) -> String {
        isLocked
            ? "This iPad has no passcode to open it with. Set one in the Settings app, then try again."
            : "A locked notebook opens with this iPad's passcode, and it has none. Set one in the Settings app."
    }

    static func ways(for owner: OwnerKind) -> [LockFace.Choice] {
        let passcode = LockFace.Choice(title: "Use passcode", icon: .passcode, act: .go(.passcode))
        guard let quick = owner.quickName else { return [passcode] }
        return [LockFace.Choice(title: "Use \(quick)", icon: owner.icon, act: .go(.any)), passcode]
    }
}

extension OwnerKind {
    var icon: Icon {
        switch self {
        case .face(isOff: false): .faceID
        case .touch(isOff: false): .touchID
        default: .passcode
        }
    }
}

/// How long an open one stays open, as iPadOS says when it asks for a
/// passcode.
extension LockAgain {
    static let heading = "Lock again"

    var title: String {
        switch self {
        case .atOnce: "At once"
        case .fiveMinutes: "After 5 minutes"
        case .fifteenMinutes: "After 15 minutes"
        case .untilClosed: "When the app closes"
        }
    }
}
