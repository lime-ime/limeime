import AppKit
import Carbon
import InputMethodKit
import CandidateUI
import LimeMacCore

final class Client: TextClient {
    let target: IMKTextInput
    /// Where the next text goes, if not at the caret.
    var place: Int?
    var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
    init(_ target: IMKTextInput) { self.target = target }
    var isSecure: Bool { secureInput() }
    private(set) var dispatching = false
    private var markedCaret = 0
    /// The caret after the last insertion, if the application confirmed it.
    private var expected: Int?
    private var unconfirmed = false
    private let replacement = NSRange(location: NSNotFound, length: NSNotFound)

    private var position: Int? {
        let marked = target.markedRange()
        let location = marked.location != NSNotFound ? marked.location : target.selectedRange().location
        return location != NSNotFound && location >= 0 ? location : nil
    }

    var caretMoved: Bool {
        guard !isSecure, let expected, let position else { return false }
        return position != expected
    }

    var precedingText: String? {
        guard !isSecure, !unconfirmed, let position else { return nil }
        if position == 0 { return "" }
        // As long as LIME's own context. lime-core searches 8 characters at its end, DIME 2 reads 16.
        let start = max(0, position - 64)
        let text = target.attributedSubstring(from: NSRange(location: start, length: position - start))?.string
        return text?.isEmpty == false ? text : nil
    }

    func forgetCaret() {
        expected = nil
        unconfirmed = false
    }

    func mark(_ text: String, selection: NSRange, activeUnit: NSRange?) {
        guard !isSecure else { return }
        markedCaret = selection.location
        let replacement = place.map { NSRange(location: $0, length: 0) } ?? self.replacement
        if !text.isEmpty { place = nil }
        if let marked = InlineMarkedText.render(text, activeUnit: activeUnit) {
            target.setMarkedText(marked, selectionRange: selection, replacementRange: replacement)
        } else {
            target.setMarkedText(text, selectionRange: selection, replacementRange: replacement)
        }
    }

    func insert(_ text: String) -> Bool {
        guard !isSecure, !dispatching else { return false }
        dispatching = true
        defer { dispatching = false }
        markedCaret = 0
        let start = place ?? position
        let replacement = place.map { NSRange(location: $0, length: 0) } ?? self.replacement
        place = nil
        target.insertText(text, replacementRange: replacement)
        let end = start.map { $0 + text.utf16.count }
        expected = end != nil && target.selectedRange() == NSRange(location: end!, length: 0) ? end : nil
        unconfirmed = expected == nil
        return true
    }

    func caret(at offset: Int? = nil) -> NSRect {
        let index = offset ?? markedCaret
        var rect = NSRect.zero
        _ = target.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
        if rect.height == 0, index > 0 {
            _ = target.attributes(forCharacterIndex: index - 1, lineHeightRectangle: &rect)
            if rect.height > 0 { rect.origin.x = rect.maxX }
        }
        return rect
    }
}

@objc(LimeInputController)
final class LimeInputController: IMKInputController {
    static var database: URL?
    static var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
    static var seed: URL?
    /// 中文 or 英數 of each application. DIME 2 runs in each application on its own: it starts with 預設輸入模式
    /// (ActiveLanguageProfileNotifySink.cpp:82-84) and keeps its mode when a window gets the focus
    /// (ThreadMgrEventSink.cpp:117-121).
    private static var englishModes: [String: Bool] = [:]
    private static var application = ""
    private static var english: Bool {
        get { englishModes[application] ?? false }
        set { englishModes[application] = newValue }
    }
    /// 全形 as Shift-Space has set it in each application, with 以 Shift-Space 熱鍵切換. In DIME 2 it is a state of
    /// one application (LanguageBar.cpp:1140-1168).
    private static var fullWidthModes: [String: Bool] = [:]
    private static var toggledFullWidth: Bool {
        get { fullWidthModes[application] ?? false }
        set { fullWidthModes[application] = newValue }
    }
    /// The method of the modes above. Nil before the first application.
    private static var servedMethod: InputMethod?

    /// As at the start of the input method. For tests.
    static func resetModes() {
        englishModes = [:]
        application = ""
        fullWidthModes = [:]
        servedMethod = nil
    }

    private static func serve(_ input: IMKTextInput) {
        application = input.bundleIdentifier() ?? ""
        followMethod()
        if englishModes[application] == nil { english = Preferences.options.defaultInput == .english }
    }

    /// The settings window changes the method without change(). DIME 2 has one profile for each method, and a
    /// change of profile starts with its 預設輸入模式.
    private static func followMethod() {
        let method = Preferences.options.method
        guard method != servedMethod else { return }
        if servedMethod != nil {
            englishModes = [:]
            english = Preferences.options.defaultInput == .english
        }
        servedMethod = method
    }

    private static weak var focused: LimeInputController?
    /// The waits of DIME 2 before its 中英 window: after a focus, and after the last key. Tests shorten them.
    static var focusNoticeDelay = 0.5
    static var idleNoticeDelay = 3.0
    private var modeNotice: DispatchWorkItem?
    /// A click can move the caret without a sign from the application. It ends the own context, as in DIME 2.
    private static let mouse: Any? = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
        guard let controller = focused, let adapter = controller.adapter else { return }
        controller.document?.resetContext(adapter)
    }
    private var model: Model?
    private var ending = false
    private(set) var document: Document?
    private var adapter: Client?
    private lazy var palette = Palette { Preferences.candidateStyle() }
    private var notice: String?
    private var shiftTap = ShiftTap()
    private var shiftPressed: TimeInterval = 0
    /// True if a key or a mouse button went down in the last `seconds`, also one that did not come to LIME, such as
    /// Shift-click or a shortcut of a menu. Tests replace it.
    static var pressedSince: (TimeInterval) -> Bool = { seconds in
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < seconds
        }
    }
    private var canPresent = true
    private enum Stage { case opening, replacing, ready }
    private static var stage = Stage.ready
    /// True while keys cannot be composed yet.
    static var preparing: Bool { stage != .ready }

    /// A new installation has no input table. LIME then opens the page that downloads them, one time.
    static var offerDownload: () -> Void = { SettingsWindow.show(InputSource.current().isAdded ? .methods : .setup) }
    static var offeredDownload = false
    private static func offerIfNoTable() {
        guard !offeredDownload, database != nil, !preparing, Preferences.availableMethods.isEmpty else { return }
        offeredDownload = true
        DispatchQueue.main.async { offerDownload() }
    }
    private static var holding: [LimeInputController] = []
    /// Keys typed while the database is prepared, for the application that received them.
    private var held: [NSEvent] = []
    private var holder: IMKTextInput?
    /// The keys of the code that is open now, and the number of that code in the document.
    private var codeKeys: [NSEvent] = []
    private var codeSerial = 0
    /// Where the code of a sentence that went out comes back.
    private var place: Int?
    /// A change that writes now: the end of the write, and what the main thread then does, one time.
    private static var writing: (end: DispatchGroup, finish: () -> Void)?
    /// How long the last change held the keys.
    private(set) static var lastHold: TimeInterval = 0
    private static var holdStart = Date()
    /// Every session that has opened lime.db.
    private static let sessions = NSHashTable<LimeInputController>.weakObjects()
    /// The work of `load` on its queue. It writes into lime.db.
    private static let startup = DispatchGroup()
    /// One change of lime.db at a time.
    private static var changing = false

    public enum ChangeFailure: Error { case busy, noDatabase }
    static var changingDatabase: Bool { changing }

    /// Prepare the database off the typing thread. Keys typed meanwhile are held and composed when it is ready.
    static func load(seed: URL, directory: URL, queue: DispatchQueue = .global(qos: .userInitiated),
                     open: @escaping (URL, URL) throws -> URL = { try LimeInputController.openDatabase(seed: $0, directory: $1) },
                     failed: @escaping () -> Void) {
        stage = .opening
        Self.seed = seed
        EmojiList.installed = seed
        EmojiList.data = Bundle.main.url(forResource: "emoji", withExtension: "bin")
        database = nil
        // Until the file is open, the chosen method stays chosen.
        Preferences.availableMethods = InputMethod.allCases
        startup.enter()
        queue.async {
            defer { startup.leave() }
            guard let file = try? open(seed, directory) else {
                DispatchQueue.main.async { opened(nil, failed: failed) }
                return
            }
            Database.useWAL(file)
            // A restore that ended with the process, after its swap: its settings are still to apply.
            let settings = PendingSettings.take(file)
            Replacement.clean(file)
            DispatchQueue.main.async {
                if let settings { PendingSettings.apply(settings) }
                opened(file, failed: failed)
            }
            if !Database.upgradeModel(file, seed: seed) { NSLog("LIME could not update the language model; it tries at the next start") }
        }
    }

    /// Shows the notice about a damaged database. The tests give another one.
    static var showRecovery: () -> Void = { SettingsWindow.show(.database) }

    private static func opened(_ file: URL?, failed: () -> Void) {
        guard let file, let methods = try? Model(file: file).availableInputMethods else {
            stage = .ready
            // Give the application its keys as they were typed.
            release(compose: false)
            failed()
            return
        }
        database = file
        readOffMethods(file)
        stage = .ready
        Preferences.availableMethods = methods
        release(compose: true)
    }

    private static func release(compose: Bool) {
        guard !preparing else { return }
        let waiting = holding
        holding = []
        // A replay makes its session the focused one. The user's focus stays.
        let user = focused
        waiting.forEach {
            focused = user
            $0.replay(compose: compose)
        }
        focused = user
    }

    /// Before the method or the language changes, held keys go to the application as they were typed. During a swap they
    /// are composed with the new file first.
    private func giveBack() {
        guard !held.isEmpty else { return }
        if Self.writing != nil { return passHeld() }
        Self.holding.removeAll { $0 === self }
        replay(compose: false)
    }

    /// Keys that stayed because a password field had the input when their turn came.
    private func resume() {
        guard !held.isEmpty, !Self.preparing, !Self.secureInput() else { return }
        Self.holding.removeAll { $0 === self }
        replay(compose: true)
    }

    private func hold(_ event: NSEvent, _ input: IMKTextInput) -> Bool {
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return false }
        // Before any held text, a key that types no character stays with the application.
        if held.isEmpty, Self.text(event)?.first?.isWhitespace != false { return false }
        if !Self.holding.contains(where: { $0 === self }) {
            Self.holding.append(self)
            announce("詞庫準備中…", input: input)
        }
        held.append(event)
        holder = input
        return true
    }

    /// The characters that a key types in an application.
    private static func text(_ event: NSEvent) -> String? {
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: return "\n"
        case kVK_Tab: return "\t"
        default:
            let printable = event.characters?.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value != 127 && !(0xF700...0xF8FF).contains($0.value) }
            return printable == true ? event.characters : nil
        }
    }

    private func replay(compose: Bool) {
        let events = held
        guard let input = holder else { return }
        held = []
        holder = nil
        palette.hide()
        let active = Self.focused === self
        let application = Self.application
        let nowhere = NSRange(location: NSNotFound, length: NSNotFound)
        for (index, event) in events.enumerated() {
            // The text of the editor never goes to a password field. The rest stays until the editor has the input again.
            if Self.secureInput() {
                held = Array(events[index...])
                holder = input
                break
            }
            if compose, handle(event, client: input) { continue }
            if Int(event.keyCode) == kVK_Delete {
                let caret = input.selectedRange().location
                if caret != NSNotFound, caret > 0 { input.insertText("", replacementRange: NSRange(location: caret - 1, length: 1)) }
            } else if let text = Self.text(event) {
                input.insertText(text, replacementRange: nowhere)
            }
        }
        // The saved place of an open code belongs to these keys only.
        if held.isEmpty { place = nil }
        guard !active else { return }
        // The user left the application meanwhile: nothing stays composing or shows there, and the 中英 state of the
        // application that the user sees stays the present one.
        if compose { end() }
        modeNotice?.cancel()
        modeNotice = nil
        Self.application = application
    }

    /// True for a key that LIME can hold and type later: it types text, or it corrects it.
    private static func holds(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            && (Int(event.keyCode) == kVK_Delete || text(event) != nil)
    }

    /// Type the held keys now, before a key that LIME cannot send later, for example an arrow or a Command shortcut.
    /// The application gets that key after them. During a swap this waits for its end, without a limit, so that no key
    /// is dropped. The main thread can wait here because the writer never waits for the main thread: what runs in the
    /// write block of `change` has no work for the main queue. This key then does what the main thread does after it.
    private func passHeld() {
        guard let writing = Self.writing else { return giveBack() }
        writing.end.wait()
        writing.finish()
    }

    /// What a new lime.db comes from. `other`: a file that is not the present one. Words go into it from the start of
    /// the change. `present`: a copy of the present file, made inside `LearningQueue.snapshot`.
    enum Base { case present, other }

    /// Replace lime.db with a copy of the complete file `source`. See docs/LIME_MACOS.md. `completion` runs on the
    /// main thread, with nil after success. Call on the main thread.
    static func replaceDatabase(with source: URL, queue: DispatchQueue = .global(qos: .userInitiated),
                                step: @escaping (Replacement.Step) throws -> Void = { _ in },
                                completion: @escaping (Error?) -> Void) {
        swapDatabase(from: .other, prepare: { live, seed in
            try Replacement.sync(try Replacement.stage(source, live: live, seed: seed))
        }, meanwhile: { _, _ in }, queue: queue, step: step, completion: completion)
    }

    /// The same with a file that `make` makes, as a restore and a merge do. `make` runs while typing goes on.
    static func replaceDatabase(madeFrom make: @escaping (URL) throws -> URL, from base: Base = .present,
                                meanwhile: @escaping (_ live: URL, _ staged: URL) throws -> Void = Replacement.join,
                                applied: @escaping () -> Void = {},
                                queue: DispatchQueue = .global(qos: .userInitiated),
                                writing: @escaping () -> Void = {},
                                step: @escaping (Replacement.Step) throws -> Void = { _ in },
                                completion: @escaping (Error?) -> Void) {
        swapDatabase(from: base, prepare: { live, seed in
            // On the disk now, so that the flush of the swap has only little to write.
            try Replacement.sync(try Replacement.stage(try make(live), live: live, seed: seed))
        }, meanwhile: meanwhile, applied: applied, queue: queue, writing: writing, step: step, completion: completion)
    }

    /// Change tables, as the 輸入法 page does: `write` changes a clone of lime.db while typing goes on, and the clone
    /// takes the place of lime.db. Learned words go into both. If another writer changes lime.db meanwhile, nothing
    /// changes and the answer is `busy`. `write` must close its file.
    static func changeDatabase(queue: DispatchQueue = .global(qos: .userInitiated),
                               write: @escaping (URL) throws -> Void, completion: @escaping (Error?) -> Void) {
        swapDatabase(from: .present, prepare: { live, _ in
            let file = Replacement.staged(live)
            try LearningQueue.shared.snapshot(live) { try Replacement.clone(live, to: file) }
            try write(file)
            try Replacement.settle(file)
            guard Replacement.opens(file) else { throw Replacement.Failure.unusable }
        }, meanwhile: { _, _ in throw ChangeFailure.busy }, queue: queue, completion: completion)
    }

    /// `prepare` leaves the new file at `Replacement.staged`. Keys are held for the swap only. If lime.db changed for a
    /// reason other than learning, `meanwhile` brings that change into the staged file while keys are held. `applied`
    /// runs after the new file has opened, before the held keys.
    private static func swapDatabase(from base: Base, prepare: @escaping (URL, URL) throws -> Void,
                                     meanwhile: @escaping (_ live: URL, _ staged: URL) throws -> Void,
                                     applied: @escaping () -> Void = {}, queue: DispatchQueue,
                                     writing: @escaping () -> Void = {},
                                     step: @escaping (Replacement.Step) throws -> Void = { _ in },
                                     completion: @escaping (Error?) -> Void) {
        var before: String?
        // While it is open, the close of another connection does not move the log into lime.db, which would look like
        // a change.
        var reader: Replacement.Reader?
        change(queue: queue, base: base, prepare: { live, seed in
            guard LearningQueue.shared.flush() else { throw ChangeFailure.busy }
            reader = Replacement.Reader(live)
            before = Replacement.state(live)
            try prepare(live, seed)
        }, write: { live, _ in
            writing()
            let others = LearningQueue.shared.changedByOthers(live)
            // Before the reader closes: that can move the log into lime.db, which is not a change.
            let changed = others ?? (Replacement.state(live) != before)
            reader = nil
            if changed { try meanwhile(live, Replacement.staged(live)) }
            // A merge of the present file brings its words, so their copies are not written a second time.
            try LearningQueue.shared.swapping(copies: base == .other || others == false) {
                try Replacement.swap(live, step: step)
            }
        }, applied: applied, completion: completion)
    }

    /// `prepare` runs while typing goes on. `write` runs while every session is closed and keys are held. Neither one
    /// may wait for the main thread: a key can block it until `write` ends. `queue` is not the main queue.
    /// `completion` can run inside the handling of a key, so it must not open a modal window directly.
    private static func change(queue: DispatchQueue, base: Base, prepare: @escaping (URL, URL) throws -> Void,
                               write: @escaping (URL, URL) throws -> Void, applied: @escaping () -> Void = {},
                               completion: @escaping (Error?) -> Void) {
        guard !changing else { return completion(ChangeFailure.busy) }
        guard let seed else { return completion(ChangeFailure.noDatabase) }
        changing = true
        if base == .other, let live = database { LearningQueue.shared.startCopies(live) }
        func done(_ error: Error?) {
            changing = false
            LearningQueue.shared.release()
            if let error { NSLog("LIME did not change the input database: %@", String(describing: error)) }
            completion(error)
        }
        func prepared(_ live: URL) {
            do { try prepare(live, seed) }
            catch {
                Replacement.discard(live)
                DispatchQueue.main.async { done(error) }
                return
            }
            DispatchQueue.main.async {
                guard closeSessions() else {
                    Replacement.clean(live)
                    return done(ChangeFailure.busy)
                }
                holdStart = Date()
                stage = .replacing
                let end = DispatchGroup()
                end.enter()
                var failure: Error?
                var finished = false
                let finish = {
                    guard !finished else { return }
                    finished = true
                    writing = nil
                    reopen(live, failure: failure, applied: applied, done: done)
                }
                writing = (end, finish)
                queue.async {
                    do {
                        // The words that wait go into the present file before it changes.
                        // Keys are held now, so another program that holds the file ends the change soon.
                        guard LearningQueue.shared.flush(within: 1) else { throw ChangeFailure.busy }
                        try write(live, seed)
                    } catch { failure = error }
                    end.leave()
                    DispatchQueue.main.async(execute: finish)
                }
            }
        }
        // The start has opened the database by now, or it has failed.
        startup.notify(queue: .main) {
            guard let live = database else { return done(ChangeFailure.noDatabase) }
            queue.async { prepared(live) }
        }
    }

    /// Commit every open text and close every handle of lime.db. False: a session is in the middle of an insertion.
    private static func closeSessions() -> Bool {
        let all = sessions.allObjects
        guard all.allSatisfy({ !$0.ending && $0.adapter?.dispatching != true }) else { return false }
        for session in all {
            // An open code is not lost: its keys are typed again after the change. In a password field nothing is held.
            var open: (keys: [NSEvent], input: IMKTextInput)?
            let tail = session.document?.tailLength ?? 0
            if session.document?.hasCode == true, let client = session.adapter, !client.isSecure, !secureInput() {
                open = (session.codeKeys, client.target)
            }
            guard session.end() else {
                // The codes that are closed already come back at once.
                release(compose: true)
                return false
            }
            session.place = nil
            if let open, !open.keys.isEmpty {
                session.held = open.keys + session.held
                session.holder = open.input
                // The sentence went out; its code comes back where it was, if the application tells its caret.
                let end = open.input.selectedRange().location
                if tail > 0, end != NSNotFound, end >= tail { session.place = end - tail }
                holding.append(session)
                if session === focused { session.announce("詞庫準備中…", input: open.input) }
            }
        }
        NextWords.drain()
        EmojiList.forget()
        return true
    }

    private static func reopen(_ live: URL, failure: Error?, applied: () -> Void, done: (Error?) -> Void) {
        var failure = failure
        var methods: [InputMethod]?
        Database.useWAL(live)
        do { methods = try Model(file: live).availableInputMethods }
        catch {
            // The new file does not open here. The old one is still there.
            failure = failure ?? error
            do {
                try Replacement.undo(live)
                methods = try Model(file: live).availableInputMethods
            } catch { NSLog("LIME could not open the input database again: %@", String(describing: error)) }
        }
        // Until lime.db opens, the previous file stays. It comes back at the next key or start.
        if let methods {
            // After a swap that could not be taken back, the previous file stays.
            if failure as? Replacement.Failure != .notUndone { Replacement.finish(live) }
            Preferences.availableMethods = methods
            readOffMethods(live)
        }
        // After a swap that could not be taken back, the new file is in use, with its settings.
        if failure == nil || failure as? Replacement.Failure == .notUndone { applied() }
        stage = .ready
        release(compose: true)
        lastHold = Date().timeIntervalSince(holdStart)
        done(failure)
    }

    private static func readOffMethods(_ file: URL) {
        if let model = try? Model(file: file) { Preferences.offMethods = model.offInputMethods }
    }

    /// Recreate a missing or damaged database from the seed, and keep a usable one.
    static func prepareDatabase() {
        guard stage != .replacing, let seed, let database else { return }
        do {
            Self.database = try Self.openDatabase(seed: seed, directory: database.deletingLastPathComponent())
            Database.useWAL(database)
            if stage == .ready {
                Preferences.availableMethods = try Model(file: database).availableInputMethods
                readOffMethods(database)
            }
        } catch { NSLog("LIME could not prepare the input database") }
    }

    private func start(_ input: IMKTextInput, options: Options = Preferences.options) {
        let client = Client(input)
        client.secureInput = Self.secureInput
        client.place = place
        place = nil
        // While lime.db is replaced, nothing opens it.
        guard Self.stage != .replacing, let file = Self.database, !client.isSecure, !Self.english else { return }
        _ = Self.mouse
        if !FileManager.default.fileExists(atPath: file.path) { Self.prepareDatabase() }
        var opened = try? Model(file: file)
        if opened == nil {
            Self.prepareDatabase()
            opened = try? Model(file: file)
        }
        guard let opened else { NSLog("LIME could not open the input database"); return }
        var next: NextWords?
        // 二碼模式 offers no next words, as DIME 2.
        if !options.smart && !options.twoCode {
            do { next = try NextWords(file: file) }
            catch { NSLog("LIME could not open the next words") }
        }
        let doc = Document(model: opened, next: next, options: options)
        doc.changed = { [weak self] in self?.render() }
        doc.beep = { NSSound.beep() }
        doc.notice = { [weak self] in self?.notice = $0 }
        if options.emoji { EmojiList.prepare(file) }
        adapter = client
        document = doc
        model = opened
        codeKeys = []
        codeSerial = 0
        Self.sessions.add(self)
    }

    private func render() {
        guard canPresent, let adapter, !adapter.isSecure, let document else { palette.hide(); return }
        // A notice can stay after the candidates.
        guard document.page != nil || notice != nil else { palette.hideCandidates(); return }
        palette.present(document.page, notice: notice, stays: document.noticeStays, seconds: document.noticeSeconds,
                        at: adapter.caret(at: document.correctionAnchor), command: { [weak document, weak adapter] key, token in
            guard let adapter else { return }
            document?.candidateCommand(key, revision: token, client: adapter)
        }) { [weak document, weak adapter] index, token in
            guard let adapter else { return }
            document?.click(index, revision: token, client: adapter)
        }
        notice = nil
    }

    @discardableResult
    private func end(commit: Bool = true) -> Bool {
        // A callback of the application during an insertion must not send the text again.
        guard !ending, adapter?.dispatching != true else { return false }
        ending = true
        defer { ending = false }
        let previous = document
        let previousClient = adapter
        document = nil
        adapter = nil
        model = nil
        codeKeys = []
        notice = nil
        shiftTap.cancel()
        if commit, let previousClient { previous?.finish(previousClient) }
        else { previous?.discard() }
        palette.hide()
        return true
    }

    override func activateServer(_ sender: Any!) {
        Self.focused = self
        super.activateServer(sender)
        canPresent = true
        if let target = sender as? IMKTextInput { Self.serve(target) }
        if let target = sender as? IMKTextInput, !hasClient(target), adapter?.dispatching != true {
            end(commit: false)
            start(target)
        }
        if let target = sender as? IMKTextInput { showMode(after: Self.focusNoticeDelay, input: target) }
        resume()
        Self.offerIfNoTable()
    }

    override func deactivateServer(_ sender: Any!) {
        modeNotice?.cancel()
        end()
        if Self.focused === self { Self.focused = nil }
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) { end() }

    override func hidePalettes() {
        canPresent = false
        shiftTap.cancel()
        modeNotice?.cancel()
        palette.hide()
    }

    override func inputControllerWillClose() {
        modeNotice?.cancel()
        end()
        super.inputControllerWillClose()
    }

    /// Always with Shift. The application asks once, when its session starts.
    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask([.keyDown, .flagsChanged]).rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard !ending, adapter?.dispatching != true else { return false }
        guard let event, let input = sender as? IMKTextInput, !Self.secureInput() else {
            end(commit: false)
            return false
        }
        Self.focused = self
        Self.serve(input)
        if adapter != nil, !hasClient(input) { end(commit: false) }
        if event.type == .keyDown { resume() }
        let flags = event.modifierFlags.intersection([.control, .shift, .option, .command])
        if event.type == .flagsChanged {
            let side: ShiftTap.Side?
            switch Int(event.keyCode) {
            case kVK_Shift: side = .left
            case kVK_RightShift: side = .right
            default: side = nil
            }
            if flags.contains(.shift) { shiftPressed = ProcessInfo.processInfo.systemUptime }
            if shiftTap.changed(side: side, shift: flags.contains(.shift),
                                otherModifiers: !flags.subtracting(.shift).isEmpty),
               Preferences.options.shiftSwitches,
               !Self.pressedSince(ProcessInfo.processInfo.systemUptime - shiftPressed) {
                toggleEnglish(input)
            }
            return false
        }
        guard event.type == .keyDown else { return false }
        shiftTap.cancel()
        canPresent = true
        palette.dismissNotice()
        // As DIME 2, the 中英 window comes again after a pause. A change of the mode below shows it at once.
        showMode(after: Self.idleNoticeDelay, input: input)
        let options = Preferences.options
        if event.keyCode == kVK_Space, flags == [.control, .shift] {
            if !event.isARepeat {
                let methods = Preferences.enabledMethods
                guard !methods.isEmpty else { return true }
                let current = methods.firstIndex(of: options.method) ?? 0
                change(methods[(current + 1) % methods.count], input: input)
            }
            return true
        }
        if event.keyCode == kVK_Space, flags == [.control] {
            if !event.isARepeat { toggleEnglish(input) }
            return true
        }
        if event.keyCode == kVK_ANSI_Backslash {
            if flags == [.control] {
                if !event.isARepeat { openSettings(self) }
                return true
            }
            if flags == [.control, .shift] {
                if !event.isARepeat { toggleSimplified(input) }
                return true
            }
        }
        if event.keyCode == kVK_Space, flags == [.shift], options.fullHalf == .shiftSpace {
            if !event.isARepeat { toggleFullWidth(input) }
            return true
        }
        let fullWidth = options.fullHalf.isFullWidth(toggled: Self.toggledFullWidth)
        // As the iPad without an active input method (KeyboardViewController.swift:993, 3887): English, with its hint.
        if Self.database != nil && !Self.preparing && Preferences.enabledMethods.isEmpty {
            guard end() else { return true }
            Self.offerIfNoTable()
            if Self.text(event) != nil {
                announce(Preferences.availableMethods.isEmpty ? "尚未安裝字根表，請在「輸入法與資料庫…」下載" : "請在「輸入法與資料庫…」啟用輸入法", input: input)
            }
            return false
        }
        if Self.english {
            // 全形 also widens the keys of 英數模式 (KeyEventSink.cpp:265-279).
            guard fullWidth, flags.subtracting(.shift).isEmpty, let text = event.characters,
                  !text.isEmpty, text.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else { return false }
            input.insertText(FullHalfMode.widen(text), replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
            return true
        }
        if Self.preparing {
            if held.isEmpty || Self.holds(event) { return hold(event, input) }
            passHeld()
            if Self.preparing { return false }
        }
        if document?.options != options {
            guard end() else { return true }
            start(input, options: options)
        }
        guard let adapter, let document else { return false }
        let key = Self.typingKey(event, in: document)
        document.fullWidth = fullWidth
        document.capsLock = event.modifierFlags.contains(.capsLock)
        let handled = document.handle(key, shifted: Self.shiftedKey(event), client: adapter)
        remember(event, of: document)
        // A lookup can fail while the file is busy. Only a damaged file ends the composition.
        if model?.failed == true, let file = Self.database, Database.damaged(file) {
            end(commit: false)
            Self.prepareDatabase()
        }
        return handled
    }

    private func remember(_ event: NSEvent, of document: Document) {
        guard document === self.document, document.hasCode else { codeKeys = []; return }
        if document.codeSerial != codeSerial {
            codeKeys = []
            codeSerial = document.codeSerial
        }
        codeKeys.append(event)
    }

    static func typingKey(_ event: NSEvent, in document: Document) -> Key {
        var modifiers: MacTypingEvent.Modifiers = []
        let mapping: [(NSEvent.ModifierFlags, MacTypingEvent.Modifiers)] = [
            (.shift, .shift), (.control, .control), (.option, .option), (.command, .command),
            (.capsLock, .capsLock), (.function, .function)
        ]
        for (flag, modifier) in mapping where event.modifierFlags.contains(flag) { modifiers.insert(modifier) }
        return MacTypingEvent.key(code: event.keyCode, characters: event.characters, modifiers: modifiers,
                                     options: document.options, suggestions: document.page?.suggestions == true)
    }

    static func shiftedKey(_ event: NSEvent) -> ShiftedKey? {
        var modifiers: MacTypingEvent.Modifiers = []
        let mapping: [(NSEvent.ModifierFlags, MacTypingEvent.Modifiers)] = [
            (.shift, .shift), (.control, .control), (.option, .option), (.command, .command), (.capsLock, .capsLock)
        ]
        for (flag, modifier) in mapping where event.modifierFlags.contains(flag) { modifiers.insert(modifier) }
        guard modifiers.contains(.shift) else { return nil }
        return MacTypingEvent.shifted(code: event.keyCode, unshifted: event.characters(byApplyingModifiers: []),
                                      characters: event.characters, modifiers: modifiers)
    }

    private func hasClient(_ input: IMKTextInput) -> Bool {
        guard let adapter else { return false }
        return adapter.target as AnyObject === input as AnyObject
    }

    private func announce(_ message: String, input: IMKTextInput?) {
        guard let input, !Self.secureInput() else { return }
        palette.present(nil, notice: message, at: Client(input).caret()) { _, _ in }
    }

    /// The floating window of 中文 and 英數 (LanguageBar.cpp, showChnEngNotify). It belongs to 以 Shift 鍵切換中／英,
    /// which is read when the window is due, so a change applies at once.
    private func showMode(after delay: Double, input: IMKTextInput?) {
        modeNotice?.cancel()
        modeNotice = nil
        guard let input else { return }
        let task = DispatchWorkItem { [weak self, weak target = input as AnyObject] in
            guard let self, let input = target as? IMKTextInput, Preferences.options.shiftSwitches,
                  !Self.secureInput() else { return }
            self.palette.notify(Self.english ? "英數" : "中文", seconds: 1.5, at: Client(input).caret()) { [weak self] in
                self?.toggleEnglish(input)
            }
        }
        modeNotice = task
        if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task) }
        else { task.perform() }
    }

    private func change(_ newMethod: InputMethod, input: IMKTextInput?) {
        giveBack()
        guard Preferences.enabledMethods.contains(newMethod) else { return }
        guard end() else { return }
        UserDefaults.standard.set(newMethod.rawValue, forKey: PreferenceKey.method)
        // DIME 2 has one profile for each method, and a change of profile starts with its 預設輸入模式.
        Self.englishModes = [:]
        Self.english = Preferences.options.defaultInput == .english
        Self.servedMethod = newMethod
        announce(newMethod.title, input: input)
    }

    private func toggleEnglish(_ input: IMKTextInput?) {
        giveBack()
        end()
        // The input menu can come before the first key after a change in the settings window.
        Self.followMethod()
        Self.english.toggle()
        showMode(after: 0, input: input)
    }

    /// DIME 2 ends the composition first and keeps the text of 智慧選字 (LanguageBar.cpp:1140-1168).
    private func toggleFullWidth(_ input: IMKTextInput?) {
        giveBack()
        end()
        Self.toggledFullWidth.toggle()
        announce(Self.toggledFullWidth ? "全形" : "半形", input: input)
    }

    private func toggleSimplified(_ input: IMKTextInput?) {
        end()
        let simplified = !Preferences.options.simplified
        UserDefaults.standard.set(simplified, forKey: Preferences.key(PreferenceKey.simplified, Preferences.options.method))
        announce(simplified ? "繁轉簡" : "不轉換", input: input)
    }

    /// The sender of a menu of an input method is a dictionary with the item.
    @objc private func chooseMethod(_ sender: Any) {
        let item = (sender as? NSDictionary)?[kIMKCommandMenuItemName as String] as? NSMenuItem ?? sender as? NSMenuItem
        guard let name = item?.representedObject as? String, let method = InputMethod(rawValue: name) else { return }
        change(method, input: client())
    }
    @objc private func englishMode(_ sender: Any) { toggleEnglish(client()) }
    @objc private func simplifiedOutput(_ sender: Any) { toggleSimplified(client()) }
    @objc private func openSettings(_ sender: Any) {
        end()
        SettingsWindow.show()
    }

    @objc private func openDatabase(_ sender: Any) {
        end()
        ManagementWindow.show()
    }

    @objc private func toggleSmart(_ sender: Any) {
        end()
        let options = Preferences.options
        let mode: SelectionMode = options.smart ? .manual : .smart
        UserDefaults.standard.set(mode.rawValue, forKey: Preferences.key(PreferenceKey.selection, options.method))
    }

    override func menu() -> NSMenu! {
        Self.followMethod()
        let menu = NSMenu()
        menu.autoenablesItems = false
        let options = Preferences.options
        for method in InputMethod.allCases {
            // A method that is off is not in the menu. One without a table says so.
            if Preferences.offMethods.contains(method) { continue }
            let enabled = Preferences.availableMethods.contains(method)
            // The other tables of LIME are in the menu once they are installed.
            if method.followsLime && !enabled { continue }
            let title = enabled ? method.title : "\(method.title)（未安裝碼表）"
            let item = menu.addItem(withTitle: title, action: #selector(chooseMethod), keyEquivalent: "")
            item.representedObject = method.rawValue
            item.target = self
            item.isEnabled = enabled
            item.state = method == options.method ? .on : .off
        }
        menu.addItem(.separator())
        // 二碼模式 has no 重碼選字方式, so it has no switch for 智慧選字.
        let smart: [(String, Selector, Bool)] = options.twoCode ? [] : [("智慧選字", #selector(toggleSmart), options.smart)]
        let actions = smart + [
            ("英數模式", #selector(englishMode), Self.english),
            ("繁轉簡", #selector(simplifiedOutput), options.simplified)
        ]
        for (title, action, enabled) in actions {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = enabled ? .on : .off
        }
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: "設定…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        let data = menu.addItem(withTitle: ManagementWindow.menuTitle, action: #selector(openDatabase), keyEquivalent: "")
        data.target = self
        return menu
    }
}
