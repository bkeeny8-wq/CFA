import SwiftUI
import Charts

/// Exam-facing metrics for the Progress tab: readiness, weakest readings,
/// accuracy trend and where the questions came from.
///
/// Pools in-app answers with the Meldrum, CFAI and EOC scores recorded on plan
/// blocks. See `ReadinessSamples` for how double counting is avoided.
struct ProgressMetricsSection: View {
    let attempts: [Attempt]
    let blockResults: [ScheduleBlockResult]

    @Environment(ContentLoader.self) private var content
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Environment(TabRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private struct Model {
        let readiness: Readiness
        let essay: (earned: Int, possible: Int, rate: Double?)
        let weakest: [ReadingScore]
        let weeks: [WeeklyAccuracy]
        let trend: Double?
        let mix: [SourceVolume]
    }

    private func makeModel() -> Model {
        let readingMap = ReadinessSamples.readingByQuestion(content: content)
        let external = ReadinessSamples.fromBlockResults(blockResults)
        let appLatest = ReadinessSamples.fromAttempts(attempts, readingByQuestion: readingMap, latestOnly: true)
        let appAll = ReadinessSamples.fromAttempts(attempts, readingByQuestion: readingMap, latestOnly: false)
        let current = appLatest + external
        let scores = ReadinessStats.readingScores(current)
        let weeks = ReadinessStats.weeklyAccuracy(appAll + external)
        return Model(
            readiness: ReadinessStats.readiness(
                scores, areaForReading: ReadinessSamples.areaByReading(content: content)
            ),
            essay: ReadinessStats.essayRate(current),
            weakest: ReadinessStats.weakest(scores),
            weeks: weeks,
            trend: ReadinessStats.trendDelta(weeks),
            mix: ReadinessStats.sourceMix(current, appAvailable: content.totalBankAndDrillQuestions)
        )
    }

    var body: some View {
        let model = makeModel()
        Group {
            if horizontalSizeClass == .regular {
                HStack(alignment: .top, spacing: 16) {
                    readinessCard(model)
                    weakestCard(model.weakest)
                }
                HStack(alignment: .top, spacing: 16) {
                    trendCard(model.weeks, delta: model.trend)
                    sourceMixCard(model.mix)
                }
            } else {
                readinessCard(model)
                weakestCard(model.weakest)
                trendCard(model.weeks, delta: model.trend)
                sourceMixCard(model.mix)
            }
        }
    }

    // MARK: - Readiness

    private func readinessCard(_ model: Model) -> some View {
        let readiness = model.readiness
        return VStack(alignment: .leading, spacing: 12) {
            cardHeader(
                "Exam readiness",
                "MC accuracy by book, weighted by exam weight. All four sources, latest try per app question."
            )
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(readiness.weightedRate.map(Formatting.percent) ?? "—")
                    .font(Theme.serif(.largeTitle, weight: .semibold))
                    .foregroundStyle(color(for: readiness.weightedRate))
                Text("target \(Formatting.percent(ReadinessStats.target))")
                    .font(.subheadline)
                    .foregroundStyle(Theme.dust)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("progress.readiness.score")
            if readiness.weightedRate != nil, readiness.measuredWeight < 0.999 {
                Text("Built on \(Formatting.percent(readiness.measuredWeight)) of the exam's weight. Books with no scores are left out.")
                    .font(.caption)
                    .foregroundStyle(Theme.copper)
            }
            ForEach(readiness.areas.sorted { $0.weight > $1.weight }) { area in
                areaRow(area)
            }
            if let rate = model.essay.rate {
                Divider()
                HStack {
                    Text("Essay points")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text("\(model.essay.earned.formatted()) of \(model.essay.possible.formatted()) · \(Formatting.percent(rate))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(color(for: rate))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.readiness")
    }

    private func areaRow(_ area: AreaReadiness) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(ProgressDisplay.shortName(area.areaID, fallback: area.areaID))
                    .font(.subheadline)
                    .foregroundStyle(Theme.ink)
                Text(ProgressDisplay.examWeights[area.areaID] ?? "")
                    .font(.caption2)
                    .foregroundStyle(Theme.dust)
                Spacer()
                if area.rate != nil, area.isLowSample {
                    Text("low sample")
                        .font(.caption2)
                        .foregroundStyle(Theme.copper)
                }
                Text(area.rate.map(Formatting.percent) ?? "—")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(color(for: area.rate))
                Text("n=\(area.mcAttempted.formatted())")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.dust)
                    .frame(minWidth: 44, alignment: .trailing)
            }
            accuracyBar(area.rate)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(ProgressDisplay.shortName(area.areaID, fallback: area.areaID)), "
            + (area.rate.map { "\(Formatting.percent($0)) over \(area.mcAttempted.formatted()) questions" } ?? "no scores yet")
        )
    }

    // MARK: - Weakest readings

    private func weakestCard(_ rows: [ReadingScore]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader("Weakest readings", "Lowest MC accuracy, readings with 10 or more questions.")
            if rows.isEmpty {
                Text("Nothing yet. Answer questions or record a sitting on a plan block.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            }
            ForEach(rows) { row in
                weakRow(row)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.weakest")
    }

    private func weakRow(_ row: ReadingScore) -> some View {
        let name = readingName(row.readingID)
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(row.sources.map(shortSource).joined(separator: " · ")
                     + " · \(row.mcCorrect.formatted())/\(row.mcAttempted.formatted())")
                    .font(.caption2)
                    .foregroundStyle(Theme.dust)
            }
            Spacer(minLength: 8)
            Text(row.rate.map(Formatting.percent) ?? "—")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(color(for: row.rate))
            Button {
                drill(row.readingID, name: name)
            } label: {
                Image(systemName: "hammer")
            }
            .buttonStyle(.bordered)
            .tint(Theme.pine)
            .disabled(drillIDs(row.readingID).isEmpty)
            .accessibilityLabel("Drill \(name)")
        }
        .accessibilityIdentifier("progress.weakest.row.\(row.readingID)")
    }

    private func shortSource(_ source: QuestionSource) -> String {
        switch source {
        case .app: return "App"
        case .mm: return "MM"
        case .cfai: return "CFAI"
        case .eoc: return "EOC"
        }
    }

    private func readingName(_ id: String) -> String {
        guard let match = content.reading(id: id) else { return id }
        return StudyDisplay.readingShortTitle(match.reading, content: content)
    }

    private func drillIDs(_ readingID: String) -> [String] {
        let drills = content.drillBundle(forReading: readingID)?.drills.flatMap(\.questions).map(\.id) ?? []
        return drills.isEmpty ? content.caseQuestionIDs(forReading: readingID) : drills
    }

    private func drill(_ readingID: String, name: String) {
        router.startQuestions(
            sessionCoordinator,
            ids: Array(drillIDs(readingID).shuffled().prefix(20)),
            mode: .losDrill,
            description: "Weak reading · \(name)"
        )
    }

    // MARK: - Trend

    private func trendCard(_ weeks: [WeeklyAccuracy], delta: Double?) -> some View {
        let scored = weeks.filter { $0.rate != nil }
        return VStack(alignment: .leading, spacing: 12) {
            cardHeader("Accuracy trend", trendCaption(delta))
            if scored.isEmpty {
                Text("No scored questions in the last 8 weeks.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            } else {
                Chart {
                    RuleMark(y: .value("Target", ReadinessStats.target * 100))
                        .foregroundStyle(Theme.dust.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    ForEach(scored) { week in
                        LineMark(
                            x: .value("Week", week.weekStart, unit: .weekOfYear),
                            y: .value("Accuracy", (week.rate ?? 0) * 100)
                        )
                        .foregroundStyle(Theme.pine)
                        PointMark(
                            x: .value("Week", week.weekStart, unit: .weekOfYear),
                            y: .value("Accuracy", (week.rate ?? 0) * 100)
                        )
                        .foregroundStyle(color(for: week.rate))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 70, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    }
                }
                .frame(height: 140)
                .accessibilityLabel("Weekly accuracy over 8 weeks. \(trendCaption(delta))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.trend")
    }

    private func trendCaption(_ delta: Double?) -> String {
        guard let delta else { return "Weekly MC accuracy, all sources, every try." }
        let points = Int(abs(delta).rounded())
        if points == 0 { return "Level over the last 8 weeks." }
        return "\(delta > 0 ? "Up" : "Down") \(points) pts, last 4 weeks vs the 4 before."
    }

    // MARK: - Source mix

    private func sourceMixCard(_ rows: [SourceVolume]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader("Questions by source", "Distinct questions in this app; recorded sittings elsewhere.")
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(row.source.label)
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Text(row.available.map { "\(row.done.formatted()) of \($0.formatted())" } ?? row.done.formatted())
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.dust)
                    }
                    if let available = row.available, available > 0 {
                        MasteryBar(value: min(1, Double(row.done) / Double(available)))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.sourceMix")
    }

    // MARK: - Shared

    private func cardHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Theme.dust)
        }
    }

    private func accuracyBar(_ rate: Double?) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Theme.pine.opacity(0.12))
                RoundedRectangle(cornerRadius: 3)
                    .fill(color(for: rate).opacity(0.8))
                    .frame(width: geo.size.width * CGFloat(rate ?? 0))
                Rectangle()
                    .fill(Theme.ink.opacity(0.5))
                    .frame(width: 1.5)
                    .offset(x: geo.size.width * CGFloat(ReadinessStats.target))
            }
        }
        .frame(height: 6)
    }

    /// Copper under target, pine at or above, dust when there is no score.
    private func color(for rate: Double?) -> Color {
        guard let rate else { return Theme.dust }
        return rate < ReadinessStats.target ? Theme.copper : Theme.pine
    }
}
