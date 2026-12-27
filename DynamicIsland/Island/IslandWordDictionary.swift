// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import CoreServices
import Foundation

struct IslandWordEntry: Sendable, Equatable {
    let british: String?
    let american: String?
    let senses: [Sense]

    struct Sense: Sendable, Equatable {
        let part: String
        let meaning: String
    }
}

/// Only consult the user's active macOS dictionaries. Dictionary Services returns
/// plain text, whose structure depends on the dictionary and its language.
actor IslandWordDictionary {
    static let shared = IslandWordDictionary()
    private typealias Sense = IslandWordEntry.Sense

    func lookup(_ word: String) -> IslandWordEntry? {
        let key = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard IslandWordSelection.validWord(key), !Task.isCancelled else { return nil }
        return read(key, followReference: true)
    }

    private func read(_ key: String, followReference: Bool) -> IslandWordEntry? {
        let query = key as NSString
        let range = CFRange(location: 0, length: query.length)
        guard let result = DCSCopyTextDefinition(nil, query, range)?.takeRetainedValue(),
              !Task.isCancelled else { return nil }
        let raw = (result as String).precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmed
        guard !raw.isEmpty else { return nil }
        // The first dictionary may index Chinese characters by pinyin ("run", "can").
        guard !raw.matches(#"^\p{Han}"#) else { return nil }
        return english(raw, key: key, followReference: followReference)
    }

    private static let parts = [
        "noun": "名词", "proper noun": "专有名词", "plural noun": "名词",
        "transitive verb": "动词", "intransitive verb": "动词", "verb": "动词",
        "auxiliary verb": "助动词", "modal verb": "情态动词", "phrasal verb": "动词短语",
        "adjective": "形容词", "adverb": "副词", "pronoun": "代词", "preposition": "介词",
        "conjunction": "连词", "exclamation": "感叹词", "interjection": "感叹词",
        "determiner": "限定词", "abbreviation": "缩写", "prefix": "前缀", "suffix": "后缀",
        "definite article": "定冠词", "indefinite article": "不定冠词", "article": "冠词",
        "numeral": "数词", "particle": "小品词"
    ]
    private static let markers = CharacterSet(charactersIn: "①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳")
    private static let englishTags = parts.keys
        .sorted().joined(separator: "|")
    private static let section = try! NSRegularExpression(pattern: #"(?:^|[A-Z]\.\s+)("# + englishTags + #")\b"#)

    private func english(_ raw: String, key: String, followReference: Bool) -> IslandWordEntry? {
        let head = raw.capture(#"^([\p{Latin}][\p{Latin}'’.-]*)"#) ?? key
        let first = raw.components(separatedBy: "|")
        var body = raw.hasPrefix(head) ? String(raw.dropFirst(head.count)).trimmed : raw
        var british: String?
        var american: String?
        if first.count >= 3 && first[1].matches(#"\b(?:BrE|AmE)\s+"#) {
            let ipa = first[1].replacingOccurrences(of: "/", with: "").trimmed
            british = ipa.capture(#"\bBrE\s+(.+?)(?:,?\s+AmE\s+|$)"#)
            american = ipa.capture(#"\bAmE\s+(.+?)(?:,?\s+BrE\s+|$)"#)
            body = body.removing(#"\|[^|]*\|"#)
        }
        body = body.removing(#"^\s*\d+\s+"#).trimmed
        guard !body.isEmpty else { return nil }
        if british == nil && american == nil && body.matches(#"^\p{Han}"#) {
            let description = body.components(separatedBy: "。")[0].trimmed.short(54)
            return .init(british: nil, american: nil,
                         senses: [.init(part: "释义", meaning: description)])
        }
        let sections = splitSections(body)
        var groups = sections.map { part, section -> [Sense] in
            var entries = [Sense]()
            for chunk in section.components(separatedBy: Self.markers) {
                if entries.count == 4 { break }
                let definition = chunk.prefix { $0 != "▸" }
                guard let meaning = chineseGloss(String(definition)) else { continue }
                entries.append(.init(part: part, meaning: meaning))
            }
            return entries
        }
        // Follow only the dictionary's explicit inflection reference, once.
        // Keep the selected form's pronunciation: "knew" is not pronounced "know".
        if followReference,
           let target = body.capture(#"^(?:[A-Z]\.\s*)?(?:(?:past tense|past participle|present participle|plural|3rd person singular present|comparative|superlative)(?:, past participle)?\s+)?→\s*([a-zA-Z'’-]+)(?=\d|\s+[A-Z]\b|$)"#),
           target.lowercased() != key.lowercased(), let base = read(target, followReference: false) {
            groups.insert(base.senses, at: 0)
        }

        // Show at least one sense from each part of speech before lengthy lists
        // of less common senses of the first one.
        var senses = [Sense]()
        for i in 0..<4 {
            for group in groups where group.indices.contains(i) {
                let item = group[i]
                if !senses.contains(where: { $0.part == item.part && $0.meaning == item.meaning }) {
                    senses.append(item)
                }
                if senses.count == 4 { break }
            }
            if senses.count == 4 { break }
        }
        if senses.isEmpty {
            // Other active dictionaries can be monolingual or use different layouts.
            let part = sections.first?.0 ?? "释义"
            let fallback = (sections.first?.1 ?? body).removing(#"^\s*\|[^|]+\|\s*"#)
                .components(separatedBy: "▸")[0].trimmed.removing(#"^=\s*|\s+\d+$"#)
            guard !fallback.isEmpty else { return nil }
            senses = [.init(part: part, meaning: fallback.short(64))]
        }
        return .init(british: british, american: american, senses: senses)
    }

    private func splitSections(_ text: String) -> [(String, String)] {
        let ns = text as NSString
        let tags = Self.section.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if tags.isEmpty { return [("释义", text)] }
        return tags.indices.map { idx in
            let tag = tags[idx]
            let start = NSMaxRange(tag.range)
            let end = idx + 1 < tags.count ? tags[idx + 1].range.location : ns.length
            let part = Self.parts[ns.substring(with: tag.range(at: 1))] ?? "释义"
            return (part, ns.substring(with: NSRange(location: start, length: end - start)).trimmed)
        }
    }

    private func chineseGloss(_ text: String) -> String? {
        let glosses = text.components(separatedBy: ";").compactMap { fragment -> String? in
            let clean = fragment.removing(#"‹[^›]+›|«[^»]+»|→.*$"#)
            return clean.capture(#"([（“「…]*\p{Han}[\p{Han}，、；/…（）“”「」·-]*)"#)
        }
        return glosses.prefix(4).joined(separator: "；").nonblank?.short(46)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonblank: String? { isEmpty ? nil : self }
    func short(_ n: Int) -> String { count <= n ? self : String(prefix(n - 1)).trimmed + "…" }
    func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
    func removing(_ pattern: String) -> String {
        replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }
    func capture(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let range = Range(match.range(at: 1), in: self) else { return nil }
        return String(self[range]).trimmed.nonblank
    }
}
