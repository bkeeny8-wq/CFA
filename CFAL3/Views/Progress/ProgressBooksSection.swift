import SwiftUI

/// "By book": one aligned table. A row per book; tap it for its readings, tap
/// a reading for its LOS.
///
/// Columns: accuracy against the target, the change over four weeks,
/// questions answered (all sources), questions left in this app's bank, the
/// LOS squares, and a drill. Reading names get two lines instead of being cut
/// off, and the old "n= · App · x/y in app" subtext is gone: each of those
/// numbers has its own column.
struct ProgressBooksSection: View {
    let books: [BookProgressRow]
    let attemptedIDs: Set<String>

    @Environment(ContentLoader.self) private var content
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Environment(TabRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var expandedBooks: Set<String> = []
    @State private var expandedReading: String?
    @State private var weakestFirst = false

    private var regular: Bool { horizontalSizeClass == .regular }

    // Column widths on iPad. The LOS column takes what is left.
    private let nameWidth: CGFloat = 280
    private let accuracyWidth: CGFloat = 170
    private let changeWidth: CGFloat = 64
    private let countWidth: CGFloat = 48
    private let leftWidth: CGFloat = 60
    private let actionWidth: CGFloat = 96

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 12)
            if regular {
                columnHeader
                Divider()
            }
            ForEach(sortedBooks) { book in
                bookRow(book)
                if expandedBooks.contains(book.areaID) {
                    ForEach(sortedReadings(book)) { reading in
                        readingRow(reading)
                        if expandedReading == reading.readingID {
                            losList(reading)
                        }
                    }
                }
                Divider()
            }
            Text("4-wk is the change in accuracy since four weeks ago. Left counts unanswered questions in this app's bank.")
                .font(.caption)
                .foregroundStyle(Theme.dust)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.books")
    }

    // MARK: Header

    private var header: some View {
        let title = Text("By book")
            .font(.title3.weight(.bold))
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("progress.losCoverage")
        let sort = Picker("Sort", selection: $weakestFirst) {
            Text("Exam order").tag(false)
            Text("Weakest first").tag(true)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        return Group {
            if regular {
                HStack(alignment: .center, spacing: 16) {
                    title
                    legend
                    Spacer()
                    sort
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    title
                    legend
                    sort
                }
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            legendItem(fill: Theme.pine, label: "\(Formatting.percent(ReadinessStats.target))+")
            legendItem(fill: Theme.copper, label: "Under \(Formatting.percent(ReadinessStats.target))")
            legendItem(fill: nil, label: "Not tried")
        }
        .font(.caption)
        .foregroundStyle(Theme.dust)
        .accessibilityElement(children: .combine)
    }

    private func legendItem(fill: Color?, label: String) -> some View {
        HStack(spacing: 5) {
            square(fill)
            Text(label)
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 12) {
            Text("Book / reading").frame(width: nameWidth, alignment: .leading)
            Text("Accuracy").frame(width: accuracyWidth, alignment: .leading)
            Text("4-wk").frame(width: changeWidth, alignment: .leading)
            Text("Qs").frame(width: countWidth, alignment: .trailing)
            Text("Left").frame(width: leftWidth, alignment: .trailing)
            Text("LOS").frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: actionWidth, height: 1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Theme.dust)
        .textCase(.uppercase)
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }

    // MARK: Sorting

    private var sortedBooks: [BookProgressRow] {
        guard weakestFirst else { return books }
        return books.sorted { Self.weaker($0.rate, $1.rate, $0.areaID, $1.areaID) }
    }

    private func sortedReadings(_ book: BookProgressRow) -> [ReadingProgressRow] {
        guard weakestFirst else { return book.readings }
        return book.readings.sorted { Self.weaker($0.rate, $1.rate, $0.readingID, $1.readingID) }
    }

    /// Lowest rate first; unscored rows last.
    private static func weaker(_ l: Double?, _ r: Double?, _ lid: String, _ rid: String) -> Bool {
        switch (l, r) {
        case let (l?, r?) where l != r: return l < r
        case (.some, .none): return true
        case (.none, .some): return false
        default: return lid < rid
        }
    }

    // MARK: Book rows

    private func bookRow(_ book: BookProgressRow) -> some View {
        let open = expandedBooks.contains(book.areaID)
        let name = ProgressDisplay.shortName(book.areaID, fallback: book.name)
        let untouched = book.readings.map(\.untouchedLOS).reduce(0, +)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if open { expandedBooks.remove(book.areaID) } else { expandedBooks.insert(book.areaID) }
            }
        } label: {
            Group {
                if regular {
                    HStack(spacing: 12) {
                        HStack(spacing: 10) {
                            chevron(open)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(2)
                                if let weight = ProgressDisplay.examWeights[book.areaID] {
                                    Text("\(weight) of the exam")
                                        .font(.caption)
                                        .foregroundStyle(Theme.dust)
                                }
                            }
                        }
                        .frame(width: nameWidth, alignment: .leading)
                        accuracy(book.rate, bold: true)
                            .frame(width: accuracyWidth)
                        change(book.change)
                            .frame(width: changeWidth, alignment: .leading)
                        count(book.mcAttempted, low: book.rate != nil && book.isLowSample)
                            .frame(width: countWidth, alignment: .trailing)
                        Text(max(0, book.total - book.covered).formatted())
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.dust)
                            .frame(width: leftWidth, alignment: .trailing)
                        Text(untouched > 0 ? "\(untouched) untouched" : "")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.copper)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: actionWidth, height: 1)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            chevron(open)
                            Text(name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                            Text(ProgressDisplay.examWeights[book.areaID] ?? "")
                                .font(.caption2)
                                .foregroundStyle(Theme.dust)
                            Spacer()
                            change(book.change)
                        }
                        accuracy(book.rate, bold: true)
                        Text("\(book.mcAttempted.formatted()) Q · \(max(0, book.total - book.covered).formatted()) left in app")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.dust)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(open ? Theme.sage.opacity(0.6) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(
            name, rate: book.rate, change: book.change, n: book.mcAttempted,
            left: max(0, book.total - book.covered)
        ))
        .accessibilityHint(open ? "Hides readings" : "Shows readings")
        .accessibilityIdentifier("progress.book.\(book.areaID)")
    }

    // MARK: Reading rows

    private func readingRow(_ reading: ReadingProgressRow) -> some View {
        let open = expandedReading == reading.readingID
        let ids = ProgressDrill.readingIDs(reading.readingID, content: content)
        let needsWork = (reading.rate.map { $0 < ReadinessStats.target } ?? false) || reading.untouchedLOS > 0
        let toggle = {
            withAnimation(.easeInOut(duration: 0.2)) {
                expandedReading = open ? nil : reading.readingID
            }
        }
        return Group {
            if regular {
                HStack(spacing: 12) {
                    Button(action: toggle) {
                        HStack(spacing: 12) {
                            HStack(alignment: .top, spacing: 8) {
                                chevron(open)
                                    .padding(.top, 3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(reading.name)
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if !reading.sources.isEmpty {
                                        Text(sourceText(reading.sources))
                                            .font(.caption2)
                                            .foregroundStyle(Theme.dust)
                                    }
                                }
                            }
                            .padding(.leading, 22)
                            .frame(width: nameWidth, alignment: .leading)
                            accuracy(reading.rate, bold: false)
                                .frame(width: accuracyWidth)
                            change(reading.change)
                                .frame(width: changeWidth, alignment: .leading)
                            count(reading.mcAttempted, low: reading.rate != nil && reading.isLowSample)
                                .frame(width: countWidth, alignment: .trailing)
                            Text(max(0, reading.total - reading.covered).formatted())
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.dust)
                                .frame(width: leftWidth, alignment: .trailing)
                            losSquares(reading.items)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spokenSummary(
                        reading.name, rate: reading.rate, change: reading.change,
                        n: reading.mcAttempted, left: max(0, reading.total - reading.covered),
                        untouched: reading.untouchedLOS
                    ))
                    .accessibilityHint(open ? "Hides LOS" : "Shows LOS")
                    drillButton(reading, ids: ids, needsWork: needsWork)
                        .frame(width: actionWidth, alignment: .trailing)
                }
            } else {
                HStack(spacing: 10) {
                    Button(action: toggle) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(reading.name)
                                .font(.subheadline)
                                .foregroundStyle(Theme.ink)
                                .lineLimit(2)
                            HStack(spacing: 8) {
                                Text(reading.rate.map(Formatting.percent) ?? "—")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(ProgressStyle.color(for: reading.rate))
                                change(reading.change)
                                Text("\(reading.mcAttempted) Q · \(max(0, reading.total - reading.covered)) left")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Theme.dust)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    drillButton(reading, ids: ids, needsWork: needsWork)
                }
                .padding(.leading, 16)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(open ? Theme.sage : Color.clear)
        .accessibilityIdentifier("progress.reading.\(reading.readingID)")
    }

    /// "Drill" stands out where the reading is under target or has LOS never
    /// tried; everywhere else a quieter "Practice" starts the same set.
    @ViewBuilder
    private func drillButton(_ reading: ReadingProgressRow, ids: [String], needsWork: Bool) -> some View {
        let start = {
            router.startQuestions(
                sessionCoordinator,
                ids: ProgressDrill.session(ids, attempted: attemptedIDs),
                mode: .losDrill,
                description: "Reading · \(reading.name)"
            )
        }
        if needsWork {
            Button("Drill", action: start)
                .buttonStyle(.borderedProminent)
                .tint(Theme.copper)
                .controlSize(.small)
                .disabled(ids.isEmpty)
                .accessibilityLabel("Drill \(reading.name)")
        } else {
            Button("Practice", action: start)
                .buttonStyle(.bordered)
                .tint(Theme.ink)
                .controlSize(.small)
                .disabled(ids.isEmpty)
                .accessibilityLabel("Practice \(reading.name)")
        }
    }

    // MARK: Cells

    private func chevron(_ open: Bool) -> some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.dust)
            .rotationEffect(.degrees(open ? 90 : 0))
            .frame(width: 14)
    }

    private func accuracy(_ rate: Double?, bold: Bool) -> some View {
        HStack(spacing: 8) {
            Text(rate.map(Formatting.percent) ?? "—")
                .font((bold ? Font.body : Font.subheadline).monospacedDigit().weight(bold ? .bold : .semibold))
                .foregroundStyle(ProgressStyle.color(for: rate))
                .frame(width: 44, alignment: .leading)
            ProgressStyle.accuracyBar(rate)
        }
    }

    private func change(_ delta: Double?) -> some View {
        let label = ProgressStyle.changeLabel(delta)
        return Text(label.text)
            .font(.subheadline.monospacedDigit().weight(.semibold))
            .foregroundStyle(label.color)
    }

    private func count(_ n: Int, low: Bool) -> some View {
        Text(n.formatted())
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(low ? Theme.copper : Theme.dust)
    }

    private func sourceText(_ sources: [QuestionSource]) -> String {
        sources.map(Self.shortSource).joined(separator: " + ")
    }

    private func spokenSummary(
        _ name: String, rate: Double?, change: Double?, n: Int, left: Int, untouched: Int = 0
    ) -> String {
        var parts: [String] = [name]
        if let rate {
            parts.append("\(Formatting.percent(rate)) over \(n) questions")
        } else {
            parts.append("no scores yet")
        }
        if let change {
            let points = Int(change.rounded())
            parts.append(points == 0 ? "level over four weeks" : "\(points > 0 ? "up" : "down") \(abs(points)) points over four weeks")
        }
        parts.append("\(left) left in the app")
        if untouched > 0 { parts.append("\(untouched) LOS not tried") }
        return parts.joined(separator: ", ")
    }

    static func shortSource(_ source: QuestionSource) -> String {
        switch source {
        case .app: return "App"
        case .mm: return "MM"
        case .cfai: return "CFAI"
        case .eoc: return "EOC"
        }
    }

    // MARK: LOS

    private func losSquares(_ items: [LOSItemCoverage]) -> some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                square(squareFill(item))
            }
        }
        .accessibilityHidden(true)
    }

    /// A filled square, or a hollow one when `fill` is nil.
    private func square(_ fill: Color?) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(fill ?? Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(fill == nil ? Theme.dust.opacity(0.7) : Color.clear, lineWidth: 1)
            )
            .frame(width: 10, height: 10)
    }

    private func squareFill(_ item: LOSItemCoverage) -> Color? {
        guard item.attempted > 0 else { return nil }
        guard let rate = item.correctRate else { return Theme.pine.opacity(0.35) }
        return ProgressStyle.color(for: rate)
    }

    private func losList(_ reading: ReadingProgressRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(reading.items) { item in
                let ids = ProgressDrill.losIDs(item.losID, content: content)
                HStack(alignment: .center, spacing: 8) {
                    square(squareFill(item))
                    Text(".\(item.letter) \(item.displayText)")
                        .font(.caption)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text(losDetail(item))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.dust)
                    Button("Drill") {
                        router.startQuestions(
                            sessionCoordinator,
                            ids: ProgressDrill.session(ids, attempted: attemptedIDs),
                            mode: .losDrill,
                            description: "LOS \(item.letter.uppercased()) · \(reading.name)"
                        )
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                    .tint(Theme.pine)
                    .disabled(ids.isEmpty)
                    .accessibilityLabel("Drill LOS \(item.letter.uppercased())")
                }
                .accessibilityElement(children: .contain)
            }
        }
        .padding(.leading, regular ? 52 : 24)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .accessibilityIdentifier("progress.los.\(reading.readingID)")
    }

    private func losDetail(_ item: LOSItemCoverage) -> String {
        guard item.questionCount > 0 else { return "no app questions" }
        let tried = "\(item.attempted)/\(item.questionCount) tried"
        guard let rate = item.correctRate else { return tried }
        return "\(tried) · \(Formatting.percent(rate))"
    }
}
