import CrowCore
import SwiftUI

struct MainView: View {
    enum Tab: String, CaseIterable { case home = "Home", clean = "Clean", apps = "Apps", ads = "Ads", startup = "Startup", privacy = "Privacy", quarantine = "Quarantine" }
    @Environment(Lookout.self) private var lookout
    @Environment(Crow.self) private var crow
    @Environment(Brewery.self) private var brewery
    @Environment(\.accessibilityReduceMotion) private var still
    @State var tab = Tab.home
    @State var cleanPage = CleanView.Page.tidy
    @State var adStatus = AdsView.Status.looking
    /// How many problems the alert tells about. It can't change while it's open, so later ones get their own.
    @State private var told = 0

    var body: some View {
        let tidying = tab == .clean && cleanPage == .tidy, mood = switch tab { case .home: Mood.of(lookout.face); case .clean: Mood.tidying; case .ads where adStatus == .on: Mood.guarded; case .ads where adStatus != .looking: Mood.unguarded; default: Mood.of(.watching) }
        let showsCrow = tab == .home || tab == .ads || tidying || (tab == .apps && brewery.isMissing)
        ZStack(alignment: .top) {
            Scenery(mood: mood, calm: !showsCrow).ignoresSafeArea()
            if showsCrow { Stage(mood: mood) }
            VStack(spacing: 0) {
                header
                switch tab {
                case .home: HomeView()
                case .clean: CleanView(page: $cleanPage)
                case .apps: HomebrewView()
                case .ads: AdsView(status: $adStatus)
                case .startup: StartupView()
                case .privacy: PrivacyView()
                case .quarantine: QuarantineView()
                }
            }
        }
        .ignoresSafeArea()
        .animation(still ? nil : .smooth, value: mood.pose)
        .font(.crow(17)).foregroundStyle(Color.ink).environment(\.colorScheme, .light)
        .frame(minWidth: 900, minHeight: 620)
        .alert("That didn’t work", isPresented: Binding { told > 0 } set: { if !$0 { crow.problems.removeFirst(min(told, crow.problems.count)); told = 0 } }) {} message: { Text(crow.problems.prefix(told).joined(separator: "\n\n")) }
        .onChange(of: told == 0 && !crow.problems.isEmpty, initial: true) { if $1 { told = crow.problems.count } }
    }

    private var header: some View {
        HStack {
            Spacer().frame(width: 60)
            Spacer()
            HStack(spacing: 2) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button(item.rawValue) { tab = item }.buttonStyle(.plain).font(.crow(15, .heavy))
                        .padding(.horizontal, 16).frame(height: 36).background(tab == item ? .white : .clear, in: .capsule).contentShape(.capsule)
                        .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
            .padding(4).background(.white.opacity(0.4), in: .capsule)
            Spacer()
            SettingsLink { Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .bold)).frame(width: 44, height: 44).background(.white.opacity(0.4), in: .circle) }
                .buttonStyle(.plain).accessibilityLabel("Settings").frame(width: 60, alignment: .trailing)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }
}

/// The crow, standing on its hill.
private struct Stage: View {
    let mood: Mood
    var body: some View {
        GeometryReader { space in
            // stays clear of the 496pt text column; the picture has 12% empty space at each side
            let size = min(560, (space.size.width - 526) / 0.88, space.size.height - 60)
            ZStack(alignment: .bottom) {
                Ellipse().fill(mood.shade).frame(width: size * 0.6, height: size * 0.07).offset(y: -size * 0.05)
                Mascot(mood: mood)
            }
            .frame(width: size, height: size).position(x: space.size.width - size / 2 - 20, y: space.size.height - size / 2 - 14)
        }
    }
}
