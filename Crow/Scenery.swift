import SwiftUI

/// The painted world behind the crow: one per mood, in the same flat steps of light as the crow itself.
struct Scenery: View {
    let mood: Mood
    /// Lists fill the page, so they get the ground and the paint but nothing that would sit behind their text.
    var calm = false
    /// Where the crow stands, from left to right.
    var focus = 0.73
    var body: some View {
        Canvas { art, size in
            let k = max(0.38, min(1.25, size.width / 1040))   // the menu panel gets a small version
            art.fill(Path(CGRect(origin: .zero, size: size)), with: .color(mood.field))
            let light = CGPoint(x: size.width * focus, y: size.height * 0.56)
            if mood.pose == "caught" { rays(art, from: light, size) }
            for r in [0.98, 0.72, 0.48] { art.fill(circle(light, r * size.height), with: .color(.white.opacity(0.13))) }
            halftone(art, size, k)
            if !calm { switch mood.pose {
            case "watch": for (x, y, s) in [(0.10, 0.18, 0.9), (0.47, 0.16, 0.62), (0.93, 0.27, 0.85)] { cloud(art, CGPoint(x: x * size.width, y: y * size.height), s * k) }
            case "scan": trail(art, size, k)
            case "asleep": night(art, size, k)
            case "sweep": for (x, y, s) in Self.sparks { spark(art, CGPoint(x: x * size.width, y: y * size.height), s * k, .white.opacity(0.85)) }
            default: break
            } }
            ground(art, size, k)
        }
        .overlay { Image("grain").resizable(resizingMode: .tile).opacity(0.42) }
        .accessibilityHidden(true)
    }

    private static let sparks: [(Double, Double, Double)] = [(0.045, 0.14, 16), (0.11, 0.11, 8), (0.43, 0.14, 13), (0.53, 0.21, 8), (0.95, 0.24, 18), (0.80, 0.13, 9), (0.025, 0.62, 10), (0.97, 0.58, 12)]
    private func circle(_ c: CGPoint, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }

    // MARK: sky

    /// Dots that shrink away from the top left corner, like an old comic.
    private func halftone(_ art: GraphicsContext, _ size: CGSize, _ k: Double) {
        let step = 17 * k; var dots = Path()
        for row in 0..<Int(size.height * 0.62 / step) {
            for column in 0..<Int(size.width * 0.5 / step) {
                let p = CGPoint(x: (Double(column) + (row % 2 == 0 ? 0 : 0.5)) * step, y: Double(row) * step)
                let fade = 1 - hypot(p.x / (size.width * 0.46), p.y / (size.height * 0.58))
                if fade > 0.05 { dots.addPath(circle(p, step * 0.36 * fade)) }
            }
        }
        art.fill(dots, with: .color(mood.hill.opacity(0.55)))
    }
    private func rays(_ art: GraphicsContext, from c: CGPoint, _ size: CGSize) {
        var path = Path(); let reach = size.width * 1.2
        for i in 0..<14 { let a = Double(i) / 14 * 2 * .pi + 0.1; path.move(to: c); path.addLine(to: CGPoint(x: c.x + cos(a) * reach, y: c.y + sin(a) * reach)); path.addLine(to: CGPoint(x: c.x + cos(a + 0.21) * reach, y: c.y + sin(a + 0.21) * reach)); path.closeSubpath() }
        art.fill(path, with: .color(.white.opacity(0.17)))
    }
    private func cloud(_ art: GraphicsContext, _ c: CGPoint, _ s: Double) {
        var shape = Path(roundedRect: CGRect(x: c.x - 74 * s, y: c.y - 4 * s, width: 148 * s, height: 32 * s), cornerRadius: 16 * s)
        for (x, y, r) in [(-34.0, -6.0, 27.0), (4, -18, 36), (42, -2, 24)] { shape = shape.union(circle(CGPoint(x: c.x + x * s, y: c.y + y * s), r * s)) }
        art.fill(shape, with: .color(.white.opacity(0.62)))
        var top = art; top.clip(to: shape); top.fill(shape.offsetBy(dx: -5 * s, dy: -11 * s), with: .color(.white.opacity(0.8)))
    }
    private func spark(_ art: GraphicsContext, _ c: CGPoint, _ r: Double, _ color: Color) {
        var path = Path(); path.move(to: CGPoint(x: c.x, y: c.y - r))
        for i in 1...4 { let a = Double(i) * .pi / 2 - .pi / 2; path.addQuadCurve(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r), control: CGPoint(x: c.x + cos(a - .pi / 4) * r * 0.16, y: c.y + sin(a - .pi / 4) * r * 0.16)) }
        art.fill(path, with: .color(color))
    }
    private func night(_ art: GraphicsContext, _ size: CGSize, _ k: Double) {
        for (x, y, s) in Self.sparks { spark(art, CGPoint(x: x * size.width, y: y * size.height), s * 0.85 * k, Color(0xFFF4CF)) }
        let c = CGPoint(x: size.width * 0.255, y: size.height * 0.19), moon = circle(c, 36 * k).subtracting(circle(CGPoint(x: c.x + 17 * k, y: c.y - 9 * k), 31 * k))
        art.fill(moon, with: .color(Color(0xFFF1C2)))
        var rim = art; rim.clip(to: moon); rim.fill(moon.subtracting(moon.offsetBy(dx: 5 * k, dy: -4 * k)), with: .color(Color(0xF1CF8A)))
    }
    /// Somebody small has just been here.
    private func trail(_ art: GraphicsContext, _ size: CGSize, _ k: Double) {
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
        var path = Path(); path.move(to: at(-0.02, 0.16)); path.addCurve(to: at(0.24, 0.17), control1: at(0.07, 0.27), control2: at(0.15, 0.08)); path.addCurve(to: at(0.45, 0.17), control1: at(0.32, 0.26), control2: at(0.38, 0.12))
        art.stroke(path, with: .color(mood.shade), style: StrokeStyle(lineWidth: 6 * k, lineCap: .round, dash: [0.1, 15 * k]))
        var bug = art; bug.translateBy(x: size.width * 0.475, y: size.height * 0.185); bug.rotate(by: .degrees(20)); bug.scaleBy(x: k, y: k)
        var legs = Path(); for x in [-8.0, 1, 10] { for side in [-1.0, 1] { legs.move(to: CGPoint(x: x, y: side * 8)); legs.addLine(to: CGPoint(x: x - 4, y: side * 18)) } }
        bug.stroke(legs, with: .color(.ink), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        bug.fill(circle(CGPoint(x: 17, y: 0), 8), with: .color(.ink))
        let shell = Path(ellipseIn: CGRect(x: -17, y: -12, width: 32, height: 24))
        bug.fill(shell, with: .color(Color(0xA6D544))); bug.stroke(shell, with: .color(.ink), lineWidth: 3.5)
        var line = Path(); line.move(to: CGPoint(x: -16, y: 0)); line.addLine(to: CGPoint(x: 14, y: 0)); bug.stroke(line, with: .color(.ink), lineWidth: 2.5)
    }

    // MARK: ground

    private func ground(_ art: GraphicsContext, _ size: CGSize, _ k: Double) {
        let far = Path(ellipseIn: CGRect(x: -size.width * 0.28, y: size.height - 172 * k, width: size.width * 0.86, height: 420 * k))
        art.fill(far, with: .color(mood.hill.opacity(0.6)))
        let near = CGRect(x: -size.width * 0.12, y: size.height - 150 * k, width: size.width * 1.24, height: 340 * k), hill = Path(ellipseIn: near)
        art.fill(hill, with: .color(mood.hill))
        var on = art; on.clip(to: hill)
        on.fill(hill.subtracting(hill.offsetBy(dx: 0, dy: 7 * k)), with: .color(.white.opacity(0.32)))   // sunlit edge
        on.fill(Path(ellipseIn: near.offsetBy(dx: -size.width * 0.05, dy: 66 * k)), with: .color(mood.shade.opacity(0.30)))
        if mood.pose == "sweep" {   // floorboards, because there's a floor to sweep
            var boards = Path()
            for i in -9...9 { let x = size.width * (0.5 + Double(i) * 0.075); boards.move(to: CGPoint(x: size.width * 0.5 + (x - size.width * 0.5) * 0.72, y: size.height - 160 * k)); boards.addLine(to: CGPoint(x: size.width * 0.5 + (x - size.width * 0.5) * 1.35, y: size.height)) }
            on.stroke(boards, with: .color(mood.shade.opacity(0.65)), style: StrokeStyle(lineWidth: 3 * k, lineCap: .round))
        } else {
            var grass = Path()
            for i in 0..<34 {
                func some(_ n: Double) -> Double { let v = sin(Double(i) * n + 1.7) * 43758.5; return v - v.rounded(.down) }
                let x = some(12.99) * size.width, across = (x - near.midX) / (near.width / 2), crest = near.midY - near.height / 2 * sqrt(max(0, 1 - across * across))
                let y = crest + 12 * k + some(78.23) * max(0, size.height - crest - 12 * k), h = (8 + 9 * some(37.7)) * k
                for lean in [-0.5, 0.05, 0.6] { grass.move(to: CGPoint(x: x + lean * 5 * k, y: y)); grass.addQuadCurve(to: CGPoint(x: x + lean * h * 1.2, y: y - h * (1 - abs(lean) * 0.35)), control: CGPoint(x: x + lean * 5 * k, y: y - h * 0.5)) }
            }
            on.stroke(grass, with: .color(mood.shade.opacity(0.85)), style: StrokeStyle(lineWidth: 3 * k, lineCap: .round))
        }
    }
}
