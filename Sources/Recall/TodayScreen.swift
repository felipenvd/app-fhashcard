import RecallCore
import SwiftUI

struct TodayScreen: View {
    let app: AppState

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        let day = app.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(.recallEnglish))

        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                SectionHeading(title: "Today", subtitle: day)
                if let notice = app.notice {
                    notification(notice, p)
                }
                if app.cards.isEmpty {
                    emptyState(p)
                } else {
                    let queue = app.queue(deck: nil)
                    let metrics = DashboardMetrics(cards: app.cards, deckNames: app.decks, now: app.now)
                    studyStrip(due: queue.due.count, new: queue.new.count, p)
                    overview(metrics, p)
                }
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 29)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
    }

    private func studyStrip(due: Int, new: Int, _ p: Palette) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                queueCounts(due: due, new: new, p)
                Spacer(minLength: 12)
                studyAction(due: due, new: new, p)
            }

            VStack(alignment: .leading, spacing: 13) {
                queueCounts(due: due, new: new, p)
                studyAction(due: due, new: new, p)
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.wash, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(p.rule).allowsHitTesting(false) }
    }

    private func queueCounts(due: Int, new: Int, _ p: Palette) -> some View {
        HStack(spacing: 13) {
            queueCount(due, title: "Due Today", p)
            Rectangle().fill(p.rule).frame(width: 1, height: 29).accessibilityHidden(true)
            queueCount(new, title: "New Cards Available", p)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func queueCount(_ count: Int, title: String, _ p: Palette) -> some View {
        HStack(spacing: 7) {
            Text(count.formatted(.number.locale(.recallEnglish)))
                .font(.system(size: 29, weight: .semibold)).monospacedDigit()
                .tracking(-0.8)
                .foregroundStyle(p.green)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.ink)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func studyAction(due: Int, new: Int, _ p: Palette) -> some View {
        if due + new > 0 {
            Button { app.start() } label: {
                Label("Start Review", systemImage: "play.fill")
            }
            .buttonStyle(StudyButton(primary: true))
            .fixedSize()
        } else {
            Label("You're Caught Up", systemImage: "checkmark.circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.green)
                .fixedSize()
        }
    }

    private func overview(_ metrics: DashboardMetrics, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Overview")
                .font(.system(size: 24, weight: .semibold))
                .tracking(-0.6)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0) {
                Text("Your Decks")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 15)
                    .padding(.top, 13)
                    .padding(.bottom, 9)
                ForEach(metrics.decks) { deck in
                    Rectangle().fill(p.rule).frame(height: 1)
                        .padding(.horizontal, 15).accessibilityHidden(true)
                    DashboardDeckRow(deck: deck, palette: p) { app.destination = .deck(deck.name) }
                }
            }
            .paperCard(p, radius: 12)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 13) {
                    DailyStudyChart(kind: .activity, days: metrics.activity).frame(minWidth: 375)
                    DailyStudyChart(kind: .forecast, days: metrics.forecast).frame(minWidth: 285)
                }
                VStack(spacing: 13) {
                    DailyStudyChart(kind: .activity, days: metrics.activity)
                    DailyStudyChart(kind: .forecast, days: metrics.forecast)
                }
            }
        }
    }

    private func notification(_ notice: String, _ p: Palette) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "checkmark.circle").foregroundStyle(p.green).accessibilityHidden(true)
            Text(notice)
            Spacer()
            Button("Dismiss", systemImage: "xmark") { app.notice = nil }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
        }
        .font(.callout)
        .accessibilityElement(children: .contain)
    }

    private func emptyState(_ p: Palette) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 25) {
                emptyCopy(p)
                Spacer(minLength: 0)
                CardArtwork(p: p).frame(width: 140, height: 120)
            }
            VStack(alignment: .leading, spacing: 15) {
                CardArtwork(p: p).frame(width: 125, height: 96)
                emptyCopy(p)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(p)
    }

    private func emptyCopy(_ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Build Your Library")
                .font(.system(size: 23, weight: .semibold))
                .tracking(-0.55)
                .accessibilityAddTraits(.isHeader)
            Text("Import your Anki decks to pick up where you left off.")
                .font(.system(size: 14))
                .foregroundStyle(p.muted)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    importButton
                    sampleButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    importButton
                    sampleButton
                }
            }
        }
    }

    private var importButton: some View {
        Button { app.pick(.anki) } label: {
            Label("Import from Anki", systemImage: "tray.and.arrow.down")
        }
        .buttonStyle(StudyButton(primary: true))
    }

    private var sampleButton: some View {
        Button("Try a Sample Deck") { app.installExample() }
            .buttonStyle(StudyButton(primary: false))
    }
}

private struct DashboardDeckRow: View {
    let deck: DeckStudySummary
    let palette: Palette
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.on.rectangle")
                    .foregroundStyle(palette.green)
                    .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 15) {
                        title.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        stages.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        title
                        stages
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .background(hovered ? palette.wash : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(deck.name)
        .accessibilityValue("\(deck.total) total, \(deck.pending) due, \(deck.new) new, \(deck.learning) learning, \(deck.reviewing) in review, \(deck.suspended) suspended")
        .accessibilityHint("Opens the deck summary.")
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(deck.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(2)
            let pending = deck.pending == 1 ? "1 review due" : "\(deck.pending.formatted(.number.locale(.recallEnglish))) reviews due"
            let count = deck.total == 1 ? "1 card" : "\(deck.total.formatted(.number.locale(.recallEnglish))) cards"
            Text("\(pending) · \(count)")
                .font(.caption)
                .foregroundStyle(deck.pending > 0 ? palette.green : palette.muted)
        }
    }

    private var stages: some View {
        HStack(spacing: 14) {
            stage(deck.new, "New").frame(minWidth: 39, alignment: .leading)
            stage(deck.learning, "Learning")
            stage(deck.reviewing, "In Review")
        }
    }

    private func stage(_ value: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted(.number.locale(.recallEnglish)))
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
                .foregroundStyle(palette.ink)
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.muted)
        }
    }
}
