import CrowCore
import SwiftUI

extension Color {
    init(_ hex: Int) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    static let ink = Color(0x141830), sky = Color(0x8CCBFF), hill = Color(0x6FB6F2), danger = Color(0xA33318), link = Color(0x2B3FA0), quiet = Color(0x4A5478), line = Color(0xE6F1FB)
}

extension Font {
    static func crow(_ size: CGFloat, _ weight: Weight = .bold) -> Font { .system(size: size, weight: weight, design: .rounded) }
}

/// One scene per mood: the colour of the world and what the crow is doing in it.
struct Mood {
    let field: Color, hill: Color, shade: Color, pose: String, alt: String
    static let tidying = Mood(field: Color(0x9FE3BE), hill: Color(0x7DD0A3), shade: Color(0x5BB084), pose: "sweep", alt: "Crow sweeping the floor with a broom")
    /// The ad blocker's four settings. The stricter it is, the better the crow's armour.
    static let unguarded = Mood(field: Color(0xBDB4F0), hill: Color(0xA498E4), shade: Color(0x8578CC), pose: "mode_none", alt: "Crow with pop-up ads stuck to its face")
    static let basic = Mood(field: .sky, hill: .hill, shade: Color(0x4F9BDC), pose: "mode_basic", alt: "Crow with a small wooden shield")
    static let guarded = Mood(field: Color(0x9FE3BE), hill: Color(0x7DD0A3), shade: Color(0x5BB084), pose: "mode_optimal", alt: "Crow stopping an ad with its shield")
    static let complete = Mood(field: Color(0xFFD766), hill: Color(0xF7C444), shade: Color(0xDDA62B), pose: "mode_complete", alt: "Crow in a helmet, behind a big shield")
    static func of(_ face: Crow.Face) -> Mood {
        switch face {
        case .watching: Mood(field: .sky, hill: .hill, shade: Color(0x4F9BDC), pose: "watch", alt: "Crow, wide awake and watching")
        case .scanning: Mood(field: Color(0xFFD766), hill: Color(0xF7C444), shade: Color(0xDDA62B), pose: "scan", alt: "Crow peering through a magnifying glass")
        case .caught: Mood(field: Color(0xFF8B6B), hill: Color(0xF47250), shade: Color(0xD4532F), pose: "caught", alt: "Crow holding a green beetle in its beak")
        case .asleep: Mood(field: Color(0xBDB4F0), hill: Color(0xA498E4), shade: Color(0x8578CC), pose: "asleep", alt: "Crow asleep with its eyes closed")
        }
    }
}

struct Pill: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.crow(17, .heavy)).lineLimit(1)
            .padding(.horizontal, primary ? 26 : 22).frame(minHeight: 48)
            .foregroundStyle(primary ? .white : Color.ink)
            .background(primary ? Color.ink : .white.opacity(0.55), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1).contentShape(.capsule)
    }
}

/// A text field with a hint people can read. macOS draws its own in a light grey, whatever colour it's given.
struct Field: View {
    let name: String, hint: String
    @Binding var text: String
    var body: some View {
        TextField(name, text: $text, prompt: Text(verbatim: "")).textFieldStyle(.plain)
            .background(alignment: .leading) { if text.isEmpty { Text(hint).foregroundStyle(Color.quiet).lineLimit(1).accessibilityHidden(true) } }
    }
}

struct TextButton: ButtonStyle {
    var color = Color.link
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.crow(15, .heavy)).foregroundStyle(color).padding(.horizontal, 12).frame(minHeight: 44)
            .opacity(configuration.isPressed ? 0.5 : 1).contentShape(.rect)
    }
}

extension View {
    func title(_ text: String, _ size: CGFloat = 60) -> some View {
        Text(text).font(.crow(size, .black)).tracking(-1).lineSpacing(-6).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
    func words(_ text: String) -> some View { Text(text).font(.crow(19)).frame(maxWidth: 400, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
    /// The text column on the left, with room for the crow on the right.
    func besideCrow() -> some View {
        VStack(alignment: .leading, spacing: 20) { Spacer(minLength: 0); self; Spacer(minLength: 0) }
            .frame(maxWidth: 440, alignment: .leading).padding(.leading, 56).padding(.bottom, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

func bugs(_ n: Int) -> String { n == 1 ? "1 bug" : "\(n.formatted()) bugs" }
/// Keeps a long list short: a, b and 5 more.
func few(_ names: [String], _ most: Int = 6) -> String { (names.prefix(most) + (names.count > most ? ["\((names.count - most).formatted()) more"] : [])).formatted(.list(type: .and)) }
func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n.formatted()) files" }
func programName(_ path: String) -> String { URL(filePath: path).outermostApp?.deletingPathExtension().lastPathComponent ?? URL(filePath: path).lastPathComponent }

extension Snoop.Sense {
    var does: String {
        switch self { case .keyboard: "can read every key you type"; case .microphone: "is using the microphone"; case .camera: "The camera is on" }
    }
}

extension Signer {
    var text: String {
        switch self { case .apple: "By Apple"; case .developer(let name): "By \(name)"; case .nobody: "Nobody signed this"; case .missing: "Program is gone" }
    }
    var color: Color { switch self { case .apple, .developer: .quiet; case .nobody, .missing: .danger } }
}

/// Checking a signature can take a moment, so it's looked up in the background.
struct SignerText: View {
    let path: String
    var onlyIfSigned = false
    @State private var signer: Signer?
    var body: some View {
        ZStack(alignment: .leading) {
            if let signer, !(onlyIfSigned && signer == .nobody) { Text(signer.text).font(.crow(15)).foregroundStyle(signer.color).lineLimit(1) } else { Color.clear.frame(height: 0) }
        }
        .task(id: path) { signer = await Task.detached { [path] in Signer(of: path) }.value }
    }
}
