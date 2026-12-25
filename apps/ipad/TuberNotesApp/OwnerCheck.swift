import Foundation
import LocalAuthentication

/// How the iPad would know its owner.
enum OwnerKind: Equatable, Sendable {
    /// `isOff` where the person has turned it off for TuberNotes, or it has
    /// failed too often: the passcode is what is left.
    case face(isOff: Bool), touch(isOff: Bool)
    case passcode
    /// The iPad has no passcode, so anyone is its owner.
    case none

    /// The face or the finger it can ask for now, by the name Apple gives it.
    var quickName: String? {
        switch self {
        case .face(isOff: false): "Face ID"
        case .touch(isOff: false): "Touch ID"
        default: nil
        }
    }
}

/// How someone is asked whether they are the owner.
enum OwnerWay: Sendable {
    /// By face or finger, and by the passcode when that doesn't do.
    case any
    case passcode
}

enum OwnerAnswer: Equatable, Sendable {
    case owner
    /// They put the question away.
    case canceled
    /// Another face, or the wrong passcode too often.
    case failed
    /// The system took the question away: a call, the lock button, another
    /// app.
    case interrupted
    case noPasscode
}

/// Finds out whether it is the iPad's owner who is asking.
@MainActor
protocol OwnerCheck {
    var kind: OwnerKind { get }
    /// `reason` is said under the system's own question, after the app's name.
    func ask(_ reason: String, by way: OwnerWay) async -> OwnerAnswer
}

/// The system's own question: Face ID, Touch ID or the passcode. The app never
/// sees any of them and has no password of its own, so there is none to
/// forget.
@MainActor
struct SystemOwner: OwnerCheck {
    var kind: OwnerKind {
        let context = LAContext()
        var fault: NSError?
        let canAsk = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &fault)
        // Not set up, it is as if the iPad had none. Refused to the app, or
        // locked after too many tries, it is there and can't be used.
        let isSetUp = canAsk || (fault?.code != LAError.biometryNotEnrolled.rawValue && fault?.code != LAError.passcodeNotSet.rawValue)
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .none }
        return switch context.biometryType {
        case .faceID where isSetUp: .face(isOff: !canAsk)
        case .touchID where isSetUp: .touch(isOff: !canAsk)
        default: .passcode
        }
    }

    func ask(_ reason: String, by way: OwnerWay) async -> OwnerAnswer {
        // A new one each time: one that has answered goes on saying so.
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .noPasscode }
        return await withCheckedContinuation { answer in
            let done: @Sendable (Bool, (any Error)?) -> Void = { isOwner, fault in answer.resume(returning: isOwner ? .owner : Self.answer(to: fault)) }
            // There is no policy of the passcode alone, and there is a key
            // only the passcode opens.
            if way == .passcode, let lock = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .devicePasscode, nil) {
                context.evaluateAccessControl(lock, operation: .useItem, localizedReason: reason, reply: done)
            } else {
                context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason, reply: done)
            }
        }
    }

    private nonisolated static func answer(to fault: (any Error)?) -> OwnerAnswer {
        switch (fault as? LAError)?.code {
        case .userCancel, .userFallback: .canceled
        case .systemCancel, .appCancel, .notInteractive, .invalidContext: .interrupted
        case .passcodeNotSet: .noPasscode
        default: .failed
        }
    }
}
