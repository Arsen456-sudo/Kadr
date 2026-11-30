import SwiftUI
import UIKit

@MainActor
final class KadrToolbarState: ObservableObject {
    enum Screen: Equatable {
        case feed, saved, inbox, profile

        var title: String {
            switch self {
            case .feed: return ""
            case .saved: return L("Збережене")
            case .inbox: return L("Вхідні")
            case .profile: return L("Профіль")
            }
        }
    }

    struct Context: Equatable {
        var screen: Screen
        var canSignOut: Bool
        var hasBanner: Bool = false
        var usesPortrait: Bool = false
    }

    @Published var context = Context(screen: .feed, canSignOut: false)
    var screen: Screen { context.screen }
    var canSignOut: Bool { context.canSignOut }
    var hasBanner: Bool { context.hasBanner }
    var usesPortrait: Bool { context.usesPortrait }
    @Published var immersive = false
    @Published var feedSection = FeedSection.recommended
    @Published var overview = false
    @Published var inboxSection = 0
    @Published var compactTitle: String?
    @Published var profileDocked = false
    @Published var profileSection = ProfileSection.posts
    @Published var accentRevision = 0
    var onSection: ((FeedSection) -> Void)?
    var onOverview: (() -> Void)?
    var onSettings: (() -> Void)?
    var onSearch: (() -> Void)?
    var onSignOut: (() -> Void)?
    var onChooseBanner: (() -> Void)?
    var onRemoveBanner: (() -> Void)?
    var onImmersive: (() -> Void)?
    var onProfileSection: ((ProfileSection) -> Void)?
    var onProfileSectionHost: ((UIView, Bool) -> Void)?
    var onInboxSection: ((Int) -> Void)?
}

struct KadrNavigationShell: View {
    let tabs: KadrTabs
    @ObservedObject var state: KadrToolbarState

    var body: some View {
        NavigationStack {
            KadrTabContent(tabs: tabs)
                .ignoresSafeArea(.container)
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { navigationItems }
                .toolbar(state.immersive ? .hidden : .visible, for: .navigationBar)
        }
        .overlay(alignment: .topLeading) { immersiveOverlay }
        .statusBarHidden(state.immersive)
        .symbolRenderingMode(.monochrome)
        .buttonStyle(.automatic)
        .tint(Color(uiColor: .kadrPeach))
    }

    private var navigationTitle: String {
        if state.screen == .inbox { return "" }
        guard state.screen == .profile else { return state.screen.title }
        return state.usesPortrait ? "" : (state.compactTitle ?? state.screen.title)
    }

    @ToolbarContentBuilder private var navigationItems: some ToolbarContent {
        ToolbarItem(id: "header.principal", placement: .principal) {
            KadrPrincipalContent(state: state, availableWidth: tabs.view.bounds.width, fallbackTitle: navigationTitle)
        }
        .sharedBackgroundVisibility(.hidden)
    }

    @ViewBuilder private var immersiveOverlay: some View {
        if state.immersive {
            immersiveButton
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .frame(width: 44, height: 44)
                .padding(.leading, 16)
        }
    }

    private var immersiveButton: some View {
        Button {
            state.onImmersive?()
        } label: {
            Image(systemName: state.immersive ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(L("Безкінечний екран"))
        .accessibilityValue(state.immersive ? L("Увімкнено") : L("Вимкнено"))
        .accessibilityIdentifier("feed.immersive")
    }
}

private struct KadrPrincipalContent: View {
    @ObservedObject var state: KadrToolbarState
    let availableWidth: CGFloat
    let fallbackTitle: String
    private var regularWidth: CGFloat { min(216, max(132, availableWidth - 172)) }

    @ViewBuilder var body: some View {
        if state.screen == .feed || state.screen == .inbox {
            MainPickerContent(state: state).frame(width: min(236, max(160, availableWidth - 128)), height: 44)
        } else if state.screen == .profile && state.usesPortrait {
            AtmosphereToolbarTitle(state: state, availableWidth: availableWidth)
        } else if state.screen == .profile && state.profileDocked {
            ProfilePickerContent(state: state).frame(width: regularWidth, height: 44)
        } else {
            Text(fallbackTitle).font(.headline)
        }
    }
}

protocol ProfileScrollTitle: AnyObject {
    func setScrollProgress(_ progress: CGFloat)
}

private struct AtmosphereToolbarTitle: View {
    @ObservedObject var state: KadrToolbarState
    let availableWidth: CGFloat
    var body: some View {
        ProfileToolbarHost(state: state)
        .frame(width: min(260, max(160, availableWidth - 128)), height: 44)
    }
}

private struct KadrTabContent: UIViewControllerRepresentable {
    let tabs: KadrTabs

    func makeUIViewController(context: Context) -> KadrTabs { tabs }

    func updateUIViewController(_ controller: KadrTabs, context: Context) {
        // Containment and layout are managed by UIKit; state-only toolbar updates
        // must not invalidate the entire video/profile subtree.
    }
}

private struct MainPickerContent: UIViewRepresentable {
    @ObservedObject var state: KadrToolbarState

    func makeUIView(context: Context) -> GlassSectionPicker {
        let picker = GlassSectionPicker(titles: [L("Для тебе"), L("Підписки"), L("Огляд")])
        picker.onIndexSelection = { index in
            if state.screen == .inbox { state.onInboxSection?(index) }
            else if index == 2 { state.onOverview?() }
            else { state.onSection?(index == 1 ? .following : .recommended) }
        }
        return picker
    }

    func updateUIView(_ view: GlassSectionPicker, context: Context) {
        view.matchSearchHeight(44)
        let inbox = state.screen == .inbox
        let selection = inbox ? state.inboxSection : state.overview ? 2 : state.feedSection == .following ? 1 : 0
        view.updateTitles(inbox ? [L("Чати"), L("Активність")] : [L("Для тебе"), L("Підписки"), L("Огляд")], selectedIndex: selection)
        view.accessibilityIdentifier = inbox ? "inbox.sections" : "feed.sections"
    }
}

private struct ProfilePickerContent: UIViewRepresentable {
    @ObservedObject var state: KadrToolbarState
    func makeUIView(context: Context) -> ProfileSectionPicker {
        let picker = ProfileSectionPicker(atmosphere: state.usesPortrait)
        picker.onSelection = { section in state.onProfileSection?(section) }
        return picker
    }
    func updateUIView(_ view: ProfileSectionPicker, context: Context) {
        view.select(state.profileSection)
    }
}

// A placeholder for the profile's existing picker, never a second picker.
private struct ProfileToolbarHost: UIViewRepresentable {
    @ObservedObject var state: KadrToolbarState
    func makeUIView(context: Context) -> ProfileToolbarHostView {
        let host = ProfileToolbarHostView()
        host.onLayout = { view in state.onProfileSectionHost?(view, false) }
        host.onDetach = { view in state.onProfileSectionHost?(view, true) }
        return host
    }
    func updateUIView(_ view: ProfileToolbarHostView, context: Context) {
        state.onProfileSectionHost?(view, false)
    }
    static func dismantleUIView(_ view: ProfileToolbarHostView, coordinator: ()) { view.onDetach?(view) }
}

private final class ProfileToolbarHostView: UIView, ProfileScrollTitle {
    private let title = UILabel()
    var onLayout: ((UIView) -> Void)?
    var onDetach: ((UIView) -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        title.text = L("Профіль"); title.font = .preferredFont(forTextStyle: .headline)
        title.textAlignment = .center; title.textColor = .label
        addSubview(title)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() { super.layoutSubviews(); title.bounds = bounds; title.center = CGPoint(x: bounds.midX, y: bounds.midY); onLayout?(self) }
    func setScrollProgress(_ progress: CGFloat) {
        title.transform = CGAffineTransform(translationX: 0, y: UIAccessibility.isReduceMotionEnabled ? 0 : -88 * progress)
        title.alpha = (1 - progress) * (1 - progress)
        title.accessibilityElementsHidden = progress > 0.95
    }
}
