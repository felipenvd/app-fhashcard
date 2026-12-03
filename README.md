<h1 align="center">Recall</h1>

<p align="center">A native macOS flashcard app for spaced repetition and focused review.</p>

<p align="center">
  <a href="#build-and-run"><img alt="Built with SwiftUI" src="docs/badges/swiftui.svg"></a>
  <a href="#build-and-run"><img alt="Requires macOS 14 or later" src="docs/badges/macos.svg"></a>
  <a href="LICENSE"><img alt="MIT License" src="docs/badges/license.svg"></a>
</p>

![Recall’s Today dashboard with the deck sidebar, review queue, recent activity, and upcoming reviews](docs/recall-dashboard.png)

## Features

- **Spaced repetition.** Recall uses FSRS to schedule reviews. Press **Space** to reveal the answer and **1–4** to rate the card.
- **Anki import.** Bring your decks, scheduling, review history, and media from `.apkg` packages.
- **Rich flashcards.** Study with text, images, and audio. Browse and edit cards by deck or tag.
- **Study dashboard.** See what is due today, recent activity from both Anki and Recall, and the next seven days of reviews.
- **Local library.** Keep your decks and progress on your Mac and export backups when needed.

## Build and run

Use macOS 14 or later and a version of Xcode with Swift 5.10 or later.

```sh
./App/build.sh
open .build/App/Recall.app
```

You can also open `Package.swift` in Xcode. With an empty library, choose **Try a Sample Deck** on the **Today** screen.

## Import an Anki deck

1. In Anki, export your deck as an `.apkg` package. Include scheduling information and media to carry your progress and attachments over.
2. In Recall, choose **File → Import from Anki…** or press **⌘I**.
3. Check the preview for scheduled cards, history entries, and any missing media or unsupported cards. Choose **Import** when ready.

Recall supports common basic, reversed, and cloze templates. Use **File → Export Backup…** and **File → Restore Backup…** for Recall’s `.relembra` backups.

## Tests

```sh
swift test
```

The test suite uses synthetic modern and legacy Anki packages with text, images, audio, and review history.

## License

Recall is released under the [MIT License](LICENSE). Build output includes the third-party license notices in `Recall.app/Contents/Resources/Licenses/`.
