// Integration test for disposable GitHub-hosted Mac logins only.
import AppKit
import Carbon
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let env = ProcessInfo.processInfo.environment
guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
      env["GITHUB_REF"] == "refs/heads/lime7-macos", CommandLine.arguments.count == 2
else { fail("Run only in the lime7-macos hosted workflow") }

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let file = directory.appendingPathComponent("typing.txt")
let app = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/LIME Development.app")
let identifier = "org.limeime.inputmethod.LIME.development"

func waitUntil(_ condition: () -> Bool) -> Bool {
    for _ in 0..<80 {
        if condition() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.125))
    }
    return false
}

func screenshot(_ name: String) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", directory.appendingPathComponent(name + ".png").path]
    try? task.run()
    if task.isRunning { task.waitUntilExit() }
}

func source() -> TISInputSource? {
    let properties = [kTISPropertyInputSourceID as String: identifier] as CFDictionary
    let results = TISCreateInputSourceList(properties, true).takeRetainedValue() as NSArray
    return (results as? [TISInputSource])?.first
}

func selected() -> Bool {
    let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    guard let id = TISGetInputSourceProperty(current, kTISPropertyInputSourceID) else { return false }
    return Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String == identifier
}

func front() -> Bool {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit"
}

func key(_ code: Int, _ flags: CGEventFlags = []) {
    guard front(), selected() else { fail("TextEdit lost focus or LIME is no longer selected") }
    for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)
        else { fail("Cannot make a keyboard event") }
        event.flags = flags
        event.post(tap: .cghidEventTap)
        usleep(55_000)
    }
}

let registration = TISRegisterInputSource(app as CFURL)
guard waitUntil({ source() != nil }), let lime = source() else {
    fail("LIME missing after TISRegisterInputSource (\(registration))")
}
let enabled = TISEnableInputSource(lime)
guard enabled == noErr else { fail("TISEnableInputSource failed (\(enabled))") }
try Data().write(to: file)
let open = Process()
open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
open.arguments = ["-a", "TextEdit", file.path]
try open.run()
open.waitUntilExit()
guard waitUntil(front) else { fail("TextEdit did not open") }
sleep(1)
let selection = TISSelectInputSource(lime)
guard waitUntil(selected) else { fail("TISSelectInputSource failed (\(selection))") }
sleep(1)
screenshot("selected")
guard CGPreflightPostEventAccess() else { fail("Runner has no permission to post keyboard events") }
key(kVK_ANSI_S)
key(kVK_ANSI_U)
key(kVK_ANSI_3)
sleep(1)
screenshot("candidates")
key(kVK_ANSI_1)
key(kVK_ANSI_C)
key(kVK_ANSI_L)
key(kVK_ANSI_3)
key(kVK_ANSI_1)
key(kVK_Return)
key(kVK_Space, [.maskControl, .maskShift])
key(kVK_ANSI_A)
screenshot("array-candidates")
key(kVK_ANSI_0)
key(kVK_Return)
key(kVK_Space, [.maskControl, .maskShift])
key(kVK_ANSI_O)
key(kVK_ANSI_N)
key(kVK_ANSI_F)
key(kVK_Space)
key(kVK_ANSI_1)
key(kVK_ANSI_V)
key(kVK_ANSI_N)
key(kVK_ANSI_D)
key(kVK_Space)
sleep(1)
key(kVK_ANSI_S, .maskCommand)
screenshot("committed")
guard waitUntil({ (try? String(contentsOf: file, encoding: .utf8)) == "你好\n要\n你好" })
else { fail("TextEdit did not save the expected 注音, 行列, and 倉頡 lines") }
print("TextEdit saved the expected 注音, 行列, and 倉頡 lines")
