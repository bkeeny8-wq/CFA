import SwiftUI
import Charts

// The Progress tab's readiness hero, "Questions left", "Weekly trend" and
// "Quiz history". The per-book table is in ProgressBooksSection.swift.
//
// Accuracy pools in-app answers with the Meldrum, CFAI and EOC scores recorded
// on plan blocks, unless the tab is set to "App only". See `ReadinessSamples`
// for how double counting is avoided.

// MARK: - Readiness hero

struct ProgressReadySection: View {
    let model: ProgressDashboardModel

    @Environment(TabRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private let soft = Color.white.opacity(0.75)

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                HStack(alignment: .top, spacing: 28) {
                    scoreBlock
                        .frame(width: 260, alignment: .leading)
                    chartBlock
                        .frame(maxWidth: .infinity)
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1)
                    countdowns
                        .frame(width: 190, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    scoreBlock
                    chartBlock
                    countdowns
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.pine)
        )
        .accessibilityIdentifier("progress.readiness")
    }

    // MARK: Score

    private var scoreBlock: some View {
        let readiness = model.readiness
        return VStack(alignment: .leading, spacing: 8) {
            Text("Exam readiness")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(soft)
                .accessibilityAddTraits(.isHeader)
            Text(readiness.weightedRate.map(Formatting.percent) ?? "—")
                .font(.system(size: 72, weight: .bold, design: .serif))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .accessibilityIdentifier("progress.readiness.score")
            Text(targetText(readiness.weightedRate))
                .font(.subheadline)
                .foregroundStyle(.white)
            if let trend = trendText {
                Label(trend.text, systemImage: trend.up ? "arrow.up.right" : "arrow.down.right")
                    .font(.subheadline)
                    .foregroundStyle(soft)
            }
            if readiness.weightedRate != nil, readiness.measuredWeight < 0.999 {
                Text("Built on \(Formatting.percent(readiness.measuredWeight)) of the exam's weight. Books with no scores are left out.")
                    .font(.caption)
                    .foregroundStyle(soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let extremes = bookExtremes
            if extremes.weakest != nil || extremes.strongest != nil || model.essay.rate != nil {
                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 1)
                    .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 4) {
                    if let weakest = extremes.weakest {
                        extremeLine("Weakest", weakest)
                    }
                    if let strongest = extremes.strongest, strongest.areaID != extremes.weakest?.areaID {
                        extremeLine("Strongest", strongest)
                    }
                    if let rate = model.essay.rate {
                        Text("Essays: \(model.essay.earned.formatted()) of \(model.essay.possible.formatted()) points, \(Formatting.percent(rate))")
                            .font(.caption)
                            .foregroundStyle(soft)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func extremeLine(_ title: String, _ area: AreaReadiness) -> some View {
        HStack(spacing: 4) {
            Text("\(title):")
                .foregroundStyle(soft)
            Text("\(ProgressDisplay.shortName(area.areaID, fallback: area.areaID)) \(area.rate.map(Formatting.percent) ?? "—")")
                .fontWeight(.semibold)
                .foregroundStyle(.white)
        }
        .font(.caption)
    }

    /// Weakest and strongest books with enough questions to mean something,
    /// falling back to any scored book while samples are thin.
    private var bookExtremes: (weakest: AreaReadiness?, strongest: AreaReadiness?) {
        let scored = model.readiness.areas.filter { $0.rate != nil }
        let solid = scored.filter { !$0.isLowSample }
        let pool = solid.isEmpty ? scored : solid
        let sorted = pool.sorted { ($0.rate ?? 0) < ($1.rate ?? 0) }
        return (sorted.first, sorted.count > 1 ? sorted.last : nil)
    }

    private func targetText(_ rate: Double?) -> String {
        guard let rate else { return "No scores yet" }
        let target = Formatting.percent(ReadinessStats.target)
        let points = Int(((rate - ReadinessStats.target) * 100).rounded())
        if points == 0 { return "Right on the \(target) target" }
        return "\(abs(points)) pts \(points > 0 ? "above" : "below") the \(target) target"
    }

    /// First scored week against the last, across the charted range.
    private var trendText: (text: String, up: Bool)? {
        let scored = model.readinessTrend.filter { $0.rate != nil }
        guard let first = scored.first, let last = scored.last, first.weekStart != last.weekStart,
              let delta = ProgressHistory.change(last.rate, from: first.rate)
        else { return nil }
        let points = Int(delta.rounded())
        let since = first.weekStart.formatted(.dateTime.month(.abbreviated).day())
        if points == 0 { return ("Level since \(since)", true) }
        return ("\(points > 0 ? "Up" : "Down") \(abs(points)) pts since the week of \(since)", points > 0)
    }

    // MARK: Chart

    private var chartBlock: some View {
        let points = model.readinessTrend.filter { $0.rate != nil }
        let values = points.compactMap(\.rate).map { $0 * 100 }
        let low = max(0, (min(values.min() ?? 60, ReadinessStats.target * 100) - 5).rounded(.down))
        let high = min(100, (max(values.max() ?? 80, ReadinessStats.target * 100) + 5).rounded(.up))
        return VStack(alignment: .leading, spacing: 8) {
            Text("Readiness by week")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(soft)
            if points.isEmpty {
                Text("The line starts once there are scored questions.")
                    .font(.caption)
                    .foregroundStyle(soft)
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .center)
            } else {
                Chart {
                    RuleMark(y: .value("Target", ReadinessStats.target * 100))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("\(Formatting.percent(ReadinessStats.target)) target")
                                .font(.caption2)
                                .foregroundStyle(soft)
                        }
                    ForEach(points) { point in
                        LineMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("Readiness", (point.rate ?? 0) * 100)
                        )
                        .foregroundStyle(Color.white)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }
                    if let last = points.last {
                        PointMark(
                            x: .value("Week", last.weekStart, unit: .weekOfYear),
                            y: .value("Readiness", (last.rate ?? 0) * 100)
                        )
                        .foregroundStyle(Color.white)
                        .symbolSize(70)
                    }
                }
                .chartYScale(domain: low...high)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel {
                            Text("\(value.as(Int.self) ?? 0)")
                                .foregroundStyle(soft)
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .foregroundStyle(soft)
                    }
                }
                .frame(height: 170)
                .accessibilityLabel(chartSummary(points))
            }
        }
    }

    private func chartSummary(_ points: [ReadinessPoint]) -> String {
        guard let first = points.first?.rate, let last = points.last?.rate else { return "Readiness by week" }
        return "Readiness by week, from \(Formatting.percent(first)) to \(Formatting.percent(last)), against the \(Formatting.percent(ReadinessStats.target)) target."
    }

    // MARK: Countdowns

    private var countdowns: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let mock = model.nextMock {
                countdown(
                    days: mock.daysAway,
                    caption: "to \(mock.label)",
                    date: mock.date,
                    size: 52
                )
            }
            countdown(days: model.daysToExam, caption: "to the exam", date: Formatting.examDate, size: 34)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.dueReviews == 0 ? "No reviews due" : "\(model.dueReviews.formatted()) reviews due")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                if model.dueReviews > 0 {
                    Button("Open Today") { router.selected = .today }
                        .buttonStyle(.bordered)
                        .tint(.white)
                        .controlSize(.small)
                }
            }
        }
    }

    private func countdown(days: Int, caption: String, date: Date, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(dayWord(days))
                .font(.system(size: size, weight: .bold, design: .serif))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(days > 1 ? "days \(caption)" : caption.prefix(1).uppercased() + caption.dropFirst())
                .font(.subheadline)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.caption)
                .foregroundStyle(soft)
        }
        .accessibilityElement(children: .combine)
    }

    private func dayWord(_ days: Int) -> String {
        switch days {
        case ..<0: return "Passed"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default: return days.formatted()
        }
    }
}

// MARK: - Questions left

struct ProgressQuestionsLeftSection: View {
    let model: ProgressDashboardModel

    var body: some View {
        let rows = model.appOnly ? model.sourcesLeft.filter { $0.source == .app } : model.sourcesLeft
        VStack(alignment: .leading, spacing: 14) {
            ProgressStyle.cardHeader(
                "Questions left",
                "Done in each bank and what remains. Time is the app's median per question over the last four weeks."
            )
            ForEach(rows) { row in
                sourceRow(row)
            }
            paceNote
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.sourceMix")
    }

    private func sourceRow(_ row: SourceLeft) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.source.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                if let left = row.left {
                    Text(left.formatted())
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(Theme.ink)
                    Text(leftDetail(row))
                        .font(.subheadline)
                        .foregroundStyle(Theme.dust)
                }
            }
            if let fraction = row.fraction {
                MasteryBar(value: fraction, height: 8)
            }
            Text(row.total.map { "\(row.done.formatted()) of \($0.formatted()) done" }
                 ?? "\(row.done.formatted()) done · bank size not recorded")
                .font(.caption)
                .foregroundStyle(Theme.dust)
        }
        .accessibilityElement(children: .combine)
    }

    private func leftDetail(_ row: SourceLeft) -> String {
        guard let hours = row.hoursLeft else { return "left" }
        let shown = hours < 1 ? "under 1 h" : "~\(Int(hours.rounded())) h"
        return "left · \(shown)"
    }

    private var paceNote: some View {
        let pace = model.pace
        let recent = Int(pace.recentPerDay.rounded())
        let deadline = pace.deadline.formatted(.dateTime.month(.abbreviated).day())
        let text: String
        if pace.unseen == 0 {
            text = "Every question in the app has been tried."
        } else if let needed = pace.neededPerDay {
            text = "Last \(pace.windowDays) days: \(recent) new a day. Finishing the \(pace.unseen.formatted()) unseen by \(deadline) takes \(Int(needed.rounded(.up))) a day."
        } else {
            text = "\(pace.unseen.formatted()) unseen, past the \(deadline) target."
        }
        let tint = pace.isOnTrack ? Theme.pine : Theme.copper
        return Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.12)))
            .accessibilityIdentifier("progress.pace")
    }
}

// MARK: - Weekly trend

struct ProgressTrendSection: View {
    let model: ProgressDashboardModel

    var body: some View {
        let scored = model.weeks.filter { $0.rate != nil }
        VStack(alignment: .leading, spacing: 14) {
            ProgressStyle.cardHeader(
                "Weekly trend",
                "\(model.weeks.count) weeks, every try, \(model.appOnly ? "this app only" : "all sources")."
            )
            if scored.isEmpty {
                Text("No scored questions in this range.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            } else {
                accuracyChart(scored)
                volumeChart
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.trend")
    }

    private func accuracyChart(_ scored: [WeeklyAccuracy]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Accuracy")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.dust)
            Chart {
                RuleMark(y: .value("Target", ReadinessStats.target * 100))
                    .foregroundStyle(Theme.ink.opacity(0.45))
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
                    .foregroundStyle(ProgressStyle.color(for: week.rate))
                }
            }
            .chartXScale(domain: xDomain)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 70, 100]) { value in
                    AxisGridLine()
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                }
            }
            .chartXAxis(.hidden)
            .frame(height: 120)
            .accessibilityLabel("Weekly accuracy against the \(Formatting.percent(ReadinessStats.target)) target.")
        }
    }

    private var volumeChart: some View {
        let thisWeek = model.weeks.last?.attempted ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            Text("Questions answered · \(thisWeek.formatted()) so far this week")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.dust)
            Chart(model.weeks) { week in
                BarMark(
                    x: .value("Week", week.weekStart, unit: .weekOfYear),
                    y: .value("Questions", week.attempted)
                )
                .foregroundStyle(Theme.pine.opacity(0.7))
                .cornerRadius(3)
            }
            .chartXScale(domain: xDomain)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .frame(height: 110)
            .accessibilityLabel("Questions answered per week. \(thisWeek) so far this week.")
        }
    }

    /// Both charts share one time axis so their weeks line up.
    private var xDomain: ClosedRange<Date> {
        let start = model.weeks.first?.weekStart ?? .now
        let lastStart = model.weeks.last?.weekStart ?? .now
        let end = Calendar.current.date(byAdding: .weekOfYear, value: 1, to: lastStart) ?? lastStart
        return start...end
    }
}

// MARK: - Quiz history

struct ProgressQuizHistorySection: View {
    let sittings: [QuizSitting]

    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Environment(TabRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var filter: QuestionSource? = nil
    @State private var showAll = false

    private static let shortList = 8
    private static let longList = 60

    private var regular: Bool { horizontalSizeClass == .regular }

    var body: some View {
        let shown = sittings.filter { filter == nil || $0.source == filter }
        let visible = Array(shown.prefix(showAll ? Self.longList : Self.shortList))
        VStack(alignment: .leading, spacing: 10) {
            if regular {
                HStack(alignment: .center) {
                    title
                    Spacer()
                    chips
                }
            } else {
                title
                ScrollView(.horizontal, showsIndicators: false) { chips }
            }
            if visible.isEmpty {
                Text(sittings.isEmpty ? "No sittings yet." : "No sittings from this source.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            } else {
                if regular { columnHeader }
                ForEach(visible) { sitting in
                    row(sitting)
                    Divider()
                }
            }
            if shown.count > Self.shortList {
                Button(showAll ? "Show fewer" : "Show all \(shown.count.formatted()) sittings") {
                    withAnimation(.easeInOut(duration: 0.2)) { showAll.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .tint(Theme.pine)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.history")
    }

    private var title: some View {
        ProgressStyle.cardHeader(
            "Quiz history",
            "Every sitting, newest first: in-app sessions and the scores you record on plan blocks."
        )
    }

    private var chips: some View {
        let present = QuestionSource.allCases.filter { source in sittings.contains { $0.source == source } }
        return HStack(spacing: 6) {
            chip("All", selected: filter == nil) { filter = nil }
            ForEach(present) { source in
                chip(ProgressBooksSection.shortSource(source), selected: filter == source) { filter = source }
            }
        }
    }

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Capsule().fill(selected ? Theme.ink : Color.clear))
                .overlay(Capsule().stroke(Theme.dust.opacity(selected ? 0 : 0.35), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var columnHeader: some View {
        HStack(spacing: 14) {
            Text("Date").frame(width: 84, alignment: .leading)
            Text("Set").frame(maxWidth: .infinity, alignment: .leading)
            Text("Score").frame(width: 200, alignment: .leading)
            Text("Qs").frame(width: 44, alignment: .trailing)
            Text("Per Q").frame(width: 64, alignment: .trailing)
            Color.clear.frame(width: 150, height: 1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Theme.dust)
        .textCase(.uppercase)
    }

    @ViewBuilder
    private func row(_ sitting: QuizSitting) -> some View {
        if regular {
            HStack(spacing: 14) {
                Text(dateText(sitting.date))
                    .font(.subheadline)
                    .foregroundStyle(Theme.dust)
                    .frame(width: 84, alignment: .leading)
                setLabel(sitting)
                    .frame(maxWidth: .infinity, alignment: .leading)
                score(sitting)
                    .frame(width: 200)
                Text(sitting.attempted.formatted())
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.dust)
                    .frame(width: 44, alignment: .trailing)
                Text(perQuestion(sitting.secondsPerQuestion))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.dust)
                    .frame(width: 64, alignment: .trailing)
                action(sitting)
                    .frame(width: 150, alignment: .trailing)
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("progress.history.row")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    setLabel(sitting)
                    Spacer(minLength: 8)
                    Text(dateText(sitting.date))
                        .font(.caption)
                        .foregroundStyle(Theme.dust)
                }
                score(sitting)
                HStack {
                    Text("\(sitting.attempted.formatted()) Q · \(perQuestion(sitting.secondsPerQuestion)) per Q")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.dust)
                    Spacer()
                    action(sitting)
                }
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("progress.history.row")
        }
    }

    private func setLabel(_ sitting: QuizSitting) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(sitting.title)
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
            Text(sitting.source.label)
                .font(.caption)
                .foregroundStyle(Theme.dust)
        }
    }

    private func score(_ sitting: QuizSitting) -> some View {
        HStack(spacing: 10) {
            Text(sitting.rate.map(Formatting.percent) ?? "—")
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(ProgressStyle.color(for: sitting.rate))
                .frame(width: 44, alignment: .leading)
            ProgressStyle.accuracyBar(sitting.rate)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sitting.correct) of \(sitting.attempted) correct")
    }

    @ViewBuilder
    private func action(_ sitting: QuizSitting) -> some View {
        let misses = sitting.missedQuestionIDs.count
        if sitting.source == .app, misses > 0 {
            Button("Review \(misses) \(misses == 1 ? "miss" : "misses")") {
                router.startQuestions(
                    sessionCoordinator,
                    ids: sitting.missedQuestionIDs,
                    mode: .random,
                    description: "Misses · \(sitting.title)"
                )
            }
            .buttonStyle(.bordered)
            .tint(Theme.pine)
            .controlSize(.small)
        } else if sitting.ranOutOfTime {
            Text("Ran out of time")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.copper)
        } else {
            EmptyView()
        }
    }

    private func dateText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func perQuestion(_ seconds: Int?) -> String {
        guard let seconds else { return "—" }
        if seconds < 60 { return "\(seconds) s" }
        let remainder = seconds % 60
        return remainder == 0 ? "\(seconds / 60) m" : "\(seconds / 60) m \(remainder) s"
    }
}

// MARK: - Shared

enum ProgressStyle {
    static func cardHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Theme.dust)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Accuracy against the target: a filled bar with a tick at the target.
    static func accuracyBar(_ rate: Double?) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Theme.pine.opacity(0.12))
                RoundedRectangle(cornerRadius: 3)
                    .fill(color(for: rate).opacity(0.8))
                    .frame(width: geo.size.width * CGFloat(rate ?? 0))
                Rectangle()
                    .fill(Theme.ink.opacity(0.6))
                    .frame(width: 2, height: 12)
                    .offset(x: geo.size.width * CGFloat(ReadinessStats.target) - 1)
            }
        }
        .frame(height: 6)
    }

    /// Copper under target, pine at or above, dust when there is no score.
    static func color(for rate: Double?) -> Color {
        guard let rate else { return Theme.dust }
        return rate < ReadinessStats.target ? Theme.copper : Theme.pine
    }

    /// "▲ +5", "▼ −3", "0" or "—" for a change in percentage points.
    static func changeLabel(_ delta: Double?) -> (text: String, color: Color) {
        guard let delta else { return ("—", Theme.dust) }
        let points = Int(delta.rounded())
        if points > 0 { return ("▲ +\(points)", Theme.pine) }
        if points < 0 { return ("▼ −\(abs(points))", Theme.copper) }
        return ("0", Theme.dust)
    }
}
