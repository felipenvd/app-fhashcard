import AppKit
import SwiftUI
import RecallCore
import UniformTypeIdentifiers

struct LibraryScreen: View {
    let app: AppState
    let deck: String?
    var onBack: (() -> Void)?

    @State private var search = ""
    @State private var tag: String?
    @State private var confirmingDeletion = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        let all = app.cards(in: deck)
        let tags = Set(all.flatMap(\.content.tags)).sorted()
        let filtered = filter(all)
        VStack(alignment: .leading, spacing: 19) {
            header(all.count)
            if all.isEmpty {
                Spacer()
                ContentUnavailableView("No Cards", systemImage: "rectangle.stack",
                                    description: Text("Create a card or import an Anki deck."))
                Spacer()
            } else {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(p.muted)
                        TextField("Search Cards", text: $search)
                            .textFieldStyle(.plain)
                            .accessibilityLabel("Search Cards")
                        if !search.isEmpty {
                            Button("Clear Search", systemImage: "xmark.circle.fill") { search = "" }
                                .labelStyle(.iconOnly).buttonStyle(.plain)
                        }
                    }
                    .padding(9)
                    .paperCard(p, radius: 8)

                    if !tags.isEmpty {
                        Menu {
                            Button("All Tags") { tag = nil }
                            ForEach(tags, id: \.self) { value in Button(value) { tag = value } }
                        } label: {
                            Label(tag ?? "Tags", systemImage: "tag")
                                .lineLimit(1)
                        }
                        .fixedSize()
                    }
                }
                if filtered.isEmpty {
                    Spacer()
                    ContentUnavailableView.search(text: search)
                    Spacer()
                } else {
                    cardsPanel(filtered, p)
                }
            }
        }
        .padding(25)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: deck) { _, _ in search = ""; tag = nil }
        .onChange(of: search) { _, _ in clearHiddenSelection(filtered) }
        .onChange(of: tag) { _, _ in clearHiddenSelection(filtered) }
        .confirmationDialog("Delete Card?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
            Button("Delete Card and History", role: .destructive) {
                if let card = app.selected { app.remove(card) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deleting this card also deletes its review history.")
        }
    }

    private func header(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let onBack {
                Button("Back to Deck", systemImage: "chevron.left", action: onBack)
                    .buttonStyle(.borderless)
            }
            let total = count == 1 ? "1 card" : "\(count.formatted(.number.locale(.recallEnglish))) cards"
            let subtitle = deck.map { "\(deckLabel($0)) · \(total)" } ?? total
            SectionHeading(title: deck == nil ? "Library" : "Deck Cards", subtitle: subtitle)
        }
    }

    private func clearHiddenSelection(_ cards: [CardRecord]) {
        if !cards.contains(where: { $0.id == app.selectedCard }) { app.selectedCard = nil }
    }

    private func filter(_ cards: [CardRecord]) -> [CardRecord] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return cards.filter { card in
            if let tag, !card.content.tags.contains(tag) { return false }
            guard !query.isEmpty else { return true }
            return (card.content.front + card.content.back).contains {
                ($0.kind == .text ? $0.value : ($0.label ?? "")).localizedStandardContains(query)
            } || card.content.tags.contains { $0.localizedStandardContains(query) }
        }
    }

    private func cardsPanel(_ cards: [CardRecord], _ p: Palette) -> some View {
        HSplitView {
            List(selection: Binding(get: { app.selectedCard }, set: { app.selectedCard = $0 })) {
                ForEach(cards) { card in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(CardPresentation.title(of: card))
                            .font(.system(size: 14, weight: .medium))
                            .lineLimit(2)
                        HStack(spacing: 5) {
                            if deck != card.deck {
                                Text(deckLabel(card.deck)).lineLimit(1)
                            }
                            if card.schedule.suspended {
                                Image(systemName: "pause.circle").accessibilityLabel("Suspended")
                            }
                            if (card.content.front + card.content.back).contains(where: { $0.kind == .audio }) {
                                Image(systemName: "speaker.wave.2").accessibilityLabel("Contains audio")
                            }
                            if (card.content.front + card.content.back).contains(where: { $0.kind == .image }) {
                                Image(systemName: "photo").accessibilityLabel("Contains an image")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 5)
                    .tag(card.id)
                    .contextMenu {
                        Button("Edit Card") { app.edit(card) }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .frame(minWidth: 175, idealWidth: 290)
            .scrollContentBackground(.hidden)
            .background(p.paper)

            if let card = app.selected {
                detail(card, p)
                    .frame(minWidth: 215, maxWidth: .infinity, maxHeight: .infinity)
                    .background(p.paper)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(p.rule).allowsHitTesting(false) }
    }

    private func detail(_ card: CardRecord, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Close Preview", systemImage: "sidebar.right") { app.selectedCard = nil }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Close Preview")
                if card.schedule.suspended {
                    Label("Suspended", systemImage: "pause.circle").font(.caption).foregroundStyle(p.muted)
                } else if let due = card.schedule.due {
                    Label(due.formatted(Date.FormatStyle(date: .abbreviated, locale: .recallEnglish)), systemImage: "calendar")
                        .font(.caption).foregroundStyle(p.muted)
                        .accessibilityLabel("Next review: \(due.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: .recallEnglish)))")
                } else {
                    Text("New").font(.caption).foregroundStyle(p.muted)
                }
                Spacer()
                Button("Edit", systemImage: "pencil") { app.edit(card) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Edit Card")
                Menu {
                    Button("Delete Card…", role: .destructive) { confirmingDeletion = true }
                } label: {
                    Label("Card options", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    CardPartsView(parts: CardPresentation.front(of: card), app: app)
                    Divider()
                    CardPartsView(parts: card.content.back, app: app)
                    if !card.content.tags.isEmpty {
                        Label(card.content.tags.joined(separator: ", "), systemImage: "tag")
                            .font(.caption).foregroundStyle(p.muted)
                    }
                    if !card.history.isEmpty {
                        DisclosureGroup("Review History (\(card.history.count))") {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(Array(card.history.reversed().enumerated()), id: \.offset) { _, event in
                                    HStack {
                                        Text(event.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .recallEnglish)))
                                        Spacer()
                                        Text(CardRating(rawValue: event.rating)?.label ?? "Manual Adjustment")
                                    }.font(.caption)
                                }
                            }
                            .padding(.top, 6)
                        }
                        .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
    }
}

private struct DraftPart: Identifiable {
    var id = UUID()
    var part: CardPart

    static func from(_ parts: [CardPart]) -> [DraftPart] {
        let parts = parts.isEmpty ? [CardPart(.text, "")] : parts
        return parts.map { DraftPart(part: $0) }
    }
}

struct EditorScreen: View {
    let app: AppState
    let request: EditorRequest

    @State private var front: [DraftPart]
    @State private var back: [DraftPart]
    @State private var deck: String
    @State private var tags: String
    @State private var reversed = false
    @State private var preview = false
    @State private var localError: String?
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: UUID?

    init(app: AppState, request: EditorRequest) {
        self.app = app
        self.request = request
        _front = State(initialValue: DraftPart.from(request.card?.content.front ?? []))
        _back = State(initialValue: DraftPart.from(request.card?.content.back ?? []))
        _deck = State(initialValue: request.deck)
        _tags = State(initialValue: request.card?.content.tags.joined(separator: ", ") ?? "")
    }

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        let creating = request.card == nil
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                SectionHeading(title: creating ? "New Card" : "Edit Card")
                Spacer()
                Toggle("Preview", isOn: $preview).toggleStyle(.switch).controlSize(.small)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    HStack(alignment: .top, spacing: 13) {
                        side("Front", parts: $front, p: p)
                        side("Back", parts: $back, p: p)
                    }
                    HStack(alignment: .top, spacing: 15) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Deck").font(.caption).foregroundStyle(p.muted)
                            HStack(spacing: 6) {
                                TextField("Deck", text: $deck).labelsHidden()
                                    .accessibilityLabel("Deck")
                                if !app.decks.isEmpty {
                                    Menu {
                                        ForEach(app.decks, id: \.self) { name in Button(deckLabel(name)) { deck = name } }
                                    } label: {
                                        Image(systemName: "chevron.down")
                                            .accessibilityLabel("Existing decks")
                                    }
                                    .menuIndicator(.hidden)
                                    .fixedSize()
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Tags").font(.caption).foregroundStyle(p.muted)
                            TextField("Separate with commas", text: $tags).accessibilityLabel("Tags")
                        }
                    }
                    if creating { Toggle("Also Create a Reversed Card", isOn: $reversed) }
                }
            }
            HStack {
                Button("Cancel") { app.editor = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save Card", action: save)
                    .buttonStyle(StudyButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(cardParts(front).isEmpty || cardParts(back).isEmpty || deck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 630, height: 490)
        .background(p.canvas)
        .foregroundStyle(p.ink)
        .task { focused = front.first(where: { $0.part.kind == .text })?.id }
        .alert("Unable to Complete", isPresented: Binding(get: { localError != nil }, set: { if !$0 { localError = nil } })) {
            Button("OK", role: .cancel) { localError = nil }
        } message: {
            Text(localError ?? "")
        }
    }

    private func side(_ title: String, parts: Binding<[DraftPart]>, p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if preview {
                CardPartsView(parts: cardParts(parts.wrappedValue), app: app)
            } else {
                ForEach(parts) { $draft in
                    if draft.part.kind == .text {
                        TextEditor(text: $draft.part.value)
                            .font(.body)
                            .foregroundStyle(p.ink)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 80, maxHeight: 130)
                            .accessibilityLabel(title)
                            .focused($focused, equals: draft.id)
                    } else {
                        HStack {
                            CardPartsView(parts: [draft.part], app: app)
                            Button("Remove Attachment", systemImage: "xmark.circle") {
                                let id = draft.id
                                parts.wrappedValue.removeAll { $0.id == id }
                            }
                            .buttonStyle(.borderless).labelStyle(.iconOnly)
                        }
                    }
                }
                Menu {
                    Button("Attach Image…", systemImage: "photo") { attach(.image, into: parts) }
                    Button("Paste Image", systemImage: "clipboard") { pasteImage(into: parts) }
                    Button("Attach Audio…", systemImage: "waveform") { attach(.audio, into: parts) }
                    Button("Add Text", systemImage: "text.alignleft") { parts.wrappedValue.append(DraftPart(part: CardPart(.text, ""))) }
                } label: {
                    Label("Add Content", systemImage: "paperclip")
                }
                .fixedSize()
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
        .paperCard(p, radius: 9)
    }

    private func cardParts(_ drafts: [DraftPart]) -> [CardPart] {
        drafts.compactMap { draft in
            var part = draft.part
            guard part.kind == .text else { return part }
            part.value = part.value.trimmingCharacters(in: .whitespacesAndNewlines)
            return part.value.isEmpty ? nil : part
        }
    }

    private func save() {
        let name = deck.components(separatedBy: "::").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard name.allSatisfy({ !$0.isEmpty }) else { localError = "Enter a name for each level of the deck."; return }
        let tags = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let content = CardContent(front: cardParts(front), back: cardParts(back), tags: tags)
        var record = request.card ?? CardRecord(deck: deck, content: content)
        record.deck = name.joined(separator: "::")
        record.content = content
        do {
            try app.save(record, isNew: request.card == nil, reversed: reversed)
        } catch { localError = error.localizedDescription }
    }

    private func attach(_ kind: PartKind, into parts: Binding<[DraftPart]>) {
        let panel = NSOpenPanel()
        panel.prompt = "Attach"
        panel.allowedContentTypes = [kind == .image ? .image : .audio]
        if panel.runModal() == .OK, let url = panel.url {
            do { parts.wrappedValue.append(DraftPart(part: try app.addMedia(url, kind: kind))) }
            catch { localError = error.localizedDescription }
        }
    }

    private func pasteImage(into parts: Binding<[DraftPart]>) {
        guard let image = NSImage(pasteboard: .general), let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else {
            localError = "Copy an image to the clipboard first."
            return
        }
        do { parts.wrappedValue.append(DraftPart(part: try app.addMedia(png, name: "Pasted Image.png", kind: .image))) }
        catch { localError = error.localizedDescription }
    }
}
