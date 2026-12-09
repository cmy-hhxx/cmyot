//
//  CotMemoryStore.swift
//
//  CotEditor
//  https://coteditor.com
//
//  ---------------------------------------------------------------------------
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation
import Observation

// MARK: - MEMORY.md

/// `MEMORY.md` as the owner sees it: one fact per line, optionally dated, everything else kept byte for byte.
/// The app, not the bot, writes where a fact came from after `" · from: "`.
nonisolated enum BotMemoryLines {

    /// Lines of `MEMORY.md` a session loads at start; the rest stays on disk for the bot to read.
    static let indexLineCap = 200
    static let sourceSeparator = " · from: "
    /// The how-to line a new bot's `MEMORY.md` starts with; not a fact.
    static let seedIntro = "One line per fact, newest first. Longer notes go in memory/<topic>.md."
    static let seedDocument = "# Memory\n\n\(seedIntro)\n"

    /// One fact line of the file.
    struct Fact: Equatable, Sendable {
        /// Index into the file's lines, so an edit touches only this line.
        var line: Int
        /// `YYYY-MM-DD`, when the line starts with one.
        var date: String?
        var text: String
        /// Where the app saw it come from; `nil` for the owner's own.
        var source: String?
    }

    /// A fact line, and the non-blank line it followed (`nil`: the top of the file).
    struct Line: Equatable, Sendable {
        var line: String
        var after: String?
    }

    /// What a write did to the facts, by their words: dates, marks and spacing aside.
    struct Change: Equatable, Sendable {
        var added: [Line]
        var removed: [Line]

        static let none = Change(added: [], removed: [])
        var isEmpty: Bool { self.added.isEmpty && self.removed.isEmpty }
    }

    private struct Parts {
        var prefix: String
        var date: String?
        var text: String
        var source: String?
    }

    private static let listLineRegex = try! NSRegularExpression(pattern: #"^(\s*[-*]\s+)(.*)$"#)
    /// Headings, table rows, HTML comments and rules never state a fact.
    private static let notAFactRegex = try! NSRegularExpression(pattern: #"^(?:#{1,6}(?:\s|$)|\||<!--|[\s*_=:-]+$)"#)
    private static let datedTextRegex = try! NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2})(?:\s*[:–—-]\s*|\s+)(.*)$"#)
    private static let fenceRegex = try! NSRegularExpression(pattern: #"^\s*(`{3,}(?![^`]*`)|~{3,})"#)


    // MARK: Reading

    /// The lines a session loads, and how many past the cap stay on disk.
    static func loadedLines(_ text: String, cap: Int = BotMemoryLines.indexLineCap) -> (lines: [String], omitted: Int) {
        let lines = self.split(self.trimmingTrailingWhitespace(text)).lines
        return (Array(lines.prefix(cap)), max(0, lines.count - cap))
    }


    /// Counted as the session loader counts them, so a gauge matches what the bot sees.
    static func countLines(_ text: String) -> Int {
        let trimmed = self.trimmingTrailingWhitespace(text)
        return trimmed.isEmpty ? 0 : self.split(trimmed).lines.count
    }


    static func parseFacts(_ text: String) -> [Fact] {
        let lines = self.split(text).lines
        let parts = self.lineFacts(lines)
        return lines.indices.compactMap { index in
            parts[index].map { Fact(line: index, date: $0.date, text: $0.text, source: $0.source) }
        }
    }


    /// A fact's identity: its words, spacing aside.
    static func factKey(_ text: String) -> String {
        self.oneLine(text)
    }


    static func factKeys(_ text: String) -> Set<String> {
        Set(self.lineFacts(self.split(text).lines).compactMap { $0.map { self.factKey($0.text) } })
    }


    static func find(fact: Fact, in text: String) -> Fact? {
        let facts = self.parseFacts(text)
        let same: (Fact) -> Bool = { $0.text == fact.text && $0.date == fact.date }
        return facts.first { same($0) && $0.line == fact.line } ?? facts.first(where: same)
    }


    /// Local calendar date as `YYYY-MM-DD`.
    static func date(_ now: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let year = parts.year ?? 1970
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }


    // MARK: Writing

    /// Renders one fact line the way the app writes it.
    static func factLine(prefix: String, date: String?, text: String, source: String? = nil) -> String {
        var line = prefix
        if let date { line += "\(date) " }
        line += text
        if let source { line += "\(self.sourceSeparator)\(source)" }
        return line
    }


    /// The facts `after` has that `before` hasn't, and the reverse.
    static func change(before: String, after: String) -> Change {
        Change(
            added: self.difference(from: after, other: before),
            removed: self.difference(from: before, other: after)
        )
    }


    /// Both changes as one, each fact once.
    static func merge(_ a: Change, _ b: Change) -> Change {
        Change(added: self.unique(a.added + b.added), removed: self.unique(a.removed + b.removed))
    }


    /// `text` with `change` made: its removed facts gone, each added one put back where it followed.
    static func apply(_ change: Change, to text: String) -> String {
        guard !change.isEmpty else { return text }
        let gone = Set(change.removed.compactMap { self.rawFactKey($0.line) })
        let (lines, eol) = self.split(text)
        let keys = self.lineFacts(lines).map { $0.map { self.factKey($0.text) } }
        var kept: [String] = []
        for (index, raw) in lines.enumerated() {
            if let key = keys[index], gone.contains(key) { continue }
            kept.append(raw)
        }
        var changed = kept.count != lines.count
        guard !change.added.isEmpty else { return changed ? kept.joined(separator: eol) : text }

        var present = Set(self.lineFacts(kept).compactMap { $0.map { self.factKey($0.text) } })
        let buffer = LineBuffer(lines: kept)
        for added in change.added {
            guard let key = self.rawFactKey(added.line), !present.contains(key) else { continue }
            present.insert(key)
            buffer.insert(added.line, after: added.after)
            changed = true
        }
        return changed ? buffer.lines.joined(separator: eol) : text
    }


    /// `text` without the lines stating `fact`, given as its words or as a whole line.
    static func drop(fact: String, from text: String) -> (text: String, dropped: Int) {
        let wanted = self.factParts("- " + self.strippingBullet(fact))
        let key = wanted.map { self.factKey($0.text) } ?? ""
        let (lines, eol) = self.split(text)
        let facts = self.lineFacts(lines)
        var kept: [String] = []
        for (index, raw) in lines.enumerated() {
            if let parts = facts[index], key != "", self.factKey(parts.text) == key { continue }
            kept.append(raw)
        }
        return (kept.joined(separator: eol), lines.count - kept.count)
    }


    /// Newest first: above the first list line, else at the end, or above a code fence the end is in.
    static func add(fact: String, date: String, to text: String) -> String {
        let next = self.oneLine(self.defusedSeparators(fact))
        guard !next.isEmpty else { return text }
        let (lines, eol) = self.split(text)
        let line = self.factLine(prefix: "- ", date: date, text: next)
        let facts = self.lineFacts(lines)
        let key = self.rawFactKey(line)
        if facts.contains(where: { parts in
            guard let parts else { return false }
            return self.factKey(parts.text) == key
        }) {
            return text
        }

        let first = lines.indices.first { index in
            self.firstMatch(self.listLineRegex, in: lines[index]) != nil && facts[index] != nil
        }
        let open = self.fenceOpeners(lines)[lines.count]
        let at = first ?? (open == -1 ? lines.count : open)
        guard at == lines.count else {
            var updated = lines
            updated.insert(line, at: at)
            return updated.joined(separator: eol)
        }
        let body = self.trimmingTrailingWhitespace(text)
        return body + (body.isEmpty ? "" : eol + eol) + line + eol
    }


    /// Rewrites one fact, keeping its bullet, date and source; an empty fact removes the line.
    static func edit(fact: Fact, nextText: String, in text: String) -> String {
        var (lines, eol) = self.split(text)
        let next = self.oneLine(self.defusedSeparators(nextText))
        if next.isEmpty {
            if lines.indices.contains(fact.line) { lines.remove(at: fact.line) }
            return lines.joined(separator: eol)
        }
        guard lines.indices.contains(fact.line) else { return text }
        let prefix = self.lineFacts(lines)[fact.line]?.prefix ?? "- "
        let line = self.factLine(prefix: prefix, date: fact.date, text: next, source: fact.source)
        let dashed = self.factLine(prefix: "- ", date: fact.date, text: next, source: fact.source)
        if self.factParts(line) != nil {
            lines[fact.line] = line
        } else if self.factParts(dashed) != nil {
            lines[fact.line] = dashed
        }
        return lines.joined(separator: eol)
    }


    static func forget(fact: Fact, in text: String) -> String {
        self.edit(fact: fact, nextText: "", in: text)
    }


    /// The app's marks on the lines `after` has that `before` didn't: a fact `before` already had keeps
    /// its old mark or none, a new one gets `label` (`nil`: the owner's own).
    static func tag(before: String, after: String, label: String?) -> String {
        var earlier: [String: Int] = [:]
        var known: [String: String?] = [:]
        let was = self.split(before).lines
        for (index, raw) in was.enumerated() {
            guard let fact = self.lineFacts(was)[index] else { continue }
            earlier[raw, default: 0] += 1
            let key = self.factKey(fact.text)
            if !known.keys.contains(key) { known[key] = fact.source }
        }

        let (lines, eol) = self.split(after)
        let facts = self.lineFacts(lines)
        var result: [String] = []
        for (index, raw) in lines.enumerated() {
            let seen = earlier[raw] ?? 0
            earlier[raw] = seen - 1
            guard seen <= 0, let fact = facts[index] else {
                result.append(raw)
                continue
            }
            let text = self.oneLine(self.defusedSeparators(fact.text))
            guard !text.isEmpty else {
                result.append(raw)
                continue
            }
            let key = self.factKey(fact.text)
            let source = known.keys.contains(key) ? known[key] ?? nil : label
            result.append(self.factLine(prefix: fact.prefix, date: fact.date, text: text, source: source))
        }
        return result.joined(separator: eol)
    }


    // MARK: Line plumbing

    private static func split(_ text: String) -> (lines: [String], eol: String) {
        if text.contains("\r\n") {
            return (text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"), "\r\n")
        }
        return (text.components(separatedBy: "\n"), "\n")
    }


    private static func trimmingTrailingWhitespace(_ text: String) -> String {
        var result = text
        while let last = result.last, last.isWhitespace { result.removeLast() }
        return result
    }


    private static func oneLine(_ fact: String) -> String {
        fact.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }


    private static func strippingBullet(_ fact: String) -> String {
        let trimmed = fact.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { return String(trimmed.dropFirst(2)) }
        return trimmed
    }


    /// A separator lookalike left in the text would read as a source.
    private static func defusedSeparators(_ text: String) -> String {
        let pieces = text.components(separatedBy: "·")
        guard pieces.count > 1 else { return text }
        var parts = [pieces[0]]
        for piece in pieces.dropFirst() {
            let leading = piece.trimmingCharacters(in: .whitespaces)
            if leading.lowercased().hasPrefix("from:") {
                parts[parts.count - 1] = (parts.last ?? "").trimmingCharacters(in: .whitespaces)
                parts.append(" - \(leading)")
            } else {
                parts.append("·\(piece)")
            }
        }
        return parts.joined()
    }


    private static func firstMatch(_ regex: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }


    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        guard let range = Range(match.range(at: index), in: text) else { return nil }
        return String(text[range])
    }


    private static func fenceMarker(_ raw: String) -> String? {
        guard let match = self.firstMatch(self.fenceRegex, in: raw) else { return nil }
        return self.group(match, 1, in: raw)
    }


    /// For each place between lines (0: above the first, `lines.count`: below the last), the line opening
    /// the code fence that place is in, or -1.
    private static func fenceOpeners(_ lines: [String]) -> [Int] {
        var open: (fence: String, line: Int)?
        var openers = [-1]
        for (index, raw) in lines.enumerated() {
            if let fence = self.fenceMarker(raw) {
                if open == nil {
                    open = (fence, index)
                } else if let current = open,
                          fence.first == current.fence.first,
                          fence.count >= current.fence.count,
                          raw.trimmingCharacters(in: .whitespaces) == fence
                {
                    open = nil
                }
            }
            openers.append(open?.line ?? -1)
        }
        return openers
    }


    /// Each line's fact, or `nil`: a line in a code fence is never one, whatever it looks like.
    private static func lineFacts(_ lines: [String]) -> [Parts?] {
        let openers = self.fenceOpeners(lines)
        return lines.indices.map { index in
            (openers[index] == -1 && openers[index + 1] == -1) ? self.factParts(lines[index]) : nil
        }
    }


    private static func factParts(_ raw: String) -> Parts? {
        let plain = raw.trimmingCharacters(in: .whitespaces)
        if plain == self.seedIntro || self.firstMatch(self.notAFactRegex, in: plain) != nil || self.fenceMarker(raw) != nil {
            return nil
        }

        var prefix = String(raw.prefix(while: { $0 == " " || $0 == "\t" }))
        var body = plain
        if let match = self.firstMatch(self.listLineRegex, in: raw),
           let listPrefix = self.group(match, 1, in: raw),
           let listBody = self.group(match, 2, in: raw)
        {
            prefix = listPrefix
            body = listBody.trimmingCharacters(in: .whitespaces)
        }
        guard !body.isEmpty else { return nil }

        var date: String?
        var text = body
        if let match = self.firstMatch(self.datedTextRegex, in: body),
           let dated = self.group(match, 1, in: body),
           let rest = self.group(match, 2, in: body)
        {
            date = dated
            text = rest.trimmingCharacters(in: .whitespaces)
        }

        var source: String?
        if let separator = text.range(of: self.sourceSeparator, options: .backwards), separator.lowerBound != text.startIndex {
            let tail = String(text[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            source = tail.isEmpty ? nil : tail
            text = String(text[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty else { return nil }
        return Parts(prefix: prefix, date: date, text: text, source: source)
    }


    private static func rawFactKey(_ raw: String) -> String? {
        self.factParts(raw).map { self.factKey($0.text) }
    }


    private static func difference(from: String, other: String) -> [Line] {
        let keys = self.factKeys(other)
        let rows = self.split(from).lines
        let rowKeys = self.lineFacts(rows).map { $0.map { self.factKey($0.text) } }
        var result: [Line] = []
        var previous: String?
        for (index, raw) in rows.enumerated() {
            if let key = rowKeys[index], !keys.contains(key) {
                result.append(Line(line: raw, after: previous))
            }
            if !raw.trimmingCharacters(in: .whitespaces).isEmpty { previous = raw }
        }
        return result
    }


    private static func unique(_ lines: [Line]) -> [Line] {
        var seen = Set<String?>()
        return lines.filter { line in
            let key = self.rawFactKey(line.line)
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
    }


    /// Mutable line list that knows where a fact put back goes: after the line it followed, never in a fence.
    private final class LineBuffer {

        private(set) var lines: [String]
        private var openers: [Int]?


        init(lines: [String]) {
            self.lines = lines
            let found = BotMemoryLines.fenceOpeners(lines)
            self.openers = found.contains(where: { $0 != -1 }) ? found : nil
        }


        func insert(_ line: String, after: String?) {
            let wanted = self.place(after: after)
            let at = (self.openers?[wanted] ?? -1) != -1 ? (self.openers?[wanted] ?? wanted) : wanted
            self.lines.insert(line, at: at)
            guard var openers = self.openers else { return }
            openers.insert(-1, at: at + 1)
            var index = at + 2
            while index < openers.count {
                if openers[index] != -1 { openers[index] += 1 }
                index += 1
            }
            self.openers = openers
        }


        private func place(after: String?) -> Int {
            guard let after else { return 0 }
            var index = self.lines.count - 1
            while index >= 0 {
                if self.lines[index] == after, self.openers?[index + 1] ?? -1 == -1 { return index + 1 }
                index -= 1
            }
            return (self.lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? -1) + 1
        }
    }
}


// MARK: - SOUL.md

/// `SOUL.md`: who a bot is. Seeded with a starter line the owner replaces; its first paragraph describes the bot.
nonisolated enum BotSoul {

    static func starter(name: String) -> String {
        "# \(name)\n\nDescribe \(name) here: what it is for, how it talks, and what it must never do.\n"
    }


    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }


    /// The first paragraph that isn't a heading, or `nil` while there is none or it is the starter line.
    static func description(_ soul: String) -> String? {
        let paragraphs = self.paragraphs(of: soul)
        guard let paragraph = paragraphs.first(where: { !$0.hasPrefix("#") }) else { return nil }
        let range = NSRange(paragraph.startIndex..<paragraph.endIndex, in: paragraph)
        return self.starterLineRegex.firstMatch(in: paragraph, range: range) == nil ? paragraph : nil
    }


    private static let starterLineRegex = try! NSRegularExpression(
        pattern: #"^Describe .+ here: what it is for, how it talks, and what it must never do\.$"#
    )
    private static let paragraphBreakRegex = try! NSRegularExpression(pattern: #"\n\s*\n"#)
    private static let innerNewlineRegex = try! NSRegularExpression(pattern: #"\s*\n\s*"#)


    /// Its paragraphs, each on one line.
    private static func paragraphs(of soul: String) -> [String] {
        let text = self.normalized(soul)
        let full = NSRange(text.startIndex..<text.endIndex, in: text)
        let flattened = self.paragraphBreakRegex.stringByReplacingMatches(in: text, range: full, withTemplate: "\u{0}")
        return flattened.components(separatedBy: "\u{0}")
            .map { paragraph in
                let range = NSRange(paragraph.startIndex..<paragraph.endIndex, in: paragraph)
                return self.innerNewlineRegex
                    .stringByReplacingMatches(in: paragraph, range: range, withTemplate: " ")
                    .trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }
}


// MARK: - memory/<topic>.md

/// `memory/<topic>.md` beside a bot's `MEMORY.md`: the longer notes its seed line points at.
///
/// A topic is always relative to that one bot's `memory/` folder: no absolute path, no `..`, nothing that
/// resolves outside it. `cot-tools.ts` mirrors these rules for the harness tools.
nonisolated enum BotTopicNotes {

    static let folderName = "memory"
    /// One note file never exceeds this, so a runaway write cannot fill a bot folder.
    static let maxFileBytes = 256 * 1024


    /// `topic` as a file inside `memoryDirectory`, or `nil` when it would leave the folder.
    static func fileURL(topic: String, in memoryDirectory: URL) -> URL? {
        let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0")
        else { return nil }

        let components = trimmed.components(separatedBy: "/")
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }

        let base = memoryDirectory.standardizedFileURL
        var last = components[components.count - 1]
        if !last.lowercased().hasSuffix(".md") { last += ".md" }
        let resolved = components.dropLast()
            .reduce(base) { $0.appending(path: $1) }
            .appending(path: last)
            .standardizedFileURL
        guard resolved.path.hasPrefix(base.path + "/") else { return nil }
        return resolved
    }
}


// MARK: - Memory history list

/// What a history list shows for one bot: every recorded change, newest first, and which one the app can still undo.
nonisolated enum BotMemoryHistory {

    /// One recorded change as the list draws it.
    struct Row: Equatable, Sendable, Identifiable {
        var id: Int64
        var author: String
        var createdAt: Date
        var addedCount: Int
        var removedCount: Int
        var undoneAt: Date?
        /// The newest change that is not undone yet and whose result is still what `MEMORY.md` holds.
        var canUndo: Bool
    }


    /// Rows for `history` given in any order, newest first. Nothing is invented: no recorded change, no row.
    static func rows(_ history: [CotLocalDatabase.BotMemoryHistoryRow], currentText: String?) -> [Row] {
        let ordered = history.sorted { $0.id > $1.id }
        // Undo restores the newest change that is not undone yet, and only while the file still holds its result.
        let newestOpen = ordered.first { $0.undoneAt == nil }
        let undoableID = newestOpen?.afterText == currentText ? newestOpen?.id : nil
        return ordered.map { row in
            Row(
                id: row.id,
                author: row.author,
                createdAt: row.createdAt,
                addedCount: row.addedCount,
                removedCount: row.removedCount,
                undoneAt: row.undoneAt,
                canUndo: row.id == undoableID
            )
        }
    }
}


// MARK: - MEMORY.md tidy-up

/// Conservative tidy-up of `MEMORY.md`: it only drops the fact lines that state a fact a kept line already
/// states, and leaves anything it cannot prove redundant exactly as it is.
nonisolated enum BotMemoryTidy {

    /// The author the tidy-up's history row carries, so the list shows where the change came from.
    static let author = "tidy-up"

    /// `text` without the fact lines that duplicate a kept one, or `nil` when nothing is provably redundant.
    ///
    /// Two fact lines state the same fact when their words match once case, spacing and one trailing full stop
    /// are set aside. Such a group merges into its newest dated line, but only while every source it carries
    /// agrees: a group whose sources disagree keeps all of its lines. Nothing else is rewritten — headings,
    /// table rows, rules, the seed line and everything inside a code fence stay byte for byte.
    static func tidied(_ text: String) -> String? {
        let (lines, eol) = self.split(text)
        let facts = BotMemoryLines.parseFacts(text)
        guard facts.count > 1 else { return nil }

        var order: [String] = []
        var groups: [String: [BotMemoryLines.Fact]] = [:]
        for fact in facts {
            let key = self.similarKey(fact.text)
            guard !key.isEmpty else { continue }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(fact)
        }

        var dropped = Set<Int>()
        for key in order {
            guard let members = groups[key], members.count > 1, let kept = self.keeper(of: members) else { continue }
            for member in members where member.line != kept.line { dropped.insert(member.line) }
        }
        guard !dropped.isEmpty else { return nil }

        let kept = lines.enumerated().compactMap { dropped.contains($0.offset) ? nil : $0.element }
        guard kept.count != lines.count else { return nil }
        return kept.joined(separator: eol)
    }


    /// A fact's words with case, spacing and one trailing full stop set aside.
    static func similarKey(_ text: String) -> String {
        var body = text.trimmingCharacters(in: .whitespaces)
        while let last = body.last, self.trailingStops.contains(last) { body.removeLast() }
        return body.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }


    private static let trailingStops: Set<Character> = ["。", ".", "；", ";"]


    /// The line a duplicate group keeps: the newest dated one carrying the group's source, else the first one.
    private static func keeper(of members: [BotMemoryLines.Fact]) -> BotMemoryLines.Fact? {
        let sources = Set(members.compactMap(\.source))
        guard sources.count <= 1 else { return nil }
        let wanted = sources.first
        let pool = members.filter { $0.source == wanted }
        guard !pool.isEmpty else { return nil }
        return pool.sorted { lhs, rhs in
            let left = lhs.date ?? ""
            let right = rhs.date ?? ""
            return left == right ? lhs.line < rhs.line : left > right
        }.first
    }


    private static func split(_ text: String) -> (lines: [String], eol: String) {
        if text.contains("\r\n") {
            return (text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"), "\r\n")
        }
        return (text.components(separatedBy: "\n"), "\n")
    }
}


// MARK: - MEMORY.md tidy-up schedule

/// Pure rule deciding whether the nightly tidy-up may run: after 3 a.m., once a day, and only while the app
/// is idle with nothing freshly written.
nonisolated enum BotMemoryTidyPlanner {

    /// The tidy-up never starts before this hour.
    static let earliestHour = 3
    /// A `MEMORY.md` written this recently is left alone, so a write in progress never races the tidy-up.
    static let quietInterval: TimeInterval = 15 * 60

    /// Everything the rule needs to know, gathered without reading the file's contents.
    struct Signals: Equatable, Sendable {
        var isEnabled: Bool
        var hasNewConversation: Bool
        var isBusy: Bool
        var lastRunDayKey: String?
        var memoryModifiedAt: Date?
    }


    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }


    static func shouldRun(
        now: Date,
        signals: Signals,
        calendar: Calendar = .current,
        quietInterval: TimeInterval = Self.quietInterval
    ) -> Bool {
        guard signals.isEnabled, signals.hasNewConversation, !signals.isBusy else { return false }
        guard calendar.component(.hour, from: now) >= self.earliestHour else { return false }
        guard signals.lastRunDayKey != self.dayKey(for: now, calendar: calendar) else { return false }
        if let modifiedAt = signals.memoryModifiedAt, now.timeIntervalSince(modifiedAt) < quietInterval {
            return false
        }
        return true
    }


    // MARK: - Calibration

    /// Gaps longer than this separate two writing bursts rather than one pause inside a burst.
    static let burstGap: TimeInterval = 60 * 60
    /// The calibrated quiet window stays inside these bounds whatever the history says.
    static let quietIntervalRange: ClosedRange<TimeInterval> = 60...3600
    /// Fewer writes than this say nothing about writing rhythm.
    static let minCalibrationWrites = 3


    /// Recommends a quiet window from the observed `MEMORY.md` write rhythm, or `nil` when the history is thin.
    ///
    /// Policy: the window must outlast the longest pause observed **inside** a writing burst, so the tidy-up
    /// never races a write that is still in progress; it is rounded up to whole minutes and clamped.
    static func calibrateQuietInterval(writeTimestamps: [Date]) -> TimeInterval? {
        let sorted = writeTimestamps.sorted()
        guard sorted.count >= Self.minCalibrationWrites else { return nil }
        let gaps = zip(sorted, sorted.dropFirst()).map { $1.timeIntervalSince($0) }.filter { $0 > 0 && $0 <= Self.burstGap }
        guard let longest = gaps.max() else { return nil }
        let rounded = (longest / 60).rounded(.up) * 60
        return min(max(rounded, Self.quietIntervalRange.lowerBound), Self.quietIntervalRange.upperBound)
    }
}


// MARK: - Store

/// Central @MainActor store exposing the user's structured SQLite KYC memories,
/// audit journal, watched stocks, saved podcasts, followed feeds, and X creators.
///
/// A bot's persona and long-term memory live as plain Markdown in its own folder (`SOUL.md`, `MEMORY.md`);
/// SQLite keeps a derived index plus the memory history, so existing consumers keep working.
@MainActor @Observable
final class CotMemoryStore {

    static let shared = CotMemoryStore(
        agentsDirectoryURL: CotLocalDatabase.isRunningUnitTests
            ? nil
            : PiKernelManager.shared.agentDirectoryURL.appending(path: "agents", directoryHint: .isDirectory)
    )

    private(set) var memories: [UserKYCMemoryRecord] = []
    private(set) var journal: [UserMemoryJournalEntry] = []
    private(set) var stocks: [WatchlistStockRecord] = []
    private(set) var podcasts: [StoredPodcastRecord] = []
    private(set) var feeds: [FollowedFeedRecord] = []
    private(set) var creators: [FollowedCreatorRecord] = []
    private(set) var revision: Int = 0

    private let database: CotLocalDatabase
    /// `<agentDir>/agents`, one folder per bot holding `SOUL.md` and `MEMORY.md`; `nil` keeps SQLite-only behaviour.
    private let agentsDirectoryURL: URL?
    /// Bot settings the persona seed reads; `nil` resolves `AIBotStore.shared` for the shared database.
    private let botStore: AIBotStore?
    /// `MEMORY.md` as the app last recorded it, and when it was read, per bot.
    private var recordedMemory: [String: String] = [:]
    private var memoryModifiedAt: [String: Date] = [:]
    private var dbObserver: (any NSObjectProtocol)?


    init(database: CotLocalDatabase = .shared, agentsDirectoryURL: URL? = nil, botStore: AIBotStore? = nil) {
        self.database = database
        self.agentsDirectoryURL = agentsDirectoryURL
        self.botStore = botStore
        self.reloadFromDatabase()
        self.reloadBotMemory(.butler)

        if database === CotLocalDatabase.shared {
            self.dbObserver = NotificationCenter.default.addObserver(
                forName: CotLocalDatabase.structuredAssetsDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reloadFromDatabase()
                }
            }
        }
    }


    isolated deinit {
        if let dbObserver {
            NotificationCenter.default.removeObserver(dbObserver)
        }
    }


    func reloadFromDatabase() {
        self.memories = self.database.fetchKYCMemories()
        self.journal = self.database.fetchMemoryJournal(limit: 40)
        self.stocks = self.database.fetchWatchlistStocks()
        self.podcasts = self.database.fetchStoredPodcasts()
        self.feeds = self.database.fetchFollowedFeeds()
        self.creators = self.database.fetchFollowedCreators()
        self.revision &+= 1
    }


    func reloadMemoriesAndJournal() {
        self.memories = self.database.fetchKYCMemories()
        self.journal = self.database.fetchMemoryJournal(limit: 40)
        self.revision &+= 1
    }


    func reloadStocks() {
        self.stocks = self.database.fetchWatchlistStocks()
        self.revision &+= 1
    }


    func reloadPodcasts() {
        self.podcasts = self.database.fetchStoredPodcasts()
        self.revision &+= 1
    }


    func reloadFeeds() {
        self.feeds = self.database.fetchFollowedFeeds()
        self.revision &+= 1
    }


    func reloadCreators() {
        self.creators = self.database.fetchFollowedCreators()
        self.revision &+= 1
    }


    // MARK: - KYC Memory Operations

    /// One memory write request; metadata that `MEMORY.md` does not carry stays in SQLite.
    struct MemoryDraft: Sendable {
        var dimension: KYCDimension
        var factKey: String
        var title: String
        var detail: String = ""
        var confidence: Double = 0.9
        var source: String = "user_explicit"
        var evidenceRef: String? = nil
        var isPinned: Bool? = nil
        var actorBot: String = "Butler"
    }


    func upsertMemory(
        dimension: KYCDimension,
        factKey: String,
        title: String,
        detail: String = "",
        confidence: Double = 0.9,
        source: String = "user_explicit",
        evidenceRef: String? = nil,
        isPinned: Bool? = nil,
        actorBot: String = "Butler"
    ) {
        self.upsertMemories([
            MemoryDraft(
                dimension: dimension,
                factKey: factKey,
                title: title,
                detail: detail,
                confidence: confidence,
                source: source,
                evidenceRef: evidenceRef,
                isPinned: isPinned,
                actorBot: actorBot
            ),
        ])
    }


    /// Applies a batch of memory writes: SQLite keeps the metadata, `MEMORY.md` keeps the curated lines.
    func upsertMemories(_ drafts: [MemoryDraft]) {
        guard !drafts.isEmpty else { return }
        let snapshot = self.memories
        self.database.withTransaction {
            for draft in drafts {
                self.database.upsertKYCMemory(
                    dimension: draft.dimension,
                    factKey: draft.factKey,
                    title: draft.title,
                    detail: draft.detail,
                    confidence: draft.confidence,
                    source: draft.source,
                    evidenceRef: draft.evidenceRef,
                    isPinned: draft.isPinned,
                    actorBot: draft.actorBot
                )
            }
        }
        guard self.memoryURL(.butler) != nil else {
            self.reloadMemoriesAndJournal()
            self.scheduleWorkspaceSyncIfNeeded()
            return
        }
        self.mutate(.butler, author: drafts.first?.source ?? "butler") { current in
            var text = current
            for draft in drafts {
                let next = Self.factText(title: draft.title, detail: draft.detail)
                let prior = snapshot.first { $0.dimension == draft.dimension && $0.factKey == draft.factKey }
                text = Self.applyingFact(next, prior: prior, source: draft.source, to: text)
            }
            return text == current ? nil : text
        }
        self.scheduleWorkspaceSyncIfNeeded()
    }


    func togglePinned(id: String, isPinned: Bool) {
        self.database.toggleKYCMemoryPinned(id: id, isPinned: isPinned)
        self.reloadMemoriesAndJournal()
    }


    func deleteMemory(idOrKey: String) {
        let record = self.memories.first { $0.id == idOrKey || $0.factKey == idOrKey }
        self.database.deleteKYCMemory(idOrKey: idOrKey)
        guard self.memoryURL(.butler) != nil else {
            self.reloadMemoriesAndJournal()
            self.scheduleWorkspaceSyncIfNeeded()
            return
        }
        let target = record.map { Self.factText(title: $0.title, detail: $0.detail) } ?? idOrKey
        _ = self.forgetFact(target)
        self.scheduleWorkspaceSyncIfNeeded()
    }


    /// Synchronizes the 6-hour `UserPersonalityAnalyzer` snapshot into structured KYC records.
    func syncPersonalityProfile(_ profile: UserPersonalityProfile) {
        var drafts: [MemoryDraft] = []
        for tag in profile.tags.prefix(5) {
            drafts.append(MemoryDraft(
                dimension: .writingStyle,
                factKey: "persona_tag_\(tag.label)",
                title: tag.label,
                detail: tag.explanation,
                confidence: 0.78,
                source: "persona_bot",
                evidenceRef: profile.modelUsed,
                actorBot: "PersonaBot"
            ))
        }
        if !profile.conceptTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts.append(MemoryDraft(
                dimension: .cognition,
                factKey: "persona_concept_summary",
                title: profile.conceptTitle,
                detail: profile.conceptSummary,
                confidence: 0.82,
                source: "persona_bot",
                evidenceRef: profile.modelUsed,
                actorBot: "PersonaBot"
            ))
        }
        for (idx, note) in profile.writingStyleNotes.prefix(3).enumerated() {
            drafts.append(MemoryDraft(
                dimension: .writingStyle,
                factKey: "style_note_\(idx)",
                title: String(note.prefix(24)),
                detail: note,
                confidence: 0.76,
                source: "persona_bot",
                actorBot: "PersonaBot"
            ))
        }
        self.upsertMemories(drafts)
    }


    // MARK: - Bot Folder Documents

    func botFolderURL(_ botID: AIBotID) -> URL? {
        self.agentsDirectoryURL?.appending(path: botID.rawValue, directoryHint: .isDirectory)
    }


    func soulURL(_ botID: AIBotID) -> URL? {
        self.botFolderURL(botID)?.appending(path: "SOUL.md")
    }


    func memoryURL(_ botID: AIBotID) -> URL? {
        self.botFolderURL(botID)?.appending(path: "MEMORY.md")
    }


    /// The bot's own `memory/` folder, where its longer topic notes live.
    func topicNotesDirectoryURL(_ botID: AIBotID) -> URL? {
        self.botFolderURL(botID)?.appending(path: BotTopicNotes.folderName, directoryHint: .isDirectory)
    }


    /// One `memory/<topic>.md` of `botID`, or `nil` when the topic would leave that bot's notes folder.
    func topicNoteURL(_ botID: AIBotID, topic: String) -> URL? {
        self.topicNotesDirectoryURL(botID).flatMap { BotTopicNotes.fileURL(topic: topic, in: $0) }
    }


    /// Creates the bot's folder, `SOUL.md`, `MEMORY.md` and `memory/` when missing, so every bot has its own documents.
    func ensureBotWorkspace(_ botID: AIBotID) {
        guard let folder = self.botFolderURL(botID) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let notes = self.topicNotesDirectoryURL(botID) {
            try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        }
        _ = self.soul(botID)
        self.ensureMemoryDocument(botID)
    }


    /// A global persona change reaches every bot that has no persona of its own; a bot's own `SOUL.md` stays.
    /// Butler keeps its existing global-persona path and is not written here.
    func applyGlobalPersonaToBots(_ persona: String, botsWithOwnPersona: Set<AIBotID> = []) {
        let clean = persona.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        for botID in AIBotID.allCases where botID != .butler && !botsWithOwnPersona.contains(botID) {
            // A soul the owner wrote by hand is the bot's own, whatever the settings say.
            guard !self.hasHandwrittenSoul(botID) else { continue }
            self.writeSoul(clean, for: botID)
        }
    }


    /// Whether `SOUL.md` holds writing the app did not make: the file is there and no longer equals what the app
    /// last wrote. A file the app never recorded counts as hand-written, so an older version's soul is never lost.
    func hasHandwrittenSoul(_ botID: AIBotID) -> Bool {
        guard let url = self.soulURL(botID), let text = Self.readText(at: url) else { return false }
        guard let snapshot = self.recordedSoul(for: botID) else { return true }
        return BotSoul.normalized(text) != snapshot
    }


    /// `SOUL.md` for `botID`; seeded from the bot's current persona when the file does not exist yet.
    func soul(_ botID: AIBotID = .butler) -> String? {
        guard let url = self.soulURL(botID) else { return nil }
        if let text = Self.readText(at: url) { return BotSoul.normalized(text) }
        let seeded = self.seedSoulDocument(botID)
        Self.writeText(seeded, to: url)
        self.recordSoul(seeded, for: botID)
        return BotSoul.normalized(seeded)
    }


    /// Writes `SOUL.md`: app-side persona changes land in the file, so it stays the one truth.
    func writeSoul(_ text: String, for botID: AIBotID = .butler) {
        guard let url = self.soulURL(botID) else { return }
        let body = BotSoul.normalized(text)
        let document: String
        if body.hasPrefix("# ") {
            document = body + "\n"
        } else {
            let heading = Self.readText(at: url)?
                .components(separatedBy: "\n")
                .first(where: { $0.hasPrefix("# ") }) ?? "# \(botID.displayName)"
            document = "\(heading)\n\n\(body)\n"
        }
        Self.writeText(document, to: url)
        self.recordSoul(document, for: botID)
    }


    func soulDescription(_ botID: AIBotID = .butler) -> String? {
        self.soul(botID).flatMap(BotSoul.description)
    }


    /// Re-reads `MEMORY.md` and re-indexes it into SQLite; seeds the file when it does not exist yet.
    ///
    /// Only butler's file is seeded from SQLite: every other bot starts from the plain seed document, because
    /// its facts never enter the shared index (`applyFacts` keeps that table butler-only).
    func reloadBotMemory(_ botID: AIBotID) {
        guard let url = self.memoryURL(botID) else { return }
        guard let text = Self.readText(at: url) else {
            let seeded = botID == .butler ? self.seedMemoryDocument() : BotMemoryLines.seedDocument
            Self.writeText(seeded, to: url)
            self.record(seeded, for: botID, url: url)
            self.applyFacts(BotMemoryLines.parseFacts(seeded), for: botID)
            return
        }
        self.record(text, for: botID, url: url)
        self.applyFacts(BotMemoryLines.parseFacts(text), for: botID)
    }


    /// Writes `MEMORY.md` from its seed when the bot has none yet.
    private func ensureMemoryDocument(_ botID: AIBotID) {
        guard let url = self.memoryURL(botID), Self.readText(at: url) == nil else { return }
        self.reloadBotMemory(botID)
    }


    /// Re-indexes only when `MEMORY.md` changed on disk since the last read, so hand edits land automatically.
    func refreshBotMemoryIfChanged(_ botID: AIBotID) {
        guard let url = self.memoryURL(botID) else { return }
        guard Self.modificationDate(of: url) != self.memoryModifiedAt[botID.rawValue] else { return }
        self.reloadBotMemory(botID)
    }


    /// The `MEMORY.md` lines a session loads, with a note about what stays on disk.
    func memoryPrompt(_ botID: AIBotID = .butler) -> String? {
        guard let url = self.memoryURL(botID) else { return nil }
        self.ensureMemoryDocument(botID)
        self.refreshBotMemoryIfChanged(botID)
        guard let text = Self.readText(at: url) else { return nil }
        let loaded = BotMemoryLines.loadedLines(text)
        guard !loaded.lines.isEmpty else { return nil }
        var prompt = loaded.lines.joined(separator: "\n")
        if loaded.omitted > 0 {
            prompt += "\n\n\(loaded.omitted) more lines stay in MEMORY.md."
        }
        return prompt
    }


    /// Adds one fact line; the app stamps where it came from after `" · from: "`.
    @discardableResult
    func addFact(_ text: String, for botID: AIBotID = .butler, author: String? = nil, date: Date = Date()) -> Bool {
        self.mutate(botID, author: author ?? "owner") { current in
            let added = BotMemoryLines.add(fact: text, date: BotMemoryLines.date(date), to: current)
            guard added != current else { return nil }
            return BotMemoryLines.tag(before: current, after: added, label: author)
        }
    }


    /// Removes the line stating `fact`: the app-mediated way a fact leaves the record.
    @discardableResult
    func forgetFact(_ fact: String, for botID: AIBotID = .butler, author: String = "owner") -> Bool {
        self.mutate(botID, author: author) { current in
            let dropped = BotMemoryLines.drop(fact: fact, from: current)
            return dropped.dropped > 0 ? dropped.text : nil
        }
    }


    /// Restores the facts a write lost against the record.
    @discardableResult
    func putBackLostFacts(for botID: AIBotID = .butler) -> Bool {
        guard let record = self.recordedMemory[botID.rawValue] else { return false }
        return self.mutate(botID, author: "put-back") { current in
            let lost = BotMemoryLines.change(before: current, after: record).added
            guard !lost.isEmpty else { return nil }
            return BotMemoryLines.apply(BotMemoryLines.Change(added: lost, removed: []), to: current)
        }
    }


    /// Restores `MEMORY.md` to the text before the latest recorded change.
    @discardableResult
    func undoLastMemoryChange(for botID: AIBotID = .butler) -> Bool {
        guard let row = self.database.latestBotMemoryHistory(botID: botID.rawValue) else { return false }
        let restored = self.mutate(botID, author: "undo") { current in
            current == row.afterText ? row.beforeText : nil
        }
        if restored { self.database.markBotMemoryHistoryUndone(id: row.id) }
        return restored
    }


    /// Merges the duplicate fact lines of `MEMORY.md` away as one recorded step, so the history list can undo it.
    @discardableResult
    func tidyBotMemory(for botID: AIBotID = .butler) -> Bool {
        self.mutate(botID, author: BotMemoryTidy.author, recordsUnchangedFacts: true) { current in
            BotMemoryTidy.tidied(current)
        }
    }


    /// The bot's memory changes as a history list draws them; empty when nothing was ever recorded for it.
    func memoryHistoryRows(for botID: AIBotID = .butler, limit: Int = 50) -> [BotMemoryHistory.Row] {
        let history = self.database.botMemoryHistory(botID: botID.rawValue, limit: limit)
        guard !history.isEmpty else { return [] }
        let current = self.memoryURL(botID).flatMap { Self.readText(at: $0) }
        return BotMemoryHistory.rows(history, currentText: current)
    }


    // MARK: - Portable Interest Collections

    func addOrUpdateStock(_ stock: WatchlistStockRecord) {
        self.database.upsertWatchlistStock(stock)
        self.reloadStocks()
    }


    func removeStock(instrumentIDOrSymbol: String) {
        self.database.deleteWatchlistStock(instrumentIDOrSymbol: instrumentIDOrSymbol)
        self.reloadStocks()
    }


    func addOrUpdateFeed(
        title: String,
        siteURL: String,
        feedURL: String = "",
        category: String = "",
        author: String = "",
        notes: String = "",
        addedBy: String = "user"
    ) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSite = Self.normalizedURLString(siteURL)
        guard !cleanTitle.isEmpty || !cleanSite.isEmpty else { return }
        let id = "feed:\((cleanSite.isEmpty ? cleanTitle : cleanSite).lowercased())"
        let record = FollowedFeedRecord(
            id: id,
            title: cleanTitle.isEmpty ? cleanSite : cleanTitle,
            siteURL: cleanSite,
            feedURL: feedURL.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category.trimmingCharacters(in: .whitespacesAndNewlines),
            author: author.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            isPinned: false,
            addedBy: addedBy,
            createdAt: Date(),
            updatedAt: Date()
        )
        self.database.upsertFollowedFeed(record)
        self.reloadFeeds()
    }


    func removeFeed(id: String) {
        self.database.deleteFollowedFeed(id: id)
        self.reloadFeeds()
    }


    func addOrUpdateCreator(
        platform: String = "x",
        handle: String,
        displayName: String = "",
        focusTags: String = "",
        whyFollowing: String = "",
        addedBy: String = "user"
    ) {
        let rawHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHandle = rawHandle.hasPrefix("@") ? rawHandle : "@\(rawHandle)"
        guard cleanHandle.count > 1 else { return }
        let slug = String(cleanHandle.dropFirst()).lowercased()
        let profileURL = platform.lowercased() == "x" ? "https://x.com/\(slug)" : ""
        let id = "\(platform.lowercased()):\(slug)"
        let record = FollowedCreatorRecord(
            id: id,
            platform: platform.lowercased(),
            handle: cleanHandle,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? cleanHandle : displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            profileURL: profileURL,
            avatarURL: "",
            focusTags: focusTags.trimmingCharacters(in: .whitespacesAndNewlines),
            whyFollowing: whyFollowing.trimmingCharacters(in: .whitespacesAndNewlines),
            isPinned: false,
            addedBy: addedBy,
            createdAt: Date(),
            updatedAt: Date()
        )
        self.database.upsertFollowedCreator(record)
        self.reloadCreators()
    }


    func removeCreator(id: String) {
        self.database.deleteFollowedCreator(id: id)
        self.reloadCreators()
    }


    func removePodcast(id: String) {
        self.database.deleteStoredPodcast(id: id)
        self.reloadPodcasts()
    }


    // MARK: - Compiled Prompt Context

    /// Renders the memory a session loads plus a compact asset summary, injected into bot prompts and `SYSTEM.md`.
    func compiledKYCContext(maxMemories: Int = 16, botID: AIBotID = .butler) -> String {
        var sections: [String] = []

        if let memory = self.memoryPrompt(botID) {
            sections.append(memory)
        } else {
            let activeMemories = Array(self.memories.prefix(maxMemories))
            if !activeMemories.isEmpty {
                var lines: [String] = ["## 用户的习惯与偏好"]
                for dim in KYCDimension.allCases {
                    let dimMemories = activeMemories.filter { $0.dimension == dim }
                    guard !dimMemories.isEmpty else { continue }
                    let joined = dimMemories.map { mem -> String in
                        mem.detail.isEmpty ? mem.title : "\(mem.title)（\(mem.detail)）"
                    }.joined(separator: "；")
                    lines.append("- [\(dim.label)] \(joined)")
                }
                sections.append(lines.joined(separator: "\n"))
            }
        }

        var assetLines: [String] = []
        if !self.stocks.isEmpty {
            let names = self.stocks.prefix(8).map { "\($0.name)(\($0.symbol))" }.joined(separator: "、")
            assetLines.append("- 自选股票：\(names)")
        }
        if !self.feeds.isEmpty {
            let names = self.feeds.prefix(6).map(\.title).joined(separator: "、")
            assetLines.append("- 关注博客/信源：\(names)")
        }
        if !self.creators.isEmpty {
            let names = self.creators.prefix(8).map { $0.displayName == $0.handle ? $0.handle : "\($0.displayName)(\($0.handle))" }.joined(separator: "、")
            assetLines.append("- X 关注：\(names)")
        }
        if !self.podcasts.isEmpty {
            let saved = self.podcasts.filter(\.isSaved).prefix(4).map(\.title).joined(separator: "、")
            if !saved.isEmpty {
                assetLines.append("- 收藏播客：\(saved)")
            }
        }
        if !assetLines.isEmpty {
            sections.append("## 用户的关注内容\n" + assetLines.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n")
    }


    // MARK: - Document plumbing

    /// Applies `transform` to `MEMORY.md` as it is now, as one step and one history row.
    ///
    /// A write that adds or removes no fact by its words (`recordsUnchangedFacts`) still gets its row, so the
    /// step stays undoable in the history list.
    @discardableResult
    private func mutate(_ botID: AIBotID, author: String, recordsUnchangedFacts: Bool = false, _ transform: (String) -> String?) -> Bool {
        guard let url = self.memoryURL(botID) else { return false }
        for _ in 0..<3 {
            let current = Self.readText(at: url) ?? BotMemoryLines.seedDocument
            guard let next = transform(current), next != current else { return false }
            guard Self.readText(at: url) ?? BotMemoryLines.seedDocument == current else { continue }
            Self.writeText(next, to: url)
            self.record(next, for: botID, url: url)
            let change = BotMemoryLines.change(before: current, after: next)
            if !change.isEmpty || recordsUnchangedFacts {
                self.database.appendBotMemoryHistory(
                    botID: botID.rawValue,
                    author: author,
                    beforeText: current,
                    afterText: next,
                    addedCount: change.added.count,
                    removedCount: change.removed.count
                )
            }
            self.applyFacts(BotMemoryLines.parseFacts(next), for: botID)
            return true
        }
        return false
    }


    private func record(_ text: String, for botID: AIBotID, url: URL) {
        self.recordedMemory[botID.rawValue] = text
        self.memoryModifiedAt[botID.rawValue] = Self.modificationDate(of: url)
    }


    /// The `SOUL.md` text the app itself last wrote for `botID`, or `nil` when it never wrote one.
    private func recordedSoul(for botID: AIBotID) -> String? {
        let raw = self.database.string(forKey: CotLocalDatabase.ConfigKey.botSoulSnapshotPrefix + botID.rawValue)
        return raw.isEmpty ? nil : raw
    }


    private func recordSoul(_ text: String, for botID: AIBotID) {
        self.database.set(
            BotSoul.normalized(text),
            forKey: CotLocalDatabase.ConfigKey.botSoulSnapshotPrefix + botID.rawValue
        )
    }


    /// Re-indexes the file's facts into SQLite, matching rows by their words so keys and metadata survive.
    private func applyFacts(_ facts: [BotMemoryLines.Fact], for botID: AIBotID) {
        guard botID == .butler else { return }
        let existing = self.database.fetchKYCMemories()
        let fileKeys = Set(facts.map { BotMemoryLines.factKey($0.text) })
        for fact in facts {
            let key = BotMemoryLines.factKey(fact.text)
            let prior = existing.first { Self.rowFactKey($0) == key }
            self.database.upsertKYCMemory(
                dimension: prior?.dimension ?? .cognition,
                factKey: prior?.factKey ?? key,
                title: prior?.title ?? fact.text,
                detail: prior?.detail ?? "",
                confidence: prior?.confidence ?? 0.9,
                source: prior?.source ?? (fact.source ?? "memory_file"),
                evidenceRef: prior?.evidenceRef,
                isPinned: prior?.isPinned,
                actorBot: "Butler"
            )
        }
        for record in existing where !fileKeys.contains(Self.rowFactKey(record)) {
            self.database.deleteKYCMemory(idOrKey: record.id)
        }
        self.reloadMemoriesAndJournal()
    }


    private static func applyingFact(
        _ next: String,
        prior: UserKYCMemoryRecord?,
        source: String,
        to text: String
    ) -> String {
        if let prior {
            let priorKey = Self.rowFactKey(prior)
            if let target = BotMemoryLines.parseFacts(text).first(where: { BotMemoryLines.factKey($0.text) == priorKey }) {
                let edited = BotMemoryLines.edit(fact: target, nextText: next, in: text)
                return edited == text ? text : BotMemoryLines.tag(before: text, after: edited, label: source)
            }
        }
        let added = BotMemoryLines.add(fact: next, date: BotMemoryLines.date(Date()), to: text)
        return added == text ? text : BotMemoryLines.tag(before: text, after: added, label: source)
    }


    private func seedSoulDocument(_ botID: AIBotID) -> String {
        let persona = self.legacyPersona(botID)
        guard !persona.isEmpty else { return BotSoul.starter(name: botID.displayName) }
        return "# \(botID.displayName)\n\n\(persona)\n"
    }


    private func legacyPersona(_ botID: AIBotID) -> String {
        let global = self.database.aiPersona.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let botStore = self.botStore ?? (self.database === CotLocalDatabase.shared ? AIBotStore.shared : nil) else {
            return global
        }
        let custom = botStore.config(for: botID).customPersona.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? global : custom
    }


    private func seedMemoryDocument() -> String {
        guard !self.memories.isEmpty else { return BotMemoryLines.seedDocument }
        var lines = ["# Memory", "", BotMemoryLines.seedIntro, ""]
        for record in self.memories.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let text = Self.factText(title: record.title, detail: record.detail)
            guard !text.isEmpty else { continue }
            lines.append(BotMemoryLines.factLine(
                prefix: "- ",
                date: BotMemoryLines.date(record.updatedAt),
                text: text,
                source: record.source
            ))
        }
        return lines.joined(separator: "\n") + "\n"
    }


    private static func factText(title: String, detail: String) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanDetail.isEmpty ? cleanTitle : "\(cleanTitle)：\(cleanDetail)"
    }


    private static func rowFactKey(_ record: UserKYCMemoryRecord) -> String {
        BotMemoryLines.factKey(self.factText(title: record.title, detail: record.detail))
    }


    private func scheduleWorkspaceSyncIfNeeded() {
        if self.database === CotLocalDatabase.shared {
            PiKernelManager.shared.scheduleWorkspaceSync()
        }
    }


    private static func readText(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)?.replacingOccurrences(of: "\r\n", with: "\n")
    }


    private static func writeText(_ text: String, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url, options: .atomic)
    }


    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }


    private static func normalizedURLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        return "https://\(trimmed)"
    }
}


// MARK: - Nightly tidy-up

/// Runs the conservative `MEMORY.md` tidy-up once a night while the app is idle; every change it makes is a
/// recorded step the memory history list can undo.
@MainActor @Observable
final class BotMemoryTidyService {

    static let shared = BotMemoryTidyService()

    private let database: CotLocalDatabase
    private let memoryStore: CotMemoryStore
    private let butler: CotButlerManager
    private let busyOverride: (@MainActor () -> Bool)?
    private let nowProvider: () -> Date
    @ObservationIgnored private var schedulerTask: Task<Void, Never>?

    private static let pollInterval: Duration = .seconds(900)


    init(
        database: CotLocalDatabase = .shared,
        memoryStore: CotMemoryStore = .shared,
        butler: CotButlerManager = .shared,
        busy: (@MainActor () -> Bool)? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.database = database
        self.memoryStore = memoryStore
        self.butler = butler
        self.busyOverride = busy
        self.nowProvider = now
    }


    isolated deinit {
        self.schedulerTask?.cancel()
    }


    /// Whether the nightly tidy-up may run at all; on unless the owner turns it off.
    var isEnabled: Bool {
        get {
            let raw = self.database
                .string(forKey: CotLocalDatabase.ConfigKey.memoryTidyUpEnabled, default: "true")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return raw != "false" && raw != "0"
        }
        set {
            self.database.set(newValue, forKey: CotLocalDatabase.ConfigKey.memoryTidyUpEnabled)
        }
    }


    /// The calibrated quiet window; the shipped 15 minutes unless the owner adopted another one.
    var quietInterval: TimeInterval {
        PolicyKnob.double(
            raw: self.database.string(forKey: CotLocalDatabase.ConfigKey.memoryTidyUpQuietInterval),
            fallback: BotMemoryTidyPlanner.quietInterval,
            range: BotMemoryTidyPlanner.quietIntervalRange
        )
    }


    func startBackgroundScheduler() {
        guard !CotLocalDatabase.isRunningUnitTests else { return }
        guard self.schedulerTask == nil else { return }

        self.schedulerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled, let self else { break }
                _ = self.runIfDue(now: self.nowProvider())
            }
        }
    }


    func stop() {
        self.schedulerTask?.cancel()
        self.schedulerTask = nil
    }


    /// Tidies every bot that has a `MEMORY.md` once the night window, the switch and the app's idleness allow it.
    @discardableResult
    func runIfDue(now: Date = Date()) -> [AIBotID] {
        let calendar = Calendar.current
        let base = BotMemoryTidyPlanner.Signals(
            isEnabled: self.isEnabled,
            hasNewConversation: self.hasNewConversation(now: now, calendar: calendar),
            isBusy: self.isBusy,
            lastRunDayKey: self.lastRunDayKey,
            memoryModifiedAt: nil
        )
        guard BotMemoryTidyPlanner.shouldRun(now: now, signals: base, calendar: calendar, quietInterval: self.quietInterval) else { return [] }

        var tidied: [AIBotID] = []
        for botID in AIBotID.allCases {
            // No `MEMORY.md`, or one this fresh: nothing to tidy yet.
            guard let url = self.memoryStore.memoryURL(botID),
                  let modifiedAt = Self.modificationDate(of: url)
            else { continue }

            var signals = base
            signals.memoryModifiedAt = modifiedAt
            guard BotMemoryTidyPlanner.shouldRun(
                now: now,
                signals: signals,
                calendar: calendar,
                quietInterval: self.quietInterval
            ) else { continue }
            if self.memoryStore.tidyBotMemory(for: botID) { tidied.append(botID) }
        }

        if !tidied.isEmpty {
            let dayKey = BotMemoryTidyPlanner.dayKey(for: now, calendar: calendar)
            self.database.set(dayKey, forKey: CotLocalDatabase.ConfigKey.memoryTidyUpLastDayKey)
        }
        return tidied
    }


    /// A turn in flight, or a Needs-you question still waiting for an answer.
    private var isBusy: Bool {
        if let busyOverride { return busyOverride() }
        return self.butler.isStreaming || self.butler.needsYouStates.values.contains { $0.status == "pending" }
    }


    private var lastRunDayKey: String? {
        let saved = self.database.string(forKey: CotLocalDatabase.ConfigKey.memoryTidyUpLastDayKey)
        return saved.isEmpty ? nil : saved
    }


    /// Whether a conversation was archived since the day of the last tidy-up; since today when it never ran.
    private func hasNewConversation(now: Date, calendar: Calendar) -> Bool {
        let startOfToday = calendar.startOfDay(for: now)
        let cutoff = self.lastRunDayKey.flatMap { Self.dayStart(ofKey: $0, calendar: calendar) } ?? startOfToday
        return self.database.fetchAIConversationLogs(limit: 200).contains { $0.createdAt >= cutoff }
    }


    private static func dayStart(ofKey key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2])
        else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }


    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
