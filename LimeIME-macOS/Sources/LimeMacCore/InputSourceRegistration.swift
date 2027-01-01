import Carbon
import Foundation

/// `LIME --register`, which the installer runs as the signed-in user: without it macOS lists a new input
/// method only after the next login (#454).
public enum InputSourceRegistration {
    /// The exit status, or nil if the arguments do not ask for a registration.
    public static func run(_ arguments: [String], bundle: URL = Bundle.main.bundleURL,
                           register: (URL) -> OSStatus = { TISRegisterInputSource($0 as CFURL) }) -> Int32? {
        guard arguments.dropFirst().contains("--register") else { return nil }
        let status = register(bundle)
        if status != noErr { NSLog("LIME could not register the input method: %d", Int(status)) }
        return status == noErr ? 0 : 1
    }
}
