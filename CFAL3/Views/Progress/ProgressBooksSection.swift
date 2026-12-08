import SwiftUI

/// "By book": one row per book with exam weight, accuracy against the target,
/// sample size and coverage. Tap a book for its readings; tap a reading for
/// its LOS.
///
/// Replaces three views of the same data: the readiness card's book rows, the
/// Books grid (a bar with no number) and the LOS list with its inspector,
/// whose "strong / partial / weak" labels measured how much had been
/// attempted, not how well.
struct ProgressBooksSection: View {
    let books: [BookProgressRow]
    let attemptedIDs: Set<String>

    @Environment(ContentLoader.self) private var content
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Environment(TabRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var expandedBooks: Set<String> = []
    @State private var expandedReading: String?

    private var regular: Bool { horizontalSizeClass == .regular }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("By book")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("progress.losCoverage")
                Text("Accuracy pools every source. Covered and the LOS dots count this app's questions. Dots: hollow not tried, copper under \(Formatting.percent(ReadinessStats.target)), green at or above.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if regular {
                columnHeader
            }
            ForEach(books) { book in
                VStack(alignment: .leading, spacing: 0) {
                    bookRow(book)
                    if expandedBooks.contains(book.areaID) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(book.readings) { reading in
                                readingRow(reading)
                                if expandedReading == reading.readingID {
                                    losList(reading)
                                }
                            }
                        }
                        .padding(.leading, regular ? 26 : 8)
                        .padding(.bottom, 8)
                    }
                }
                if book.id != books.last?.id {
                    Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.books")
    }

    // MARK: Book rows

    private var columnHeader: some View {
        HStack(spacing: 12) {
            Text("Book").frame(maxWidth: .infinity, alignment: .leading)
            Text("Weight").frame(width: 64, alignment: .leading)
            Text("Accuracy").frame(width: 220, alignment: .leading)
            Text("Covered in app").frame(width: 170, alignment: .leading)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Theme.dust)
        .padding(.leading, 26)
    }

    private func bookRow(_ book: BookProgressRow) -> some View {
        let open = expandedBooks.contains(book.areaID)
        let name = ProgressDisplay.shortName(book.areaID, fallback: book.name)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if open { expandedBooks.remove(book.areaID) } else { expandedBooks.insert(book.areaID) }
            }
        } label: {
            Group {
                if regular {
                    HStack(spacing: 12) {
                        chevron(open)
                        Text(name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(ProgressDisplay.examWeights[book.areaID] ?? "")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.dust)
                            .frame(width: 64, alignment: .leading)
                        accuracy(book.rate, n: book.mcAttempted, lowSample: book.isLowSample)
                            .frame(width: 220)
                        coverage(book.covered, book.total)
                            .frame(width: 170)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            chevron(open)
                            Text(name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.ink)
                            Text(ProgressDisplay.examWeights[book.areaID] ?? "")
                                .font(.caption2)
                                .foregroundStyle(Theme.dust)
                            Spacer()
                        }
                        accuracy(book.rate, n: book.mcAttempted, lowSample: book.isLowSample)
                        coverage(book.covered, book.total)
                    }
                }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(name, weight: ProgressDisplay.examWeights[book.areaID] ?? "unknown",
                                          rate: book.rate, n: book.mcAttempted,
                                          covered: book.covered, total: book.total))
        .accessibilityHint(open ? "Hides readings" : "Shows readings")
        .accessibilityIdentifier("progress.book.\(book.areaID)")
    }

    private func spokenSummary(
        _ name: String, weight: String?, rate: Double?, n: Int, covered: Int, total: Int
    ) -> String {
        var parts: [String] = [name]
        if let weight { parts.append("exam weight \(weight)") }
        if let rate {
            parts.append("\(Formatting.percent(rate)) over \(n) questions")
        } else {
            parts.append("no scores yet")
        }
        parts.append("\(covered) of \(total) app questions tried")
        return parts.joined(separator: ", ")
    }

    private func chevron(_ open: Bool) -> some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.dust)
            .rotationEffect(.degrees(open ? 90 : 0))
            .frame(width: 14)
    }

    private func accuracy(_ rate: Double?, n: Int, lowSample: Bool) -> some View {
        HStack(spacing: 8) {
            ProgressStyle.accuracyBar(rate)
            Text(rate.map(Formatting.percent) ?? "—")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(ProgressStyle.color(for: rate))
                .frame(width: 42, alignment: .trailing)
            Text("n=\(n.formatted())")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(rate != nil && lowSample ? Theme.copper : Theme.dust)
                .frame(width: 52, alignment: .leading)
        }
    }

    private func coverage(_ covered: Int, _ total: Int) -> some View {
        HStack(spacing: 8) {
            MasteryBar(value: total > 0 ? Double(covered) / Double(total) : 0, height: 5)
            Text("\(covered.formatted()) / \(total.formatted())")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.dust)
                .frame(minWidth: 76, alignment: .trailing)
        }
    }

    // MARK: Readings

    private func readingRow(_ reading: ReadingProgressRow) -> some View {
        let open = expandedReading == reading.readingID
        let ids = ProgressDrill.readingIDs(reading.readingID, content: content)
        return HStack(alignment: .center, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedReading = open ? nil : reading.readingID
                }
            } label: {
                HStack(spacing: 10) {
                    chevron(open)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reading.name)
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Text(readingDetail(reading))
                            .font(.caption2)
                            .foregroundStyle(Theme.dust)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if regular {
                        losDots(reading.items)
                    }
                    Text(reading.rate.map(Formatting.percent) ?? "—")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(ProgressStyle.color(for: reading.rate))
                        .frame(width: 42, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spokenSummary(reading.name, weight: nil,
                                              rate: reading.rate, n: reading.mcAttempted,
                                              covered: reading.covered, total: reading.total))
            .accessibilityHint(open ? "Hides LOS" : "Shows LOS")
            Button {
                router.startQuestions(
                    sessionCoordinator,
                    ids: ProgressDrill.session(ids, attempted: attemptedIDs),
                    mode: .losDrill,
                    description: "Reading · \(reading.name)"
                )
            } label: {
                Image(systemName: "hammer")
            }
            .buttonStyle(.bordered)
            .tint(Theme.pine)
            .controlSize(.small)
            .disabled(ids.isEmpty)
            .accessibilityLabel("Drill \(reading.name)")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(open ? Theme.sage : Color.clear)
        )
        .accessibilityIdentifier("progress.reading.\(reading.readingID)")
    }

    private func readingDetail(_ reading: ReadingProgressRow) -> String {
        var parts: [String] = []
        if reading.mcAttempted > 0 {
            parts.append("n=\(reading.mcAttempted.formatted())" + (reading.isLowSample ? " (low)" : ""))
        }
        if !reading.sources.isEmpty {
            parts.append(reading.sources.map(Self.shortSource).joined(separator: "+"))
        }
        parts.append("\(reading.covered.formatted())/\(reading.total.formatted()) in app")
        if reading.untouchedLOS > 0 {
            parts.append("\(reading.untouchedLOS) LOS untouched")
        }
        return parts.joined(separator: " · ")
    }

    static func shortSource(_ source: QuestionSource) -> String {
        switch source {
        case .app: return "App"
        case .mm: return "MM"
        case .cfai: return "CFAI"
        case .eoc: return "EOC"
        }
    }

    private func losDots(_ items: [LOSItemCoverage]) -> some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                Circle()
                    .fill(dotFill(item))
                    .overlay(Circle().stroke(Theme.pine.opacity(0.35), lineWidth: 1))
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }

    private func dotFill(_ item: LOSItemCoverage) -> Color {
        guard item.attempted > 0 else { return .clear }
        guard let rate = item.correctRate else { return Theme.pine.opacity(0.35) }
        return ProgressStyle.color(for: rate)
    }

    // MARK: LOS

    private func losList(_ reading: ReadingProgressRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(reading.items) { item in
                let ids = ProgressDrill.losIDs(item.losID, content: content)
                HStack(alignment: .center, spacing: 8) {
                    Circle()
                        .fill(dotFill(item))
                        .overlay(Circle().stroke(Theme.pine.opacity(0.35), lineWidth: 1))
                        .frame(width: 8, height: 8)
                    Text(".\(item.letter) \(item.displayText)")
                        .font(.caption)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text(losDetail(item))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.dust)
                    Button {
                        router.startQuestions(
                            sessionCoordinator,
                            ids: ProgressDrill.session(ids, attempted: attemptedIDs),
                            mode: .losDrill,
                            description: "LOS \(item.letter.uppercased()) · \(reading.name)"
                        )
                    } label: {
                        Image(systemName: "hammer")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .tint(Theme.pine)
                    .disabled(ids.isEmpty)
                    .accessibilityLabel("Drill LOS \(item.letter.uppercased())")
                }
                .accessibilityElement(children: .contain)
            }
        }
        .padding(.leading, 30)
        .padding(.vertical, 6)
        .accessibilityIdentifier("progress.los.\(reading.readingID)")
    }

    private func losDetail(_ item: LOSItemCoverage) -> String {
        guard item.questionCount > 0 else { return "no app questions" }
        let tried = "\(item.attempted)/\(item.questionCount) tried"
        guard let rate = item.correctRate else { return tried }
        return "\(tried) · \(Formatting.percent(rate))"
    }
}
