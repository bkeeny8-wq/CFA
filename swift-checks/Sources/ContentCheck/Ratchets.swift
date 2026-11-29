// The house-style ceilings, computed with the SUITE'S OWN patterns and
// helpers, in Swift, on Linux.
//
// Why this exists rather than trusting scripts/drill_ratchets.py: that mirror
// re-implements the assertions in Python, and the ratchets are regex-driven.
// Python's `re` and Foundation's NSRegularExpression are different engines,
// so "the mirror agrees" has never actually meant "the suite would pass" --
// it has meant "my Python reading of the suite agrees with my Python reading
// of the data". That gap has already cost twice today.
//
// Everything below is copied verbatim out of
// CFAL3Tests/QuestionBankIntegrityTests.swift: the same pattern strings, the
// same abbreviation-masked sentence counting, the same ASCII-only digit test,
// the same first-character-isLowercase test. Only the loader differs, because
// the suite's loader is ContentLoader and that needs SwiftData and SwiftUI.
// verify_patterns.py checks each pattern string here against the Swift source
// character for character, so a transcription slip cannot hide.
import Foundation

struct DrillItem {
    let id: String
    let stem: String
    let options: [String: String]
    let correct: String
}

enum Ratchets {
    // MARK: helpers, verbatim from the suite

    static func matches(_ pattern: String, _ text: String) throws -> Bool {
        let re = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static let abbreviation = try! NSRegularExpression(
        pattern: #"\b(?:[A-Za-z]\.){2,}|\b(?:e\.g|i\.e|vs|No|Mr|Ms|Dr|St|Inc|Co)\."#)
    static let sentenceBreak = try! NSRegularExpression(pattern: #"[.!?]\s+"#)

    static func sentenceCount(_ text: String) -> Int {
        let masked = abbreviation.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "@")
        let flattened = sentenceBreak.stringByReplacingMatches(
            in: masked, range: NSRange(masked.startIndex..., in: masked), withTemplate: "\u{1}")
        return flattened.components(separatedBy: "\u{1}")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .count
    }

    static func hasDigit(_ text: String) -> Bool {
        text.contains { $0.isASCII && $0.isNumber }
    }

    // MARK: patterns, verbatim from the suite

    static let boilerplatePattern =
        #"That specification would be used as-is"#
        + #"|That approach would be applied without further adjustment"#

    static let tailPattern =
        #"(namely\s+.+\bas a complete account of|\bas the .{2,80} reading\.?$|\bas a complete reading of |every implication that reading is usually thought to carry|[—–-]\s*as (?:that|those) [A-Za-z][\w\-]{0,30}(?:\s+[A-Za-z][\w\-]{0,30}){0,4}\.?$|\.\s+As (?:that|those) [A-Za-z][\w\-]{0,30}(?:\s+[A-Za-z][\w\-]{0,30}){0,4}\.?$|,\s+as (?:that|those) [A-Za-z][\w\-]{0,30}(?:\s+[A-Za-z][\w\-]{0,30}){0,4}\.?$)"#

    static let danglingPattern =
        #"\b(?:Example|Exhibit|Table|Figure|Section|Equation|Case)\s+\d+"#
        + #"|according to the (?:CFA Institute )?curriculum"#
        + #"|the curriculum (?:states|says|notes|identifies|warns)"#

    static let bareQualifierPattern =
        #"\b(?:most likely|least likely|closest to|best describes?"#
        + #"|best characteri[sz]ed|most appropriate|best explains?|most accurate"#
        + #"|least accurate|best supported)\s*:?\s*$"#

    static let auxiliaryPattern =
        #"\b(?:is|are|was|were|will|would|should|does|do|did|has|have"#
        + #"|had|can|could|may|might|must|be|been|being"#
        + #"|which|what|who|whose|the|if|when|using|based|given|after"#
        + #"|for|under|accord\w*|compared|relative)\b"#

    // MARK: the assertions

    static func run(items: [DrillItem], groupKeys: [[String]]) throws -> Bool {
        var failed = false
        func assert(_ ok: Bool, _ what: String) {
            if !ok { failed = true }
            print("  \(ok ? "ok  " : "FAIL") \(what)")
        }

        print("\ntestDrillStyleMatchesTheCaseBank")
        var counts: [String: Int] = [:]
        for item in items {
            if try item.options.values.contains(where: {
                try matches(boilerplatePattern, $0)
            }) { counts["boilerplate", default: 0] += 1 }
            if item.options.values.contains(where: { sentenceCount($0) > 1 }) {
                counts["multi_sentence", default: 0] += 1
            }
            if item.options.values.contains(where: { $0.contains("=") }) {
                counts["equation", default: 0] += 1
            }
            if item.options.values.contains(where: { $0.count > 120 }) {
                counts["too_long", default: 0] += 1
            }
            if Set(item.options.values.map(hasDigit)).count > 1 {
                counts["mixed_option_types", default: 0] += 1
            }
            if Set(item.options.values.compactMap { $0.first.map { $0.isLowercase } }).count > 1 {
                counts["inconsistent_case", default: 0] += 1
            }
            if try matches(danglingPattern, item.stem) {
                counts["dangling_reference", default: 0] += 1
            }
            if try matches(bareQualifierPattern, item.stem),
               try !matches(auxiliaryPattern, item.stem) {
                counts["heading_stem", default: 0] += 1
            }
        }
        // The ceiling dictionary as the suite now holds it.
        let ceiling = ["boilerplate": 0, "multi_sentence": 1, "equation": 0,
                       "too_long": 0, "mixed_option_types": 18,
                       "dangling_reference": 0, "heading_stem": 40,
                       "inconsistent_case": 9]
        for (rule, limit) in ceiling.sorted(by: { $0.key < $1.key }) {
            let found = counts[rule] ?? 0
            assert(found <= limit, "\(rule.padding(toLength: 20, withPad: " ", startingAt: 0)) \(found) <= \(limit)")
        }

        print("\ntestDrillOptionLengthDoesNotPredictTheAnswer")
        var uniqueLongest = 0, uniqueShortest = 0, distractorTails = 0
        var boilerplateDistractors = 0, boilerplateOnKeys = 0
        var loneLowercaseIsKey = 0, loneUppercaseIsKey = 0
        var keys: [String: Int] = [:]
        let boilerplate = try NSRegularExpression(pattern: boilerplatePattern,
                                                  options: [.caseInsensitive])
        let tail = try NSRegularExpression(pattern: tailPattern,
                                           options: [.caseInsensitive])
        func hit(_ re: NSRegularExpression, _ s: String) -> Bool {
            re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        for item in items {
            keys[item.correct, default: 0] += 1
            let lower = item.options.filter { $0.value.first?.isLowercase == true }
            if lower.count == 1, lower.keys.first == item.correct { loneLowercaseIsKey += 1 }
            let upper = item.options.filter { $0.value.first?.isUppercase == true }
            if upper.count == 1, upper.keys.first == item.correct { loneUppercaseIsKey += 1 }
            let keyLen = item.options[item.correct]!.count
            let others = item.options.filter { $0.key != item.correct }.map { $0.value.count }
            if keyLen > others.max()! { uniqueLongest += 1 }
            if keyLen < others.min()! { uniqueShortest += 1 }
            for (letter, text) in item.options {
                let padded = hit(boilerplate, text)
                if letter == item.correct { if padded { boilerplateOnKeys += 1 }; continue }
                if hit(tail, text) { distractorTails += 1 }
                if padded { boilerplateDistractors += 1 }
            }
        }
        let n = Double(items.count)
        let longest = Double(uniqueLongest) / n
        let shortest = Double(uniqueShortest) / n
        let middle = 1.0 - longest - shortest
        for (name, share) in [("longest", longest), ("middle", middle), ("shortest", shortest)] {
            assert(share > 0.10 && share < 0.55,
                   "\(name.padding(toLength: 9, withPad: " ", startingAt: 0)) share \(fmt(share)) in (0.10, 0.55)")
        }
        assert(boilerplateDistractors == 0, "boilerplateDistractors \(boilerplateDistractors) == 0")
        assert(distractorTails == 0, "distractorTails        \(distractorTails) == 0")
        assert(boilerplateOnKeys == 0, "boilerplateOnKeys      \(boilerplateOnKeys) == 0")
        assert(loneLowercaseIsKey == 0, "loneLowercaseIsKey     \(loneLowercaseIsKey) == 0")
        assert(loneUppercaseIsKey == 0, "loneUppercaseIsKey     \(loneUppercaseIsKey) == 0")
        assert(keys["A"] == 953, "keys[A] \(keys["A"] ?? -1) == 953")
        assert(keys["B"] == 953, "keys[B] \(keys["B"] ?? -1) == 953")
        assert(keys["C"] == 953, "keys[C] \(keys["C"] ?? -1) == 953")

        print("\ntestDrillsCannotBeAnsweredWithoutReadingThem")

        // Longest, and on a tie the earliest letter. The tie-break is the
        // whole point: `options` is a Dictionary, so a pool taken from its
        // keys arrives in a per-process order, and a comparator that sees only
        // length then picks arbitrarily among equals. Before this was a total
        // order, three runs over identical data scored "take the longest
        // option" 0.4299, 0.4358 and 0.4334 against a ceiling of 0.44.
        func byLength(_ item: DrillItem, _ pool: [String]) -> String {
            pool.sorted { a, b in
                let la = item.options[a]!.count, lb = item.options[b]!.count
                return la != lb ? la > lb : a < b
            }.first ?? item.correct
        }

        let strategies: [(String, (DrillItem) -> String)] = [
            ("take the longest option", { byLength($0, $0.options.keys.sorted()) }),
            ("take the shortest option", { i in
                i.options.keys.sorted { a, b in
                    let la = i.options[a]!.count, lb = i.options[b]!.count
                    return la != lb ? la < lb : a < b
                }.first! }),
            ("take the middle-length option", { i in
                i.options.keys.sorted { a, b in
                    let la = i.options[a]!.count, lb = i.options[b]!.count
                    return la != lb ? la > lb : a < b
                }[1] }),
            ("drop the two-sentence option, then longest", { i in
                let live = i.options.filter { sentenceCount($0.value) == 1 }.map(\.key).sorted()
                if live.count == 1 { return live[0] }
                return byLength(i, live.isEmpty ? i.options.keys.sorted() : live) }),
            ("drop the boilerplate option, then longest", { i in
                let live = i.options.filter { !hit(boilerplate, $0.value) }.map(\.key).sorted()
                if live.count == 1 { return live[0] }
                return byLength(i, live.isEmpty ? i.options.keys.sorted() : live) }),
            ("take the odd option out by type", { i in
                let num = i.options.filter { hasDigit($0.value) }.map(\.key).sorted()
                if num.count == 1 { return num[0] }
                let prose = i.options.filter { !hasDigit($0.value) }.map(\.key).sorted()
                if prose.count == 1 { return prose[0] }
                return byLength(i, i.options.keys.sorted()) }),
        ]
        var worst = (name: "", score: 0.0)
        for (name, pick) in strategies.sorted(by: { $0.0 < $1.0 }) {
            let score = Double(items.filter { pick($0) == $0.correct }.count) / n
            if score > worst.score { worst = (name, score) }
            assert(score > 0.20, "\(fmt(score))  \(name)")
        }
        assert(worst.score <= 0.44, "best \(fmt(worst.score)) <= 0.44  (\(worst.name))")

        print("\ntestDrillAnswerPositionIsNotASequence")
        let forward = ["A": "B", "B": "C", "C": "A"]
        var transitions: [String: Int] = [:]
        var pairs = 0, longestRun = 1
        for ks in groupKeys {
            var run = 1
            for (previous, next) in zip(ks, ks.dropFirst()) {
                pairs += 1
                if previous == next {
                    transitions["same", default: 0] += 1
                    run += 1
                    longestRun = max(longestRun, run)
                } else {
                    run = 1
                    transitions[forward[previous] == next ? "forward" : "backward", default: 0] += 1
                }
            }
        }
        assert(pairs > 2_000, "pairs \(pairs) > 2000")
        for (name, count) in transitions.sorted(by: { $0.key < $1.key }) {
            let share = Double(count) / Double(pairs)
            assert(share > 0.20 && share < 0.47,
                   "\(name.padding(toLength: 9, withPad: " ", startingAt: 0)) \(fmt(share)) in (0.20, 0.47)")
        }
        assert(longestRun <= 4, "longestRun \(longestRun) <= 4")

        return !failed
    }

    static func fmt(_ d: Double) -> String {
        String(format: "%.4f", d)
    }
}
