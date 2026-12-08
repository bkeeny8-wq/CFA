import SwiftUI
import Charts

// The Progress tab's "Am I ready?", "Study next" and "History" sections. The
// per-book table is in ProgressBooksSection.swift.
//
// Accuracy pools in-app answers with the Meldrum, CFAI and EOC scores recorded
// on plan blocks. See `ReadinessSamples` for how double counting is avoided.

// MARK: - Am I ready?

struct ProgressReadySection: View {
    let model: ProgressDashboardModel

    @Environment(TabRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                HStack(alignment: .top, spacing: 20) {
                    readinessBlock
                        .frame(maxWidth: 340, alignment: .leading)
                    Divider()
                    factGrid(columns: 2)
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    readinessBlock
                    factGrid(columns: 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.readiness")
    }

    private var readinessBlock: some View {
        let readiness = model.readiness
        return VStack(alignment: .leading, spacing: 8) {
            ProgressStyle.cardHeader(
                "Am I ready?",
                "Exam-weighted MC accuracy, all sources, latest try per app question."
            )
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(readiness.weightedRate.map(Formatting.percent) ?? "—")
                    .font(Theme.serif(.largeTitle, weight: .semibold))
                    .foregroundStyle(ProgressStyle.color(for: readiness.weightedRate))
                Text("target \(Formatting.percent(ReadinessStats.target))")
                    .font(.subheadline)
                    .foregroundStyle(Theme.dust)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("progress.readiness.score")
            if let delta = model.trend {
                Label(trendText(delta), systemImage: delta >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.subheadline)
                    .foregroundStyle(delta >= 0 ? Theme.pine : Theme.copper)
            }
            if readiness.weightedRate != nil, readiness.measuredWeight < 0.999 {
                Text("Built on \(Formatting.percent(readiness.measuredWeight)) of the exam's weight. Books with no scores are left out.")
                    .font(.caption)
                    .foregroundStyle(Theme.copper)
            }
            if let rate = model.essay.rate {
                Text("Essays: \(model.essay.earned.formatted()) of \(model.essay.possible.formatted()) points · \(Formatting.percent(rate))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(ProgressStyle.color(for: rate))
            }
        }
    }

    private func trendText(_ delta: Double) -> String {
        let points = Int(abs(delta).rounded())
        if points == 0 { return "Level over the last 8 weeks" }
        return "\(delta > 0 ? "Up" : "Down") \(points) pts, last 4 weeks vs the 4 before"
    }

    private func factGrid(columns: Int) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading), count: columns),
            alignment: .leading,
            spacing: 12
        ) {
            if let mock = model.nextMock {
                fact(
                    "Next mock",
                    systemImage: "flag.checkered",
                    value: countdown(mock.daysAway),
                    detail: "\(mock.label) · \(mock.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"
                )
            }
            fact(
                "Exam",
                systemImage: "calendar",
                value: countdown(model.daysToExam),
                detail: Formatting.examDate.formatted(.dateTime.month(.abbreviated).day().year())
            )
            paceFact
            reviewsFact
        }
    }

    private var paceFact: some View {
        let pace = model.pace
        let recent = Int(pace.recentPerDay.rounded())
        let detail: String
        if pace.unseen == 0 {
            detail = "Every question in the app has been tried."
        } else if let needed = pace.neededPerDay {
            detail = "Need \(Int(needed.rounded(.up)))/day to finish \(pace.unseen.formatted()) unseen by \(pace.deadline.formatted(.dateTime.month(.abbreviated).day()))."
        } else {
            detail = "\(pace.unseen.formatted()) unseen, past the \(pace.deadline.formatted(.dateTime.month(.abbreviated).day())) target."
        }
        return fact(
            "New questions, last \(pace.windowDays) days",
            systemImage: "speedometer",
            value: "\(recent)/day",
            detail: detail,
            tint: pace.isOnTrack ? Theme.ink : Theme.copper
        )
        .accessibilityIdentifier("progress.pace")
    }

    private var reviewsFact: some View {
        VStack(alignment: .leading, spacing: 6) {
            fact(
                "Reviews due",
                systemImage: "arrow.triangle.2.circlepath",
                value: model.dueReviews.formatted(),
                detail: model.dueReviews == 0 ? "All caught up." : "Spaced repetition, from Today.",
                tint: model.dueReviews > 100 ? Theme.copper : Theme.ink,
                boxed: false
            )
            if model.dueReviews > 0 {
                Button("Open Today") { router.selected = .today }
                    .buttonStyle(.bordered)
                    .tint(Theme.pine)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.paper.opacity(0.6)))
    }

    private func countdown(_ days: Int) -> String {
        switch days {
        case ..<0: return "Passed"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default: return "\(days) days"
        }
    }

    @ViewBuilder
    private func fact(
        _ title: String,
        systemImage: String,
        value: String,
        detail: String,
        tint: Color = Theme.ink,
        boxed: Bool = true
    ) -> some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(Theme.dust)
            Text(value)
                .font(Theme.serif(.title3, weight: .semibold))
                .foregroundStyle(tint)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(detail)
                .font(.caption)
                .foregroundStyle(Theme.dust)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        if boxed {
            content
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.paper.opacity(0.6)))
        } else {
            content
        }
    }
}

// MARK: - Study next

struct ProgressStudyNextSection: View {
    let model: ProgressDashboardModel

    @Environment(ContentLoader.self) private var content
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Environment(TabRouter.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressStyle.cardHeader(
                "Study next",
                "Weakest readings under the \(Formatting.percent(ReadinessStats.target)) target first (10+ questions), then readings not started, heaviest book first."
            )
            if model.studyNext.isEmpty {
                Text("Nothing under target and nothing untouched. Keep doing mixed sets.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            }
            ForEach(model.studyNext) { row in
                nextRow(row)
            }
            let shownNotStarted = model.studyNext.filter {
                if case .notStarted = $0.reason { return true }
                return false
            }.count
            let more = model.notStartedReadings - shownNotStarted
            if more > 0 {
                Text("\(more) more \(more == 1 ? "reading" : "readings") not started. See By book below.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.weakest")
    }

    private func nextRow(_ row: StudyNextRow) -> some View {
        let name = model.name(row.readingID)
        let ids = ProgressDrill.readingIDs(row.readingID, content: content)
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(detail(row))
                    .font(.caption2)
                    .foregroundStyle(Theme.dust)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            switch row.reason {
            case .weak(let rate, _):
                Text(Formatting.percent(rate))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(ProgressStyle.color(for: rate))
            case .notStarted:
                Text("new")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.dust)
            }
            Button {
                router.startQuestions(
                    sessionCoordinator,
                    ids: ProgressDrill.session(ids, attempted: model.attemptedIDs),
                    mode: .losDrill,
                    description: "Study next · \(name)"
                )
            } label: {
                Image(systemName: "hammer")
            }
            .buttonStyle(.bordered)
            .tint(Theme.pine)
            .disabled(ids.isEmpty)
            .accessibilityLabel("Drill \(name)")
        }
        .accessibilityIdentifier("progress.weakest.row.\(row.readingID)")
    }

    private func detail(_ row: StudyNextRow) -> String {
        var parts: [String] = []
        if let area = row.areaID {
            parts.append(ProgressDisplay.shortName(area, fallback: area))
        }
        switch row.reason {
        case .weak(_, let attempted):
            parts.append("\(attempted.formatted()) Q")
        case .notStarted(let questions):
            parts.append("\(questions.formatted()) Q in app")
        }
        if row.untouchedLOS > 0 {
            parts.append("\(row.untouchedLOS) LOS untouched")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - History

struct ProgressHistorySection: View {
    let model: ProgressDashboardModel

    var body: some View {
        let scored = model.weeks.filter { $0.rate != nil }
        VStack(alignment: .leading, spacing: 12) {
            ProgressStyle.cardHeader(
                "History",
                "Last 8 weeks, every try, all sources. Bars are questions; the line is accuracy."
            )
            if scored.isEmpty {
                Text("No scored questions in the last 8 weeks.")
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            } else {
                volumeChart
                accuracyChart(scored)
            }
            Divider()
            sources
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("progress.trend")
    }

    private var volumeChart: some View {
        let thisWeek = model.weeks.last?.attempted ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            Text("Questions per week · \(thisWeek.formatted()) so far this week")
                .font(.caption)
                .foregroundStyle(Theme.dust)
            Chart(model.weeks) { week in
                BarMark(
                    x: .value("Week", week.weekStart, unit: .weekOfYear),
                    y: .value("Questions", week.attempted)
                )
                .foregroundStyle(Theme.pine.opacity(0.55))
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 2))
            }
            .frame(height: 56)
            .accessibilityLabel("Questions per week. \(thisWeek) so far this week.")
        }
    }

    private func accuracyChart(_ scored: [WeeklyAccuracy]) -> some View {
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
                .foregroundStyle(ProgressStyle.color(for: week.rate))
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 50, 70, 100]) { value in
                AxisGridLine()
                AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .frame(height: 130)
        .accessibilityLabel("Weekly accuracy over 8 weeks against the 70% target.")
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Questions by source")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.ink)
            ForEach(model.mix) { row in
                HStack(spacing: 10) {
                    Text(row.source.label)
                        .font(.caption)
                        .foregroundStyle(Theme.ink)
                        .frame(width: 150, alignment: .leading)
                        .lineLimit(1)
                    if let available = row.available, available > 0 {
                        MasteryBar(value: min(1, Double(row.done) / Double(available)), height: 5)
                    } else {
                        Spacer()
                    }
                    Text(row.available.map { "\(row.done.formatted()) of \($0.formatted())" } ?? row.done.formatted())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.dust)
                        .frame(minWidth: 96, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
            Text("App counts distinct questions; the others are sittings you recorded on plan blocks.")
                .font(.caption2)
                .foregroundStyle(Theme.dust)
        }
        .accessibilityIdentifier("progress.sourceMix")
    }
}

// MARK: - Shared

enum ProgressStyle {
    static func cardHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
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
                    .fill(Theme.ink.opacity(0.5))
                    .frame(width: 1.5)
                    .offset(x: geo.size.width * CGFloat(ReadinessStats.target))
            }
        }
        .frame(height: 6)
    }

    /// Copper under target, pine at or above, dust when there is no score.
    static func color(for rate: Double?) -> Color {
        guard let rate else { return Theme.dust }
        return rate < ReadinessStats.target ? Theme.copper : Theme.pine
    }
}
