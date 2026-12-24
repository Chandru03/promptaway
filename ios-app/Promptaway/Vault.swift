import Foundation
import LocalAuthentication
import Security

/// Keeps the Mac's password on this phone only, in the Keychain, behind Face ID, Touch ID or the phone's passcode every single time.
/// It never goes into a backup or to another device, and it's deleted if someone changes the faces or fingerprints on this phone.
/// So it can't be read from a backup, another app, or this app while the phone is in someone else's hands.
struct Vault: Sendable {
    enum Outcome: Equatable { case done(String), cancelled, failed(String) }

    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Promptaway Mac password", kSecAttrAccount: "mac"]
    /// Which faces or fingerprints were set up when the password was saved. Also says that there is one, without asking for a face.
    private static let mark = "vault"

    var saved: Bool { UserDefaults.standard.data(forKey: Self.mark) != nil }

    /// "Face ID", "Touch ID", or the passcode on a phone without either.
    static var way: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType == .faceID ? "Face ID" : context.biometryType == .touchID ? "Touch ID" : "passcode"
    }

    private static var faces: Data {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.domainState.biometry.stateHash ?? Data("none".utf8)
    }

    /// Returns what went wrong, or nothing.
    func save(_ password: String) -> String? {
        forget()
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.biometryCurrentSet, .or, .devicePasscode], nil),
              LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil),
              SecItemAdd(Self.item.merging([kSecValueData: Data(password.utf8), kSecAttrAccessControl: access]) { $1 } as CFDictionary, nil) == errSecSuccess
        else { return "Set a passcode on this phone first." }
        UserDefaults.standard.set(Self.faces, forKey: Self.mark)
        return nil
    }

    /// Asks for the face, then gives the password back.
    func open(_ reason: String) async -> Outcome {
        guard let mark = UserDefaults.standard.data(forKey: Self.mark) else { return .failed("No password is saved.") }
        guard mark == Self.faces else {
            forget()
            return .failed("The faces or fingerprints on this phone changed, so the saved password was deleted. Save it again.")
        }
        // Reading waits for the person, so it must not hold up the screen.
        return await Task.detached {
            let context = LAContext()
            context.localizedReason = reason
            var found: CFTypeRef?
            let status = SecItemCopyMatching(Self.item.merging([kSecReturnData: true, kSecUseAuthenticationContext: context]) { $1 } as CFDictionary, &found)
            switch status {
            case errSecSuccess: return (found as? Data).map { .done(String(decoding: $0, as: UTF8.self)) } ?? .failed("The password couldn’t be read. Save it again.")
            case errSecUserCanceled: return .cancelled
            // Removing the phone's passcode deletes it, and it doesn't move to a new phone.
            case errSecItemNotFound: forget(); return .failed("The password is no longer on this phone. Save it again.")
            case errSecAuthFailed: return .failed("This phone couldn’t confirm it’s you. Try again.")
            default: return .failed("The password couldn’t be read. Save it again.")
            }
        }.value
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: Self.mark)
        SecItemDelete(Self.item as CFDictionary)
    }
}
