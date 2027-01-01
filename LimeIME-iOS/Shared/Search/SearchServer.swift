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

    // MARK: - Caches
    private var mappingCache:   [String: [Mapping]] = [:]
    /// Guarded by cacheLock. A query stores its rows only if nothing was learned or cleared since it started.
    private var cacheGeneration = 0
    private var relatedCache:   [String: [Mapping]] = [:]  // related phrases as Mapping
    private var blacklistCache: Set<String> = []
    private let cacheLock    = NSLock()
    private let maxCacheEntries = 1024

    // Score constants
    private let scoreAdjustmentIncrement = 50
    private let maxScoreThreshold        = 200
    private let minScoreThreshold        = 120

    // MARK: - Learning State (spec §9)
    private var ldPhraseList:      [Mapping]    = []   // current accumulating LD phrase
    private var ldPhraseListArray: [[Mapping]]  = []   // completed LD phrases pending write
    private let learnLock = NSLock()
    private let learningQueue = DispatchQueue(label: "net.limeime.search.learning", qos: .utility)

    private var prefetchThread: Thread?

    init(db: any LimeDBProtocol) {
        self.dbProvider = { db }
    }

    /// Waits for a replacement that is running, and opens the database again if its file has been replaced.
    private var reopenReplaced: () -> Void = {}

    init(dbProvider: @escaping () -> any LimeDBProtocol, reopenReplaced: @escaping () -> Void = {}) {
        self.dbProvider = dbProvider
        self.reopenReplaced = reopenReplaced
    }

    // MARK: - IM Selection (spec §13 setTableName)

    /// Set the phonetic keyboard variant for code remapping (spec §5).
    /// Pass "phonetic", "et_41", "et26", or "hsu".
    func setPhoneticKeyboardType(_ type: String) {
        db.phoneticKeyboardType = type
        clearAllCaches()
    }

    /// Switch IM table and update capability flags. Clears caches and triggers prefetch.
    func setTableName(_ name: String, hasNumberMapping: Bool = false, hasSymbolMapping: Bool = false) {
        self.hasNumberMapping = hasNumberMapping
        self.hasSymbolMapping = hasSymbolMapping
        cachedSelkey = db.getSelkeyForIM(name)
        // Keep LimeDB's own currentTableName in sync — getMappingByCode(softKeyboard:) uses it.
        db.setTableName(name)
        guard name != currentTableName else { return }
        endPhrasesOfCurrentTable()
        currentTableName = name
        maxCodeLength = name.hasPrefix("cj") ? 5 : 4
        clearAllCaches()
        triggerPrefetch()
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

    func runtimeLearningCode(_ input: String, singleCharacter: Bool = false) -> String {
        guard isPhoneticTable else { return input }
        let standard = db.preProcessingRemappingCode(input)
        // The table has no space for the first tone.
        return singleCharacter ? standard.trimmingCharacters(in: .whitespaces) : standard.filter { !"3467 ".contains($0) }
    }

    /// Match the stored reading against typed keys before trimming the host buffer.
    func getRealCodeLength(mapping: Mapping, composing: String) -> Int {
        // A runtime phrase carries the typed keys, other rows carry standard keys.
        let pickedCode = mapping.isRuntimeBuiltPhraseRecord && composing.hasPrefix(mapping.code)
            ? db.preProcessingRemappingCode(mapping.code) : mapping.code
        let mappingCode = mapping.isRuntimeBuiltPhraseRecord ? db.lastTones(pickedCode) : pickedCode
        var realCodeLen = mappingCode.count
        if isPhoneticTable {
            let toneChars: Set<Character> = ["3", "4", "6", "7", " "]
            let noToneCode = mappingCode.filter { !toneChars.contains($0) }
            let typed = db.preProcessingRemappingCode(composing), input = db.lastTones(typed)
            if mappingCode == noToneCode && !mappingCode.isEmpty {
                // Learned rows omit tones. Count the corresponding physical keys. If all of them match, the phrase
                // takes them all, even if it has more characters than were typed.
                var next = mappingCode.startIndex
                realCodeLen = input.count
                for (offset, key) in input.enumerated() {
                    if toneChars.contains(key) {
                        guard key == " ", next == mappingCode.endIndex else { continue }
                        realCodeLen = offset
                        break
                    }
                    guard next != mappingCode.endIndex, key == mappingCode[next] else {
                        realCodeLen = next == mappingCode.endIndex ? offset : mappingCode.count
                        break
                    }
                    mappingCode.formIndex(after: &next)
                }
            } else if mappingCode != noToneCode {
                if input.hasPrefix(mappingCode) {
                    realCodeLen = mappingCode.count
                } else if !noToneCode.isEmpty && input.hasPrefix(noToneCode) {
                    realCodeLen = noToneCode.count
                } else {
                    realCodeLen = composing.count
                }
            }
            // A tone belongs to the character before it, so it never stays alone.
            let keys = Array(input)
            if realCodeLen > 0, realCodeLen < keys.count, "3467".contains(keys[realCodeLen]),
               !toneChars.contains(keys[realCodeLen - 1]) { realCodeLen += 1 }
            // The tones that were replaced stand before their last tone, so the keys are compared from the end.
            if input.count < typed.count {
                let typedKeys = Array(typed)
                var kept = keys.count, taken = typedKeys.count
                while kept > realCodeLen {
                    if typedKeys[taken - 1] == keys[kept - 1] { kept -= 1 }
                    taken -= 1
                }
                realCodeLen = taken
            }
        }
        // Dual-code layouts have no LD: one pick takes the whole buffer. Mirrors Android.
        if isPhoneticTable && LimeDB.isDualCodeKeyboard(db.phoneticKeyboardType) {
            realCodeLen = composing.count
        }
        realCodeLen = min(realCodeLen, composing.count)
        if realCodeLen < 1 { realCodeLen = 1 }

        // LD phrase learning for runtime-built phrase selection. Mirrors Android lines 1075-1103.
        if learnPhrasePref && mapping.isRuntimeBuiltPhraseRecord {
            suggestionLock.lock()
            let bestList = suggestionLoL.last ?? []
            suggestionLock.unlock()
            if !bestList.isEmpty {
                let selectedWord = mapping.word
                let tableName = currentTableName
                var seen = Set<[String]>()
                let entries = bestList.compactMap { pair -> (String, String)? in
                    guard selectedWord.hasPrefix(pair.mapping.word), pair.mapping.word.count <= 8 else { return nil }
                    let code = runtimeLearningCode(pair.code, singleCharacter: pair.mapping.word.count == 1)
                    guard seen.insert([code, pair.mapping.word]).inserted else { return nil }
                    return (code, pair.mapping.word)
                }
                learningQueue.async { [self] in
                    for (code, word) in entries where !code.isEmpty {
                        learnWord(code: code, word: word, tableName: tableName)
                        self.evictLearned(code, tableName: tableName)
                    }
                }
            }
        }

        // Every chain is anchored to the old front, even short prefixes.
        if realCodeLen < composing.count { clearSuggestionContext() }
        return realCodeLen
    }

    // MARK: - Core Search (spec §13 getMappingByCode)

    /// Returns mapping candidates for the given code.
    /// Prepends a COMPOSING_CODE echo record so index 0 is always the typed code.
    /// `isSoftKeyboard`: affects ordering (soft keyboard gets more results).
    /// `getAllRecords`: use a larger limit.
    func getMappingByCode(_ code: String, isSoftKeyboard: Bool = true,
                          getAllRecords: Bool = false, limit: Int = 50,
                          isPrefetch: Bool = false) -> [Mapping] {
        let effectiveLimit = getAllRecords ? 210 : limit

        // Cache database rows only. Echo and runtime candidates depend on the current session.
        let base = "\(currentTableName):\(code.lowercased()):"
        let key = base + String(effectiveLimit)
        cacheLock.lock()
        let cached = mappingCache[key] ?? (getAllRecords ? nil : mappingCache[base + "210"])
        let generation = cacheGeneration
        cacheLock.unlock()
        let rows = cached ?? db.getMappingByCode(code, softKeyboard: isSoftKeyboard,
                                                 getAllRecords: getAllRecords) ?? []
        guard !rows.isEmpty else { return [] }
        if cached == nil {
            cacheLock.lock()
            evictIfNeeded()
            if generation == cacheGeneration { mappingCache[key] = rows }
            cacheLock.unlock()
        }
        let echo = composingEcho(for: code)
        if isPrefetch { return [echo] + rows }
        let keys = db.searchKeys(code)
        if smartChineseInput { makeRunTimeSuggestion(typed: code, code: keys, completeCodeResultList: rows) }
        return assembleResultList(echo: echo, keys: keys, dbResults: rows)
    }

    private func composingEcho(for code: String) -> Mapping {
        Mapping(id: 0, code: code, word: code,
                score: 0, baseScore: 0, recordType: Mapping.RecordType.composingCode)
    }

    /// Assembles the candidate list and decides what Space, Enter, a symbol key and the end key write (issue 235).
    /// The echo of the typed keys is first. It carries the mark if the keys are the choice, otherwise the next
    /// record is the choice. Mirrors Android getMappingByCode.
    private func assembleResultList(echo: Mapping, keys: String, dbResults: [Mapping]) -> [Mapping] {
        var englishSuggestion: Mapping? = nil
        var english = false
        // In 注音 a last space can stay, because it can be a tone. It is no part of an English word.
        let letters = keys.trimmingCharacters(in: .whitespaces)
        if letters.count > maxCodeLength {
            let suggestions = getEnglishSuggestions(letters)
            // Apple's list can have the typed word itself.
            if let es = suggestions.first(where: { $0.word.lowercased() != letters.lowercased() }) {
                englishSuggestion = Mapping(id: es.id, code: echo.code, word: es.word,
                                            score: es.score, baseScore: es.baseScore,
                                            recordType: Mapping.RecordType.englishSuggestion)
            }
            english = !suggestions.isEmpty || isEnglishWord(isPhoneticTable ? letters : withoutEndMark(letters))
        }

        suggestionLock.lock()
        defer { suggestionLock.unlock() }
        var phrase = bestSuggestionStack.last?.mapping
        let phraseLength = phrase?.word.count ?? 0
        let averageScore = phraseLength > 0 ? (phrase?.baseScore ?? 0) / phraseLength : 0
        if let bs = phrase,
           abandonPhraseSuggestion || bs.isExactMatchToCodeRecord || phraseLength <= 1
            || averageScore <= (englishSuggestion == nil ? minScoreThreshold : maxScoreThreshold)
            || dbResults.contains(where: { $0.word == bs.word }) {
            phrase = nil
        }
        var takesEveryKey = false
        if let bs = phrase {
            takesEveryKey = bestSuggestionStack.last?.code == keys
                || echo.code.hasPrefix(bs.code) && echo.code.dropFirst(bs.code.count).allSatisfy { $0 == " " }
            if takesEveryKey {
                // The listed phrase takes every typed space and tone, so it is highlighted and the next space picks it.
                phrase = Mapping(id: bs.id, code: echo.code, word: bs.word, score: bs.score,
                                 baseScore: bs.baseScore, recordType: bs.recordType)
                phrase?.isKnownPhrase = bs.isKnownPhrase
            }
        } else if englishSuggestion != nil, averageScore <= maxScoreThreshold {
            clearRunTimeSuggestion(abandonSuggestion: true)
        } else {
            englishSuggestion = nil
        }

        // Three common characters with short codes have an average of exactly 200.
        let strongPhrase = averageScore >= maxScoreThreshold
        let strongerThanEnglish = averageScore > maxScoreThreshold
        // Every syllable of 注音 is a word, so a phrase of 連打 needs no other proof.
        let goodPhrase = phrase.map { strongPhrase || isPhoneticTable || $0.isKnownPhrase } ?? false
        var chooseRow = false
        if let row = dbResults.first {
            if row.isExactMatchToCodeRecord || row.code.lowercased() == echo.code.lowercased() {
                chooseRow = true
            } else if (english && !(takesEveryKey && strongerThanEnglish)) || (takesEveryKey && goodPhrase) {
                chooseRow = false
            } else if isPhoneticTable {
                chooseRow = phrase == nil   // The first syllable stays on offer.
            } else if row.code.count >= keys.count {
                chooseRow = true   // The user has only begun this code.
            } else {
                chooseRow = phrase == nil && beginsCode(withoutEndMark(String(keys.dropFirst(row.code.count))))
            }
        }
        let choosePhrase = !chooseRow && takesEveryKey && goodPhrase && (!english || strongerThanEnglish)

        var result = [echo] + dbResults
        if let suggestion = phrase ?? englishSuggestion {
            // A weak phrase comes behind the rows of the table.
            let end = result.count - (result.last?.isHasMoreMarkRecord == true ? 1 : 0)
            result.insert(suggestion, at: phrase != nil && !goodPhrase ? end : chooseRow ? 2 : 1)
        }
        result[0].isDefaultChoice = !chooseRow && !choosePhrase && result.count > 1
        return result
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

    /// These keys are a code, or a longer code begins with them.
    private func beginsCode(_ keys: String) -> Bool {
        guard let first = getMappingByCodeFromCacheOrDB(keys, getAllRecords: false).first else { return false }
        return first.isExactMatchToCodeRecord || first.code.count >= keys.count
    }

    // MARK: - Runtime Phrase Suggestion (spec §6, §13 makeRunTimeSuggestion)

    // Runtime phrase suggestion state (mirrors Android suggestionLoL / bestSuggestionStack)
    private var suggestionLoL: [[(mapping: Mapping, code: String)]] = []
    private var bestSuggestionStack: [(mapping: Mapping, code: String)] = []
    /// The place of each chain when its characters came from the table. See `inTableOrder`.
    private var chainOrder: [String: Int] = [:]
    private var lastCode: String = ""   // mirrors Android's static lastCode
    private var lastTyped: String = ""  // The same input with every typed space.
    private let suggestionLock = NSLock()

    // MARK: - Runtime Phrase Suggestion (mirrors Android makeRunTimeSuggestion)

    /// Clears the runtime suggestion state. mirrors Android clearRunTimeSuggestion(boolean).
    private func clearRunTimeSuggestion(abandonSuggestion: Bool) {
        suggestionLoL.removeAll()
        chainOrder.removeAll()
        bestSuggestionStack.removeAll()
        abandonPhraseSuggestion = abandonSuggestion
    }

    /// The last characters of the chain that came from the table, with their keys
    private func chainStart(_ chain: [(mapping: Mapping, code: String)]) -> String {
        guard let start = chain.last(where: { !$0.mapping.isRuntimeBuiltPhraseRecord }) else { return "" }
        return start.code + "\n" + start.mapping.word
    }

    /// The chains in the order that they had when their characters came from the table, the best one last. The best chain
    /// of the key before can stand elsewhere: 共 is last after ㄍㄨㄥ ㄗㄨ, because the related table knows 共組. That says
    /// nothing about the next key, so 工做 still comes before 共做.
    private func inTableOrder(_ chains: [[(mapping: Mapping, code: String)]]) -> [[(mapping: Mapping, code: String)]] {
        let places = chains.enumerated().map { (place: chainOrder[chainStart($1)] ?? -1, index: $0) }
        return places.sorted { $0 < $1 }.map { chains[$0.index] }
    }

    /// Full port of Android SearchServer.makeRunTimeSuggestion(code, completeCodeResultList).
    /// Called internally from getMappingByCode. Updates suggestionLoL and bestSuggestionStack.
    /// Must be called with suggestionLock NOT held — acquires it internally.
    /// The chains use `code`, the keys of `searchKeys`. A phrase carries the typed keys.
    private func makeRunTimeSuggestion(typed: String, code: String, completeCodeResultList: [Mapping]) {
        suggestionLock.lock()
        defer { suggestionLock.unlock() }
        extendChains(typed: typed, code: code, completeCodeResultList: completeCodeResultList)
    }

    /// A phrase of the words that are typed already and the word for the remaining keys
    private struct BuiltPhrase {
        let word: String
        let last: Mapping
        /// What the related table knows of the phrase: 2 all of it, 1 only its tail, 0 nothing
        var known = 0
        var related: Mapping?

        init(_ previous: String, _ last: Mapping, db: LimeDBProtocol) {
            word = previous + last.word
            self.last = last
            // Up to four characters: 1-3, 1-2, 1-1
            let characters = Array(word)
            for k in stride(from: min(characters.count - 1, 3), through: 1, by: -1) {
                let tail = characters.count - k
                related = db.isRelatedPhraseExist(String(characters[tail - 1]), String(characters[tail...]))
                if related != nil {
                    known = k == characters.count - 1 ? 2 : 1
                    break
                }
            }
        }

        func isBetterKnown(than other: BuiltPhrase) -> Bool {
            guard known == other.known else { return known > other.known }
            guard let related, let otherRelated = other.related else { return false }
            return related.baseScore > otherRelated.baseScore
        }
    }

    /// The first word for the remaining keys goes on with the phrase. If other words have the same scores, the scores do
    /// not say which one is meant. Then the related table decides: 工作, not 工做. If it knows none, the first one stays.
    private func buildPhrase(_ previous: String, _ rows: [Mapping]) -> BuiltPhrase {
        let first = rows[0]
        var best = BuiltPhrase(previous, first, db: db)
        for row in rows.dropFirst()
        where row.score == first.score && row.baseScore == first.baseScore && row.word.count == first.word.count {
            let other = BuiltPhrase(previous, row, db: db)
            if other.isBetterKnown(than: best) { best = other }
        }
        return best
    }

    /// Must be called with suggestionLock held.
    private func extendChains(typed: String, code: String, completeCodeResultList: [Mapping]) {
        // Fast typing can skip the search for a first tone. Only its chain can go on, so it is built now.
        var start = Substring(code)
        while start.last == " " { start.removeLast() }
        while let key = start.last, key != " " { start.removeLast() }
        if !start.isEmpty, suggestionLoL.allSatisfy({ $0.allSatisfy { $0.code.count < start.count || !code.hasPrefix($0.code) } }),
           db.searchKeys(String(start)).hasSuffix(" ") {
            var typedStart = "", rest = start
            for key in typed where !rest.isEmpty {
                typedStart.append(key)
                if key == rest.first { rest = rest.dropFirst() }
            }
            extendChains(typed: typedStart, code: String(start),
                         completeCodeResultList: getMappingByCodeFromCacheOrDB(String(start), getAllRecords: false))
        }
        // Only a space that is no tone, or the same tone again, came or went, so the phrases stay.
        let sameKeys = code == lastCode && typed != lastTyped && !suggestionLoL.isEmpty
        lastTyped = typed
        if sameKeys { return }
        var phraseCode = typed
        if !code.hasSuffix(" ") { while phraseCode.last == " " { phraseCode.removeLast() } }
        // Stage 0: session-state maintenance based on lastCode (mirrors Android lines 363-395)
        if !suggestionLoL.isEmpty {
            if code.count == 1 {
                clearRunTimeSuggestion(abandonSuggestion: false)
            } else if code.count == lastCode.count - 1 {
                // User pressed backspace — trim trailing entries matching lastCode
                for i in 0..<suggestionLoL.count {
                    if let last = suggestionLoL[i].last, last.code == lastCode {
                        suggestionLoL[i].removeLast()
                    }
                }
                if let last = bestSuggestionStack.last, last.code == lastCode {
                    bestSuggestionStack.removeLast()
                }
                if suggestionLoL.allSatisfy({ $0.isEmpty }) {
                    bestSuggestionStack.removeAll()
                }
            }
        }
        lastCode = code
        // A search for the input before a pick can end after the pick. Its chains do not belong to the rest.
        suggestionLoL = suggestionLoL.map { $0.filter { code.hasPrefix($0.code) } }.filter { !$0.isEmpty }
        bestSuggestionStack.removeAll { !code.hasPrefix($0.code) }

        let firstIsExact = completeCodeResultList.first?.isExactMatchToCodeRecord ?? false
        if firstIsExact {
            // Stage A: exact-match phrase building (mirrors Android do-while k < 5)
            var k = 0
            var highestScore = 0
            var highestScoreIndex = suggestionLoL.count
            let initialSize = suggestionLoL.count
            var snapshot: [[(mapping: Mapping, code: String)]]? = nil
            // Front characters can stand between the exact rows.
            let exactRows = completeCodeResultList.filter(\.isExactMatchToCodeRecord)

            while k < 5 && k < exactRows.count {
                let em = exactRows[k]
                // A phrase in a dictionary can have no score at all. It counts with the lowest score.
                var emScore = em.baseScore
                if emScore < minScoreThreshold { emScore = minScoreThreshold }
                if emScore > maxScoreThreshold { emScore = maxScoreThreshold }
                let wordLen = em.word.count
                let codeLenBonus = (wordLen > 0 ? em.code.count / wordLen : 0) * codeLengthBonusMultiplier
                let newScore = emScore + codeLenBonus
                let adjustedBaseScore = newScore * wordLen
                let emAdj = Mapping(id: em.id, code: em.code, word: em.word, score: em.score,
                                    baseScore: adjustedBaseScore, recordType: em.recordType, pword: em.pword)

                if adjustedBaseScore > 0 {
                    if k == 0 && wordLen > 1 {
                        // Multi-char exact match on first result — snapshot and restart
                        snapshot = suggestionLoL
                        suggestionLoL.removeAll()
                        highestScoreIndex = 0
                    }
                    if newScore > highestScore {
                        highestScore = newScore
                        highestScoreIndex = k + (snapshot != nil ? 0 : initialSize)
                    }
                    var suggestionList: [(mapping: Mapping, code: String)] = []
                    if let snap = snapshot {
                        // Carry forward matching chains from snapshot
                        for snapList in snap {
                            if let first = snapList.first,
                               emAdj.word.hasPrefix(first.mapping.word) {
                                for pair in snapList {
                                    if emAdj.word.hasPrefix(pair.mapping.word) {
                                        suggestionList.append(pair)
                                    }
                                }
                            }
                        }
                    }
                    suggestionList.append((mapping: emAdj, code: code))
                    suggestionLoL.append(suggestionList)
                }
                k += 1
            }

            // Promote best to tail
            if !suggestionLoL.isEmpty && highestScoreIndex != suggestionLoL.count - 1
               && highestScoreIndex < suggestionLoL.count {
                let best = suggestionLoL.remove(at: highestScoreIndex)
                suggestionLoL.append(best)
            }
            var place = (chainOrder.values.max() ?? -1) + 1
            for chain in suggestionLoL.dropFirst(snapshot == nil ? initialSize : 0) {
                chainOrder[chainStart(chain)] = place
                place += 1
            }

        } else if !suggestionLoL.isEmpty {
            // Stage B: remaining-code search (mirrors Android lines 473-582)
            var highestScore = 0
            // What the related table knows of a phrase: 2 all of it, 1 only its tail, 0 nothing.
            var bestKnown = 0
            var highestRelatedScores = [0, 0, 0]
            // The best chain is the last one. It stays there if nothing matches.
            // A tie is for the last one in the order of the table, whatever the keys before have found.
            // Otherwise the order depends on how many searches fast typing skipped.
            var highestScoreIndex = -1
            let before = suggestionLoL
            let snapshot = inTableOrder(suggestionLoL)
            suggestionLoL = snapshot

            for seedSuggestionList in snapshot {
                let lolSizeBefore = suggestionLoL.count
                var tieWins = true
                // Remove this list from front of suggestionLoL
                if let idx = suggestionLoL.firstIndex(where: { list in
                    guard list.count == seedSuggestionList.count else { return false }
                    return zip(list, seedSuggestionList).allSatisfy { a, b in
                        a.code == b.code && a.mapping.word == b.mapping.word
                    }
                }) {
                    suggestionLoL.remove(at: idx)
                    // Only shift the tracked index when the removed entry was at or before it
                    if idx <= highestScoreIndex && highestScoreIndex > 0 { highestScoreIndex -= 1 }
                }

                // A later chain wins a tie with earlier chains, but not with a phrase of its own.
                func isBetter(_ score: Int) -> Bool { score > highestScore || (tieWins && score == highestScore) }

                for pair in seedSuggestionList {
                    let pCode = pair.code
                    guard pCode.count < code.count,
                          code.hasPrefix(pCode) else { continue }

                    let rest = code.dropFirst(pCode.count)
                    // A first tone here belongs to the word before, so only the chain that has it goes on.
                    if rest.first == " ", db.searchKeys(pCode + " ").hasSuffix(" ") { continue }
                    // A space is not one of the keys of a syllable.
                    let remainingCode = String(rest.drop { $0 == " " })
                    let remainingLength = remainingCode.trimmingCharacters(in: .whitespaces).count
                    guard remainingLength > 0, remainingLength <= maxCodeLength else { continue }
                    let resultList = getMappingByCodeFromCacheOrDB(remainingCode, getAllRecords: false)
                    let exactRows = resultList.filter(\.isExactMatchToCodeRecord)
                    guard let first = exactRows.first, !first.word.isEmpty, first.baseScore >= 2 else { continue }
                    let built = buildPhrase(pair.mapping.word, exactRows)
                    let rem = built.last, phrase = built.word, relatedMapping = built.related, known = built.known
                    let remWordLen = rem.word.count
                    let phraseLen = phrase.count
                    guard phraseLen >= 2 else { continue }

                    var remScore = rem.baseScore
                    let remCodeLenBonus = (remWordLen > 0 ? rem.code.count / remWordLen : 0) * codeLengthBonusMultiplier
                    // Android line 528: if (remainingScore > MIN_SCORE_THRESHOLD) remainingScore = MIN_SCORE_THRESHOLD;
                    // Only a ceiling at MIN_SCORE_THRESHOLD (120), no floor — exact Android port.
                    if remScore > minScoreThreshold { remScore = minScoreThreshold }
                    remScore = remScore / remWordLen + remCodeLenBonus

                    let prevWordLen = pair.mapping.word.count
                    let prevScore = prevWordLen > 0 ? pair.mapping.baseScore / prevWordLen : 0
                    let averageScore = (prevScore + remScore) / 2

                    // A phrase that the table knows comes before one with a known tail: 公開賽, not 工開賽.
                    if known == 1, bestKnown == 2 { continue }
                    if let rm = relatedMapping,
                       (known == 2 && bestKnown == 1)
                        || (rm.baseScore >= highestRelatedScores[known]
                            && isBetter(averageScore + scoreAdjustmentIncrement)) {
                        bestKnown = known
                        highestRelatedScores[known] = rm.baseScore
                        highestScore = averageScore + scoreAdjustmentIncrement
                        var suggest = Mapping(id: 0, code: phraseCode, word: phrase,
                                              score: rm.baseScore,
                                              baseScore: highestScore * phraseLen,
                                              recordType: Mapping.RecordType.runtimeBuiltPhrase)
                        suggest.isKnownPhrase = known > 0
                        var newList = seedSuggestionList
                        newList.append((mapping: suggest, code: code))
                        suggestionLoL.append(newList)
                        highestScoreIndex = suggestionLoL.count - 1
                        tieWins = false
                    } else if isBetter(averageScore) {
                        bestKnown = known
                        highestScore = averageScore
                        var suggest = Mapping(id: 0, code: phraseCode, word: phrase,
                                              score: 0,
                                              baseScore: highestScore * phraseLen,
                                              recordType: Mapping.RecordType.runtimeBuiltPhrase)
                        suggest.isKnownPhrase = known > 0
                        var newList = seedSuggestionList
                        newList.append((mapping: suggest, code: code))
                        suggestionLoL.append(newList)
                        highestScoreIndex = suggestionLoL.count - 1
                        tieWins = false
                    }
                }

                // If no new entries were added, keep the seed list
                if suggestionLoL.count == lolSizeBefore - 1 {
                    suggestionLoL.append(seedSuggestionList)
                }
            }

            // Promote best to tail
            if highestScoreIndex < 0 {
                suggestionLoL = before
            } else if highestScoreIndex != suggestionLoL.count - 1
               && highestScoreIndex < suggestionLoL.count {
                let best = suggestionLoL.remove(at: highestScoreIndex)
                suggestionLoL.append(best)
            }
        }

        // Stage C: push tail of last list to bestSuggestionStack
        if let lastList = suggestionLoL.last, let lastPair = lastList.last {
            bestSuggestionStack.append(lastPair)
        }
    }

    /// Deprecated iOS-only API — Android has no equivalent.
    /// Runtime suggestion state is now managed entirely by makeRunTimeSuggestion via getMappingByCode.
    /// Kept for source compatibility; body is a no-op.
    func addToSuggestionContext(_ candidate: Mapping, code: String) {}

    /// Resets runtime suggestion state. Mirrors Android clearRunTimeSuggestion(false).
    func clearSuggestionContext() {
        suggestionLock.lock()
        clearRunTimeSuggestion(abandonSuggestion: false)
        suggestionLock.unlock()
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

    // MARK: - Learning (spec §9 learnRelatedPhraseAndUpdateScore)

    /// Records a committed candidate for session-end batch RP learning and updates score.
    /// Mirrors Android: score update inline, learnRelatedPhrase batched at postFinishInput.
    func learnRelatedPhraseAndUpdateScore(_ candidate: Mapping) {
        // Append to scorelist for batch learning at session end (mirrors Android)
        scorelistLock.lock()
        scorelist.append(candidate)
        scorelistLock.unlock()

        let tableName = currentTableName
        learningQueue.async { [self] in
            // A picked suggestion raises the shown pair, and no word of the table.
            if candidate.isRelatedPhraseRecord {
                saveLearning { try $0.updateScore(candidate, tableName: tableName) }
            } else if candidate.id > 0 {
                saveLearning { try $0.updateScore(candidate, tableName: tableName) }
                self.removeRemappedCodeCachedMappings(candidate.code.lowercased())
                let evictedPrefixes = self.updateSimilarCodeCache(candidate.code.lowercased())
                // Any typed spelling can show the row, such as 56j4 for 5j.
                self.evictLearned(candidate.code.lowercased(), tableName: tableName)
                // Re-warm all evicted entries on this background thread so the next
                // composition is still a cache hit — with the updated score order from DB.
                let snapshotTable = self.currentTableName
                guard self.currentTableName == snapshotTable else { return }
                _ = self.getMappingByCode(candidate.code.lowercased(), isPrefetch: true)
                for prefix in evictedPrefixes {
                    guard self.currentTableName == snapshotTable else { return }
                    _ = self.getMappingByCode(prefix, isPrefetch: true)
                }
            }
        }
    }

    /// Batch related-phrase learning over the session's committed word pairs.
    /// Mirrors Android SearchServer.learnRelatedPhrase(List<Mapping>) lines 1272-1322.
    /// Called from postFinishInput via background task.
    /// Returns the pairs that became phrases. The worker must not touch the live phrase list,
    /// because the user can already be picking the next phrase.
    private func learnRelatedPhrase(_ localScorelist: [Mapping]) -> [[Mapping]] {
        var phrases: [[Mapping]] = []
        guard candidateSuggestion && localScorelist.count > 1 else { return phrases }
        for i in 0..<localScorelist.count - 1 {
            let unit  = localScorelist[i]
            let unit2 = localScorelist[i + 1]
            guard !unit.word.isEmpty, !unit2.word.isEmpty else { continue }
            // The same types as in PhraseLearning.validSecond of Android
            let unitOK = unit.isExactMatchToCodeRecord
                || unit.isPartialMatchToCodeRecord
                || unit.isRelatedPhraseRecord
            let unit2OK = unit2.isExactMatchToCodeRecord
                || unit2.isPartialMatchToCodeRecord
                || unit2.isRelatedPhraseRecord
                || unit2.isChinesePunctuationRecord
                || unit2.isEmojiRecord
            guard unitOK && unit2OK else { continue }
            var score = -1
            saveLearning { score = $0.addOrUpdateRelatedPhraseRecord(unit.word, unit2.word) }
            // Invalidate related cache (both stage keys)
            cacheLock.lock()
            relatedCache.removeValue(forKey: "I|" + unit.word)
            relatedCache.removeValue(forKey: "F|" + unit.word)
            cacheLock.unlock()
            if score > 20 && learnPhrasePref { phrases.append([unit, unit2]) }
        }
        return phrases
    }

    // MARK: - LD Learning (spec §9 addLDPhrase / learnLDPhrase)

    /// Buffer a mapping for LD phrase learning. When ending=true, saves the accumulated list.
    func addLDPhrase(_ mapping: Mapping?, ending: Bool) {
        guard learnPhrasePref else { return }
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
        learnLDPhraseList(takeFinishedPhrases(), tableName: currentTableName)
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
        learningQueue.async { [self] in learnLDPhraseList(phrases, tableName: tableName) }
    }

    private func learnWord(code: String, word: String, tableName: String) {
        saveLearning { try $0.addOrUpdateMappingRecord(code: code, word: word, tableName: tableName) }
    }

    /// Only for `learningQueue`. If another connection writes for a long time, it waits and tries once more.
    /// A restore can put a new file in place, also from another process of the keyboard. A word that went
    /// into the old file is written again, and in two rare orders it can count once too many.
    private func saveLearning(_ write: (any LimeDBProtocol) throws -> Void) {
        for _ in 0..<3 {
            waitForReplacement()
            let target = db
            var problem: Error?
            do {
                try write(target)
            } catch {
                problem = error
                if !target.isFileReplaced, !target.isDatabaseOnHold(), target.waitForOtherWriter() {
                    do {
                        try write(target)
                        problem = nil
                    } catch { problem = error }
                }
            }
            // A replacement can have begun meanwhile. The write can then have failed, also without an error,
            // or gone into the old file.
            waitForReplacement()
            if target.isFileReplaced || (problem != nil && target !== db) { continue }
            if let problem { NSLog("SearchServer: a learned word was not saved: %@", "\(problem)") }
            return
        }
        NSLog("SearchServer: a learned word was not saved: the database was replaced three times")
    }

    /// Returns when this process replaces the database no more and `db` has the present file.
    private func waitForReplacement() {
        if db.isDatabaseOnHold() || db.isFileReplaced { reopenReplaced() }
    }

    /// Port of Android SearchServer.learnLDPhrase(ArrayList<List<Mapping>>) lines 1333-1491.
    /// Each phraselist is a sequence of committed mappings forming a multi-char phrase.
    private func learnLDPhraseList(_ toLearn: [[Mapping]], tableName: String) {
        let tones: Set<Character> = ["3", "4", "6", "7", " "]

        for phrase in toLearn {
            guard phrase.count > 1, phrase.count < 5 else { continue }
            // The codes are read from the database. A closed one has none, and the phrase would be dropped.
            waitForReplacement()
            guard let unit1 = phrase.first, !unit1.word.isEmpty,
                  unit1.code != unit1.word else { continue }

            var baseCode = unit1.code
            var qpCode = ""
            var baseWord = unit1.word

            // A partial DB match still carries the selected row’s full reading.
            if unit1.id == 0 || unit1.code.isEmpty || unit1.isRelatedPhraseRecord {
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
                for ch in baseWord {
                    guard let first = db.getMappingByWord(String(ch), table: tableName)?.first, !first.code.isEmpty else {
                        abort = true; break
                    }
                    baseCode += first.code
                    if let fc = first.code.first { qpCode.append(fc) }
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
                    if unit2.id == 0 || code2.isEmpty || unit2.isRelatedPhraseRecord {
                        if let first = db.getMappingByWord(word2, table: tableName)?.first {
                            code2 = first.code
                        } else { break }
                    }
                    guard !code2.isEmpty, let fc = code2.first else { break }
                    baseCode += code2
                    qpCode.append(fc)
                } else if word2.count > 1 && baseWord.count < 5 {
                    var fail = false
                    for ch in word2 {
                        guard let first = db.getMappingByWord(String(ch), table: tableName)?.first, !first.code.isEmpty else {
                            fail = true; break
                        }
                        baseCode += first.code
                        if let fc = first.code.first { qpCode.append(fc) }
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
                            learnWord(code: ldCode, word: baseWord, tableName: tableName)
                            evictLearned(ldCode, tableName: tableName)
                        }
                        if qpLower.count > 1 && qpLower != ldCode {
                            learnWord(code: qpLower, word: baseWord, tableName: tableName)
                            evictLearned(qpLower, tableName: tableName)
                        }
                    } else if baseCode.count > 1 {
                        let bc = baseCode.lowercased()
                        learnWord(code: bc, word: baseWord, tableName: tableName)
                        evictLearned(bc, tableName: tableName)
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
        db.recordEmojiUsage(value, timestampSeconds: Int64(Date().timeIntervalSince1970))
        clearEmojiCaches()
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
    func postFinishInput(completion: (() -> Void)? = nil) {
        scorelistLock.lock()
        let snapshot = scorelist
        scorelist.removeAll()
        scorelistLock.unlock()

        // Snapshot continuous-typing LD phrases accumulated so far.
        let continuousLD = takeFinishedPhrases()
        // The user can switch the table before the worker runs.
        let tableName = currentTableName

        // The job keeps this object: iOS can release the closed keyboard before the job's turn.
        learningQueue.async { [self] in
            defer { completion?() }
            if snapshot.count > 1 { db.waitForOtherWriter() }
            // Mirrors Android postFinishInput ordering: related pairs first.
            let pairs = self.learnRelatedPhrase(snapshot)
            self.learnLDPhraseList(continuousLD + pairs, tableName: tableName)
        }
    }

    // MARK: - Cache Management

    func clearAllCaches() {
        cacheLock.lock()
        cacheGeneration += 1
        mappingCache.removeAll()
        relatedCache.removeAll()
        blacklistCache.removeAll()
        cacheLock.unlock()
        clearEmojiCaches()
    }

    private func evictIfNeeded() {
        // cacheLock must be held by caller
        if mappingCache.count >= maxCacheEntries  { mappingCache.removeAll() }
        if relatedCache.count  >= maxCacheEntries  { relatedCache.removeAll() }
        if blacklistCache.count >= maxCacheEntries  { blacklistCache.removeAll() }
    }

    // MARK: - Prefetch

    /// Background-thread prefetch for first-character keys — mirrors Android's prefetchCache().
    /// Fetches with getAllRecords:true (LIMIT 210) so the full result is cached.
    /// When the user types their first stroke, getMappingByCode falls back to the :210 cache entry,
    /// returns the full result with no hasMoreMark sentinel → Stage 2 never fires for first strokes.
    private func triggerPrefetch() {
        prefetchThread?.cancel()
        let snapshotTable = currentTableName
        let t = Thread { [weak self] in
            // Warm exactly the current IM's roots (imkeys). Falls back to the flag-derived guess
            // only for a custom IM with no imkeys — where the detail-page toggles are authoritative
            // (S-i6 / D-4). imKeysForTable prefers stored table meta, hardcoded keymap otherwise.
            var keys = self?.imKeysForTable(snapshotTable) ?? ""
            if keys.isEmpty {
                keys = "abcdefghijklmnopqrstuvwxyz"
                if self?.hasNumberMapping == true { keys += "0123456789" }
                if self?.hasSymbolMapping == true { keys += ",./;" }
            }
            for ch in keys {
                guard !Thread.current.isCancelled else { return }
                guard let self = self, self.currentTableName == snapshotTable else { return }
                _ = self.getMappingByCode(String(ch), getAllRecords: true, isPrefetch: true)
            }
        }
        t.qualityOfService = .background
        prefetchThread = t
        t.start()
    }

    // MARK: - Additional Cache / State Fields (mirrors Java scorelist, coderemapcache, etc.)

    // Session-level score list (mirrors Android's static scorelist)
    private var scorelist: [Mapping] = []
    private let scorelistLock = NSLock()

    private var abandonPhraseSuggestion: Bool = false
    private(set) var maxCodeLength: Int = 4
    // CODE_LENGTH_BONUS_MULTIPLIER (mirrors Android constant = 30)
    private let codeLengthBonusMultiplier = 30

    private var coderemap: [String: [String]] = [:]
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
        cacheGeneration += 1
        mappingCache.removeAll()
        relatedCache.removeAll()
        blacklistCache.removeAll()
        coderemap.removeAll()
        englishCache.removeAll()
        keynameCache.removeAll()
        cacheLock.unlock()
        clearEmojiCaches()
        suggestionLock.lock()
        clearRunTimeSuggestion(abandonSuggestion: false)
        lastCode = ""
        suggestionLock.unlock()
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
        cacheGeneration += 1
        mappingCache.removeAll()
        relatedCache.removeAll()
        blacklistCache.removeAll()
        englishCache.removeAll()
        keynameCache.removeAll()
        coderemap.removeAll()
        cacheLock.unlock()
        clearEmojiCaches()
        suggestionLock.lock()
        clearRunTimeSuggestion(abandonSuggestion: false)
        lastCode = ""
        suggestionLock.unlock()
        scorelistLock.lock()
        scorelist.removeAll()
        scorelistLock.unlock()
    }

    // MARK: - Longest Common Substring (mirrors Java lcs())

    /// Returns the longest common substring of two strings (recursive).
    func lcs(_ a: String, _ b: String) -> String {
        guard !a.isEmpty, !b.isEmpty else { return "" }
        if a.last == b.last {
            return lcs(String(a.dropLast()), String(b.dropLast())) + String(a.last!)
        }
        let x = lcs(a, String(b.dropLast()))
        let y = lcs(String(a.dropLast()), b)
        return x.count > y.count ? x : y
    }

    // MARK: - Cache Helpers (mirrors Java getMappingByCodeFromCacheOrDB / removeRemappedCodeCachedMappings / updateSimilarCodeCache)

    private func getMappingByCodeFromCacheOrDB(_ queryCode: String, getAllRecords: Bool) -> [Mapping] {
        // Cache key must match the format used by getMappingByCode (H7 fix):
        // "<table>:<lowercased-code>:<effectiveLimit>"
        let effectiveLimit = getAllRecords ? 210 : 50
        let key = "\(currentTableName):\(queryCode.lowercased()):\(effectiveLimit)"
        cacheLock.lock()
        if let cached = mappingCache[key] { cacheLock.unlock(); return cached }
        let generation = cacheGeneration
        cacheLock.unlock()
        let results = db.getMappingByCode(queryCode, softKeyboard: true, getAllRecords: getAllRecords) ?? []
        cacheLock.lock()
        evictIfNeeded()
        if !results.isEmpty, generation == cacheGeneration { mappingCache[key] = results }
        cacheLock.unlock()
        return results
    }

    /// A new row can belong to the list of any spelling: 你好 with sucl is found with su3cl3, sucl3 or nehz3.
    /// So every list of its table goes, except single keys that start other codes.
    private func evictLearned(_ code: String, tableName: String) {
        let prefix = tableName + ":"
        let canRemap = tableName == currentTableName
            && !(isPhoneticTable && LimeDB.isDualCodeKeyboard(db.phoneticKeyboardType))
        cacheLock.lock()
        // A query that started before the write must not store its old rows afterwards.
        cacheGeneration += 1
        let keys = mappingCache.keys.filter { $0.hasPrefix(prefix) }
        cacheLock.unlock()
        let stale = keys.filter { key in
            guard let end = key.lastIndex(of: ":") else { return true }
            let typed = String(key[key.index(key.startIndex, offsetBy: prefix.count)..<max(end, key.index(key.startIndex, offsetBy: prefix.count))])
            return typed.count != 1 || !canRemap || code.hasPrefix(db.preProcessingRemappingCode(typed).lowercased())
        }
        cacheLock.lock()
        stale.forEach { mappingCache.removeValue(forKey: $0) }
        cacheLock.unlock()
    }

    /// Invalidates all cache entries that may hold mappings for `code`,
    /// regardless of whether they were stored under the raw-limit or all-records key (H7 fix).
    private func removeRemappedCodeCachedMappings(_ code: String, tableName: String? = nil) {
        let tableName = tableName ?? currentTableName
        let lowered = code.lowercased()
        let baseKey = "\(tableName):\(lowered)"
        let removeKey: (String) -> Void = { [weak self] key in
            guard let self = self else { return }
            self.mappingCache.removeValue(forKey: key)
            self.mappingCache.removeValue(forKey: "\(key):50")
            self.mappingCache.removeValue(forKey: "\(key):210")
        }
        cacheLock.lock()
        if let codelist = coderemap[baseKey] {
            for entry in codelist {
                removeKey("\(tableName):\(entry.lowercased())")
            }
        } else {
            removeKey(baseKey)
        }
        cacheLock.unlock()
    }

    /// Evicts cache entries for all prefix codes of `code` (up to length 5).
    /// Returns the prefix codes that were actually present in cache and evicted,
    /// so the caller can re-warm them without an extra dispatch hop.
    @discardableResult
    private func updateSimilarCodeCache(_ code: String, tableName: String? = nil) -> [String] {
        let tableName = tableName ?? currentTableName
        let len = min(code.count, 5)
        guard len > 1 else { return [] }
        var evictedPrefixes: [String] = []
        for k in 1..<len {
            let key = String(code.prefix(code.count - k))
            let cacheKeyBase = "\(tableName):\(key.lowercased())"
            cacheLock.lock()
            // Check all possible limit-suffix variants that getMappingByCode may store.
            let wasInCache = mappingCache[cacheKeyBase] != nil
                          || mappingCache["\(cacheKeyBase):50"] != nil
                          || mappingCache["\(cacheKeyBase):210"] != nil
            cacheLock.unlock()
            removeRemappedCodeCachedMappings(key, tableName: tableName)  // clears plain + :50 + :210 variants
            if wasInCache {
                evictedPrefixes.append(key)
            }
        }
        return evictedPrefixes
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
        let where_ = table == "related"
            ? "ifnull(pword,'') <> '' AND ifnull(cword,'') <> ''"
            : "ifnull(word,'') <> ''"
        return db.countRecords(table, where_, nil)
    }

    func countRecordsRelated(_ pword: String?) -> Int {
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

    // MARK: - Test Hooks (internal — do not use in production code)
    internal var _testMappingCache:      [String: [Mapping]]                { mappingCache }
    internal var _testRelatedCache:      [String: [Mapping]]                { relatedCache }
    internal var _testBlacklistCache:    Set<String>                        { blacklistCache }
    internal var _testBestSuggestionStack: [(mapping: Mapping, code: String)] { bestSuggestionStack }
    /// Backwards-compat alias for tests written against the old suggestionContext API.
    /// addToSuggestionContext is now a no-op; state lives in bestSuggestionStack.
    internal var _testSuggestionContext: [Mapping] { bestSuggestionStack.map { $0.mapping } }
    /// Exposes db.learnRelatedWords for pref-wiring tests.
    internal var _testLearnRelatedWords: Bool { db.learnRelatedWords }
    /// Exposes db.similarCodeCandidatesCap for pref-wiring tests.
    internal var _testSimilarCodeCandidatesCap: Int { db.similarCodeCandidatesCap }
    /// Exposes ldPhraseListArray for postFinishInput path tests.
    internal var _testLdPhraseListArray: [[Mapping]] {
        learnLock.lock(); defer { learnLock.unlock() }
        return ldPhraseListArray
    }

    internal func _testSetRuntimeSuggestionList(_ list: [(mapping: Mapping, code: String)]) {
        suggestionLock.lock()
        suggestionLoL = [list]
        suggestionLock.unlock()
    }
}
