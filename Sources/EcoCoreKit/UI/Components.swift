import SwiftUI

struct Hairline: View {
    var body: some View {
        PencilRule().stroke(EcoTheme.muted.opacity(0.54), style: .init(lineWidth: 1, dash: [4, 4]))
            .frame(height: 2)
    }
}

struct Sparkline: View {
    let values: [Double]
    var range: ClosedRange<Double>?
    var tint: Color
    var lineWidth: CGFloat = 1.3

    var body: some View {
        GeometryReader { geo in
            let points = pointList(in: geo.size)
            ZStack {
                if points.count >= 2 {
                    linePath(points)
                        .stroke(
                            tint.opacity(0.85),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                        )
                } else if let point = points.first {
                    Circle().fill(tint).frame(width: 3.5, height: 3.5).position(point)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    private func pointList(in size: CGSize) -> [CGPoint] {
        guard !values.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let low: Double
        let high: Double
        if let range {
            low = range.lowerBound
            high = range.upperBound
        } else {
            let mn = values.min() ?? 0
            let mx = values.max() ?? 1
            low = mn - (mx - mn) * 0.15
            high = mx + (mx - mn) * 0.15
        }
        let span = max(high - low, 0.0001)
        let stepX = size.width / CGFloat(max(values.count - 1, 1))
        let insetY: CGFloat = 2
        return values.enumerated().map { index, value in
            let clamped = min(1, max(0, (value - low) / span))
            return CGPoint(
                x: CGFloat(index) * stepX,
                y: size.height - insetY - CGFloat(clamped) * (size.height - insetY * 2)
            )
        }
    }

    private func linePath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for index in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[index].x + points[index + 1].x) / 2,
                y: (points[index].y + points[index + 1].y) / 2
            )
            path.addQuadCurve(to: mid, control: points[index])
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}

struct CoreSchedulingView: View {
    let cores: [CoreSample]

    var body: some View {
        let performance = cores.filter { !$0.isEfficiency }
        let efficiency = cores.filter { $0.isEfficiency }
        VStack(spacing: 6) {
            if !performance.isEmpty {
                row(efficiency.isEmpty ? "sched.cores" : "sched.p", performance, EcoTheme.memory)
            }
            if !efficiency.isEmpty { row("sched.e", efficiency, EcoTheme.accent) }
            if cores.isEmpty { Text("—") }
        }
    }

    private func row(_ key: String, _ samples: [CoreSample], _ tint: Color) -> some View {
        let title = L10n.t(key)
        let mean = samples.map(\.usage).reduce(0,+) / Double(samples.count)
        return HStack(spacing: 6) {
            Text("\(title) ×\(samples.count)").frame(width: 72, alignment: .leading)
            HStack(spacing: samples.count > 16 ? 2 : 4) {
                ForEach(samples) { core in
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            InkBox().fill(tint.opacity(0.12))
                            Rectangle().fill(tint).frame(width: geo.size.width * max(0, min(1, core.usage)))
                            InkBox().stroke(tint.opacity(0.75), lineWidth: 1)
                        }.clipShape(InkBox())
                    }
                }
            }.frame(height: 12)
            Text(String(format: "%.0f%%", mean * 100)).frame(width: 36, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("sched.rowA11y", title, samples.count))
        .accessibilityValue(samples.map { "\(Int(($0.usage * 100).rounded()))%" }.joined(separator: ", "))
    }
}

struct ModeSelector: View {
    let selected: EcoMode
    let onSelect: (EcoMode) -> Void

    var body: some View {
        HStack(spacing: 9) {
            ForEach(EcoMode.allCases) { mode in
                let active = mode == selected
                let wash = mode == .extreme ? EcoTheme.honey : EcoTheme.mint
                Button { onSelect(mode) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: active ? "checkmark" : (mode == .off ? "circle" : mode.symbol))
                            .font(.system(size: 12, weight: .bold))
                        Text(mode.shortTitle)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(active ? EcoTheme.ink : EcoTheme.muted)
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background {
                        if active { InkBox().fill(EcoTheme.ink).offset(x: 1.5, y: 2.5) }
                        InkBox().fill(active ? wash : EcoTheme.paper)
                        InkBox().stroke(active ? EcoTheme.ink : EcoTheme.muted, lineWidth: active ? 1.9 : 1.1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(mode.summary)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.t("mode.selector.a11y"))
    }
}

struct MetricCell: View {
    let label: String
    let value: String
    let unit: String
    let detail: String
    let history: [Double]
    let range: ClosedRange<Double>
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).foregroundStyle(tint).font(.system(size: 11, weight: .bold, design: .rounded))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 21, weight: .bold, design: .rounded)).monospacedDigit()
                Text(unit).font(.system(size: 11, weight: .semibold))
            }
            Sparkline(values: history, range: range, tint: tint, lineWidth: 1.8)
                .frame(height: 19)
                .background(alignment: .bottom) {
                    PencilRule().stroke(tint.opacity(0.35),lineWidth: 1).frame(height: 1)
                }
            Text(detail).font(.system(size: 10.5, weight: .medium)).foregroundStyle(EcoTheme.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value) \(unit), \(detail)")
    }
}
