import Charts
import RecallCore
import SwiftUI

struct DailyStudyChart: View {
    enum Kind {
        case activity, forecast

        var title: String { self == .activity ? "Recent Activity" : "Next 7 Days" }
        var valueTitle: String { self == .activity ? "Reviews" : "Upcoming Reviews" }
        var emptyText: String {
            self == .activity ? "No reviews in the last 30 days" : "No reviews scheduled for the next 7 days"
        }
    }

    let kind: Kind
    let days: [StudyDay]

    @Environment(\.colorScheme) private var scheme
    @State private var pointer: Date?
    @State private var selectedDay: Int?
    @FocusState private var focused: Bool

    private var selected: Int? {
        pointer.flatMap(nearestDay) ?? selectedDay
    }

    var body: some View {
        let p = Palette(dark: scheme == .dark)
        let points = days.indices
        let ceiling = max(1, days.map(\.count).max() ?? 0)
        let total = days.reduce(0) { $0 + $1.count }
        let first = days.first?.date ?? .distantPast
        let last = days.last?.date ?? first
        let labels = xIndices.map { days[$0].date }

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.title)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle(total: total))
                    .font(.caption)
                    .foregroundStyle(selected == nil ? p.muted : p.green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Chart {
                ForEach(points, id: \.self) { index in
                    BarMark(x: .value("Date", days[index].date),
                            y: .value(kind.valueTitle, Double(days[index].count)),
                            width: .fixed(kind == .activity ? 7 : 21))
                        .cornerRadius(2)
                        .foregroundStyle(p.green.opacity(index == selected ? 1 : (kind == .activity ? 0.55 : 0.66)))
                        .accessibilityLabel(Text(fullDate(days[index])))
                        .accessibilityValue(Text(quantity(days[index].count)))
                }
                if let selected {
                    RuleMark(x: .value("Selected Date", days[selected].date))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(p.green.opacity(0.55))
                        .accessibilityHidden(true)
                }
            }
            .chartXScale(domain: first...last, range: .plotDimension(startPadding: 23, endPadding: 23))
            .chartYScale(domain: 0...Double(ceiling))
            .chartXAxis {
                AxisMarks(values: labels) { value in
                    AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled) {
                        if let date = value.as(Date.self) {
                            Text(tick(date)).font(.caption2).foregroundStyle(p.muted)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: ceiling > 1 ? [0, Double(ceiling / 2), Double(ceiling)] : [0.0, 1.0]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(p.rule.opacity(0.7))
                    AxisValueLabel {
                        if let count = value.as(Double.self) {
                            Text(Int(count).formatted(.number.locale(.recallEnglish))).font(.caption2).foregroundStyle(p.muted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in interactionOverlay(proxy) }
            .focusable()
            .focused($focused)
            .onKeyPress(.leftArrow) { moveSelection(by: -1) }
            .onKeyPress(.rightArrow) { moveSelection(by: 1) }
            .onChange(of: focused) { _, focused in
                if !focused { selectedDay = nil }
            }
            .accessibilityLabel(kind.title)
            .accessibilityValue(subtitle(total: total))
            .accessibilityHint("Use the arrow keys to move between days.")
            .accessibilityAdjustableAction { direction in
                if direction == .increment { _ = moveSelection(by: 1) }
                if direction == .decrement { _ = moveSelection(by: -1) }
            }
            .frame(height: 123)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(p, radius: 12)
    }

    private var xIndices: [Int] {
        if kind == .forecast { return Array(days.indices) }
        return [0, 7, 14, 21, days.count - 1].filter { days.indices.contains($0) }
    }

    private func nearestDay(to date: Date) -> Int? {
        days.indices.min { first, second in
            abs(days[first].date.timeIntervalSince(date)) < abs(days[second].date.timeIntervalSince(date))
        }
    }

    private func interactionOverlay(_ proxy: ChartProxy) -> some View {
        GeometryReader { geometry in
            if let plot = proxy.plotFrame {
                let frame = geometry[plot]
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: frame.width, height: frame.height)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): pointer = proxy.value(atX: point.x, as: Date.self)
                        case .ended: pointer = nil
                        }
                    }
                    .onTapGesture { point in
                        guard let date = proxy.value(atX: point.x, as: Date.self) else { return }
                        focused = true
                        selectedDay = nearestDay(to: date)
                        pointer = nil
                    }
                    .position(x: frame.midX, y: frame.midY)
            }
        }
        .accessibilityHidden(true)
    }

    private func moveSelection(by offset: Int) -> KeyPress.Result {
        guard !days.isEmpty else { return .ignored }
        let start = kind == .activity ? days.count - 1 : 0
        selectedDay = selected.map { max(0, min($0 + offset, days.count - 1)) } ?? start
        pointer = nil
        return .handled
    }

    private func subtitle(total: Int) -> String {
        if let selected, days.indices.contains(selected) {
            let day = days[selected]
            return "\(fullDate(day)) · \(quantity(day.count))"
        }
        guard total > 0 else { return kind.emptyText }
        let period = kind == .activity ? "in the last 30 days" : "over the next 7 days"
        return "\(quantity(total)) \(period)"
    }

    private func quantity(_ count: Int) -> String {
        let label: String
        if kind == .activity {
            label = count == 1 ? "review" : "reviews"
        } else {
            label = count == 1 ? "upcoming review" : "upcoming reviews"
        }
        return "\(count.formatted(.number.locale(.recallEnglish))) \(label)"
    }

    private func fullDate(_ day: StudyDay) -> String {
        day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(.recallEnglish))
    }

    private func tick(_ date: Date) -> String {
        if kind == .forecast {
            return date.formatted(.dateTime.weekday(.abbreviated).locale(.recallEnglish))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(.recallEnglish))
    }
}
