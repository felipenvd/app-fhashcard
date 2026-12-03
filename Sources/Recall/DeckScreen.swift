import SwiftUI

struct DeckScreen: View {
    let app: AppState
    let deck: String

    @Environment(\.colorScheme) private var scheme
    @State private var showsCards = false
    @State private var confirmsReset = false
    @State private var resetCount: Int?

    var body: some View {
        if showsCards {
            LibraryScreen(app: app, deck: deck) {
                app.selectedCard = nil
                showsCards = false
            }
        } else {
            overview
        }
    }

    private var overview: some View {
        let p = Palette(dark: scheme == .dark)
        let decks = deck.components(separatedBy: "::")
        let cards = app.cards(in: deck)
        let scheduledCount = cards.lazy.filter { $0.schedule.hasStudySchedule }.count
        let queue = app.queue(deck: deck)
        let canStudy = !queue.due.isEmpty || !queue.new.isEmpty

        return ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                VStack(alignment: .leading, spacing: 9) {
                    if decks.count > 1 {
                        let parent = decks.dropLast().joined(separator: "::")
                        Button {
                            app.destination = .deck(parent)
                        } label: {
                            Label(deckLabel(parent), systemImage: "chevron.left")
                                .lineLimit(1)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(p.green)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        SectionHeading(title: decks.last ?? deck, subtitle: cardCount(cards.count))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        deckOptions(canReset: scheduledCount > 0)
                            .padding(.top, 5)
                    }
                }

                if let resetCount, resetCount > 0 {
                    Label("Study schedule reset for \(cardCount(resetCount)).", systemImage: "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(p.green)
                }

                VStack(alignment: .leading, spacing: 21) {
                    QueueCounts(due: queue.due.count, new: queue.new.count)
                    Rectangle().fill(p.rule).frame(height: 1).accessibilityHidden(true)
                    if canStudy {
                        Button { app.start(deck: deck) } label: {
                            Label("Start Review", systemImage: "play.fill")
                        }
                        .buttonStyle(StudyButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                    } else {
                        Text(cards.isEmpty ? "Add cards to start studying." : "You're caught up on this deck.")
                            .font(.callout).foregroundStyle(p.muted)
                    }
                }
                .padding(23)
                .frame(maxWidth: .infinity, alignment: .leading)
                .paperCard(p)

                Button { showsCards = true } label: {
                    Label("View Cards", systemImage: "rectangle.stack")
                }
                .buttonStyle(StudyButton(primary: false))
                .help("Opens the list to search, view, or edit cards.")
                .padding(.horizontal, 3)
            }
            .frame(maxWidth: 610, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.vertical, 38)
            .frame(maxWidth: .infinity)
        }
        .alert("Reset Study Schedule?", isPresented: $confirmsReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Schedule", role: .destructive) {
                resetCount = app.resetStudySchedule(in: deck)
            }
        } message: {
            let subdecks = app.deckOutline.hasChildren(in: deck) ? " and its subdecks" : ""
            Text("Reset \(cardCount(scheduledCount)) in \(deckLabel(deck))\(subdecks) to New? Their current intervals and due dates will be cleared. Cards, media, review history, and suspensions will be kept.")
        }
    }

    private func deckOptions(canReset: Bool) -> some View {
        OptionsButton(title: "Deck Options", placement: .belowTrailing, items: [
            OptionsItem(title: "Shuffle New Cards", symbol: "shuffle", kind: .toggle(Binding(
                get: { app.shufflesNewCards(in: deck) },
                set: { app.setShuffle($0, in: deck) }
            ))),
            OptionsItem(title: "Reset Study Schedule…", symbol: "arrow.counterclockwise",
                        kind: .action(role: .destructive) { confirmsReset = true },
                        beginsSection: true, enabled: canReset)
        ])
    }

    private func cardCount(_ count: Int) -> String {
        count == 1 ? "1 card" : "\(count.formatted(.number.locale(.recallEnglish))) cards"
    }
}
