import UIKit

final class GuestReturnOverlayView: UIView {
    private let onReturnToHost: () -> Void
    private var panStartCenter: CGPoint = .zero
    private var didDrag = false
    private var isReturning = false
    
    init(onReturnToHost: @escaping () -> Void) {
        self.onReturnToHost = onReturnToHost
        super.init(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        setupUI()
        setupGestures()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point)
    }
    private func setupUI() {
        backgroundColor = UIColor.black.withAlphaComponent(0.65)
        layer.cornerRadius = 16
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        
        let label = UILabel(frame: bounds)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.text = "←"
        label.textColor = .white
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.textAlignment = .center
        addSubview(label)
    }
    
    private func setupGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        addGestureRecognizer(pan)
        
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
    }
    
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let superview else { return }
        switch gesture.state {
        case .began:
            didDrag = false
            panStartCenter = center
        case .changed:
            let translation = gesture.translation(in: superview)
            if hypot(translation.x, translation.y) > 6 {
                didDrag = true
            }
            let safe = superview.bounds.inset(by: superview.safeAreaInsets)
            let halfW = bounds.width / 2 + 6
            let halfH = bounds.height / 2 + 6
            let minX = safe.minX + halfW
            let maxX = max(minX, safe.maxX - halfW)
            let minY = safe.minY + halfH
            let maxY = max(minY, safe.maxY - halfH)
            let nextX = min(max(panStartCenter.x + translation.x, minX), maxX)
            let nextY = min(max(panStartCenter.y + translation.y, minY), maxY)
            center = CGPoint(x: nextX, y: nextY)
        case .ended, .cancelled, .failed:
            panStartCenter = center
            DispatchQueue.main.async {
                self.didDrag = false
            }
        default:
            break
        }
    }
    
    @objc private func handleTap() {
        guard !didDrag, !isReturning else { return }
        isReturning = true
        
        onReturnToHost()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.isReturning = false
            self.didDrag = false
        }
    }
}

private final class PassthroughReturnWindow: UIWindow {
    var overlayView: UIView?
    
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let overlayView, !overlayView.isHidden, overlayView.alpha > 0.01 else {
            return false
        }
        let localPoint = convert(point, to: overlayView)
        return overlayView.point(inside: localPoint, with: event)
    }
}

enum GuestReturnController {
    private static var installed = false
    private static var returnWindow: PassthroughReturnWindow?
    private static var overlay: GuestReturnOverlayView?
    private static var onReturnHandler: (() -> Void)?
    private static var retryTimer: Timer?
    private static var lastLoggedStatus = ""
    
    static func attachWhenReady(onReturnToHost: @escaping () -> Void) {
        onReturnHandler = onReturnToHost
        DispatchQueue.main.async {
            if !installed {
                installed = true
                let center = NotificationCenter.default
                let names: [Notification.Name] = [
                    UIApplication.didFinishLaunchingNotification,
                    UIApplication.didBecomeActiveNotification,
                    UIWindow.didBecomeVisibleNotification,
                    UIWindow.didBecomeKeyNotification,
                    UIScene.willEnterForegroundNotification,
                    UIScene.didActivateNotification
                ]
                for name in names {
                    center.addObserver(
                        forName: name,
                        object: nil,
                        queue: .main
                    ) { _ in
                        attachOverlay()
                    }
                }
            }
            attachOverlay()
            startShortRetry()
        }
    }
    
    static func tearDown() {
        retryTimer?.invalidate()
        retryTimer = nil
        overlay?.removeFromSuperview()
        overlay = nil
        returnWindow?.isHidden = true
        returnWindow = nil
        lastLoggedStatus = ""
    }
    
    private static func startShortRetry() {
        retryTimer?.invalidate()
        var ticks = 0
        retryTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { timer in
            ticks += 1
            attachOverlay()
            if ticks >= 20 {
                timer.invalidate()
                retryTimer = nil
            }
        }
    }
    
    private static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
        ?? scenes.first(where: { $0.activationState == .foregroundInactive })
        ?? scenes.first
    }
    
    private static func ensureOverlayView(defaultCenter: CGPoint, onReturn: @escaping () -> Void) -> GuestReturnOverlayView {
        if let existing = overlay {
            return existing
        }
        let view = GuestReturnOverlayView(onReturnToHost: onReturn)
        view.center = defaultCenter
        overlay = view
        return view
    }
    
    private static func ensurePassthroughWindow(in scene: UIWindowScene, bounds: CGRect) -> PassthroughReturnWindow {
        let window: PassthroughReturnWindow
        if let existing = returnWindow {
            window = existing
            if window.windowScene !== scene {
                window.windowScene = scene
            }
        } else {
            let created = PassthroughReturnWindow(windowScene: scene)
            created.frame = bounds
            created.backgroundColor = .clear
            created.windowLevel = UIWindow.Level(
                rawValue: UIWindow.Level.statusBar.rawValue + CGFloat(100)
            )
            created.isUserInteractionEnabled = true
            
            let vc = UIViewController()
            vc.view.backgroundColor = .clear
            vc.view.frame = bounds
            created.rootViewController = vc
            
            returnWindow = created
            window = created
        }
        window.frame = bounds
        window.rootViewController?.view.frame = bounds
        window.isHidden = false
        window.makeKeyAndVisible()
        return window
    }
    
    private static func attachOverlay() {
        guard let onReturnHandler else { return }
        guard let scene = activeScene() else {
            return
        }
        
        let bounds = scene.coordinateSpace.bounds
        let safeTop = scene.windows.first?.safeAreaInsets.top ?? 50
        let defaultReturnCenter = CGPoint(
            x: bounds.minX + 46,
            y: bounds.minY + max(safeTop + 36, 90)
        )
        let view = ensureOverlayView(
            defaultCenter: defaultReturnCenter,
            onReturn: onReturnHandler
        )
        
        view.isHidden = false
        view.alpha = 1
        view.layer.zPosition = .greatestFiniteMagnitude
        
        if let targetWindow = scene.windows.first(where: {
            !$0.isHidden && $0.alpha > 0.01 && !($0 is PassthroughReturnWindow)
        }) {
            if view.superview !== targetWindow {
                view.removeFromSuperview()
                targetWindow.addSubview(view)
            }
            targetWindow.bringSubviewToFront(view)
            return
        }
        
        let window = ensurePassthroughWindow(in: scene, bounds: bounds)
        if let rootView = window.rootViewController?.view {
            if view.superview !== rootView {
                view.removeFromSuperview()
                rootView.addSubview(view)
            }
            rootView.bringSubviewToFront(view)
        }
        window.overlayView = view
        window.bringSubviewToFront(view)
    }
}
