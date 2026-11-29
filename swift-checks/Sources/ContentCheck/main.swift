// Decode every content file through the app's own Codable types.
//
// This is the one check scripts/drill_ratchets.py cannot make. That mirror
// reads the JSON with Python and re-implements the assertions, so it can only
// ever confirm that the DATA looks right; it knows nothing about the contract
// between the data and the Swift types that have to decode it. A renamed key,
// a field that went from String to Int, a non-optional property missing from
// one record out of 2,859 -- none of that shows up in Python and all of it
// crashes the app at launch.
//
// The real suite would catch it, and the real suite needs Xcode. These models
// import only Foundation, so they compile and run here.
import Foundation

let root = "/home/user/CFA/CFAL3/Resources"
var failures = 0
var checked = 0

func data(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: "\(root)/\(name)"))
}

/// Decode one file and report. The error is printed in full, because a
/// DecodingError says exactly which key in which record broke.
func check<T: Decodable>(_ name: String, _ type: T.Type,
                         _ describe: ((T) -> String)? = nil) {
    checked += 1
    do {
        let decoded = try JSONDecoder().decode(type, from: try data(name))
        let extra = describe?(decoded) ?? ""
        print("  ok    \(name.padding(toLength: 34, withPad: " ", startingAt: 0)) \(extra)")
    } catch {
        failures += 1
        print("  FAIL  \(name)")
        print("        \(error)")
    }
}

print("decoding every content file through the app's own types\n")

check("question_bank.json", QuestionBank.self) { bank in
    let qs = bank.topics.flatMap { $0.cases }.flatMap { $0.questions }
    let mc = qs.filter { $0.type == .mc }.count
    let essay = qs.filter { $0.type == .essay }.count
    let marks = qs.compactMap { $0.points }.reduce(0, +)
    return "\(bank.topics.count) topics, \(qs.count) questions (\(mc) mc, \(essay) essay), \(marks) essay marks"
}

check("los_master.json", LOSMaster.self) { m in
    "\(m.losFlat.count) LOS, \(m.areas.count) areas"
}
check("topics.json", [TopicSummary].self) { "\($0.count) topics" }
check("reading_notes.json", ReadingNotesBundle.self) { "\($0.readings.count) readings" }
check("flashcards.json", FlashcardBundle.self) { "\($0.cards.count) cards" }
check("command_words.json", CommandWordBundle.self) { "\($0.words.count) words" }
check("content_targets.json", ContentTargets.self) { "\($0.areas.count) areas" }
check("cycle_map.json", CycleMap.self) { "\($0.phases.count) phases" }
check("instrument_playbook.json", InstrumentPlaybook.self) { "\($0.instruments.count) instruments" }
check("mm_review.json", MMReviewBundle.self) { "\($0.books.count) books" }

// The drills are 36 files and the whole point of today's work, so each one is
// decoded separately: a failure names the file rather than the first of 36.
print("")
let fm = FileManager.default
let drillFiles = ((try? fm.contentsOfDirectory(atPath: root)) ?? [])
    .filter { $0.hasPrefix("los_drills_r") && $0.hasSuffix(".json") }
    .sorted { a, b in
        func num(_ s: String) -> Int {
            Int(s.dropFirst("los_drills_r".count).prefix(while: \.isNumber)) ?? 0
        }
        return num(a) < num(b)
    }

var totalDrills = 0
var keyTally: [String: Int] = [:]
var drillFailures = 0
for file in drillFiles {
    checked += 1
    do {
        let bundle = try JSONDecoder().decode(LOSDrillBundle.self, from: try data(file))
        let qs = bundle.drills.flatMap { $0.questions }
        totalDrills += qs.count
        for q in qs { if let c = q.correct { keyTally[c, default: 0] += 1 } }
    } catch {
        failures += 1
        drillFailures += 1
        print("  FAIL  \(file)")
        print("        \(error)")
    }
}
print("  ok    \(drillFiles.count) drill files decoded "
      + "(\(drillFailures) failed), \(totalDrills) drills, keys \(keyTally.sorted { $0.key < $1.key })")

// Decoding is not the whole contract. A DrillQuestion decodes with options nil,
// but a drill with no options cannot be shown to anyone, so the invariants the
// app relies on are asserted too.
print("\nchecking the invariants the app relies on")
var structural = 0
for file in drillFiles {
    guard let bundle = try? JSONDecoder().decode(LOSDrillBundle.self, from: try! data(file)) else { continue }
    for group in bundle.drills {
        for q in group.questions {
            guard let opts = q.options, let correct = q.correct else {
                print("  FAIL  \(q.id): options or correct is nil"); structural += 1; continue
            }
            if opts.count != 3 {
                print("  FAIL  \(q.id): \(opts.count) options"); structural += 1
            }
            if opts[correct] == nil {
                print("  FAIL  \(q.id): correct \(correct) is not among the options"); structural += 1
            }
            if q.rationales?.count != 3 {
                print("  FAIL  \(q.id): \(q.rationales?.count ?? 0) rationales"); structural += 1
            }
        }
    }
}
failures += structural
print(structural == 0
      ? "  ok    every drill has 3 options, 3 rationales, and a key among its options"
      : "  \(structural) structural failure(s)")

print("\n\(checked) file(s) checked, \(failures) failure(s)")

// --- the ratchets, with the suite's own patterns -------------------------
var items: [DrillItem] = []
var groupKeys: [[String]] = []
for file in drillFiles {
    guard let bundle = try? JSONDecoder().decode(LOSDrillBundle.self, from: try! data(file))
    else { continue }
    for group in bundle.drills {
        var ks: [String] = []
        for q in group.questions {
            guard let options = q.options, options.count == 3,
                  let correct = q.correct, options[correct] != nil else { continue }
            items.append(DrillItem(id: q.id, stem: q.stem, options: options, correct: correct))
            ks.append(correct)
        }
        if !ks.isEmpty { groupKeys.append(ks) }
    }
}
print("\n\(items.count) drills in \(groupKeys.count) LOS groups")
let ratchetsPassed = try Ratchets.run(items: items, groupKeys: groupKeys)
print("\nratchets: \(ratchetsPassed ? "all assertions pass" : "FAILURES ABOVE")")
exit((failures == 0 && ratchetsPassed) ? 0 : 1)
