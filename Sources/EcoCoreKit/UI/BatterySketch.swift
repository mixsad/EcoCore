import SwiftUI

/// Keep the battery and its typography outside the animated scene.
struct BatterySketch: View {
    let battery: BatterySnapshot
    let mode: EcoMode
    let visible: Bool
    var stillTime: TimeInterval = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let low = battery.isAvailable && !battery.isExternalPower && battery.percentage <= 20
        let fill = low || mode == .extreme ? EcoTheme.honey : EcoTheme.mint
        ZStack {
            Canvas { context, size in
                context.scaleBy(x: size.width/164, y: size.height/112)
                let ink = EcoTheme.ink
                func draw(_ path: Path, _ color: Color? = nil, pen: Color = ink, width: CGFloat = 2) {
                    if let color { context.fill(path, with: .color(color)) }
                    context.stroke(path, with: .color(pen), style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
                }
                func lines(_ coords: [CGFloat], pen: Color = ink, width: CGFloat = 1.6) {
                    var p = Path()
                    p.move(to: .init(x: coords[0], y: coords[1]))
                    for i in stride(from: 2, to: coords.count, by: 2) {
                        p.addLine(to: .init(x: coords[i], y: coords[i+1]))
                    }
                    draw(p, pen: pen, width: width)
                }
                // Baseline hatching, wild grass and battery terminal.
                lines([9,102,64,103,148,101], width: 1.9)
                lines([23,106,53,106,84,105], width: 1)
                lines([12,99,7,91,15,96,16,87,21,96], pen: EcoTheme.accent)
                lines([142,98,147,89,147,96,156,92,151,99], pen: EcoTheme.accent)
                draw(Path(roundedRect: .init(x:129,y:66,width:14,height:20),cornerRadius:4), EcoTheme.muted)
                let box = InkBox().path(in: .init(x:0,y:0,width:116,height:55)).offsetBy(dx:19,dy:47)
                context.fill(box, with: .color(EcoTheme.paper))
                var paint = context
                paint.clip(to: box)
                let level = battery.isAvailable ? max(0, min(1, battery.percentage/100)) : 1
                paint.fill(Path(CGRect(x:20,y:47,width:114*level,height:55)),with:.color(fill))
                draw(box, width: 2.5)
                for x in stride(from: CGFloat(26), through: 38, by: 4) {
                    lines([x,94,x+4,88], pen: ink.opacity(0.45), width: 1.1)
                }
            }
            Group {
                if visible && !reduceMotion {
                    // A few hand-drawn poses per second, scoped to the top of the battery.
                    TimelineView(.periodic(from: .now, by: 1.0 / 6)) { timeline in
                        CatScene(mode: mode, time: timeline.date.timeIntervalSinceReferenceDate)
                    }
                } else {
                    CatScene(mode: mode, time: stillTime)
                }
            }
            .frame(width: 164, height: 60)
            .offset(y: -26)
            .accessibilityHidden(true)
            if battery.isAvailable {
                HStack(spacing: 2) {
                    if battery.isExternalPower {
                        Image(systemName: battery.isCharging ? "bolt.fill" : "powerplug.fill").font(.system(size: 13))
                    }
                    Text("\(Int(battery.percentage.rounded()))%")
                        .font(.system(size: 26, weight: .heavy, design: .rounded)).monospacedDigit()
                }.offset(x: -5, y: 19)
            } else {
                Image(systemName: "desktopcomputer").font(.title).offset(x: -5, y: 19)
            }
        }
        .frame(width: 164, height: 112)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.t(battery.isAvailable ? "battery.level" : "hero.noBattery"))
        .accessibilityValue(battery.isAvailable ? "\(Int(battery.percentage.rounded()))%" : "")
    }
}

/// Independent silhouettes make the modes distinguishable even with Reduce Motion enabled.
struct CatScene: View {
    let mode: EcoMode
    let time: TimeInterval

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 164, y: size.height / 60)
            var sketch = CatInk(context: context, time: time)
            switch mode {
            case .off: sketch.wave()
            case .efficiency: sketch.garden()
            case .extreme: sketch.nap()
            }
        }
    }
}

private struct CatInk {
    var context: GraphicsContext
    let time: TimeInterval
    private let ink = EcoTheme.ink
    private let fur = EcoTheme.honey
    private let leaf = EcoTheme.accent
    private let cream = EcoTheme.paper

    private func sway(_ seconds: Double) -> CGFloat {
        sin(time.truncatingRemainder(dividingBy: seconds) * 2 * .pi / seconds)
    }

    private func draw(_ path: Path, _ fill: Color? = nil, pen: Color? = nil, width: CGFloat = 2) {
        if let fill { context.fill(path, with: .color(fill)) }
        context.stroke(path, with: .color(pen ?? ink),
                       style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func line(_ xy: [CGFloat], _ color: Color? = nil, _ width: CGFloat = 1.6) {
        var p = Path()
        p.move(to: .init(x: xy[0], y: xy[1]))
        for i in stride(from: 2, to: xy.count, by: 2) {
            p.addLine(to: .init(x: xy[i], y: xy[i+1]))
        }
        draw(p, pen: color, width: width)
    }

    private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ fill: Color,
                      pen: Color? = nil, width: CGFloat = 1.7) {
        draw(Path(ellipseIn: .init(x: x, y: y, width: w, height: h)), fill, pen: pen, width: width)
    }

    private func arc(_ x: CGFloat, _ y: CGFloat, _ cx: CGFloat, _ cy: CGFloat,
                     _ ex: CGFloat, _ ey: CGFloat, _ width: CGFloat = 1.7, pen: Color? = nil) {
        var p = Path()
        p.move(to: .init(x: x, y: y))
        p.addQuadCurve(to: .init(x: ex, y: ey), control: .init(x: cx, y: cy))
        draw(p, pen: pen, width: width)
    }

    private func paw(_ x: CGFloat) {
        oval(x-7, 44, 15, 9, cream)
        line([x-2,50,x-2,53], ink, 1.1)
        line([x+2,50,x+2,53], ink, 1.1)
    }

    private func star(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        let a = radius * 0.26
        line([x,y-radius,x+a,y-a,x+radius,y,x+a,y+a,x,y+radius,x-a,y+a,
              x-radius,y,x-a,y-a,x,y-radius], EcoTheme.warning, 1.5)
    }

    /// The face uses local coordinates relative to the bridge of the nose.
    private mutating func face(_ mode: EcoMode, x: CGFloat, y: CGFloat, tilt: Double = 0) {
        let saved = context
        defer { context = saved }
        context.translateBy(x: x, y: y)
        context.rotate(by: .degrees(tilt))
        var head = Path()
        head.move(to: .init(x: -22, y: -5))
        head.addLine(to: .init(x: -19, y: -22))
        head.addLine(to: .init(x: -7, y: -13))
        head.addQuadCurve(to: .init(x: 7, y: -13), control: .init(x: 0, y: -15))
        head.addLine(to: .init(x: 19, y: -22))
        head.addLine(to: .init(x: 22, y: -5))
        head.addCurve(to: .init(x: -22, y: -5), control1: .init(x: 40, y: 24),
                      control2: .init(x: -40, y: 24))
        draw(head, fur, width: 2.2)
        line([-17,-15,-15,-10,-18,-9], EcoTheme.warning)
        line([17,-15,15,-10,18,-9], EcoTheme.warning)
        line([-4,-13,-3,-8], ink, 2)
        line([4,-13,3,-9], ink, 2)
        for side: CGFloat in [-1, 1] {
            let eye = 10 * side
            switch mode {
            case .off where time.truncatingRemainder(dividingBy: 3) < 2.78:
                oval(eye-2.2,-3.7,4.4,6.4,ink,width:0.6)
                oval(eye-1.5,-2.9,1.6,1.8,cream,pen:cream,width:0.3)
            case .efficiency:
                arc(eye-4,0,eye,-6,eye+4,0,2.1)
            default:
                arc(eye-4,0,eye,4.5,eye+4,0,1.9)
            }
            if mode != .extreme {
                oval(14*side-3,4,6,2.8,EcoTheme.warning.opacity(0.52),pen:.clear)
            }
            line([19*side,2,31*side,-1])
            line([19*side,5,29*side,8])
        }
        line([-2,3,0,4,2,3])
        arc(-5,6,-2,9,0,4)
        arc(0,4,2,9,5,6)
    }

    // Off: a wide-eyed tabby waves hello in the sunshine.
    mutating func wave() {
        let swing = sway(2)
        let sun = EcoTheme.warning
        oval(12,12,14,14,fur,pen:sun)
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4 + 0.1 * sway(6)
            let dx = cos(angle), dy = sin(angle)
            line([19+10*dx,19+10*dy,19+14*dx,19+14*dy], sun, 1.7)
        }
        let tip = 15 + 3 * sway(3)
        var tail = Path()
        tail.move(to: .init(x: 69, y: 47))
        tail.addCurve(to: .init(x: 36, y: tip), control1: .init(x: 35, y: 53), control2: .init(x: 29, y: 31))
        tail.addCurve(to: .init(x: 45, y: tip+4), control1: .init(x: 39, y: tip-7), control2: .init(x: 49, y: tip-4))
        tail.addQuadCurve(to: .init(x: 69, y: 37), control: .init(x: 40, y: 37))
        draw(tail,fur)
        line([35,27,42,29])
        line([39,37,44,35])
        oval(55,24,50,24,fur)
        let saved = context
        context.translateBy(x: 104, y: 44)
        context.rotate(by: .degrees(20 + 13 * swing))
        var arm = Path()
        arm.move(to: .init(x: -8, y: -3))
        arm.addLine(to: .init(x: -8, y: -18))
        arm.addCurve(to: .init(x: 9, y: -18), control1: .init(x: -11, y: -33), control2: .init(x: 13, y: -32))
        arm.addQuadCurve(to: .init(x: -7, y: 2), control: .init(x: 9, y: 8))
        draw(arm,cream)
        oval(-3,-19,7,6,fur,pen:EcoTheme.warning,width:1.1)
        for x: CGFloat in [-5,0,5] { oval(x-1,-23+abs(x)*0.28,2,2,ink,width:0.5) }
        context = saved
        line([125,11,130,6],EcoTheme.warning,2)
        line([129,18,138,16],EcoTheme.warning,2)
        arc(131,36,137,28,144,34,1.9,pen:EcoTheme.memory)
        arc(144,34,149,26,156,32,1.9,pen:EcoTheme.memory)
        face(.off,x:77,y:27,tilt:-5)
        paw(69)
    }

    // Efficiency: a happy gardener with a swaying sprout and drifting leaves.
    mutating func garden() {
        let breeze = sway(3)
        func blade(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) {
            var path = Path()
            path.move(to:.init(x:x,y:y))
            path.addQuadCurve(to:.init(x:x+dx,y:y+dy),control:.init(x:x+dx*0.18,y:y+dy-4))
            path.addQuadCurve(to:.init(x:x,y:y),control:.init(x:x+dx*0.86,y:y+5))
            draw(path,EcoTheme.mint,pen:leaf,width:1.7)
            line([x,y,x+dx*0.58,y+dy*0.5],leaf,1.1)
        }
        arc(9,33,21,40,35,27,1.4,pen:leaf)
        blade(23+4*breeze,24-2*breeze,17,-10)
        blade(125-3*breeze,17+3*breeze,14,-9)
        arc(131,30,146,20,154,25,1.5,pen:leaf)
        arc(137,36,144,32,149,33,1.4,pen:leaf)
        star(47,9,4)
        star(114,30,5+1.3*sway(2))
        let x = 78 + 2*breeze
        arc(79,24,x-2,14,x,11,2,pen:leaf)
        blade(x,14,-16,-8-2*breeze)
        blade(x,12,16,-8+2*breeze)
        face(.efficiency,x:79,y:34,tilt:2*breeze)
        paw(60)
        paw(98)
        line([30,46,28,40,34,44,39,36,38,46],leaf)
        line([118,46,124,39,124,44,130,41],leaf)
    }

    // Extreme: tucked paws, a gently rising back and drifting sleep marks.
    mutating func nap() {
        let breath = sway(6)
        let rise = 1.6 * breath
        oval(58,15-rise,66,34+rise,fur,width:2.2)
        arc(89,16-rise,88,19-rise,91,23-rise,2.6)
        arc(97,16-rise,95,19-rise,97,22-rise,2.6)
        var tail = Path()
        tail.move(to:.init(x:117,y:36))
        tail.addCurve(to:.init(x:139,y:55),control1:.init(x:143,y:26),control2:.init(x:154,y:50))
        tail.addCurve(to:.init(x:135,y:46),control1:.init(x:130,y:58),control2:.init(x:128,y:48))
        tail.addQuadCurve(to:.init(x:115,y:46),control:.init(x:138,y:39))
        draw(tail,fur)
        line([133,35,132,41,128,44])
        face(.extreme,x:59,y:32-0.5*breath,tilt:-3)
        paw(46)
        paw(73)
        let z = 2 * sway(3)
        line([10,21-z,21,19-z,14,30-z,25,28-z],leaf,2)
        line([23,9-z,30,8-z,26,15-z,33,14-z],leaf)
        var moon = Path()
        moon.move(to:.init(x:135,y:5))
        moon.addCurve(to:.init(x:147,y:22),control1:.init(x:132,y:15),control2:.init(x:139,y:23))
        moon.addCurve(to:.init(x:135,y:5),control1:.init(x:128,y:35),control2:.init(x:118,y:10))
        draw(moon,fur,width:1.7)
        star(153,10,4+sway(2))
        star(115,9,3.4)
    }
}
