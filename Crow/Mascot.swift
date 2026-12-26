import AVFoundation
import SwiftUI

/// The crow, moving. Holds still if the user turned on Reduce Motion.
struct Mascot: View {
    let mood: Mood
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if still { Image(mood.pose).resizable().scaledToFit() } else { Loop(pose: mood.pose).id(mood.pose).aspectRatio(1, contentMode: .fit) }
        }
        .overlay { if mood.pose == "asleep" { Snores(still: still) } }
        .accessibilityElement(children: .ignore).accessibilityLabel(mood.alt).accessibilityAddTraits(.isImage)
    }
}

/// Three Zs that rise from the crow's head, grow and fade, one after another. Core Animation moves them, which costs next to nothing.
private struct Snores: NSViewRepresentable {
    let still: Bool
    func makeNSView(context: Context) -> SnoresView { SnoresView(still: still) }
    func updateNSView(_ view: SnoresView, context: Context) { view.still = still }
}

private final class SnoresView: NSView {
    var still: Bool { didSet { if still != oldValue { needsLayout = true } } }
    private let letters = (0..<3).map { _ in CALayer() }

    init(still: Bool) {
        self.still = still
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = false
        for letter in letters { letter.contents = Self.letter; letter.contentsGravity = .resizeAspect; layer?.addSublayer(letter) }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_: NSPoint) -> NSView? { nil }

    /// White with an ink edge, like everything else on the crow. Drawn once, big enough for the largest window.
    private static let letter = NSImage(size: NSSize(width: 160, height: 160), flipped: false) { box in
        let base = NSFont.systemFont(ofSize: 118, weight: .black), font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 118) } ?? base
        func draw(_ look: [NSAttributedString.Key: Any]) { let z = NSAttributedString(string: "Z", attributes: look.merging([.font: font]) { a, _ in a }); z.draw(at: NSPoint(x: box.midX - z.size().width / 2, y: box.midY - z.size().height / 2)) }
        NSGraphicsContext.current?.cgContext.setLineJoin(.round)
        draw([.strokeColor: NSColor(Color.ink), .strokeWidth: 15]); draw([.foregroundColor: NSColor.white])
        return true
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let side = bounds.width, steps = (0...24).map { Double($0) / 24 }
        func place(_ t: Double) -> CGPoint { CGPoint(x: side * (0.73 + 0.13 * t + 0.015 * sin(t * 4 * .pi)), y: side * (0.17 - 0.25 * t)) }
        func turn(_ t: Double) -> Double { (12 + 8 * sin(t * 2 * .pi)) * .pi / 180 }
        func grow(_ t: Double) -> Double { 0.5 + 0.45 * t }
        func fade(_ t: Double) -> Double { min(1, t * 6, (1 - t) * 4) }
        for (i, letter) in letters.enumerated() {
            letter.removeAllAnimations()
            letter.bounds = CGRect(x: 0, y: 0, width: side * 0.136, height: side * 0.136)
            let now = Double(i) / 3 + 0.2
            letter.position = place(now); letter.opacity = Float(fade(now)); letter.transform = CATransform3DConcat(CATransform3DMakeScale(grow(now), grow(now), 1), CATransform3DMakeRotation(turn(now), 0, 0, 1))
            if still || side == 0 { continue }
            func track(_ key: String, _ value: (Double) -> Any) -> CAKeyframeAnimation { let a = CAKeyframeAnimation(keyPath: key); a.values = steps.map(value); return a }
            let all = CAAnimationGroup(); all.animations = [track("position", { NSValue(point: place($0)) }), track("opacity", fade), track("transform.scale", grow), track("transform.rotation.z", turn)]
            all.duration = 4; all.timeOffset = now * 4; all.repeatCount = .infinity; all.isRemovedOnCompletion = false   // one breath
            letter.add(all, forKey: "snore")
        }
    }
}

/// Plays a short silent video forever, but only while someone can see it.
private struct Loop: NSViewRepresentable {
    let pose: String
    func makeNSView(context: Context) -> LoopView { LoopView(pose: pose) }
    func updateNSView(_: LoopView, context: Context) {}
    static func dismantleNSView(_ view: LoopView, coordinator: ()) { view.player.pause() }
}

private final class LoopView: NSView {
    let player = AVQueuePlayer()
    private let screen = AVPlayerLayer(), poster = CALayer()
    private var looper: AVPlayerLooper?, ready: NSKeyValueObservation?

    init(pose: String) {
        super.init(frame: .zero)
        wantsLayer = true
        for layer in [poster, screen] { layer.contentsGravity = .resizeAspect; self.layer?.addSublayer(layer) }
        poster.contents = NSImage(named: pose)
        guard let file = Bundle.main.url(forResource: pose, withExtension: "mov") else { return }
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: file))
        player.preventsDisplaySleepDuringVideoPlayback = false; player.allowsExternalPlayback = false; player.isMuted = true
        screen.player = player
        screen.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]   // keeps the background see-through
        ready = screen.observe(\.isReadyForDisplay) { [weak self] screen, _ in
            guard screen.isReadyForDisplay else { return }
            MainActor.assumeIsolated { CATransaction.begin(); CATransaction.setDisableActions(true); self?.poster.isHidden = true; CATransaction.commit() }
        }
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true); poster.frame = bounds; screen.frame = bounds; CATransaction.commit()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { player.pause(); return }
        NotificationCenter.default.addObserver(self, selector: #selector(playIfSeen), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        playIfSeen()
    }
    @objc private func playIfSeen() { if window?.occlusionState.contains(.visible) == true { player.play() } else { player.pause() } }
}
