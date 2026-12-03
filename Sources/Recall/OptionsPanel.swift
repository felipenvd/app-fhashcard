import SwiftUI

struct OptionsItem {
    enum Kind {
        case toggle(Binding<Bool>)
        case action(role: ButtonRole?, perform: () -> Void)
    }

    let title: String
    let symbol: String
    let kind: Kind
    var beginsSection = false
    var enabled = true
}

struct OptionsButton: View {
    enum Placement { case belowTrailing, aboveLeading }

    let title: String
    let placement: Placement
    let items: [OptionsItem]

    @Environment(\.colorScheme) private var scheme
    @State private var presented = false
    @FocusState private var focused: Bool

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        Button {
            presented.toggle()
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(p.green)
                .frame(width: 34, height: 34)
                .background(p.wash.opacity(presented ? 1 : 0), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .accessibilityLabel(title)
        .accessibilityValue(presented ? "Expanded" : "Collapsed")
        .help(title)
        .anchorPreference(key: OptionsAnchorKey.self, value: .bounds) { anchor in
            guard presented else { return nil }
            return OptionsAttachment(anchor: anchor, title: title, placement: placement, items: items) {
                presented = false
                focused = true
            }
        }
    }
}

private struct OptionsAttachment {
    let anchor: Anchor<CGRect>
    let title: String
    let placement: OptionsButton.Placement
    let items: [OptionsItem]
    let dismiss: () -> Void
}

private struct OptionsAnchorKey: PreferenceKey {
    static var defaultValue: OptionsAttachment? { nil }

    static func reduce(value: inout OptionsAttachment?, nextValue: () -> OptionsAttachment?) {
        value = nextValue() ?? value
    }
}

extension View {
    func optionsPanelHost() -> some View {
        overlayPreferenceValue(OptionsAnchorKey.self) { attachment in
            if let attachment {
                GeometryReader { geometry in
                    let anchor = geometry[attachment.anchor]
                    let width = min(250, max(0, geometry.size.width - 24))
                    let start = attachment.placement == .belowTrailing ? anchor.maxX - width : anchor.minX
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(perform: attachment.dismiss)
                            .accessibilityHidden(true)

                        OptionsPanel(title: attachment.title, items: attachment.items, dismiss: attachment.dismiss)
                            .frame(width: width)
                            .alignmentGuide(.leading) { _ in
                                -min(max(12, start), geometry.size.width - width - 12)
                            }
                            .alignmentGuide(.top) { size in
                                let top = attachment.placement == .belowTrailing
                                    ? anchor.maxY + 6 : anchor.minY - size.height - 6
                                return -min(max(12, top), geometry.size.height - size.height - 12)
                            }
                    }
                }
            }
        }
    }
}

private struct OptionsPanel: View {
    let title: String
    let items: [OptionsItem]
    let dismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    @FocusState private var panelFocused: Bool
    @State private var selectedRow: Int?

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 3) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                if item.beginsSection {
                    Rectangle().fill(p.rule).frame(height: 1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .accessibilityHidden(true)
                }
                OptionsRow(item: item, highlighted: selectedRow == index, palette: p) {
                    activate(item)
                }
                    .disabled(!item.enabled)
            }
        }
        .padding(6)
        .paperCard(p, radius: 11)
        .shadow(color: .black.opacity(p.dark ? 0.32 : 0.15), radius: 12, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($panelFocused)
        .onAppear {
            selectedRow = items.indices.first { items[$0].enabled }
            panelFocused = true
        }
        .onKeyPress(.upArrow) { moveFocus(by: -1) }
        .onKeyPress(.downArrow) { moveFocus(by: 1) }
        .onKeyPress(keys: [.tab]) { press in
            moveFocus(by: press.modifiers.contains(.shift) ? -1 : 1)
        }
        .onKeyPress(keys: [.space, .return]) { _ in
            guard panelFocused, let selectedRow else { return .ignored }
            activate(items[selectedRow])
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private func moveFocus(by offset: Int) -> KeyPress.Result {
        let enabled = items.indices.filter { items[$0].enabled }
        guard !enabled.isEmpty else { return .ignored }
        let current = selectedRow.flatMap { enabled.firstIndex(of: $0) }
        let next = current.map { ($0 + offset + enabled.count) % enabled.count } ?? 0
        selectedRow = enabled[next]
        panelFocused = true
        return .handled
    }

    private func activate(_ item: OptionsItem) {
        guard item.enabled else { return }
        switch item.kind {
        case .toggle(let value):
            value.wrappedValue.toggle()
        case .action(_, let perform):
            dismiss()
            perform()
        }
    }
}

private struct OptionsRow: View {
    let item: OptionsItem
    let highlighted: Bool
    let palette: Palette
    let activate: () -> Void

    @State private var hovered = false

    var body: some View {
        Group {
            switch item.kind {
            case .toggle(let value):
                HStack(spacing: 0) {
                    label
                        .contentShape(Rectangle())
                        .onTapGesture(perform: activate)
                        .accessibilityHidden(true)
                    Spacer(minLength: 12)
                    Toggle(item.title, isOn: value)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(palette.green)
                        .accessibilityLabel(item.title)
                }
                .padding(.horizontal, 9)
                .frame(minHeight: 34)
            case .action(let role, _):
                Button(role: role, action: activate) {
                    label
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(role == .destructive
                                 ? Color(hex: palette.dark ? 0xF0A098 : 0x913E37)
                                 : palette.ink)
            }
        }
        .background(palette.wash.opacity(item.enabled && (highlighted || hovered) ? 1 : 0),
                    in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovered = $0 }
    }

    private var label: some View {
        Label {
            Text(item.title)
                .font(.system(size: 13, weight: .medium))
        } icon: {
            Image(systemName: item.symbol)
                .frame(width: 16)
                .accessibilityHidden(true)
        }
    }
}
