import AppKit
import InputMethodKit
import LimeMacCore

let application = NSApplication.shared
let bundle = Bundle.main
guard let identifier = bundle.bundleIdentifier,
      let name = bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
      let seed = bundle.url(forResource: "lime", withExtension: "db"),
      let server = IMKServer(name: name, bundleIdentifier: identifier) else {
    NSLog("LIME could not start its input server")
    exit(1)
}

do {
    LimeInputController.database = seed
    Preferences.availableMethods = try Model(file: seed, readOnly: true).availableInputMethods
} catch {
    NSLog("LIME could not open the bundled input database")
    exit(1)
}
withExtendedLifetime(server) { application.run() }
