import Foundation
import LimeCoreC
import SQLite3

/// Learned words go into lime.db at once on the typing thread while no other connection writes into it. Otherwise they
/// wait in memory, in their order, and a queue of their own writes them: after a short delay, at the next input and
/// before a change of the database. The typing thread never waits for the file. While a new lime.db is made, each word
/// that the new file will not have from its source also has a copy, which the swap writes into the new file.
public final class LearningQueue {
    public static let shared = LearningQueue()
    private let queue = DispatchQueue(label: "org.limeime.LIME.learning", qos: .utility)
    private let lock = NSLock()
    private var waiting: [(file: URL, part: Learning)] = []
    /// Writes that lime-core refused two times while the file was free, as on a full disk. They are tried again at the
    /// next input and before a change of the database, and they are not thrown away.
    private var unwritten: [(file: URL, part: Learning)] = []
    private var scheduled = false
    /// The words for the new file. Each one is also written into the present file, or waits for that.
    private var copies: [(file: URL, part: Learning)] = []
    private var copying = false
    /// The new file is being copied from the present one, so nothing writes into that.
    private var paused = false
    /// `Replacement.state` after the last write of this queue, and whether another writer has changed the file.
    private var mark: String?
    private var foreign = false
    /// Held for each `save`, so that a word is wholly before or wholly after the start of the copies.
    private let gate = NSLock()
    /// The process ends. No swap of lime.db comes after the last write.
    var ended = false
    /// How often lime-core refused the first part while the file was free. Only on `queue`.
    private var refused = 0
    private static let delay = 0.2

    public var isEmpty: Bool { locked { waiting.isEmpty } }
    /// The writes that wait for another try.
    var kept: Int { locked { unwritten.count } }

    /// Call on the thread of `model`.
    func save(_ learning: Learning, to model: Model) {
        gate.lock()
        defer { gate.unlock() }
        var parts = learning.parts
        let (now, start) = locked { () -> (Bool, Bool) in
            if copying { copies += parts.map { (model.file, $0) } }
            return (!paused && waiting.isEmpty, copying)
        }
        if now && !Self.busy(model.file) {
            if start { noteOthers(model.file) }
            while let part = parts.first {
                // A second try: the writer that made the first one fail can be gone.
                if !part.write(to: model) && (Self.busy(model.file) || !part.write(to: model)) { break }
                parts.removeFirst()
            }
            if start { noteOwn(model.file) }
        }
        guard !parts.isEmpty else { return }
        locked { waiting += parts.map { (model.file, $0) } }
        schedule()
    }

    /// At the next input.
    func retry() {
        guard locked({ !waiting.isEmpty || !unwritten.isEmpty }) else { return }
        queue.async { [self] in
            requeue()
            if !drain() { schedule() }
        }
    }

    /// Before a change of the database: write all that waits. False: the file stayed busy. Not for the main thread.
    public func flush(within seconds: Double = 5) -> Bool {
        queue.sync {
            requeue()
            return drain(within: seconds)
        }
    }

    /// From now on each learned word also has a copy for the new file. For a new file that is not made from the present
    /// one, at the start of the change.
    public func startCopies(_ live: URL) {
        gate.lock()
        defer { gate.unlock() }
        locked {
            copies = []
            copying = true
            foreign = false
            mark = Replacement.state(live)
        }
    }

    /// Make the copy of the present file that the new one comes from. Nothing is written into the present file
    /// meanwhile, and typing goes on. The words that are not in the copy, and only those, have a copy of their own.
    /// Not for the main thread.
    public func snapshot<T>(_ live: URL, _ take: () throws -> T) rethrows -> T {
        try queue.sync { () throws -> T in
            gate.lock()
            locked {
                copies = unwritten + waiting
                copying = true
                paused = true
                foreign = false
                mark = Replacement.state(live)
            }
            gate.unlock()
            defer {
                locked { paused = false }
                if !isEmpty { schedule() }
            }
            return try take()
        }
    }

    /// Nil without copies. True if a writer other than this queue has changed lime.db since the copies started.
    public func changedByOthers(_ live: URL) -> Bool? {
        queue.sync {
            locked { () -> Bool? in copying ? foreign || Replacement.state(live) != mark : nil }
        }
    }

    /// The change has ended. After a swap the copies wait already, else they go.
    public func release() {
        locked {
            copying = false
            copies = []
        }
        if !isEmpty { schedule() }
    }

    private func noteOthers(_ file: URL) {
        let state = Replacement.state(file)
        locked { if copying && state != mark { foreign = true } }
    }

    private func noteOwn(_ file: URL) {
        let state = Replacement.state(file)
        locked { if copying { mark = state } }
    }

    private func requeue() {
        locked {
            waiting = unwritten + waiting
            unwritten = []
        }
    }

    /// Run the swap of lime.db while no word is written. With `useCopies` the copies then wait for the new file. They
    /// were learned from the file that goes away, and lime-core refuses their generation in the new one, so they take any
    /// generation (ANY_GENERATION). Without it, the caller has merged the present file into the new one. `flush` first.
    public func swapping(copies useCopies: Bool = true, _ swap: () throws -> Void) throws {
        try queue.sync {
            guard !locked({ ended }) else { throw CancellationError() }
            func install() {
                locked {
                    if copying && useCopies {
                        waiting = copies.map { var next = $0; next.part.generation = -1; return next }
                        unwritten = []
                    }
                    copying = false
                    copies = []
                }
            }
            do { try swap() }
            catch Replacement.Failure.notUndone {
                // The new file is the live one.
                install()
                throw Replacement.Failure.notUndone
            }
            install()
        }
    }

    /// The end of the process: write every word that waits. No swap comes after it.
    public func end(within seconds: Double) -> Bool {
        queue.sync {
            locked {
                ended = true
                copying = false
                copies = []
            }
            requeue()
            return drain(within: seconds)
        }
    }

    private func drain(within seconds: Double) -> Bool {
        let limit = Date().addingTimeInterval(seconds)
        while !drain() {
            if Date() >= limit { return false }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return true
    }

    private func schedule() {
        guard locked({ () -> Bool in
            defer { scheduled = true }
            return !scheduled
        }) else { return }
        queue.asyncAfter(deadline: .now() + Self.delay) { [self] in
            locked { scheduled = false }
            if !drain() { schedule() }
        }
    }

    /// True if nothing waits any more.
    private func drain() -> Bool {
        var opened: Model?
        // The close of the last connection moves the log into lime.db. That is a write of this queue too.
        defer {
            if let file = opened?.file {
                opened = nil
                if locked({ copying }) { noteOwn(file) }
            }
        }
        while let next = locked({ waiting.first }) {
            if !FileManager.default.fileExists(atPath: next.file.path) {
                locked { _ = waiting.removeFirst() }
                continue
            }
            if Self.busy(next.file) { return false }
            if opened?.file != next.file { opened = try? Model(file: next.file) }
            guard let model = opened else { return false }
            let noting = locked { copying }
            if noting { noteOthers(next.file) }
            let written = next.part.write(to: model)
            if noting { noteOwn(next.file) }
            if !written {
                if Self.busy(next.file) { return false }
                refused += 1
                if refused < 2 { return false }
                // lime-core never takes a word of an earlier generation. Every other refusal can pass, as a full disk does.
                if next.part.generation == -1 || next.part.generation == lime_model_generation(model.handle) {
                    locked { unwritten.append(next) }
                }
                NSLog("LIME could not learn from a commit")
            }
            refused = 0
            locked { _ = waiting.removeFirst() }
        }
        return true
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    /// Another connection writes now.
    private static func busy(_ file: URL) -> Bool {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return false }
        let code = sqlite3_exec(database, "BEGIN IMMEDIATE; ROLLBACK", nil, nil, nil) & 0xff
        return code == SQLITE_BUSY || code == SQLITE_LOCKED
    }
}
