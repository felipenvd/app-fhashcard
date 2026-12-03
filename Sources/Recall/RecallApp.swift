import SwiftUI
import RecallCore

@main
struct RecallApp: App {
    @State private var state = AppState()

    var body: some Scene {
        Window("Recall", id: "principal") {
            MainWindow(state: state)
                .environment(\.locale, .recallEnglish)
                .frame(minWidth: 720, minHeight: 530)
                .onOpenURL { url in
                    state.prepare(url, kind: url.pathExtension.lowercased() == "relembra" ? .backup : .anki)
                }
        }
        .defaultSize(width: 1030, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Card") { state.newCard() }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(state.unavailable)
                Button("Import from Anki…") { state.pick(.anki) }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(state.unavailable || state.importKind != nil)
            }
            CommandGroup(after: .importExport) {
                Button("Export Backup…") { state.exportBackup() }
                    .disabled(state.unavailable || state.exporting)
                Button("Restore Backup…") { state.pick(.backup) }
                    .disabled(state.unavailable || state.importKind != nil)
            }
        }
    }
}

struct MainWindow: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var visibility: NavigationSplitViewVisibility = .all
    @State private var previousVisibility: NavigationSplitViewVisibility?

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        NavigationSplitView(columnVisibility: $visibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 216, max: 265)
        } detail: {
            Group {
                if state.unavailable {
                    ContentUnavailableView("Library Unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text("Close and reopen Recall to try again."))
                } else if state.studying {
                    ReviewScreen(app: state)
                } else {
                    switch state.destination ?? .today {
                    case .today: TodayScreen(app: state)
                    case .library: LibraryScreen(app: state, deck: nil)
                    case .deck(let deck): DeckScreen(app: state, deck: deck).id(deck)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.canvas)
            .foregroundStyle(p.ink)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if !state.studying {
                        Button { state.pick(.anki) } label: { Label("Import from Anki", systemImage: "tray.and.arrow.down") }
                            .help("Import from Anki (⌘I)")
                            .disabled(state.unavailable || state.importKind != nil)
                        Button { state.newCard() } label: { Label("New Card", systemImage: "plus") }
                            .help("New Card (⌘N)")
                            .disabled(state.unavailable)
                    }
                }
            }
        }
        .tint(p.green)
        .optionsPanelHost()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if state.importKind != nil || state.exporting { operationRibbon(p) }
        }
        .onChange(of: state.destination) { _, destination in
            state.selectedCard = nil
            if state.studying { state.pause() }
            if case .deck(let path) = destination { state.revealDeckInSidebar(path) }
        }
        .onChange(of: state.studying) { _, studying in
            if studying {
                previousVisibility = visibility
                visibility = .detailOnly
            } else if let previousVisibility {
                visibility = previousVisibility
                self.previousVisibility = nil
            }
        }
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { _ in state.refreshClock() }
        .sheet(item: $state.editor) { request in EditorScreen(app: state, request: request) }
        .sheet(item: $state.pendingImport, onDismiss: { state.dismissImport() }) { pending in
            ImportScreen(app: state, pending: pending)
        }
        .alert("Recall", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) {
            Button("OK", role: .cancel) { state.error = nil }
        } message: {
            Text(state.error ?? "")
        }
    }

    private var sidebar: some View {
        List(selection: $state.destination) {
            Section {
                sidebarLabel("Today", glyph: .today, selected: state.destination == .today).tag(Destination.today)
                sidebarLabel("Library", glyph: .library, selected: state.destination == .library).tag(Destination.library)
            }
            if !state.decks.isEmpty {
                Section("Decks") {
                    ForEach(state.deckOutline.visibleRows(expanded: state.expandedDecks)) { row in
                        sidebarRow(row).tag(Destination.deck(row.path))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onKeyPress(.rightArrow) {
            guard case .deck(let deck) = state.destination, state.deckOutline.hasChildren(in: deck),
                  !state.expandedDecks.contains(deck) else { return .ignored }
            state.expandDeck(deck, expanded: true)
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard case .deck(let deck) = state.destination else { return .ignored }
            if state.expandedDecks.contains(deck) {
                state.expandDeck(deck, expanded: false)
            } else if let parent = DeckOutline.ancestors(of: deck).last {
                state.destination = .deck(parent)
            } else {
                return .ignored
            }
            return .handled
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                OptionsButton(title: "Library Options", placement: .aboveLeading, items: [
                    OptionsItem(title: "Import from Anki…", symbol: "tray.and.arrow.down",
                                kind: .action(role: nil) { state.pick(.anki) }, enabled: state.importKind == nil),
                    OptionsItem(title: "Export Backup…", symbol: "square.and.arrow.up",
                                kind: .action(role: nil) { state.exportBackup() },
                                beginsSection: true, enabled: !state.exporting),
                    OptionsItem(title: "Restore Backup…", symbol: "arrow.clockwise",
                                kind: .action(role: nil) { state.pick(.backup) }, enabled: state.importKind == nil)
                ])
                .disabled(state.unavailable)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 13)
        }
    }

    private func sidebarLabel(_ title: String, glyph: SidebarGlyph, selected: Bool) -> some View {
        let palette = Palette(dark: scheme == .dark)
        return Label {
            Text(title)
        } icon: {
            glyph.image
                .resizable()
                .scaledToFit()
                .frame(width: 17, height: 17)
                .foregroundStyle(selected ? Color.white : palette.green)
                .accessibilityHidden(true)
        }
        .lineLimit(1)
    }

    private func sidebarRow(_ row: DeckOutline.Row) -> some View {
        let expanded = state.expandedDecks.contains(row.path)
        let content = HStack(spacing: 5) {
            if row.depth == 0 {
                sidebarLabel(row.title, glyph: SidebarGlyph.deck(named: row.path), selected: state.destination == .deck(row.path))
                    .help(deckLabel(row.path))
            } else {
                Text(row.title)
                    .lineLimit(1)
                    .help(deckLabel(row.path))
            }
            Spacer(minLength: 2)
            if row.hasChildren {
                Button {
                    state.expandDeck(row.path, expanded: !expanded)
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(expanded ? "Collapse" : "Expand") \(row.title)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .help(expanded ? "Collapse subdecks" : "Expand subdecks")
            }
        }
        .padding(.leading, row.depth == 0 ? 0 : 24 + CGFloat(min(6, row.depth)) * 13)
        return Group {
            if row.hasChildren {
                content.accessibilityAction(named: Text(expanded ? "Collapse subdecks" : "Expand subdecks")) {
                    state.expandDeck(row.path, expanded: !expanded)
                }
            } else {
                content
            }
        }
    }

    private func operationRibbon(_ p: Palette) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(state.exporting ? "Saving backup…" : "Reading file…")
                .font(.callout)
            Spacer()
            if state.importKind != nil {
                Button("Cancel") { state.cancelPreparation() }
            }
        }
        .padding(12)
        .background(p.paper)
    }
}

struct ImportScreen: View {
    let app: AppState
    let pending: PendingImport
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        let preview = pending.preview
        let valid = max(0, preview.cards.count - pending.duplicates)
        let unsupported = preview.unsupported.values.reduce(0, +)
        VStack(alignment: .leading, spacing: 20) {
            SectionHeading(title: pending.kind.title, subtitle: pending.file)
            HStack(spacing: 24) {
                metric("Cards to Add", valid, p)
                metric("Scheduled Cards", preview.scheduledCount, p)
                metric("Review History Entries", preview.historyCount, p)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard(p, radius: 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !preview.decks.isEmpty {
                        Text(preview.decks.sorted().map(deckLabel).joined(separator: ", "))
                            .font(.callout).foregroundStyle(p.ink)
                    }
                    if !preview.mediaFiles.isEmpty {
                        let count = preview.mediaFiles.count
                        Label(count == 1 ? "1 media file found." : "\(count) media files found.",
                              systemImage: "paperclip")
                    }
                    if pending.duplicates > 0 {
                        Label(pending.duplicates == 1 ? "1 matching card will keep its existing progress."
                              : "\(pending.duplicates) matching cards will keep their existing progress.",
                              systemImage: "rectangle.on.rectangle")
                    }
                    if preview.historyCount == 0 && preview.scheduledCount == 0 && pending.kind == .anki {
                        Label("No study progress found. To include it, enable scheduling information when exporting from Anki.", systemImage: "calendar.badge.exclamationmark")
                    }
                    if unsupported > 0 {
                        let names = preview.unsupported.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" }.joined(separator: ", ")
                        Label("Unsupported cards (\(unsupported)): \(names).", systemImage: "exclamationmark.triangle")
                    }
                    if !preview.missingMedia.isEmpty {
                        let names = preview.missingMedia.sorted().prefix(5).joined(separator: ", ")
                        Label("Missing media (\(preview.missingMedia.count)): \(names).", systemImage: "paperclip")
                    }
                }
                .font(.callout)
                .foregroundStyle(p.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button("Cancel") { app.dismissImport() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(pending.kind == .anki ? "Import" : "Restore") { app.apply(pending) }
                    .buttonStyle(StudyButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(valid == 0 && (pending.kind == .anki || preview.decks.isEmpty))
            }
        }
        .padding(28)
        .frame(width: 590, height: 370)
        .background(p.canvas)
    }

    private func metric(_ label: String, _ count: Int, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(count.formatted(.number.locale(.recallEnglish))).font(.system(size: 24, weight: .semibold)).monospacedDigit()
                .foregroundStyle(p.ink)
            Text(label).font(.caption).foregroundStyle(p.muted)
        }
        .accessibilityElement(children: .combine)
    }
}
