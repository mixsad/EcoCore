import SwiftUI

struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
    }
}

struct VerticalHairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 0.5)
    }
}

/// Soft area sparkline rendered with quadratic curves. Pure content layer: no glass here.
struct Sparkline: View {
    let values: [Double]
    var range: ClosedRange<Double>?
    var tint: Color
    var lineWidth: CGFloat = 1.4
    var fillOpacity: Double = 0.16

    var body: some View {
        GeometryReader { geo in
            let points = pointList(in: geo.size)
            ZStack {
                if points.count >= 2 {
                    areaPath(points, size: geo.size)
                        .fill(LinearGradient(
                            colors: [tint.opacity(fillOpacity), tint.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                    linePath(points)
                        .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                } else if let point = points.first {
                    Circle().fill(tint).frame(width: 4, height: 4).position(point)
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
        let insetY: CGFloat = 2.5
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

    private func areaPath(_ points: [CGPoint], size: CGSize) -> Path {
        var path = linePath(points)
        guard let last = points.last, let first = points.first else { return path }
        path.addLine(to: CGPoint(x: last.x, y: size.height))
        path.addLine(to: CGPoint(x: first.x, y: size.height))
        path.closeSubpath()
        return path
    }
}

/// Battery percentage ring. Content-layer data visualisation, so it stays flat and crisp
/// instead of using glass. The arc reveals once when the panel opens.
struct BatteryRing: View {
    let percentage: Double
    let tint: Color
    let symbol: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    private var fraction: CGFloat {
        CGFloat(max(0.006, min(1, percentage / 100)))
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 10)

            Circle()
                .trim(from: 0, to: fraction * (revealed ? 1 : 0))
                .stroke(
                    AngularGradient(
                        colors: [tint.opacity(0.55), tint, tint.opacity(0.9)],
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270)
                    ),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .snappy(duration: 0.5), value: percentage)

            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(Int(percentage.rounded()))")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Text("%")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            if reduceMotion {
                revealed = true
            } else {
                withAnimation(.easeOut(duration: 0.55)) { revealed = true }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("电池电量")
        .accessibilityValue("\(Int(percentage.rounded()))%")
    }
}

/// Two rows of slim capsules: performance cores (neutral) and efficiency cores (mode tint).
struct CoreBarsView: View {
    let cores: [CoreSample]
    let mode: EcoMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let performance = cores.filter { !$0.isEfficiency }
        let efficiency = cores.filter { $0.isEfficiency }
        VStack(spacing: 9) {
            if !performance.isEmpty {
                row(
                    title: efficiency.isEmpty ? "核心" : "性能",
                    count: performance.count,
                    cores: performance,
                    tint: Color.primary.opacity(0.4)
                )
            }
            if !efficiency.isEmpty {
                row(
                    title: "能效",
                    count: efficiency.count,
                    cores: efficiency,
                    tint: mode == .off ? Color.primary.opacity(0.4) : EcoTheme.glow(for: mode)
                )
            }
        }
    }

    private func row(title: String, count: Int, cores: [CoreSample], tint: Color) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("\(count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 44, alignment: .leading)

            GeometryReader { geo in
                let n = max(cores.count, 1)
                let spacing: CGFloat = 4
                let barWidth = max(3, (geo.size.width - spacing * CGFloat(n - 1)) / CGFloat(n))
                HStack(spacing: spacing) {
                    ForEach(cores) { core in
                        let usage = CGFloat(min(1, max(0, core.usage)))
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: barWidth, height: 10)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(tint)
                                    .frame(width: max(usage > 0.02 ? 2.5 : 0, barWidth * usage), height: 10)
                            }
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: core.usage)
                    }
                }
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)核心 \(count) 个")
        .accessibilityValue(cores.map { "\(Int(($0.usage * 100).rounded()))%" }.joined(separator: "，"))
    }
}

/// Three-state selector built from native Liquid Glass buttons: the selected mode is the single
/// tinted prominent action on the panel, the other two are neutral glass buttons. All three sit
/// in one `GlassEffectContainer` so the system can blend and morph them together.
struct ModeSelector: View {
    let selected: EcoMode
    let onSelect: (EcoMode) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        EcoGlassGroup(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(EcoMode.allCases) { mode in
                    Button {
                        onSelect(mode)
                    } label: {
                        Text(mode.shortTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                            .foregroundStyle(selected == mode ? Color.white : Color.primary.opacity(0.88))
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .ecoGlassPill(selected: selected == mode, tint: EcoTheme.tint(for: mode))
                    .help(mode.summary)
                    .accessibilityLabel(mode.title)
                    .accessibilityAddTraits(selected == mode ? .isSelected : [])
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28, extraBounce: 0.04), value: selected)
    }
}

/// One of the three bottom metrics: caption, value, sparkline, detail. Pure content — no card,
/// no border, no glass.
struct MetricCell: View {
    let label: String
    let value: String
    let unit: String
    let detail: String
    let history: [Double]
    let range: ClosedRange<Double>
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                Text(unit)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            Sparkline(values: history, range: range, tint: tint)
                .frame(height: 22)

            Text(detail)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value) \(unit)，\(detail)")
    }
}