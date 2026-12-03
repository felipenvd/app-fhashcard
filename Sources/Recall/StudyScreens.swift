import SwiftUI
import RecallCore

struct QueueCounts: View {
    let due: Int
    let new: Int

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        HStack(spacing: 20) {
            statistic(due, label: "Due Today", p: p)
            Rectangle().fill(p.rule).frame(width: 1, height: 45).accessibilityHidden(true)
            statistic(new, label: "New Cards Available", p: p)
        }
    }

    private func statistic(_ count: Int, label: String, p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(count.formatted(.number.locale(.recallEnglish)))
                .font(.system(size: 40, weight: .medium)).tracking(-1.4).monospacedDigit()
                .foregroundStyle(p.green)
            Text(label).font(.callout).foregroundStyle(p.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct CardArtwork: View {
    let p: Palette

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width * 0.79
            let height = width * 0.69
            ZStack {
                RoundedRectangle(cornerRadius: 11)
                    .fill(p.wash)
                    .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(p.rule) }
                    .frame(width: width, height: height)
                    .rotationEffect(.degrees(13))
                    .offset(x: 7, y: 8)

                RoundedRectangle(cornerRadius: 11)
                    .fill(p.paper)
                    .overlay(alignment: .leading) {
                        VStack(alignment: .leading, spacing: 8) {
                            Circle().fill(p.green).frame(width: 7, height: 7)
                            Capsule().fill(p.rule).frame(width: width * 0.54, height: 3)
                            Capsule().fill(p.rule).frame(width: width * 0.33, height: 3)
                        }
                        .padding(.leading, 18)
                    }
                    .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(p.rule) }
                    .frame(width: width, height: height)
                    .rotationEffect(.degrees(-9))
                    .offset(x: -4, y: -3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

struct ReviewScreen: View {
    let app: AppState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        VStack(spacing: 13) {
            header(p)
            if let card = app.active {
                cardBody(card, p)
                if app.revealed { ratings(p) }
            } else {
                Spacer()
                VStack(alignment: .leading, spacing: 17) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(p.green)
                        .accessibilityHidden(true)
                    SectionHeading(title: "Session Complete", subtitle: summary)
                    Button(app.studyDeck == nil ? "Back to Today" : "Back to Deck") { app.pause() }
                        .buttonStyle(StudyButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(26)
                .frame(maxWidth: 580, alignment: .leading)
                .paperCard(p)
                Spacer()
            }
        }
        .frame(maxWidth: 740)
        .padding(.horizontal, 31)
        .padding(.vertical, 23)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        if app.reviewed == 1 { return "1 review saved." }
        return "\(app.reviewed) reviews saved."
    }

    private func header(_ p: Palette) -> some View {
        HStack(spacing: 15) {
            Button { app.pause() } label: {
                Label("Back", systemImage: "chevron.left")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Exit review (Esc)")
            .frame(width: 86, alignment: .leading)

            VStack(spacing: 5) {
                let deck = app.active?.deck ?? app.studyDeck
                Text(deck.map(deckLabel) ?? "Today's Review")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.green)
                    .lineLimit(1)
                    .help(deck.map(deckLabel) ?? "Today's Review")
                if app.active != nil {
                    Text(app.remaining == 1 ? "1 card remaining" : "\(app.remaining.formatted(.number.locale(.recallEnglish))) cards remaining")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(p.muted)
                }
            }
            .frame(maxWidth: .infinity)

            Group {
                Button("Undo", systemImage: "arrow.uturn.backward") { app.undo() }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("z", modifiers: .command)
                    .help("Undo review (⌘Z)")
                    .disabled(!app.mayUndo)
                    .opacity(app.mayUndo ? 1 : 0)
                    .accessibilityHidden(!app.mayUndo)
            }
            .frame(width: 86, alignment: .trailing)
        }
    }

    private struct CardFace: Hashable {
        let id: UUID
        let revealed: Bool
    }

    private func cardBody(_ card: CardRecord, _ p: Palette) -> some View {
        GeometryReader { geometry in
            ScrollView {
                let front = CardPresentation.front(of: card)
                if app.revealed {
                    revealedCard(front: front, back: CardPresentation.back(of: card), p)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                } else {
                    VStack(spacing: 16) {
                        prompt(front, compact: false, p)
                            .padding(27)
                            .frame(maxWidth: 548, minHeight: 178)
                            .paperCard(p)

                        revealButton(p)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            }
            .defaultScrollAnchor(.top)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.automatic)
            .id(CardFace(id: card.id, revealed: app.revealed))
        }
    }

    private func revealedCard(front: [CardPart], back: [CardPart], _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 17) {
            prompt(front, compact: true, p)
            Rectangle().fill(p.rule).frame(height: 1).accessibilityHidden(true)

            if let answer = CardPresentation.vocabularyAnswer(in: back) {
                vocabularyAnswer(answer, p)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Answer")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.muted)
                        .accessibilityAddTraits(.isHeader)
                    CardPartsView(parts: back, app: app, studyAudio: true, imageHeight: 190, compactAudio: true)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 21)
        .frame(maxWidth: 680, alignment: .leading)
        .paperCard(p)
    }

    @ViewBuilder
    private func prompt(_ parts: [CardPart], compact: Bool, _ p: Palette) -> some View {
        if let vocabulary = CardPresentation.vocabulary(in: parts) {
            let media = parts.filter { $0.kind != .text }
            if compact {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 17) {
                        vocabularyHeading(vocabulary.word, pronunciation: vocabulary.pronunciation, compact: true, p)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        CardPartsView(parts: media, app: app, studyAudio: true, audioTitle: "Play Pronunciation",
                                      imageHeight: 148, compactAudio: true)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        vocabularyHeading(vocabulary.word, pronunciation: vocabulary.pronunciation, compact: true, p)
                        CardPartsView(parts: media, app: app, studyAudio: true, audioTitle: "Play Pronunciation",
                                      imageHeight: 148, compactAudio: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 13) {
                    vocabularyHeading(vocabulary.word, pronunciation: vocabulary.pronunciation, compact: false, p)
                    CardPartsView(parts: media, app: app, studyAudio: true,
                                  audioTitle: "Play Pronunciation", centered: true)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            CardPartsView(parts: parts, app: app, prominent: true, studyAudio: true,
                          imageHeight: compact ? 148 : 260, compactAudio: compact)
        }
    }

    private func vocabularyHeading(_ word: String, pronunciation: String, compact: Bool, _ p: Palette) -> some View {
        VStack(alignment: compact ? .leading : .center, spacing: compact ? 3 : 7) {
            Text(word)
                .font(.system(size: compact ? 34 : 48, weight: .semibold))
                .tracking(compact ? -0.9 : -1.5)
                .multilineTextAlignment(compact ? .leading : .center)
                .textSelection(.enabled)
            Text(pronunciation)
                .font(.system(size: compact ? 14 : 18))
                .foregroundStyle(p.muted)
                .textSelection(.enabled)
        }
    }

    private func vocabularyAnswer(_ answer: CardPresentation.VocabularyAnswer, _ p: Palette) -> some View {
        let definitions = VStack(alignment: .leading, spacing: 16) {
            answerSection("Meaning", text: answer.meaning, audio: answer.meaningAudio, audioTitle: "Play Meaning", p)
            answerSection("Example", text: answer.example, audio: answer.exampleAudio, audioTitle: "Play Example", p)
            if !answer.otherAudio.isEmpty {
                CardPartsView(parts: answer.otherAudio, app: app, studyAudio: true, compactAudio: true)
            }
        }

        return ViewThatFits(in: .horizontal) {
            if !answer.images.isEmpty {
                HStack(alignment: .top, spacing: 19) {
                    definitions.frame(minWidth: 232, maxWidth: .infinity, alignment: .leading)
                    CardPartsView(parts: answer.images, app: app, imageHeight: 150)
                        .frame(width: 184, alignment: .topLeading)
                }

                VStack(alignment: .leading, spacing: 15) {
                    definitions
                    CardPartsView(parts: answer.images, app: app, imageHeight: 150)
                }
            } else {
                definitions
            }
        }
    }

    private func answerSection(_ title: String, text: String, audio: [CardPart], audioTitle: String, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.muted)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.system(size: 16))
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !audio.isEmpty {
                CardPartsView(parts: audio, app: app, studyAudio: true, audioTitle: audioTitle, compactAudio: true)
            }
        }
    }

    private func revealButton(_ p: Palette) -> some View {
        VStack(spacing: 7) {
            Text("Space")
                .font(.caption)
                .foregroundStyle(p.muted)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .paperCard(p, radius: 5)
                .accessibilityHidden(true)
            Button("Show Answer") { app.reveal() }
                .buttonStyle(StudyButton(primary: true))
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityHint("Press Space to show the answer.")
        }
        .frame(maxWidth: .infinity)
    }

    private func ratings(_ p: Palette) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                ratingButtons(p)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible())], spacing: 7) {
                ratingButtons(p)
            }
        }
        .frame(maxWidth: 680)
    }

    private func ratingButtons(_ p: Palette) -> some View {
        ForEach(CardRating.allCases) { rating in
            let choice = app.choices[rating]
            let shortcut = String(rating.rawValue)
            let nextReview = interval(choice)
            let accent = ratingAccent(rating, dark: p.dark)
            Button { app.rate(rating) } label: {
                HStack(alignment: .top, spacing: 9) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rating.label)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(nextReview)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(p.muted)
                    }
                    Spacer(minLength: 0)
                    Text(shortcut)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(accent)
                        .frame(width: 20, height: 19)
                        .background(p.paper, in: RoundedRectangle(cornerRadius: 4))
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(accent.opacity(0.32)) }
                        .accessibilityHidden(true)
                }
                .frame(minWidth: 78, maxWidth: .infinity, minHeight: 35, alignment: .topLeading)
            }
            .buttonStyle(ReviewRatingButtonStyle(palette: p, accent: accent))
            .keyboardShortcut(KeyEquivalent(Character(shortcut)), modifiers: [])
            .disabled(choice == nil)
            .accessibilityLabel(rating.label)
            .accessibilityValue(nextReview)
            .accessibilityHint("Press \(shortcut) to rate the card.")
        }
    }

    private func ratingAccent(_ rating: CardRating, dark: Bool) -> Color {
        switch rating {
        case .again: Color(hex: dark ? 0xF0A098 : 0x913E37)
        case .hard: Color(hex: dark ? 0xE2BD79 : 0x775017)
        case .good: Color(hex: dark ? 0xB8D6AE : 0x3C623F)
        case .easy: Color(hex: dark ? 0xA5C7EF : 0x335E8A)
        }
    }

    private func interval(_ choice: StudyChoice?) -> String {
        guard let choice, let due = choice.schedule.due else { return "—" }
        let seconds = max(1, Int(due.timeIntervalSince(choice.event.date)))
        if seconds < 60 { return "< 1 min" }
        if seconds < 3_600 { return "\(seconds / 60) min" }
        if seconds < 86_400 { return "\(seconds / 3_600) h" }
        return seconds / 86_400 == 1 ? "1 day" : "\(seconds / 86_400) days"
    }
}

private struct ReviewRatingButtonStyle: ButtonStyle {
    let palette: Palette
    let accent: Color
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        let restingTint = palette.dark ? 0.12 : 0.09
        let tint = configuration.isPressed ? restingTint + 0.05 : restingTint
        return configuration.label
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background {
                shape.fill(palette.paper)
                    .overlay { shape.fill(accent.opacity(tint)) }
            }
            .overlay { shape.strokeBorder(accent.opacity(palette.dark ? 0.42 : 0.34)).allowsHitTesting(false) }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.5)
    }
}
