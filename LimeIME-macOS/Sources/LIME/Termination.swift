import AppKit
import LimeMacCore

/// The end of the input method. Learned words that wait for lime.db are written first. The queue needs nothing from the
/// main thread, so the wait cannot stop it.
final class Termination: NSObject, NSApplicationDelegate {
    private var signalled: DispatchSourceSignal?
    /// What follows the last write. A test does not end its process.
    var end: () -> Void = { exit(0) }
    /// The user opens LIME.app itself, not the input method through macOS.
    var opened: (_ again: Bool) -> Void = { again in
        if again || !InputSource.current().isAdded { SettingsWindow.show(.setup) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) { opened(false) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        opened(true)
        return false
    }

    /// A logout can end the process with SIGTERM, which does not reach the delegate.
    func watchSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .userInitiated))
        source.setEventHandler { [self] in
            Self.writeWaitingWords()
            end()
        }
        source.resume()
        signalled = source
    }

    func stopWatching() {
        signalled?.cancel()
        signalled = nil
        signal(SIGTERM, SIG_DFL)
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.writeWaitingWords()
    }

    private static func writeWaitingWords() {
        if !LearningQueue.shared.end(within: 2) { NSLog("LIME ends with learned words that lime.db did not take") }
    }
}
