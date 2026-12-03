import SwiftUI
import RecallCore

extension Locale {
    static let recallEnglish = Locale(identifier: "en_US")
}

struct Palette {
    var dark: Bool
    var canvas: Color { dark ? Color(hex: 0x202522) : Color(hex: 0xF2F2EB) }
    var paper: Color { dark ? Color(hex: 0x2A302C) : Color(hex: 0xFCFCF6) }
    var ink: Color { dark ? Color(hex: 0xECF0E7) : Color(hex: 0x252E26) }
    var muted: Color { dark ? Color(hex: 0xB4BEB0) : Color(hex: 0x536057) }
    var green: Color { dark ? Color(hex: 0xB1CFAD) : Color(hex: 0x2D573C) }
    var button: Color { dark ? Color(hex: 0xB1CFAD) : Color(hex: 0x365B41) }
    var buttonText: Color { dark ? Color(hex: 0x202C22) : Color(hex: 0xFAFDF7) }
    var rule: Color { dark ? Color(hex: 0x465249) : Color(hex: 0xCDD6C9) }
    var wash: Color { dark ? Color(hex: 0x333E36) : Color(hex: 0xE5ECE0) }
}

extension Color {
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 255) / 255
        let green = Double((hex >> 8) & 255) / 255
        let blue = Double(hex & 255) / 255
        self.init(red: red, green: green, blue: blue)
    }
}

struct StudyButton: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    var primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        let p = Palette(dark: scheme == .dark)
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(primary ? p.buttonText : p.ink)
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background(primary ? p.button : p.paper, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? .clear : p.rule).allowsHitTesting(false) }
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.5)
    }
}

struct SectionHeading: View {
    var title: String
    var subtitle: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 39, weight: .semibold))
                .tracking(-1.7)
                .foregroundStyle(p.ink)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(p.muted)
            }
        }
    }
}

extension View {
    func paperCard(_ p: Palette, radius: CGFloat = 14) -> some View {
        background(p.paper, in: RoundedRectangle(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(p.rule).allowsHitTesting(false) }
    }
}

func deckLabel(_ path: String) -> String { path.replacingOccurrences(of: "::", with: " › ") }

struct CardPartsView: View {
    let parts: [CardPart]
    let app: AppState
    var prominent = false
    var studyAudio = false
    var audioTitle: String?
    var centered = false
    var imageHeight: CGFloat = 260
    var compactAudio = false

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(dark: scheme == .dark)
        let firstText = parts.firstIndex { $0.kind == .text }
        let audioIndices = parts.indices.filter { parts[$0].kind == .audio }
        VStack(alignment: centered ? .center : .leading, spacing: 12) {
            ForEach(rows, id: \.self) { indices in
                if indices.count == 1, let index = indices.first {
                    partView(index, highlight: prominent && index == firstText, audioIndices: audioIndices, palette)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            audioButtons(indices, audioIndices, palette)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: centered ? .center : .leading, spacing: 8) {
                            audioButtons(indices, audioIndices, palette)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    private var rows: [[Int]] {
        var result: [[Int]] = []
        for index in parts.indices {
            if studyAudio, index > 0, parts[index].kind == .audio, parts[index - 1].kind == .audio {
                result[result.count - 1].append(index)
            } else {
                result.append([index])
            }
        }
        return result
    }

    @ViewBuilder
    private func partView(_ index: Int, highlight: Bool, audioIndices: [Int], _ palette: Palette) -> some View {
        let part = parts[index]
        switch part.kind {
        case .text:
            Text(part.value)
                .font(.system(size: highlight ? 29 : 16, weight: highlight ? .medium : .regular))
                .tracking(highlight ? -0.45 : 0)
                .lineSpacing(5)
                .foregroundStyle(palette.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .image:
            if let url = app.mediaURL(part), let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: min(550, max(64, image.size.width)),
                           maxHeight: min(imageHeight, max(64, image.size.height)), alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .accessibilityLabel(part.label ?? "Card image")
            } else {
                Label(part.label ?? "Image Unavailable", systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(palette.muted)
                    .accessibilityLabel("Image unavailable. \(part.label ?? "")")
            }
        case .audio:
            audioButton(index, audioIndices, palette)
        }
    }

    private func audioButtons(_ indices: [Int], _ audioIndices: [Int], _ palette: Palette) -> some View {
        ForEach(indices, id: \.self) { index in
            audioButton(index, audioIndices, palette)
        }
    }

    @ViewBuilder
    private func audioButton(_ index: Int, _ audioIndices: [Int], _ palette: Palette) -> some View {
        let part = parts[index]
        if app.mediaURL(part) != nil {
            let baseTitle = studyAudio ? (audioTitle ?? "Play Audio") : (part.label ?? "Play Audio")
            let position = (audioIndices.firstIndex(of: index) ?? 0) + 1
            let title = studyAudio && audioIndices.count > 1 ? "\(baseTitle) \(position)" : baseTitle
            if compactAudio {
                Button { app.play(part) } label: {
                    Label(title, systemImage: "play.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.green)
                        .lineLimit(1)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(title)
            } else {
                Button { app.play(part) } label: {
                    Label(title, systemImage: "play.fill")
                        .lineLimit(1)
                }
                .buttonStyle(StudyButton(primary: false))
                .accessibilityLabel(title)
            }
        } else {
            Label(part.label ?? "Audio Unavailable", systemImage: "speaker.slash")
                .foregroundStyle(palette.muted)
                .accessibilityLabel("Audio unavailable. \(part.label ?? "")")
        }
    }
}
