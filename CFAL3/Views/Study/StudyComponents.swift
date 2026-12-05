import SwiftUI
import SwiftData

struct StudyMasteryHeaderCard: View {
    @Environment(ContentLoader.self) private var content

    let master: LOSMaster
    let statuses: [LOSStudyStatus]

    var body: some View {
        let overall = StudyPlannerStats.overall(master: master, statuses: statuses)
        let fraction = overall.total == 0 ? 0 : Double(overall.mastered) / Double(overall.total)

        HStack(alignment: .top, spacing: 12) {
            ProgressRing(fraction: fraction, size: 44)

            VStack(alignment: .leading, spacing: 6) {
                Text("\(overall.mastered)/\(overall.total) LOS mastered")
                    .font(.headline)

                if let next = StudyDisplay.nextLOS(master: master, statuses: statuses, content: content) {
                    Text("Next: R\(next.readingNumber) \(next.readingShortTitle) · LOS \(next.losLetter)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cfaCard()
    }
}

struct StudyAreaBookCard: View {
    let area: AreaStudyProgress
    let readingCount: Int
    var selected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ProgressDisplay.shortName(area.areaID, fallback: area.name))
                .font(Theme.serif(.headline, weight: .semibold))
                .lineLimit(2)
                .foregroundStyle(Theme.ink)
            Text("\(area.mastered)/\(area.total) LOS · \(readingCount) readings")
                .font(.caption)
                .foregroundStyle(Theme.dust)
            MasteryBar(value: area.masteredFraction)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? Theme.sage : Theme.cardFill)
                .shadow(color: Color.black.opacity(selected ? 0 : 0.04), radius: 8, y: 3)
        )
    }
}

struct StudyAreaBookGrid<Card: View>: View {
    let areas: [AreaStudyProgress]
    let master: LOSMaster
    @ViewBuilder let card: (CurriculumArea, AreaStudyProgress) -> Card

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(areas) { areaProgress in
                if let curriculumArea = master.areas.first(where: { $0.id == areaProgress.areaID }) {
                    card(curriculumArea, areaProgress)
                }
            }
        }
    }
}

struct StudyReadingRowCard: View {
    @Environment(ContentLoader.self) private var content

    let area: CurriculumArea
    let reading: Reading
    let statuses: [LOSStudyStatus]
    let attempts: [Attempt]
    let highlightInProgress: Bool

    private var progress: ReadingStudyProgress {
        StudyPlannerStats.readingProgress(reading: reading, statuses: statuses)
    }

    private var state: ReadingStudyState {
        StudyDisplay.readingState(reading: reading, statuses: statuses, attempts: attempts, content: content)
    }

    var body: some View {
        let losFraction = progress.total == 0 ? 0 : Double(progress.mastered) / Double(progress.total)

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("R\(StudyDisplay.readingNumber(reading, content: content)) · \(StudyDisplay.readingShortTitle(reading, content: content))")
                    .font(.subheadline.weight(.medium))
                    // Two lines. One clipped nearly every row in the planner's
                    // middle column — "R1 · Capital Market Expec…", "R3 ·
                    // Overview of Asset Al…" — and the reading's name is the
                    // only thing that column is for. Widening the column does
                    // not help: `.balanced` holds it near 270pt whatever the
                    // ideal says, and these names are far longer than that.
                    .lineLimit(2)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Keeps its intrinsic width so the title wraps instead of the
                // status being squeezed to nothing.
                stateLabel
                    .layoutPriority(1)
            }

            Text(captionLine)
                .font(.caption)
                .foregroundStyle(Theme.dust)

            MasteryBar(value: losFraction)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(highlightInProgress ? Theme.sage : Theme.cardFill)
                .shadow(color: Color.black.opacity(0.04), radius: 8, y: 3)
        )
    }

    @ViewBuilder
    private var stateLabel: some View {
        switch state {
        case .done:
            Label("Done", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.success)
        case .inProgress:
            Text("In progress")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.accent)
        case .notStarted:
            Text("Not started")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var captionLine: String {
        switch state {
        case .done, .inProgress:
            var line = "\(progress.mastered)/\(progress.total) LOS"
            if let accuracy = StudyDisplay.drillAccuracy(reading: reading, attempts: attempts, content: content) {
                line += " · \(Formatting.percent(accuracy)) drill acc."
            }
            return line
        case .notStarted:
            let drills = StudyDisplay.drillCount(for: reading, content: content)
            return "0/\(progress.total) LOS · \(drills) drills"
        }
    }
}

struct StudyReadingPillHeader: View {
    let mastered: Int
    let total: Int
    let dueCount: Int

    var body: some View {
        HStack(spacing: 8) {
            CapsuleBadge(text: "\(mastered)/\(total) LOS")
            if dueCount > 0 {
                Text("\(dueCount.formatted()) questions due")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay(
                        Capsule()
                            .strokeBorder(Theme.hairline, lineWidth: 1)
                    )
                    .foregroundStyle(.secondary)
            }
        }
    }
}
