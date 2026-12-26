import Combine
import GevunCore
import SwiftUI

extension View {
    /// Opens the player over the app, which stays out of reach meanwhile.
    func playerPresentation() -> some View { modifier(PlayerHost()) }
}

/// Watches for the player opening and closing in place of the whole app, whose pages would be updated too.
private struct PlayerHost: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                PlayerPresentation(store: store, isPresented: interface.expanded, reduceMotion: reduceMotion)
            }
            .allowsHitTesting(!interface.expanded)
            .accessibilityHidden(interface.expanded)
            // Song menus inside the player present their own prompt.
            .newPlaylistPrompt(isActive: !interface.expanded)
            // The player's colours are ready before it opens.
            .task(id: "\(interface.expanded):\(store.sessionID):\(interface.current?.coverArt ?? "")") {
                guard !interface.expanded else { return }
                await appearance.update(
                    coverArt: interface.current?.coverArt, api: store.api, cache: store.artwork,
                    reduceMotion: reduceMotion)
            }
    }
}

/// A separate window isolates player rendering while leaving the native tab accessory mounted.
private struct PlayerPresentation: UIViewControllerRepresentable {
    let store: AppStore
    let isPresented: Bool
    let reduceMotion: Bool

    func makeUIViewController(context: Context) -> PlayerPresenterController {
        PlayerPresenterController(store: store)
    }

    func updateUIViewController(_ controller: PlayerPresenterController, context: Context) {
        controller.setPresented(isPresented, reduceMotion: reduceMotion)
    }

    static func dismantleUIViewController(_ controller: PlayerPresenterController, coordinator: ()) {
        controller.invalidate()
    }
}

@MainActor
final class PlayerPresenterController: UIViewController {
    private let store: AppStore
    private var wantsPresentation = false
    private var reduceMotion = false
    private var playerController: PlayerSurfaceController?
    private var playerWindow: PlayerWindow?
    private var presentationSubscription: AnyCancellable?
    private var discarding: Task<Void, Never>?

    init(store: AppStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
        // UIKit owns the window lifetime directly, including closes initiated from the queue sheet.
        // This runs before SwiftUI hears of the change, so the player moves before the app's views update.
        presentationSubscription = store.player.$expanded.removeDuplicates().sink { [weak self] expanded in
            self?.setPresented(expanded, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        }
        store.miniPlayer.onPress = { [weak self] pressed, panel in self?.miniPlayerPressed(pressed, panel: panel) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        synchronizePresentation()
    }

    /// Keeps the player the window's size as an iPhone unfolds or an iPad window is resized.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let window = view.window, let playerWindow, playerWindow.frame != window.frame {
            playerWindow.frame = window.frame
        }
    }

    func setPresented(_ presented: Bool, reduceMotion: Bool) {
        wantsPresentation = presented
        self.reduceMotion = reduceMotion
        synchronizePresentation()
    }

    func invalidate() {
        presentationSubscription?.cancel()
        presentationSubscription = nil
        store.miniPlayer.onPress = nil
        wantsPresentation = false
        remove()
    }

    private func synchronizePresentation() {
        // One made for another button won't do.
        if wantsPresentation, let playerController, !playerController.opened,
            playerController.panel != store.playerPanelRequest
        {
            remove()
        }
        // A player that was only just made is drawn for the first time along with everything else.
        let ready = playerController != nil
        if wantsPresentation {
            makePlayer(panel: store.playerPanelRequest)
            guard let playerController, playerController.closing else { return }
            view.window?.endEditing(true)
            playerWindow?.passesTouches = false
            playerController.open(reduceMotion: reduceMotion)
        } else if let playerController, !playerController.closing {
            // The page underneath takes touches right away, and a tap on the mini player opens it again.
            playerWindow?.reopeningArea = store.miniPlayer.place(in: playerController.view)?.title ?? .null
            playerWindow?.passesTouches = true
            playerController.close(over: traitCollection.userInterfaceStyle, reduceMotion: reduceMotion) {
                [weak self] in self?.remove()
            }
        } else {
            return
        }
        // Sets the player moving now instead of after everything else this change leads to.
        if ready { CATransaction.flush() }
    }

    /// Building the player takes a moment, so it starts when a finger touches the mini player, not when it lifts.
    private func miniPlayerPressed(_ pressed: Bool, panel: PlayerPanel?) {
        discarding?.cancel()
        if pressed {
            if playerController?.opened == false, playerController?.panel != panel { remove() }
            makePlayer(panel: panel)
        } else {
            discarding = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.playerController?.opened == false else { return }
                self.remove()
            }
        }
    }

    /// Lays out the player in its own window, unseen until it opens.
    private func makePlayer(panel: PlayerPanel?) {
        guard playerController == nil, isViewLoaded, let window = view.window, let scene = window.windowScene,
            presentedViewController == nil
        else { return }
        store.miniPlayer.update()
        let controller = PlayerSurfaceController(
            store: store, panel: panel, safeAreaInsets: window.safeAreaInsets, over: traitCollection.userInterfaceStyle)
        let overlay = PlayerWindow(windowScene: scene)
        overlay.frame = window.frame
        overlay.windowLevel = UIWindow.Level(rawValue: window.windowLevel.rawValue + 1)
        overlay.overrideUserInterfaceStyle = .dark
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.rootViewController = controller
        playerController = controller
        playerWindow = overlay
        // Show without taking key status or changing the main interface's presentation lifecycle.
        overlay.isHidden = false
        controller.settle()
    }

    private func remove() {
        store.miniPlayer.show()
        playerWindow?.isHidden = true
        playerWindow?.rootViewController = nil
        playerController = nil
        playerWindow = nil
    }
}

private final class PlayerWindow: UIWindow {
    /// Lets touches through to the page before the player opens and as soon as it closes.
    var passesTouches = true
    /// The hidden mini player's title, where a tap opens the player again while it closes.
    var reopeningArea = CGRect.null

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard passesTouches else { return super.hitTest(point, with: event) }
        return reopeningArea.contains(point) ? rootViewController?.view : nil
    }
}

@MainActor
private final class PlayerSurfaceController: UIViewController, UIGestureRecognizerDelegate {
    private let store: AppStore
    /// The lyrics or queue, if the player opens with them.
    let panel: PlayerPanel?
    private lazy var host = UIHostingController(rootView: playerRootView())
    private lazy var player = PlayerMorphView(
        anchor: store.miniPlayer, backdrop: part(PlayerBackground()), content: host.view, row: miniPlayerRow(),
        whiteRow: miniPlayerRow())
    private lazy var pull = UIPanGestureRecognizer(target: self, action: #selector(handlePull(_:)))
    private lazy var reopening = UITapGestureRecognizer(target: self, action: #selector(reopen))
    private var pullOrigin: CGFloat = 0
    private var pullActive = false
    private(set) var opened = false
    /// Closing, or not opened yet.
    private(set) var closing = true
    /// How fast the finger was moving when it let go of a pull that closes the player.
    private var releaseVelocity: CGFloat = 0
    private var physics: PlayerDismissalPhysics { PlayerDismissalPhysics(height: view.bounds.height) }
    private var lifecycleSubscriptions = Set<AnyCancellable>()
    private var safeAreaInsets: UIEdgeInsets

    init(store: AppStore, panel: PlayerPanel?, safeAreaInsets: UIEdgeInsets, over pageStyle: UIUserInterfaceStyle) {
        self.store = store
        self.panel = panel
        self.pageStyle = pageStyle
        self.safeAreaInsets = safeAreaInsets
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    /// The page's own style as soon as the player closes.
    override var preferredStatusBarStyle: UIStatusBarStyle {
        closing && pageStyle == .light ? .darkContent : .lightContent
    }
    private var pageStyle: UIUserInterfaceStyle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.accessibilityViewIsModal = true

        addChild(host)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        player.frame = view.bounds
        player.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        player.alpha = 0
        view.addSubview(player)
        for child in children { child.didMove(toParent: self) }
        pull.maximumNumberOfTouches = 1
        pull.cancelsTouchesInView = true
        pull.delaysTouchesBegan = false
        pull.delegate = self
        view.addGestureRecognizer(pull)
        reopening.isEnabled = false
        view.addGestureRecognizer(reopening)

        NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)
            .receive(on: RunLoop.main).sink { [weak self] notification in
                guard let self, let scene = notification.object as? UIScene,
                    scene === self.view.window?.windowScene
                else { return }
                self.pull.isEnabled = false
            }.store(in: &lifecycleSubscriptions)
        NotificationCenter.default.publisher(for: UIScene.didActivateNotification)
            .receive(on: RunLoop.main).sink { [weak self] notification in
                guard let self, let scene = notification.object as? UIScene,
                    scene === self.view.window?.windowScene
                else { return }
                self.pull.isEnabled = !self.closing
            }.store(in: &lifecycleSubscriptions)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // After a rotation the system sometimes keeps the main window's dark status bar.
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.setNeedsStatusBarAppearanceUpdate() }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard view.window != nil, safeAreaInsets != view.safeAreaInsets else { return }
        safeAreaInsets = view.safeAreaInsets
        host.rootView = playerRootView()
    }

    func settle() {
        view.layoutIfNeeded()
        player.settle()
    }

    func open(reduceMotion: Bool) {
        if reduceMotion, !opened { player.fill() }
        opened = true
        closing = false
        reopening.isEnabled = false
        player.alpha = 1
        setNeedsStatusBarAppearanceUpdate()
        if reduceMotion {
            view.alpha = 0
            UIView.animate(withDuration: 0.15) { self.view.alpha = 1 }
        } else {
            view.alpha = 1
            player.open()
        }
    }

    func close(over style: UIUserInterfaceStyle, reduceMotion: Bool, completion: @escaping () -> Void) {
        closing = true
        reopening.isEnabled = true
        pullActive = false
        pageStyle = style
        setNeedsStatusBarAppearanceUpdate()
        if reduceMotion {
            UIView.animate(withDuration: 0.15) {
                self.view.alpha = 0
            } completion: { [weak self] _ in
                if self?.closing == true { completion() }
            }
        } else {
            player.close(velocity: releaseVelocity, completion: completion)
        }
        releaseVelocity = 0
    }

    private func playerRootView() -> PlayerEnvironment<NowPlayingView> {
        PlayerEnvironment(store: store) {
            NowPlayingView(
                safeAreaInsets: EdgeInsets(safeAreaInsets), panel: panel,
                onClose: { [weak self] velocity in self?.requestClose(velocity: velocity) })
        }
    }

    private func part(_ view: some View) -> UIView {
        let part = UIHostingController(rootView: PlayerEnvironment(store: store) { view })
        part.safeAreaRegions = []
        part.view.backgroundColor = .clear
        addChild(part)
        return part.view
    }

    private func miniPlayerRow() -> MiniPlayerRow {
        MiniPlayerRow(title: part(MiniPlayerRowTitle()), buttons: part(MiniPlayerRowButtons()))
    }

    private func requestClose(velocity: CGFloat) {
        guard !closing else { return }
        releaseVelocity = velocity
        store.player.expanded = false
    }

    @objc private func reopen() { store.player.expanded = true }

    @objc private func handlePull(_ recognizer: UIPanGestureRecognizer) {
        guard !closing else { return }
        let space = view.window
        let translation = recognizer.translation(in: space).y
        switch recognizer.state {
        case .began:
            pullActive = true
            player.beginPull()
            // Carries on from where the player is, which may be on its way back to the top.
            pullOrigin = translation - physics.distance(for: player.pulled)
        case .changed:
            guard pullActive else { return }
            player.pull(to: physics.offset(for: translation - pullOrigin))
        case .ended:
            guard pullActive else { return }
            pullActive = false
            let distance = translation - pullOrigin
            player.pull(to: physics.offset(for: distance))
            let velocity = recognizer.velocity(in: space).y
            if physics.shouldDismiss(offset: player.pulled, velocity: velocity) {
                requestClose(velocity: physics.velocity(velocity, at: distance))
            } else {
                player.endPull(velocity: physics.velocity(velocity, at: distance))
            }
        case .cancelled, .failed:
            guard pullActive else { return }
            pullActive = false
            player.endPull(velocity: 0)
        default: break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard !closing, !pullActive, presentedViewController == nil,
            host.presentedViewController == nil
        else { return false }
        var ancestor = touch.view
        while let view = ancestor {
            // Seeking owns its complete touch sequence, including vertical drift.
            if view.accessibilityIdentifier == "player.seek" { return false }
            // Lyrics and the queue scroll beside the controls on wide screens.
            if view is UIScrollView { return false }
            if view === self.view { break }
            ancestor = view.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard !closing, presentedViewController == nil,
            host.presentedViewController == nil,
            view.window?.windowScene?.activationState == .foregroundActive
        else { return false }
        let movement = pull.translation(in: view.window)
        return movement.y > 0 && movement.y > abs(movement.x) * 1.15
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        // SwiftUI button recognizers must not prevent a downward pull across their hit areas.
        true
    }
}

private extension EdgeInsets {
    init(_ insets: UIEdgeInsets) {
        self.init(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }
}

/// What the player's views need, since they're outside the app's own view tree.
private struct PlayerEnvironment<Content: View>: View {
    let store: AppStore
    @ViewBuilder let content: Content
    private var appearance: ArtworkAppearance { store.appearance }

    var body: some View {
        content
            .environment(store).environment(appearance)
            .environment(store.player.interface).environment(\.appTheme, appearance.theme)
            .tint(appearance.theme.accent).scrollIndicators(.never).ignoresSafeArea()
    }
}

private struct PlayerBackground: View {
    @Environment(AppStore.self) private var store
    @Environment(ArtworkAppearance.self) private var appearance
    @Environment(PlaybackInterfaceState.self) private var interface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlayerBackdrop()
            .task(id: "\(store.sessionID):\(interface.current?.coverArt ?? "")") {
                await appearance.update(
                    coverArt: interface.current?.coverArt, api: store.api, cache: store.artwork,
                    reduceMotion: reduceMotion)
            }
    }
}

private struct MiniPlayerRowTitle: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    var body: some View {
        if let song = interface.current {
            Group {
                switch store.miniPlayer.layout {
                case .bar: MiniPlayerTitle(song: song).frame(maxHeight: .infinity)
                case .floating: FloatingPlayerTitle(song: song)
                }
            }.environment(\.appTheme, .library)
        }
    }
}

private struct MiniPlayerRowButtons: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaybackInterfaceState.self) private var interface
    var body: some View {
        switch store.miniPlayer.layout {
        case .bar:
            HStack(spacing: 4) {
                MiniPlayerSymbol.playPause
                MiniPlayerSymbol.next
            }.padding(.trailing, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        case .floating:
            if let song = interface.current { FloatingPlayerButtons(song: song) }
        }
    }
}
