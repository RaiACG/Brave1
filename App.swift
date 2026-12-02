import UIKit
import WebKit
import PhotosUI

let startURL = URL(string: "https://rebornbf.com/")!

enum Layout: String, CaseIterable {
    case auto, stretch, glow, original
    var title: String {
        switch self {
        case .auto: return "Auto (glow in landscape)"
        case .stretch: return "Stretch to fill"
        case .glow: return "Blurred sides"
        case .original: return "Original shape"
        }
    }
}

enum Effect: String, CaseIterable {
    case none, vignette, warm, scanlines
    var title: String { rawValue.capitalized }
}

enum Spacing: String, CaseIterable {
    case none, small, full
    var title: String { rawValue.capitalized }
    var factor: CGFloat { self == .none ? 0 : (self == .small ? 0.5 : 1) }
}

struct Settings {
    static let store = UserDefaults.standard
    static func flag(_ key: String, _ fallback: Bool) -> Bool {
        store.object(forKey: key) as? Bool ?? fallback
    }
    static var layout: Layout {
        get { Layout(rawValue: store.string(forKey: "layout") ?? "") ?? .auto }
        set { store.set(newValue.rawValue, forKey: "layout") }
    }
    static var effect: Effect {
        get { Effect(rawValue: store.string(forKey: "effect") ?? "") ?? .none }
        set { store.set(newValue.rawValue, forKey: "effect") }
    }
    static var spacing: Spacing {
        get { Spacing(rawValue: store.string(forKey: "spacing") ?? "") ?? .none }
        set { store.set(newValue.rawValue, forKey: "spacing") }
    }
}

class WebController: UIViewController, WKUIDelegate, WKNavigationDelegate,
                     UIGestureRecognizerDelegate, PHPickerViewControllerDelegate {
    var web: WKWebView!
    let backdrop = UIImageView()
    let blur = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    let overlay = UIView()
    let vignette = CAGradientLayer()
    let loading = UIView()
    let gear = UIButton(type: .system)
    let haptic = UIImpactFeedbackGenerator(style: .light)
    var gearPlaced = false
    var glowTimer: Timer?

    // The game is drawn on a fixed 640 x 1136 stage
    let gameAspect: CGFloat = 640.0 / 1136.0

    var artworkURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sides.jpg")
    }
    var artwork: UIImage?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true
        artwork = UIImage(contentsOfFile: artworkURL.path)

        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        view.addSubview(backdrop)
        view.addSubview(blur)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        if let url = Bundle.main.url(forResource: "tweaks", withExtension: "js"),
           let source = try? String(contentsOf: url) {
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(web)

        overlay.isUserInteractionEnabled = false
        vignette.type = .radial
        vignette.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor,
                           UIColor.black.withAlphaComponent(0.65).cgColor]
        vignette.locations = [0, 0.55, 1]
        vignette.startPoint = CGPoint(x: 0.5, y: 0.5)
        vignette.endPoint = CGPoint(x: 1.1, y: 1.1)
        view.addSubview(overlay)

        setUpLoading()
        setUpGear()
        addTap(touches: 3, action: #selector(threeFingerTap))
        addTap(touches: 1, action: #selector(oneFingerTap))
        applyAll()
        web.load(URLRequest(url: startURL))
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyAwake()
        glowTimer?.invalidate()
        glowTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.refreshGlow()
        }
    }

    // MARK: Layout

    var activeLayout: Layout {
        if Settings.layout != .auto { return Settings.layout }
        return view.bounds.width > view.bounds.height ? .glow : .stretch
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutGame()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }

    func layoutGame() {
        guard view.bounds.width > 0, view.bounds.height > 0 else { return }
        backdrop.frame = view.bounds
        blur.frame = view.bounds
        overlay.frame = view.bounds
        vignette.frame = overlay.bounds
        loading.frame = view.bounds

        let safe = view.safeAreaInsets
        let f = Settings.spacing.factor
        let area = view.bounds.inset(by: UIEdgeInsets(top: safe.top * f, left: safe.left * f,
                                                      bottom: safe.bottom * f, right: safe.right * f))
        // Fit the game's own shape inside the area
        var size = area.size
        if area.width / area.height > gameAspect {
            size.width = area.height * gameAspect
        } else {
            size.height = area.width / gameAspect
        }
        let mode = activeLayout
        web.transform = .identity
        web.bounds = CGRect(origin: .zero, size: size)
        web.center = CGPoint(x: area.midX, y: area.midY)
        if mode == .stretch {
            web.transform = CGAffineTransform(scaleX: area.width / size.width,
                                              y: area.height / size.height)
        }
        backdrop.isHidden = mode != .glow
        blur.isHidden = mode != .glow
        blur.alpha = artwork == nil ? 1 : 0.55
        if artwork != nil { backdrop.image = artwork }

        let limit = view.bounds.inset(by: safe).insetBy(dx: 26, dy: 26)
        if !gearPlaced {
            gear.center = CGPoint(x: limit.minX, y: limit.midY)
            gearPlaced = true
        } else {
            gear.center = CGPoint(x: min(max(gear.center.x, limit.minX), limit.maxX),
                                  y: min(max(gear.center.y, limit.minY), limit.maxY))
        }
    }

    func refreshGlow() {
        guard activeLayout == .glow, artwork == nil, loading.isHidden,
              UIApplication.shared.applicationState == .active else { return }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 120
        config.afterScreenUpdates = false
        web.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self = self, self.artwork == nil, let image = image else { return }
            self.backdrop.image = image
        }
    }

    // MARK: Settings

    func applyAll() {
        applyPage()
        applyEffect()
        applyAwake()
        gear.isHidden = Settings.flag("hideGear", false)
        gear.menu = buildMenu()
        view.setNeedsLayout()
    }

    func applyPage() {
        let js = "window.__bfr && window.__bfr({hideReport:\(Settings.flag("hideReport", true))," +
                 "boost:\(Settings.flag("boost", true)),crisp:\(Settings.flag("crisp", false))})"
        web.evaluateJavaScript(js, completionHandler: nil)
    }

    func applyAwake() {
        UIApplication.shared.isIdleTimerDisabled = Settings.flag("awake", true)
    }

    func applyEffect() {
        vignette.removeFromSuperlayer()
        overlay.backgroundColor = .clear
        switch Settings.effect {
        case .none: break
        case .vignette: overlay.layer.addSublayer(vignette)
        case .warm: overlay.backgroundColor = UIColor.orange.withAlphaComponent(0.09)
        case .scanlines:
            let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 3)).image { ctx in
                UIColor.black.withAlphaComponent(0.22).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
            }
            overlay.backgroundColor = UIColor(patternImage: image)
        }
    }

    func toggle(_ title: String, _ key: String, _ fallback: Bool) -> UIAction {
        let on = Settings.flag(key, fallback)
        return UIAction(title: title, state: on ? .on : .off) { [weak self] _ in
            Settings.store.set(!on, forKey: key)
            self?.applyAll()
        }
    }

    func choices<T: Equatable>(_ title: String, _ all: [T], _ current: T,
                               _ name: (T) -> String, _ pick: @escaping (T) -> Void) -> UIMenu {
        UIMenu(title: title, children: all.map { item in
            UIAction(title: name(item), state: item == current ? .on : .off) { [weak self] _ in
                pick(item)
                self?.applyAll()
            }
        })
    }

    func buildMenu() -> UIMenu {
        var art: [UIMenuElement] = [UIAction(title: "Choose side artwork") { [weak self] _ in
            self?.pickArtwork()
        }]
        if artwork != nil {
            art.append(UIAction(title: "Remove side artwork") { [weak self] _ in
                guard let self = self else { return }
                try? FileManager.default.removeItem(at: self.artworkURL)
                self.artwork = nil
                self.backdrop.image = nil
                self.applyAll()
            })
        }
        return UIMenu(title: "", children: [
            choices("Screen layout", Layout.allCases, Settings.layout, { $0.title }) { Settings.layout = $0 },
            choices("Screen effect", Effect.allCases, Settings.effect, { $0.title }) { Settings.effect = $0 },
            choices("Camera spacing", Spacing.allCases, Settings.spacing, { $0.title }) { Settings.spacing = $0 },
            UIMenu(title: "Side artwork", children: art),
            toggle("Color boost", "boost", true),
            toggle("Crisp pixels", "crisp", false),
            toggle("Hide Report an Issue", "hideReport", true),
            toggle("Keep screen awake", "awake", true),
            toggle("Tap vibration", "haptics", false),
            UIAction(title: "Reload") { [weak self] _ in self?.reload() },
            UIAction(title: "Go to home page") { [weak self] _ in
                self?.web.load(URLRequest(url: startURL))
            },
            UIAction(title: "Hide button (3-finger tap restores)") { [weak self] _ in
                Settings.store.set(true, forKey: "hideGear")
                self?.applyAll()
            }
        ])
    }

    func reload() {
        if web.url == nil { web.load(URLRequest(url: startURL)) } else { web.reload() }
    }

    // MARK: Controls

    func setUpGear() {
        gear.setImage(UIImage(systemName: "gearshape.fill"), for: .normal)
        gear.tintColor = .white
        gear.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        gear.bounds = CGRect(x: 0, y: 0, width: 40, height: 40)
        gear.layer.cornerRadius = 20
        gear.showsMenuAsPrimaryAction = true
        gear.accessibilityLabel = "App settings"
        gear.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragGear)))
        view.addSubview(gear)
    }

    @objc func dragGear(_ pan: UIPanGestureRecognizer) {
        gear.center = pan.location(in: view)
        if pan.state == .ended { view.setNeedsLayout() }
    }

    func addTap(touches: Int, action: Selector) {
        let tap = UITapGestureRecognizer(target: self, action: action)
        tap.numberOfTouchesRequired = touches
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    @objc func oneFingerTap() {
        if Settings.flag("haptics", false) { haptic.impactOccurred() }
    }

    @objc func threeFingerTap() {
        if Settings.flag("hideGear", false) {
            Settings.store.set(false, forKey: "hideGear")
        } else {
            Settings.layout = activeLayout == .stretch ? .original : .stretch
        }
        applyAll()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    func pickArtwork() {
        var config = PHPickerConfiguration()
        config.filter = .images
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.canLoadObject(ofClass: UIImage.self) else { return }
        _ = provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            guard let image = object as? UIImage else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                try? image.jpegData(compressionQuality: 0.85)?.write(to: self.artworkURL)
                self.artwork = image
                Settings.layout = .glow
                self.applyAll()
            }
        }
    }

    // MARK: Loading screen

    func setUpLoading() {
        loading.backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.12, alpha: 1)
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.startAnimating()
        let label = UILabel()
        label.text = "Loading..."
        label.textColor = .white
        label.font = .boldSystemFont(ofSize: 18)
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        loading.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: loading.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: loading.centerYAnchor)
        ])
        view.addSubview(loading)
        // Never leave the loading screen up for good
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            self?.loading.isHidden = true
        }
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .all }

    // MARK: Web view

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading.isHidden = true
        applyPage()
    }

    // Open links that want a new window in the same view
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        webView.load(action.request)
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        loading.isHidden = true
        let a = UIAlertController(title: "Can't connect", message: error.localizedDescription,
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Retry", style: .default) { [weak self] _ in self?.reload() })
        present(a, animated: true)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        window = UIWindow(windowScene: windowScene)
        window?.rootViewController = WebController()
        window?.makeKeyAndVisible()
    }
}
