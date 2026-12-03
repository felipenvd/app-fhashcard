import SwiftUI
import AppKit
import AVFoundation
import Observation
import RecallCore
import UniformTypeIdentifiers

enum Destination: Hashable {
    case today, library, deck(String)
}

enum ImportKind: String {
    case anki, backup

    var title: String { self == .anki ? "Import from Anki" : "Restore Backup" }
    var symbol: String { self == .anki ? "tray.and.arrow.down" : "arrow.clockwise" }
    var ext: String { self == .anki ? "apkg" : "relembra" }
}

struct PendingImport: Identifiable {
    let id = UUID()
    let file: String
    let kind: ImportKind
    let preview: ImportPreview
    let duplicates: Int
}

struct EditorRequest: Identifiable {
    let id = UUID()
    let card: CardRecord?
    let deck: String
}

@MainActor @Observable
final class AppState {
    var destination: Destination? = .today
    var cards: [CardRecord] = []
    var decks: [String] = []
    private(set) var deckOutline = DeckOutline([])
    private(set) var expandedDecks: Set<String> = []
    var selectedCard: UUID?
    var editor: EditorRequest? {
        didSet {
            if oldValue?.id != editor?.id {
                editorMedia?.discardTemporaryFiles()
                editorMedia = nil
            }
        }
    }
    var pendingImport: PendingImport? {
        didSet { if oldValue?.id != pendingImport?.id { oldValue?.preview.discard() } }
    }
    var importKind: ImportKind?
    var exporting = false
    var error: String?
    var notice: String?
    var unavailable = false
    var now = Date.now

    var studying = false
    var studyDeck: String?
    var reviewed = 0
    private(set) var remaining = 0
    var focusedID: UUID?
    var revealed = false
    var choices: [CardRating: StudyChoice] = [:]
    private var newCardOrder: [String: Bool] = [:]
    private var lastReview: CardRecord?
    @ObservationIgnored private var orderFile: URL?
    @ObservationIgnored private var sidebarFile: URL?
    @ObservationIgnored private var shuffleSeed: UInt64 = 0
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var worker: Task<ImportPreview, Error>?
    @ObservationIgnored private var importID: UUID?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var editorMedia: MediaStorage?

    init() {
        do {
            let directory: URL
            if let custom = ProcessInfo.processInfo.environment["RELEMBRA_DATA_DIR"] {
                directory = URL(fileURLWithPath: custom, isDirectory: true)
            } else {
                let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                // Keep the existing library and preferences at their original path.
                directory = support.appendingPathComponent("Relembra", isDirectory: true)
            }
            store = try LibraryStore(directory: directory)
            let file = directory.appendingPathComponent("Ordem de estudo.json")
            orderFile = file
            if let data = try? Data(contentsOf: file) {
                newCardOrder = (try? JSONDecoder().decode([String: Bool].self, from: data)) ?? [:]
            }
            let sidebar = directory.appendingPathComponent("Baralhos expandidos.json")
            sidebarFile = sidebar
            if let data = try? Data(contentsOf: sidebar) {
                expandedDecks = (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
            }
            try reload()
        } catch {
            unavailable = true
            show(error)
        }
    }

    var active: CardRecord? { cards.first { $0.id == focusedID } }
    var mayUndo: Bool { lastReview != nil && studying }
    var selected: CardRecord? { cards.first { $0.id == selectedCard } }

    func queue(deck: String?) -> (due: [CardRecord], new: [CardRecord]) {
        StudyPlanner.queue(cards, now: now, deck: deck, newCardOrder: newCardOrder, shuffleSeed: shuffleSeed)
    }

    func revealDeckInSidebar(_ deck: String) {
        saveExpansion(expandedDecks.union(DeckOutline.ancestors(of: deck)))
    }

    func expandDeck(_ deck: String, expanded: Bool) {
        guard deckOutline.hasChildren(in: deck) else { return }
        var groups = expandedDecks
        if expanded {
            groups.insert(deck)
        } else {
            groups.remove(deck)
        }
        saveExpansion(groups)
        if !expanded, !expandedDecks.contains(deck),
           case .deck(let child) = destination, child.hasPrefix(deck + "::") {
            destination = .deck(deck)
        }
    }

    private func saveExpansion(_ groups: Set<String>) {
        guard groups != expandedDecks, let sidebarFile else { return }
        do {
            try JSONEncoder().encode(groups.sorted()).write(to: sidebarFile, options: .atomic)
            expandedDecks = groups
        } catch { show(error) }
    }

    func shufflesNewCards(in deck: String) -> Bool {
        StudyPlanner.shuffledNewCards(in: deck, preferences: newCardOrder)
    }

    func setShuffle(_ enabled: Bool, in deck: String) {
        guard let orderFile else { return }
        var updated = newCardOrder
        updated[deck] = enabled
        do {
            try JSONEncoder().encode(updated).write(to: orderFile, options: .atomic)
            newCardOrder = updated
        } catch { show(error) }
    }

    func cards(in deck: String?) -> [CardRecord] {
        guard let deck else { return cards }
        return cards.filter { $0.deck == deck || $0.deck.hasPrefix(deck + "::") }
    }

    func resetStudySchedule(in deck: String) -> Int? {
        guard let store else { return nil }
        do {
            let count = try store.resetStudySchedule(in: deck)
            try reload()
            return count
        } catch {
            show(error)
            return nil
        }
    }

    func refreshClock() {
        now = .now
    }

    private func reload() throws {
        guard let store else { return }
        cards = try store.records()
        let updatedDecks = try store.decks()
        if updatedDecks != decks {
            decks = updatedDecks
            deckOutline = DeckOutline(updatedDecks)
        }
        now = .now
    }

    func newCard() {
        let deck: String
        if case .deck(let name) = destination { deck = name } else { deck = decks.first ?? "My Cards" }
        editor = EditorRequest(card: nil, deck: deck)
    }

    func edit(_ card: CardRecord) {
        editor = EditorRequest(card: card, deck: card.deck)
    }

    func save(_ record: CardRecord, isNew: Bool, reversed: Bool) throws {
        guard let store else { throw LibraryError("The library couldn't be opened.") }
        var files: [String: URL] = [:]
        for part in record.content.front + record.content.back where part.kind != .text {
            if let url = editorMedia?.url(for: part) { files[part.value] = url }
        }
        if isNew {
            var records = [record]
            if reversed {
                let content = CardContent(front: record.content.back, back: record.content.front, tags: record.content.tags)
                records.append(CardRecord(deck: record.deck, content: content))
            }
            _ = try store.insert(records, decks: [record.deck], media: files)
        } else {
            try store.change(record, media: files)
        }
        try reload()
        selectedCard = record.id
        editor = nil
    }

    func remove(_ card: CardRecord) {
        do {
            try store?.remove(card.id)
            try reload()
            selectedCard = nil
        } catch { show(error) }
    }

    func mediaURL(_ part: CardPart) -> URL? { store?.media.url(for: part) ?? editorMedia?.url(for: part) }

    func addMedia(_ url: URL, kind: PartKind) throws -> CardPart {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 150 * 1_024 * 1_024 else { throw LibraryError("Choose a media file no larger than 150 MB.") }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try addMedia(data, name: url.lastPathComponent, kind: kind)
    }

    func addMedia(_ data: Data, name: String, kind: PartKind) throws -> CardPart {
        let storage: MediaStorage
        if let editorMedia {
            storage = editorMedia
        } else {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-edit-\(UUID())", isDirectory: true)
            storage = try MediaStorage(directory: directory)
            editorMedia = storage
        }
        return try storage.save(data, as: name, kind: kind)
    }

    func play(_ part: CardPart) {
        guard let url = mediaURL(part) else { return }
        do {
            stopAudio()
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.prepareToPlay()
            guard audio.play() else { throw LibraryError("This audio couldn't be played.") }
            player = audio
        } catch {
            self.error = "Couldn't play \(part.label ?? "this audio"). Check whether macOS supports the file format."
        }
    }

    func stopAudio() {
        player?.stop()
        player = nil
    }

    func pick(_ kind: ImportKind) {
        guard store != nil, worker == nil else { return }
        let panel = NSOpenPanel()
        panel.title = kind.title
        panel.prompt = "Choose"
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: kind.ext) ?? .data]
        if panel.runModal() == .OK, let url = panel.url { prepare(url, kind: kind) }
    }

    func prepare(_ url: URL, kind: ImportKind) {
        guard store != nil else { return }
        cancelPreparation()
        pendingImport = nil
        notice = nil
        let id = UUID()
        importID = id
        importKind = kind
        let work = Task.detached(priority: .userInitiated) { () throws -> ImportPreview in
            switch kind {
            case .anki: return try AnkiImporter.prepare(url)
            case .backup: return try LibraryBackup.read(url)
            }
        }
        worker = work
        Task {
            do {
                let preview = try await work.value
                guard importID == id else { preview.discard(); return }
                let ids = Set(cards.map(\.id))
                var sources = Set(cards.compactMap(\.source))
                let duplicateCount = preview.cards.reduce(into: 0) { total, card in
                    if ids.contains(card.id) { total += 1 }
                    else if let source = card.source, !sources.insert(source).inserted { total += 1 }
                }
                pendingImport = PendingImport(file: url.lastPathComponent, kind: kind, preview: preview, duplicates: duplicateCount)
            } catch is CancellationError {
                // Cancellation leaves the library untouched.
            } catch {
                if importID == id { self.show(error) }
            }
            if importID == id { cancelPreparation() }
        }
    }

    func cancelPreparation() {
        importID = nil
        importKind = nil
        worker?.cancel()
        worker = nil
    }

    func dismissImport() {
        pendingImport = nil
    }

    func apply(_ pending: PendingImport) {
        guard let store else { dismissImport(); return }
        do {
            let preview = pending.preview
            let count = try store.insert(preview.cards, decks: preview.decks, media: preview.mediaFiles)
            try reload()
            destination = .today
            pause()
            if count > 1 { notice = "\(count) cards added." }
            else if count == 1 { notice = "1 card added." }
            else { notice = "The cards in this file are already in your library." }
        } catch { show(error) }
        dismissImport()
    }

    func exportBackup() {
        guard let store, !exporting else { return }
        let panel = NSSavePanel()
        panel.title = "Export Backup"
        panel.prompt = "Save Backup"
        panel.allowedContentTypes = [UTType(filenameExtension: ImportKind.backup.ext) ?? .data]
        panel.nameFieldStringValue = "Recall-\(Date.now.formatted(.iso8601.year().month().day())).\(ImportKind.backup.ext)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = cards
        let decks = decks
        let media = store.media
        exporting = true
        Task {
            do {
                try await Task.detached(priority: .utility) {
                    try LibraryBackup.save(cards: snapshot, decks: decks, media: media, to: url)
                }.value
                notice = "Backup saved."
            } catch { show(error) }
            exporting = false
        }
    }

    func installExample() {
        let examples = [
            ("Which phrase means “without planning or expecting it”?", "By chance.\n\nWe met by chance at the bookstore."),
            ("What does “eventually” mean?", "In the end, often after some time.\n\nShe eventually found her keys."),
            ("Complete the sentence.\nI’m looking forward ___ seeing you.", "To.\n\nI’m looking forward to seeing you."),
            ("When do you use “since” to talk about time?", "Use it to indicate when something started.\n\nI’ve lived here since 2022."),
            ("What phrase means something was worth the effort?", "It was worth it.\n\nThe long walk was worth it.")
        ]
        let deck = "Everyday English"
        do {
            let records = examples.enumerated().map { index, pair in
                CardRecord(deck: deck, source: "example:\(index)",
                           content: CardContent(front: [CardPart(.text, pair.0)], back: [CardPart(.text, pair.1)]),
                           added: Date.now.addingTimeInterval(Double(index) / 1_000))
            }
            _ = try store?.insert(records, decks: [deck])
            try reload()
            notice = "Sample deck added."
        } catch { show(error) }
    }

    func start(deck: String? = nil) {
        refreshClock()
        studyDeck = deck
        shuffleSeed = UInt64.random(in: UInt64.min...UInt64.max)
        reviewed = 0
        lastReview = nil
        studying = true
        advance()
    }

    func pause() {
        studying = false
        focusedID = nil
        remaining = 0
        revealed = false
        choices = [:]
        lastReview = nil
        stopAudio()
    }

    func reveal() {
        guard let active, !revealed else { return }
        do {
            choices = try StudyPlanner.choices(for: active, now: .now)
            revealed = true
        } catch { show(error) }
    }

    func rate(_ rating: CardRating) {
        guard let active, let option = choices[rating], revealed, let store else { return }
        do {
            try store.update(active.id, schedule: option.schedule, history: active.history + [option.event])
            lastReview = active
            reviewed += 1
            try reload()
            advance()
        } catch { show(error) }
    }

    func undo() {
        guard let lastReview, mayUndo, let store else { return }
        do {
            try store.update(lastReview.id, schedule: lastReview.schedule, history: lastReview.history)
            self.lastReview = nil
            reviewed = max(0, reviewed - 1)
            try reload()
            advance()
        } catch { show(error) }
    }

    private func advance() {
        stopAudio()
        choices = [:]
        revealed = false
        let waiting = queue(deck: studyDeck)
        remaining = waiting.due.count + waiting.new.count
        focusedID = waiting.due.first?.id ?? waiting.new.first?.id
    }

    func show(_ error: Error) { self.error = error.localizedDescription }
}
