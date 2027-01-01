import AppKit
import InputMethodKit
import LimeMacCore

// The installer registers LIME with this, without a server (#454).
if let status = InputSourceRegistration.run(CommandLine.arguments) { exit(status) }

let application = NSApplication.shared
let bundle = Bundle.main
guard let identifier = bundle.bundleIdentifier,
      let name = bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
      let seed = bundle.url(forResource: "lime", withExtension: "db"),
      let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
      let server = IMKServer(name: name, bundleIdentifier: identifier) else {
    NSLog("LIME could not start its input server")
    exit(1)
}

SettingsBackup.register()
MacSettingsHooks.install()
let termination = Termination()
application.delegate = termination
// The installer starts LIME again after an upgrade, with no window.
if CommandLine.arguments.contains("--background") { termination.opened = { if $0 { SettingsWindow.show(.setup) } } }
termination.watchSignal()

// The server answers at once. Preparing the database takes seconds when a table is added (#416).
LimeInputController.load(seed: seed, directory: directory.appendingPathComponent("LIME")) {
    NSLog("LIME could not prepare the input database")
    exit(1)
}
withExtendedLifetime(server) { application.run() }
