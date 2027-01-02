/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

import Foundation

// IM query engine: receives input codes from KeyboardViewController,
// queries lime.db for candidates, manages scoring, caching, and phrase learning.
// Port target: SearchServer.java (~1,500 lines)

final class SearchServer {

    private let dbProvider: () -> any LimeDBProtocol
    private var db: any LimeDBProtocol { dbProvider() }
    @Locked private var currentTableName: String = ""

    // MARK: - IM Capability Flags (spec §13 setTableName)
    private(set) var hasNumberMapping: Bool = false
    private(set) var hasSymbolMapping: Bool = false
    @Locked private var cachedSelkey: String = "1234567890"

    // MARK: - Sort preference (spec §15 sortSuggestions)
    /// When true, candidates are ordered by (score + basescore) DESC (default DB behaviour).
    /// When false, candidates are returned in DB insertion order (code-alphabetical).
    var sortSuggestions: Bool = true

    // MARK: - Prefs (spec §15) — pushed by KeyboardViewController after loadSettings()
    /// Gates makeRunTimeSuggestion (spec §15 smart_chinese_input).
    var smartChineseInput: Bool = true
    /// Gates learnRelatedPhrase (spec §15 candidate_suggestion).
    var candidateSuggestion: Bool = true
    /// Gates LD phrase learning trigger inside learnRelatedPhrase (spec §15 learn_phrase).
    var learnPhrasePref: Bool = true
    /// The user types a password. Nothing of it is kept, also not for later. Only for the main thread.
    var isPrivate = false
    /// When false, similar-code candidates are suppressed (spec §15 similiar_enable).
    var similiarEnable: Bool = true
    /// Max similar-code candidates per query (spec §15 similiar_list).
    var similiarList: Int = 20

    /// Sync pref-driven config to LimeDB under cacheLock.
    /// Call this after setting all pref vars (avoids ordering bugs and threading races).
    func applyPrefsToDatabase() {
        cacheLock.lock()
        db.learnRelatedWords        = candidateSuggestion
        // Between-search (similar-code) cap is driven ONLY by similiar_list, UNGATED — mirrors
        // Android LimeDB.getMappingByCode (getSimilarCodeCandidates()), whose `similiar_enable`
        // toggle has zero call sites and never gates the query. Gating it here (similiarEnable ?
        // similiarList : 0) made the phonetic candidate SET flip between the full between-search
        // list and exact-match-only based on the "啟用關聯字庫" toggle, so two devices with
        // different similiar_enable produced different results from the same DB (iPhone vs iPad).
        db.similarCodeCandidatesCap = similiarList
        db.sortSuggestions          = sortSuggestions   // mirrors Android LimeDB.sort from getSortSuggestions()
        cacheLock.unlock()
    }

    private var relatedCache:   [String: [Mapping]] = [:]  // related phrases as Mapping
    private let cacheLock    = NSLock()
    private let maxCacheEntries = 1024

    // MARK: - Learning State (spec §9)
    private var ldPhraseList:      [Mapping]    = []   // current accumulating LD phrase
    private var ldPhraseListArray: [[Mapping]]  = []   // completed LD phrases pending write
    private let learnLock = NSLock()
    private let learningQueue = DispatchQueue(label: "net.limeime.search.learning", qos: .utility)

    init(db: any LimeDBProtocol) {
        self.dbProvider = { db }
    }

    init(dbProvider: @escaping () -> any LimeDBProtocol) {
        self.dbProvider = dbProvider
    }

    // MARK: - IM Selection (spec §13 setTableName)

    /// Set the phonetic keyboard variant for code remapping (spec §5).
    /// Pass "phonetic", "et_41", "et26", or "hsu".
    func setPhoneticKeyboardType(_ type: String) {
        db.phoneticKeyboardType = type
        clearAllCaches()
    }

    /// Switch IM table and update capability flags. Clears caches.
    func setTableName(_ name: String, hasNumberMapping: Bool = false, hasSymbolMapping: Bool = false) {
        self.hasNumberMapping = hasNumberMapping
        self.hasSymbolMapping = hasSymbolMapping
        cachedSelkey = db.getSelkeyForIM(name)
        // Keep LimeDB's own currentTableName in sync — searchLd uses it.
        db.setTableName(name)
        guard name != currentTableName else { return }
        endPhrasesOfCurrentTable()
        currentTableName = name
        maxCodeLength = name.hasPrefix("cj") ? 5 : 4
        clearAllCaches()
    }

    func setSymbolMapping(_ value: Bool) {
        hasSymbolMapping = value
    }

    /// Backwards-compatible alias used by database setup.
    func setCurrentIM(tableName: String) { setTableName(tableName) }

    /// True if current table is the phonetic (tone-based) IM.
    /// Mirrors Android: tablename.equals(LIME.DB_TABLE_PHONETIC) — exact equality only.
    /// ETEN/HSU variants use sub-type remapping within the same "phonetic" table;
    /// they are not separate top-level tables, so we do not broaden this check.
    var isPhoneticTable: Bool {
        currentTableName == "phonetic"
    }

    /// True if current table is Stroke5 / WB — enforces 5-character code limit (spec §5).
    var isWBTable: Bool {
        currentTableName == "wb" || currentTableName.hasPrefix("stroke")
    }

    // MARK: - Selkey / Keyname (spec §13)

    /// Returns the selection key string for the current IM (e.g. "1234567890").
    func getSelkey() -> String { cachedSelkey }

    /// Converts a typed code to display-friendly symbol names (e.g. "1q" → "ㄅㄆ").
    /// Delegates to LimeDB.keyToKeyName() which maintains per-table caches.
    func keyToKeyname(_ code: String) -> String {
        let converted = db.keyToKeyName(code, currentTableName, true)
        return converted.isEmpty ? code : converted
    }

    // MARK: - Real Code Length (spec §13 getRealCodeLength)

    /// Match the stored reading against typed keys before trimming the host buffer.
    func getRealCodeLength(mapping: Mapping, composing: String) -> Int {
        // lime-core knows the keys of its result. The session takes the same ones.
        if let found = mapping.found { return min(found.keys, composing.count) }
        // Every other candidate, for example an English word, takes all keys.
        return composing.count
    }

    // MARK: - Core Search (spec §13 getMappingByCode)

    /// The typed keys, and then the results of lime-core. Only the typed keys if the database is not ready.
    /// `turn`: from `newLdSearch`, for a search on another thread. If a newer key is there, or if the input ended, the list is empty.
    /// Without it, the caller waits for the list. The main thread waits only half a second.
    /// `most`: the number of results, or 0 for all. The list ends with the mark `…` if there are more. A longer list starts with the shorter one.
    func getMappingByCode(_ code: String, turn: Int? = nil, most: Int = 0) -> [Mapping] {
        guard !code.isEmpty else { return [] }
        let turn = turn ?? db.newLdSearch(code)
        guard Thread.isMainThread else { return results(code, turn: turn, most) }
        let found = Box(), ready = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            found.list = results(code, turn: turn, most)
            ready.signal()
        }
        return ready.wait(timeout: .now() + 0.5) == .success ? found.list : []
    }

    private final class Box: @unchecked Sendable { var list: [Mapping] = [] }

    /// The candidate bar of iOS draws all of its list, and one key can have nearly 2,000 results. The grid starts with `firstPage`.
    static let shortList = 50, firstPage = 210

    private func results(_ code: String, turn: Int, _ most: Int) -> [Mapping] {
        // One more tells if there are others.
        let found = db.searchLd(code, build: smartChineseInput, turn: turn, most: most == 0 ? 0 : most + 1)
        if let found, found.isEmpty { return [] }
        let list = guessEnglish(composingEcho(for: code), Array((found ?? []).prefix(most == 0 ? Int.max : most)))
        guard most > 0, (found?.count ?? 0) > most else { return list }
        return list + [Mapping(id: 0, code: "has_more_records", word: "...", score: 0, baseScore: 0, recordType: Mapping.RecordType.hasMoreMark)]
    }

    private func composingEcho(for code: String) -> Mapping {
        Mapping(id: 0, code: code, word: code,
                score: 0, baseScore: 0, recordType: Mapping.RecordType.composingCode)
    }

    /// The guess of issue 235 for a list of lime-core: an English word stays as typed, unless a phrase that lime-core knows takes
    /// every key. All other keys write the first result. In a table without tones, they stay as typed if the first result leaves keys
    /// that begin no code, or if it is a joined phrase whose words do not fit together, for example for a number. The same as on Android.
    private func guessEnglish(_ typed: Mapping, _ found: [Mapping]) -> [Mapping] {
        let letters = typed.code.trimmingCharacters(in: .whitespaces) // The first space can be a tone of 注音.
        let first = found.first
        if first?.isChinesePunctuationRecord == true { return [typed] + found }
        if let first, first.isExactMatchToCodeRecord, (first.found?.sources ?? 0) & LimeLd.built == 0 { return [typed] + found }
        let isLong = letters.count > maxCodeLength, rest = first == nil ? "" : String(letters.dropFirst(first?.found?.keys ?? 0))
        let isNoCode = !isPhoneticTable && !rest.isEmpty && !db.beginsCode(withoutEndMark(rest))
        let isLoose = (first?.found?.sources ?? 0) & LimeLd.built != 0 && (first?.found?.flags ?? 0) & LimeLd.loose != 0
        var echo = typed
        let suggestions = isLong ? getEnglishSuggestions(letters) : []
        echo.isDefaultChoice = isNoCode || isLoose || !suggestions.isEmpty || isLong && isEnglishWord(isPhoneticTable ? letters : withoutEndMark(letters))
        // Apple's list can have the typed word itself.
        guard let longer = suggestions.first(where: { $0.word.lowercased() != letters.lowercased() }) else { return [echo] + found }
        return [echo, Mapping(id: longer.id, code: typed.code, word: longer.word, score: longer.score, baseScore: longer.baseScore,
                              recordType: Mapping.RecordType.englishSuggestion)] + found
    }

    /// Asks for the word itself. The English suggestions are only longer words.
    private func isEnglishWord(_ keys: String) -> Bool {
        guard keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        return englishWordProvider?(keys.lowercased()) ?? false
    }

    /// A comma or a full stop after the keys belongs to the sentence. A longer code with it begins with the other keys.
    private func withoutEndMark(_ keys: String) -> String {
        keys.count > 1 && (keys.hasSuffix(",") || keys.hasSuffix(".")) ? String(keys.dropLast()) : keys
    }

    // MARK: - Related Phrases (spec §13 getRelatedByWord)

    /// Returns related-phrase candidates following parentWord as Mapping objects.
    func getRelatedByWord(_ word: String, getAllRecords: Bool = false) -> [Mapping] {
        guard similiarEnable else { return [] }
        // Android-parity two-stage: 15 + has_more_records sentinel, then 210 full.
        // Cache is keyed per stage so a truncated stage-1 list never serves stage 2.
        let cacheKey = (getAllRecords ? "F|" : "I|") + word
        cacheLock.lock()
        if let cached = relatedCache[cacheKey] { cacheLock.unlock(); return cached }
        cacheLock.unlock()

        let limit = getAllRecords ? LimeDB.FINAL_RESULT_LIMIT : LimeDB.INITIAL_RESULT_LIMIT
        var results = (try? db.getRelatedMappings(parentWord: word, limit: limit)) ?? []
        if !getAllRecords && results.count == LimeDB.INITIAL_RESULT_LIMIT {
            var more = Mapping(id: 0, code: "has_more_records", word: "...", score: 0, baseScore: 0)
            more.recordType = Mapping.RecordType.hasMoreMark
            results.append(more)
        }

        cacheLock.lock()
        evictIfNeeded()
        relatedCache[cacheKey] = results
        cacheLock.unlock()

        return results
    }

    /// For the keyboard. Without the switch for the words of lime-core, only the word has an effect, as in LIME 6.
    /// - Parameters:
    ///   - field: the text before the cursor, or nil
    ///   - isPrivate: a field for a password. Its text never goes to lime-core.
    ///   - commits: the last commits, the newest one last
    func getRelatedByWord(_ word: String, field: String?, isPrivate: Bool, commits: [NextWords.Commit], isConverted: Bool,
                          getAllRecords: Bool) -> [Mapping] {
        guard LimeDB.givesNextWords else { return getRelatedByWord(word, getAllRecords: getAllRecords) }
        guard !isPrivate else { return [] }
        let commits = commits.last?.word == word ? commits : [NextWords.Commit(word: word, shown: word)]
        return getRelatedByWord(word, after: NextWords.textBefore(field, commits, isConverted: isConverted), getAllRecords: getAllRecords)
    }

    /// With the original text before the cursor, for the words of lime-core. It has no cache, because the text is almost never the same.
    /// - Parameter before: it ends with `word`. See `NextWords.textBefore`.
    func getRelatedByWord(_ word: String, after before: String, getAllRecords: Bool) -> [Mapping] {
        guard similiarEnable else { return [] }
        let limit = getAllRecords ? LimeDB.FINAL_RESULT_LIMIT : LimeDB.INITIAL_RESULT_LIMIT
        guard var results = db.nextWords(after: before, word: word, limit: limit) else { return getRelatedByWord(word, getAllRecords: getAllRecords) }
        if !getAllRecords && results.count == LimeDB.INITIAL_RESULT_LIMIT {
            results.append(Mapping(id: 0, code: "has_more_records", word: "...", score: 0, baseScore: 0, recordType: Mapping.RecordType.hasMoreMark))
        }
        return results
    }

    // MARK: - × and 記住新詞, see LimeDB. The answers come on the main thread.

    func removeLearned(_ candidate: Mapping, _ done: @escaping (Bool) -> Void) { decide({ $0.removeLearned(candidate) }, done) }

    func remember(_ units: [LimePhrases.Unit], _ done: @escaping (Bool) -> Void) { decide({ $0.remember(units) }, done) }

    func completeUnits(_ units: [LimePhrases.Unit], _ done: @escaping ([LimePhrases.Unit]) -> Void) { decide({ $0.completeUnits(units) }, done) }

    func charactersLike(_ unit: LimePhrases.Unit, _ done: @escaping ([LimePhrases.Unit]) -> Void) { decide({ $0.charactersLike(unit) }, done) }

    // MARK: - 編輯字碼, see LimeDB

    /// The codes of the word and the keys of the present table
    func codes(of word: String, _ done: @escaping ([String], [(key: String, name: String, cap: String)]) -> Void) {
        decide({ ($0.codes(of: word), $0.codeKeys()) }) { done($0.0, $0.1) }
    }

    func canRemove(_ candidate: Mapping, _ done: @escaping (Bool) -> Void) { decide({ $0.canRemove(candidate) }, done) }

    func isModelPhrase(_ word: String, _ done: @escaping (Bool) -> Void) { decide({ $0.isModelPhrase(word) }, done) }

    func changeCode(of word: String, from old: String?, to new: String?, appDatabase: URL?, _ done: @escaping (Bool) -> Void) {
        decide({ $0.changeCode(of: word, from: old, to: new, appDatabase: appDatabase) }, done)
    }

    private func decide<T>(_ work: @escaping (LimeDBProtocol) -> T, _ done: @escaping (T) -> Void) {
        let db = db
        DispatchQueue.global(qos: .userInitiated).async {
            let result = work(db)
            DispatchQueue.main.async { done(result) }
        }
    }

    // MARK: - Learning (spec §9 learnRelatedPhraseAndUpdateScore)

    /// Keeps a commit for the pairs at the end of the input, and counts each pick of a row of the table, as LIME 6 does. The keyboard calls it only for a pick that
    /// takes all keys. 啟動選取排序 changes only the order of the lists. Android counts all codes of the word, as LIME 6 on Android did.
    func learnRelatedPhraseAndUpdateScore(_ candidate: Mapping) {
        guard !isPrivate else { return endPairs() }
        // Append to scorelist for batch learning at session end (mirrors Android)
        scorelistLock.lock()
        scorelist.append(candidate)
        scorelistLock.unlock()

        let tableName = currentTableName
        let off = switchesOff, learnsPhrases = learnPhrasePref
        learningQueue.async { [self] in
            // A picked suggestion raises the shown pair, and no word of the table.
            if candidate.isRelatedPhraseRecord { return saveLearning { try db.raisePickedPair(candidate) } }
            // LIME 6 built each phrase that is not in the table and that the user did not learn. Here it can also come from the model.
            let isBuilt = candidate.found.map { $0.sources & (LimeLd.table | LimeLd.learned) == 0 } ?? false
            // A prediction that the table does not have counts no row, also if the table has the word with another code.
            let isPrediction = candidate.found.map { $0.flags & LimeLd.unfinished != 0 && $0.sources & LimeLd.table == 0 } ?? false
            let rows = isBuilt ? learnsPhrases ? starts(of: candidate, tableName: tableName) : []
                : isPrediction ? [] : [row(of: candidate, tableName: tableName)].compactMap { $0 }
            for row in rows where row.id > 0 { saveLearning { try db.learnPick(row, tableName: tableName, off) } }
        }
    }

    /// Text goes into the field without a pick, or a text there is deleted. The next pick does not stand after the last one then, so it is no pair with it.
    func endPairs() {
        scorelistLock.withLock {
            guard let last = scorelist.last, !last.word.isEmpty else { return }
            scorelist.append(Mapping(id: 0, code: "", word: "", score: 0, baseScore: 0))
        }
    }

    /// LIME 6 counts each start of a phrase that it built: the first character, the first two, and so on, but no later character alone. The table must
    /// have the row. In 注音 it is only the first character.
    private func starts(of phrase: Mapping, tableName: String) -> [Mapping] {
        guard let found = phrase.found, found.flags & LimeLd.shortCode == 0, let readings = phrase.readings, readings.count == phrase.word.count,
              let first = found.cuts.first, let reading = readings.first, !reading.isEmpty else { return [] }
        if tableName == "phonetic" {
            var start = Mapping(id: 0, code: String(found.code.prefix(first)), word: String(phrase.word.prefix(1)), score: 0, baseScore: 0)
            start.readings = [reading]
            return [row(of: start, tableName: tableName)].compactMap { $0 }
        }
        var keys = ""
        return readings.prefix { !$0.isEmpty }.enumerated().compactMap { index, reading in
            keys += reading
            return db.getMappingByWord(String(phrase.word.prefix(index + 1)), table: tableName)?.first { $0.code.lowercased() == keys.lowercased() }
        }
    }

    /// For the batches of lime-core
    private var switchesOff: LimeLearn.Off {
        var off: LimeLearn.Off = []
        if !learnPhrasePref { off.insert(.newPhrases) }
        if !candidateSuggestion { off.insert(.pairs) }
        return off
    }

    /// A result of lime-core has no row number. Without this, its pick would not be saved anywhere.
    private func row(of candidate: Mapping, tableName: String) -> Mapping? {
        guard let readings = candidate.readings else { return candidate }
        let typed = candidate.code.trimmingCharacters(in: .whitespaces)
        func bare(_ code: String) -> String { code.filter { !"3467 ".contains($0) } }
        let isUnfinished = readings.contains(""), rows = (db.getMappingByWord(candidate.word, table: tableName) ?? [])
            .filter { isUnfinished || bare($0.code) == readings.joined() }
        // The user typed only the start of an unfinished phrase, and the word can also have rows with other codes.
        return rows.first { $0.code == typed } ?? rows.first { bare($0.code).hasPrefix(bare(typed)) } ?? rows.first
    }

    /// Batch related-phrase learning over the session's committed word pairs.
    /// Mirrors Android SearchServer.learnRelatedPhrase(List<Mapping>) lines 1272-1322.
    /// Called from postFinishInput via background task.
    /// A pair with a score above 20 counts its joined phrase here, and only here. The worker must not touch
    /// the live phrase list, because the user can already be picking the next phrase.
    private func learnRelatedPhrase(_ localScorelist: [Mapping], _ counted: [String]) {
        var counted = counted
        var texts: [String] = []
        defer { db.learnLdPhrases(texts, isPicked: false, switchesOff) }
        guard candidateSuggestion && localScorelist.count > 1 else { return }
        for i in 0..<localScorelist.count - 1 {
            let unit  = localScorelist[i]
            let unit2 = localScorelist[i + 1]
            // The pick of an ending counted as the complete word already.
            guard !unit.word.isEmpty, !unit2.word.isEmpty, !unit2.isEnding else { continue }
            // Android unit type checks. Only picked texts count, and not the typed keys or an English word. A sign or an emoji can be the second text.
            let unitOK = unit.isExactMatchToCodeRecord
                || unit.isPartialMatchToCodeRecord
                || unit.isRelatedPhraseRecord
            let unit2OK = unit2.isExactMatchToCodeRecord
                || unit2.isPartialMatchToCodeRecord
                || unit2.isRelatedPhraseRecord
                || unit2.isChinesePunctuationRecord
                || unit2.isEmojiRecord
            guard unitOK && unit2OK else { continue }
            let score = db.addOrUpdateRelatedPhraseRecord(unit.word, unit2.word)
            // Invalidate related cache (both stage keys)
            cacheLock.lock()
            relatedCache.removeValue(forKey: "I|" + unit.word)
            relatedCache.removeValue(forKey: "F|" + unit.word)
            cacheLock.unlock()
            // One input with these two picks is in the learning of lime-core already.
            if let index = counted.firstIndex(of: unit.word + unit2.word) {
                counted.remove(at: index)
                continue
            }
            // lime-core needs no code for a phrase, and it knows some phrases also if LIME learns no new ones.
            if score > 20 { texts.append(unit.word + unit2.word) }
        }
    }

    // MARK: - LD Learning (spec §9 addLDPhrase / learnLDPhrase)

    /// Buffer a mapping for LD phrase learning. When ending=true, saves the accumulated list.
    func addLDPhrase(_ mapping: Mapping?, ending: Bool) {
        guard learnPhrasePref, !isPrivate else { return }
        learnLock.lock()
        defer { learnLock.unlock() }
        if let m = mapping { ldPhraseList.append(m) }
        if ending {
            if ldPhraseList.count > 1 { ldPhraseListArray.append(ldPhraseList) }
            ldPhraseList = []
        }
    }

    /// Called from postFinishInput — drains current ldPhraseListArray (deprecated direct path).
    func learnLDPhrase() {
        var counted = db.countedLdInputs(taking: false)
        learnLDPhraseList(takeFinishedPhrases(), tableName: currentTableName, switchesOff, &counted)
    }

    private func takeFinishedPhrases() -> [[Mapping]] {
        learnLock.lock()
        defer { learnLock.unlock() }
        let phrases = ldPhraseListArray
        ldPhraseListArray = []
        return phrases
    }

    /// A phrase belongs to the table it was typed in. Its codes mean nothing in the next one.
    private func endPhrasesOfCurrentTable() {
        learnLock.lock()
        ldPhraseList = []
        learnLock.unlock()
        let phrases = takeFinishedPhrases()
        guard !phrases.isEmpty else { return }
        let tableName = currentTableName
        let off = switchesOff
        learningQueue.async { [self] in
            var counted = db.countedLdInputs(taking: false)
            learnLDPhraseList(phrases, tableName: tableName, off, &counted)
        }
    }

    /// Only for `learningQueue`. If another connection writes for a long time, wait and try once more.
    private func saveLearning(_ write: () throws -> Void) {
        do {
            try write()
        } catch {
            var problem = error
            if db.waitForOtherWriter() {
                do { return try write() } catch { problem = error }
            }
            NSLog("SearchServer: a learned word was not saved: %@", "\(problem)")
        }
    }

    /// Port of Android SearchServer.learnLDPhrase(ArrayList<List<Mapping>>) lines 1333-1491.
    /// Each phraselist is a sequence of committed mappings forming a multi-char phrase.
    /// - Parameter counted: the inputs that lime-core has counted. Each of them takes the place of one phrase here.
    private func learnLDPhraseList(_ toLearn: [[Mapping]], tableName: String, _ off: LimeLearn.Off, _ counted: inout [String]) {
        let tones: Set<Character> = ["3", "4", "6", "7", " "]
        /// A character can have several readings. The right one is the one that the user typed.
        func code(of unit: Mapping, at index: Int, _ character: Character) -> String? {
            if let typed = unit.readings, index < typed.count, !typed[index].isEmpty { return typed[index] }
            return db.getMappingByWord(String(character), table: tableName)?.first?.code
        }

        for phrase in toLearn {
            var saved = Set<String>()
            if let index = counted.firstIndex(of: phrase.map(\.word).joined()) {
                counted.remove(at: index)
                continue
            }
            guard phrase.count > 1, phrase.count < 5 else { continue }
            guard let unit1 = phrase.first, !unit1.word.isEmpty,
                  unit1.code != unit1.word else { continue }

            var baseCode = unit1.code
            var qpCode = ""
            var baseWord = unit1.word

            // A partial DB match still carries the selected row’s full reading.
            if unit1.readings != nil {
                if unit1.word.count == 1 {
                    guard let typed = code(of: unit1, at: 0, Character(unit1.word)) else { continue }
                    baseCode = typed
                }
            } else if unit1.id == 0 || unit1.code.isEmpty || unit1.isRelatedPhraseRecord {
                if let first = db.getMappingByWord(unit1.word, table: tableName)?.first {
                    baseCode = first.code
                } else { continue }
            }

            if baseWord.count == 1 {
                guard !baseCode.isEmpty, let fc = baseCode.first else { continue }
                qpCode.append(fc)
            } else {
                // Rebuild baseCode per-char for multi-char unit1
                baseCode = ""
                var abort = false
                for (i, ch) in baseWord.enumerated() {
                    guard let part = code(of: unit1, at: i, ch), let fc = part.first else {
                        abort = true; break
                    }
                    baseCode += part
                    qpCode.append(fc)
                }
                if abort { continue }
            }

            for i in 0..<phrase.count {
                guard i + 1 < phrase.count else { break }
                let unit2 = phrase[i + 1]
                if unit2.word.isEmpty || unit2.isComposingCodeRecord
                   || unit2.isEnglishSuggestionRecord { break }
                let word2 = unit2.word
                var code2 = unit2.code
                baseWord += word2

                if word2.count == 1 && baseWord.count < 5 {
                    if unit2.readings != nil {
                        guard let typed = code(of: unit2, at: 0, Character(word2)) else { break }
                        code2 = typed
                    } else if unit2.id == 0 || code2.isEmpty || unit2.isRelatedPhraseRecord {
                        if let first = db.getMappingByWord(word2, table: tableName)?.first {
                            code2 = first.code
                        } else { break }
                    }
                    guard !code2.isEmpty, let fc = code2.first else { break }
                    baseCode += code2
                    qpCode.append(fc)
                } else if word2.count > 1 && baseWord.count < 5 {
                    var fail = false
                    for (j, ch) in word2.enumerated() {
                        guard let part = code(of: unit2, at: j, ch), let fc = part.first else {
                            fail = true; break
                        }
                        baseCode += part
                        qpCode.append(fc)
                    }
                    if fail { break }
                } else {
                    break
                }

                // Write on the last pair only (mirrors Android i+1 == phraselist.size - 1)
                if i + 1 == phrase.count - 1 {
                    if tableName == "phonetic" {
                        let ldCode = baseCode.filter { !tones.contains($0) }.lowercased()
                        let qpLower = qpCode.lowercased()
                        if ldCode.count > 1 {
                            if saved.insert(baseWord).inserted { db.learnLdPhrases([baseWord], isPicked: false, off) }
                        }
                        if qpLower.count > 1 && qpLower != ldCode {
                            if saved.insert(baseWord).inserted { db.learnLdPhrases([baseWord], isPicked: false, off) }
                        }
                    } else if baseCode.count > 1 {
                        if saved.insert(baseWord).inserted { db.learnLdPhrases([baseWord], isPicked: false, off) }
                    }
                }
            }
        }
    }

    // MARK: - Emoji (spec §6, §13 emojiConvert)

    /// Inject emoji candidates using Android-exact word-based lookup.
    /// Mirrors LIMEService.java lines 2461-2523 exactly.
    ///
    /// - `list` must include the composing-code echo at index 0 (same structure as getMappingByCode output).
    /// - Looks up emoji by list[0].word if it is pure English letters (EMOJI_EN),
    ///   else by list[1].word if multi-byte and length < 4 (EMOJI_TW).
    /// - Deduplicates within the emoji results using a Set<String> (mirrors Android emojiCheck HashMap).
    /// - Inserts at `insertAt` (0-based index into `list`). Clamped to list.count.
    func injectEmoji(into list: [Mapping], insertAt: Int = 3) -> [Mapping] {
        guard SearchServer.shouldInjectEmojiCandidates(insertAt: insertAt) else { return list }
        guard !list.isEmpty else { return list }

        var emojiList: [Mapping] = []
        var emojiCheck: Set<String> = []

        // Android: if (list.get(0).getWord().matches("[A-Za-z]+"))
        let echoWord = list[0].word
        var item1: [Mapping] = []
        if echoWord.range(of: "^[A-Za-z]+$", options: .regularExpression) != nil {
            item1 = db.findEmojiForCandidate(echoWord, locale: .en, limit: 8)
            for m in item1 {
                if emojiCheck.insert(m.word).inserted { emojiList.append(m) }
            }
        }

        if item1.isEmpty {
            // Android: list.get(1).getWord().getBytes().length > 1 && length() < 4
            if list.count > 1 {
                let word2 = list[1].word
                if !word2.isEmpty, word2.utf8.count > 1, word2.count < 4 {
                    let item2 = db.findEmojiForCandidate(word2, locale: .tw, limit: 8)
                    if !item2.isEmpty {
                        for m in item2 {
                            if emojiCheck.insert(m.word).inserted { emojiList.append(m) }
                        }
                    }
                }
            }
        }

        guard !emojiList.isEmpty else { return list }

        // Drop emoji whose word is already in the candidate list (avoid visible duplicates)
        let existingWords = Set(list.map { $0.word })
        let unique = emojiList.filter { !existingWords.contains($0.word) }
        guard !unique.isEmpty else { return list }

        var result = list
        let idx = adjustedEmojiInsertionIndex(in: result, requestedIndex: insertAt)
        result.insert(contentsOf: unique, at: idx)
        return result
    }

    /// Direct emoji injection by explicit word and type.
    /// Used for the English prediction path where the lookup word is known directly.
    func injectEmoji(into list: [Mapping], word: String, type: Int, insertAt: Int = 3) -> [Mapping] {
        guard SearchServer.shouldInjectEmojiCandidates(insertAt: insertAt) else { return list }
        let candidates = emojiConvert(word, type)
        guard !candidates.isEmpty else { return list }
        let existingWords = Set(list.map { $0.word })
        let unique = candidates.filter { !existingWords.contains($0.word) }
        guard !unique.isEmpty else { return list }
        var result = list
        let idx = adjustedEmojiInsertionIndex(in: result, requestedIndex: insertAt)
        result.insert(contentsOf: unique, at: idx)
        return result
    }

    func adjustedEmojiInsertionIndex(in list: [Mapping], requestedIndex: Int) -> Int {
        guard !list.isEmpty else { return 0 }

        var index = min(max(requestedIndex, 0), list.count)
        for candidateIndex in index..<list.count {
            if isChinesePeriodOrComma(list[candidateIndex]) {
                index = candidateIndex + 1
                break
            }
        }
        return index
    }

    static func shouldInjectEmojiCandidates(insertAt: Int) -> Bool {
        insertAt > 0
    }

    private func isChinesePeriodOrComma(_ candidate: Mapping) -> Bool {
        return candidate.isChinesePunctuationRecord || candidate.word == "，" || candidate.word == "。"
    }

    func injectEnglishEmoji(into list: [Mapping], word: String, insertAt: Int = 3) -> [Mapping] {
        return injectEmoji(into: list, word: word, type: LimeDB.EMOJI_EN, insertAt: insertAt)
    }

    func emojiConvert(_ code: String, _ type: Int) -> [Mapping] {
        guard !code.isEmpty else { return [] }
        let cacheKey = "\(type):\(code)"
        if let cached = cachedEmojiMappings(cacheKey) { return cached }
        let results = db.emojiConvert(code, type)
        cacheEmojiMappings(results, for: cacheKey)
        return results
    }

    func findEmojiForCandidate(_ code: String, locale: LimeDB.EmojiLocale, limit: Int) -> [Mapping] {
        guard !code.isEmpty else { return [] }
        let cacheKey = "v2:\(locale):\(code):\(limit)"
        if let cached = cachedEmojiMappings(cacheKey) { return cached }
        let results = db.findEmojiForCandidate(code, locale: locale, limit: limit)
        cacheEmojiMappings(results, for: cacheKey)
        return results
    }

    func searchEmoji(_ query: String, locale: LimeDB.EmojiLocale, limit: Int) -> [Mapping] {
        guard !query.isEmpty else { return [] }
        let cacheKey = "search:\(locale):\(query):\(limit)"
        if let cached = cachedEmojiMappings(cacheKey) { return cached }
        let results = db.searchEmoji(query, locale: locale, limit: limit)
        cacheEmojiMappings(results, for: cacheKey)
        return results
    }

    func loadRecentEmoji(_ limit: Int) -> [Mapping] {
        let cacheKey = "recent:\(limit)"
        if let cached = cachedEmojiMappings(cacheKey) { return cached }
        let results = db.loadRecentEmoji(limit: limit)
        cacheEmojiMappings(results, for: cacheKey)
        return results
    }

    func loadEmojiCategoryPages() -> [[Mapping]] {
        emojiCategoryCacheLock.lock()
        if let cached = emojiCategoryPagesCache {
            emojiCategoryCacheLock.unlock()
            return cached
        }
        emojiCategoryCacheLock.unlock()

        let pages = db.loadEmojiCategoryPages()

        emojiCategoryCacheLock.lock()
        emojiCategoryPagesCache = pages
        emojiCategoryCacheLock.unlock()
        return pages
    }

    func preloadEmojiCategoryPages() {
        emojiCategoryCacheLock.lock()
        let shouldStart = emojiCategoryPagesCache == nil && !isEmojiCategoryPreloadInFlight
        if shouldStart { isEmojiCategoryPreloadInFlight = true }
        emojiCategoryCacheLock.unlock()
        guard shouldStart else { return }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let pages = self.db.loadEmojiCategoryPages()
            self.emojiCategoryCacheLock.lock()
            if !pages.isEmpty {
                self.emojiCategoryPagesCache = pages
            }
            self.isEmojiCategoryPreloadInFlight = false
            self.emojiCategoryCacheLock.unlock()
        }
    }

    func recordEmojiUsage(_ value: String) {
        guard !isPrivate else { return }
        db.recordEmojiUsage(value, timestampSeconds: Int64(Date().timeIntervalSince1970))
        clearEmojiCaches()
    }

    /// A pick from the candidate bar, as on Android. LIME 6 counts only the ones of the panel.
    func countPickedEmoji(_ picked: Mapping) {
        if picked.isEmojiRecord { recordEmojiUsage(picked.word) }
    }

    // MARK: - Reverse Lookup (spec §8, §13)

    /// Returns a formatted string of all codes for a given word, with key names applied.
    func getCodeListStringFromWord(_ word: String) -> String? {
        db.getCodeListStringByWord(word, table: nil)
    }

    /// Reverse lookup: returns codes for `word` using an explicit IM table (not the current one).
    func getCodeListStringFromWord(_ word: String, usingTable table: String) -> String? {
        db.getCodeListStringByWord(word, table: table)
    }

    // MARK: - Finish Input (spec §13 postFinishInput)

    /// Flush all pending learning when the text field loses focus.
    func postFinishInput(trying seconds: TimeInterval = 0, completion: (() -> Void)? = nil) {
        scorelistLock.lock()
        let snapshot = scorelist
        scorelist.removeAll()
        scorelistLock.unlock()

        // Snapshot continuous-typing LD phrases accumulated so far.
        let continuousLD = takeFinishedPhrases()
        // The user can switch the table before the worker runs.
        let tableName = currentTableName
        let off = switchesOff

        endLdInput() // Before the job, which waits for its writing.
        // The job keeps this object: iOS can release the closed keyboard before the job's turn.
        learningQueue.async { [self] in
            defer {
                db.finishLdWriting()
                // A keyboard that closes keeps trying while words wait. The learning queue is free meanwhile.
                db.whenLdWritten(within: seconds) { completion?() }
            }
            if snapshot.count > 1 { db.waitForOtherWriter() }
            // Mirrors Android postFinishInput ordering: related pairs first.
            // The pairs and the phrases of continuous typing are two ways to the same input, so each has the whole list.
            var counted = db.countedLdInputs(taking: true)
            self.learnRelatedPhrase(snapshot, counted)
            self.learnLDPhraseList(continuousLD, tableName: tableName, off, &counted)
        }
    }

    /// For each new key, on the main thread. It stops the searches for older keys, and never waits.
    /// - Parameter keys: all keys that the user typed and did not pick yet
    func newLdSearch(_ keys: String) -> Int { db.newLdSearch(keys) }

    /// Call it after each commit and each cancel. It never waits.
    func endLdInput() { db.endLdInput(switchesOff) }

    /// Puts a candidate into the application and tells it to the learning of lime-core. It waits only for `commitText`.
    /// - Parameters:
    ///   - hasKeys: the user typed keys for it. A related word has none.
    ///   - isFirst: the first result of the list. As in lime-core, it teaches no word, because the user only confirmed the order.
    func commit(_ picked: Mapping, hasKeys: Bool, isFirst: Bool = false, _ commitText: () -> Void) {
        guard !isPrivate else {
            commitText()
            return endLdInput() // lime-core does not know the pick, so the remaining keys are a new input.
        }
        guard hasKeys, !picked.isRelatedPhraseRecord, !picked.isEmojiRecord, !picked.isChinesePunctuationRecord,
              !picked.isEnglishSuggestionRecord, !picked.isComposingCodeRecord else {
            commitText()
            if picked.isEnding, !isFirst, let start = picked.pword {
                let off = switchesOff
                learningQueue.async { [db] in db.learnLdPhrases([start + picked.word], isPicked: true, off) }
            }
            return
        }
        db.commitLd(picked, isFirst: isFirst, commitText)
    }

    // MARK: - Cache Management

    func clearAllCaches() {
        cacheLock.lock()
        relatedCache.removeAll()
        cacheLock.unlock()
        clearEmojiCaches()
    }

    private func evictIfNeeded() {
        // cacheLock must be held by caller
        if relatedCache.count  >= maxCacheEntries  { relatedCache.removeAll() }
    }

    // MARK: - Additional Cache / State Fields (mirrors Java scorelist etc.)

    // Session-level score list (mirrors Android's static scorelist)
    private var scorelist: [Mapping] = []
    private let scorelistLock = NSLock()

    private(set) var maxCodeLength: Int = 4

    private var englishCache: [String: [Mapping]] = [:]

    /// Optional English-completion source injected by the keyboard layer (UITextChecker).
    /// When set, `getEnglishSuggestions` uses it instead of the legacy FTS `dictionary`
    /// table — which no longer exists once the scored-dictionary seed ships (see
    /// docs/ENG_AUTO_COMPLETION.md "iOS impact of the seed change"). Kept as a plain
    /// `(String) -> [String]` closure so SearchServer stays UIKit-free (Foundation only).
    /// Settings-context SearchServers leave this nil and fall back to the DB query.
    var englishCompletionProvider: ((String) -> [String])?
    /// Tells if a word in small letters is English. The keyboard sets it together with the completions.
    var englishWordProvider: ((String) -> Bool)?
    private var emojiCache: [String: [Mapping]] = [:]
    private var emojiCategoryPagesCache: [[Mapping]]?
    private var isEmojiCategoryPreloadInFlight = false
    private let emojiCategoryCacheLock = NSLock()
    private var keynameCache: [String: String] = [:]
    private var lastEnglishWord: String? = nil
    private var noSuggestionsForLastEnglishWord: Bool = false

    private func cachedEmojiMappings(_ cacheKey: String) -> [Mapping]? {
        cacheLock.lock()
        let cached = emojiCache[cacheKey]
        cacheLock.unlock()
        return cached
    }

    private func cacheEmojiMappings(_ mappings: [Mapping], for cacheKey: String) {
        cacheLock.lock()
        emojiCache[cacheKey] = mappings
        cacheLock.unlock()
    }

    private func clearEmojiCaches() {
        cacheLock.lock()
        emojiCache.removeAll()
        cacheLock.unlock()
        emojiCategoryCacheLock.lock()
        emojiCategoryPagesCache = nil
        isEmojiCategoryPreloadInFlight = false
        emojiCategoryCacheLock.unlock()
    }

    // MARK: - Cache Initialisation (mirrors Java initialCache())

    /// Reinitialise all caches — mirrors Java SearchServer.initialCache().
    func initialCache() {
        scorelistLock.lock()
        scorelist.removeAll()
        scorelistLock.unlock()
        cacheLock.lock()
        relatedCache.removeAll()
        englishCache.removeAll()
        keynameCache.removeAll()
        cacheLock.unlock()
        clearEmojiCaches()
        scorelistLock.lock()
        scorelist.removeAll()
        scorelistLock.unlock()
    }

    // MARK: - Clear (mirrors Java clear())

    /// Clear all runtime caches — mirrors Java SearchServer.clear().
    func clear() {
        scorelistLock.lock()
        scorelist.removeAll()
        scorelistLock.unlock()
        cacheLock.lock()
        relatedCache.removeAll()
        englishCache.removeAll()
        keynameCache.removeAll()
        cacheLock.unlock()
        clearEmojiCaches()
        scorelistLock.lock()
        scorelist.removeAll()
        scorelistLock.unlock()
    }

    // MARK: - English Suggestions (mirrors Java getEnglishSuggestions())

    /// Returns English word suggestions for a given prefix, with caching.
    /// All shared-state reads/writes are protected by cacheLock (H6 fix).
    func getEnglishSuggestions(_ word: String) -> [Mapping] {
        cacheLock.lock()
        if word.count > 1, let last = lastEnglishWord,
           word.hasPrefix(last), noSuggestionsForLastEnglishWord {
            cacheLock.unlock()
            return []
        }
        if let cached = englishCache[word] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        // Prefer the injected keyboard provider (UITextChecker); fall back to the DB query
        // for non-keyboard contexts (e.g. Settings) where no provider is set.
        let strings = englishCompletionProvider?(word) ?? (db.getEnglishSuggestions(word) ?? [])
        let result = strings.map { s -> Mapping in
            var m = Mapping(id: 0, code: "", word: s, score: 0, baseScore: 0)
            m.recordType = Mapping.RecordType.englishSuggestion
            return m
        }

        cacheLock.lock()
        noSuggestionsForLastEnglishWord = result.isEmpty
        lastEnglishWord = word
        if !result.isEmpty { englishCache[word] = result }
        cacheLock.unlock()
        return result
    }

    // MARK: - Delegation Methods (UI components call SearchServer, not LimeDB directly)

    func getAllImKeyboardConfigList() -> [LimeImConfigRow] {
        return db.getImConfigList(nil, "keyboard")
    }

    func getImConfig(_ imCode: String, _ field: String) -> String {
        return db.getImConfig(imCode, field) ?? ""
    }

    @discardableResult
    func setImConfig(_ imCode: String, _ field: String, _ value: String) -> Bool {
        db.setImConfig(imCode, field, value)
        return true
    }

    func setIMKeyboard(_ im: String, _ value: String, _ keyboard: String) {
        db.setIMConfigKeyboard(im, value, keyboard)
    }

    func setIMKeyboard(_ imCode: String, _ keyboard: KeyboardConfig) {
        db.setImConfigKeyboard(imCode, keyboard)
    }

    func countRecordsByWordOrCode(_ table: String, _ curQuery: String?, searchByCode: Bool) -> Int {
        var whereParts: [String] = []
        var args: [String] = []
        if let q = curQuery, !q.isEmpty {
            if searchByCode {
                whereParts.append("code LIKE ?")
                args.append(q + "%")
            } else {
                whereParts.append("word LIKE ?")
                args.append("%" + q + "%")
            }
        }
        whereParts.append("ifnull(word, '') <> ''")
        let whereClause = whereParts.joined(separator: " AND ")
        return db.countRecords(table, whereClause, args.isEmpty ? nil : args)
    }

    func countRecords(_ table: String) -> Int {
        if table == "related", db.keepsPairsInCore { return db.getRelated(nil, 0, 0).count }
        let where_ = table == "related"
            ? "ifnull(pword,'') <> '' AND ifnull(cword,'') <> ''"
            : "ifnull(word,'') <> ''"
        return db.countRecords(table, where_, nil)
    }

    func countRecordsRelated(_ pword: String?) -> Int {
        if db.keepsPairsInCore { return db.getRelated(pword, 0, 0).count }
        var whereParts: [String] = []
        var args: [String] = []
        var searchPword = pword
        var cwordFilter = ""
        if let p = pword, p.count > 1 {
            cwordFilter = String(p.dropFirst())
            searchPword = String(p.prefix(1))
        }
        if let p = searchPword, !p.isEmpty { whereParts.append("pword = ?"); args.append(p) }
        if !cwordFilter.isEmpty { whereParts.append("cword LIKE ?"); args.append(cwordFilter + "%") }
        whereParts.append("ifnull(cword,'') <> ''")
        return db.countRecords("related", whereParts.joined(separator: " AND "), args.isEmpty ? nil : args)
    }

    func hasRelated(_ pword: String?, _ cword: String?) -> Bool {
        guard let p = pword, !p.isEmpty else { return false }
        if db.keepsPairsInCore { return db.getRelated(p + (cword ?? ""), 0, 0).contains { $0.parentWord == p && $0.childWord == cword } }
        var whereParts = ["pword = ?"]
        var args = [p]
        if let c = cword, !c.isEmpty {
            whereParts.append("cword = ?")
            args.append(c)
        } else {
            whereParts.append("cword IS NULL")
        }
        return db.countRecords("related", whereParts.joined(separator: " AND "), args) > 0
    }

    func getRelatedByWord(_ pword: String?, maximum: Int, offset: Int) -> [Related] {
        return db.getRelated(pword, maximum, offset)
    }

    func getImAllConfigList(_ code: String?) -> [LimeImConfigRow] {
        return db.getImConfigList(code, nil)
    }

    func isValidTableName(_ tableName: String) -> Bool {
        return db.isValidTableName(tableName)
    }

    func getKeyboard() -> [KeyboardConfig] {
        return db.getKeyboardConfigList() ?? []
    }

    func getKeyboardConfig(_ keyboard: String) -> KeyboardConfig? {
        return db.getKeyboardConfig(keyboard)
    }

    func detectIMCapabilities(tableName: String) -> (hasNumber: Bool, hasSymbol: Bool) {
        let lc = tableName.lowercased()
        // The user-built custom IM has no fixed keymap; its number/symbol root policy is the
        // detail-page toggles (accept_number_index / accept_symbol_index) — mirrors Android's
        // initialIMKeyboard custom branch (W-I / D-1). These feed the composing-acceptance
        // fallback when the custom IM ships no imkeys; harmless when it does (imkeys-first
        // acceptance ignores the flags).
        if lc == "custom" {
            let p = LIMEPreferenceManager.shared
            return (hasNumber: p.acceptNumberIndex, hasSymbol: p.acceptSymbolIndex)
        }
        let phoneticFamily = ["phonetic", "et26", "et_41", "eten", "hsu", "hs", "dayi", "ez"]
        if phoneticFamily.contains(where: { lc.hasPrefix($0) }) {
            return (hasNumber: true, hasSymbol: true)
        }
        return db.detectIMCapabilities(tableName: tableName)
    }

    func imKeysForTable(_ tableName: String) -> String {
        return db.imKeysForTable(tableName)
    }

    func getKeyboardInfo(_ keyboardCode: String, _ field: String) -> String? {
        return db.getKeyboardInfo(keyboardCode, field)
    }

    func getRecords(_ code: String, _ query: String?, searchByCode: Bool,
                    _ maximum: Int, _ offset: Int) -> [LimeRecord] {
        return db.getRecordList(code, query, searchByCode: searchByCode, maximum, offset)
    }

    func getRecord(_ code: String, _ id: Int64) -> LimeRecord? {
        return db.getRecord(code, id)
    }

    @discardableResult
    func addRecord(_ table: String, _ values: [String: Any?]) -> Int64 {
        return db.addRecord(table, values)
    }

    @discardableResult
    func deleteRecord(_ table: String, _ whereClause: String?, _ whereArgs: [String]?) -> Int {
        return db.deleteRecord(table, whereClause, whereArgs)
    }

    @discardableResult
    func updateRecord(_ table: String, _ values: [String: Any?],
                      _ whereClause: String?, _ whereArgs: [String]?) -> Int {
        return db.updateRecord(table, values, whereClause, whereArgs)
    }

    func clearTable(_ table: String) {
        db.clearTable(table)
        clearAllCaches()
    }

    func resetCache() {
        db.resetCache()
        clearAllCaches()
    }

    func checkPhoneticKeyboardSetting() {
        db.checkPhoneticKeyboardSetting()
    }

    func checkBackupTable(_ table: String) -> Bool {
        return db.checkBackupTable(table)
    }

    func getBackupTableRecords(_ backupTableName: String) -> [[String: Any]]? {
        return db.getBackupTableRecords(backupTableName)
    }

    func removeImInfo(_ im: String, _ field: String) {
        db.removeImConfig(im, field)
    }

    func resetImConfig(_ imCode: String) {
        db.resetImConfig(imCode)
    }

    func restoredToDefault() {
        db.restoredToDefault()
    }

    func addOrUpdateMappingRecord(_ table: String, _ code: String, _ word: String, _ score: Int) {
        db.addOrUpdateMappingRecord(table, code, word, score)
    }

    func getKeyboardConfigList() -> [KeyboardConfig] {
        return db.getKeyboardConfigList() ?? []
    }

    // MARK: - Remaining delegation methods (mirrors Java SearchServer)

    func backupUserRecords(_ table: String) {
        db.backupUserRecords(table)
    }

    @discardableResult
    func restoreUserRecords(_ table: String) -> Int {
        return db.restoreUserRecords(table)
    }

    @discardableResult
    func dropBackupTable(_ table: String) -> Bool {
        return db.dropBackupTable(table)
    }

    func getImConfigList(_ code: String?, _ configEntry: String?) -> [LimeImConfigRow] {
        return db.getImConfigList(code, configEntry)
    }

    func hanConvert(_ input: String, _ hanOption: Int) -> String {
        return db.hanConvert(input, hanOption)
    }

    func getTablename() -> String {
        return currentTableName
    }

    internal var _testRelatedCache:      [String: [Mapping]]                { relatedCache }
    /// Exposes db.learnRelatedWords for pref-wiring tests.
    internal var _testLearnRelatedWords: Bool { db.learnRelatedWords }
    /// Exposes db.similarCodeCandidatesCap for pref-wiring tests.
    internal var _testSimilarCodeCandidatesCap: Int { db.similarCodeCandidatesCap }
    /// The texts that wait for the pairs. An empty one ends a chain.
    internal var _testScorelist: [String] { scorelistLock.withLock { scorelist.map(\.word) } }
    /// Exposes ldPhraseListArray for postFinishInput path tests.
    internal var _testLdPhraseListArray: [[Mapping]] {
        learnLock.lock(); defer { learnLock.unlock() }
        return ldPhraseListArray
    }

}
