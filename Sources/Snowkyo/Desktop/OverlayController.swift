import AppKit
import SpriteKit

/// 화면마다 투명한 오버레이 창을 하나씩 띄우고, 언제 보일지 정한다.
final class OverlayController {
    final class Overlay {
        let window: NSWindow
        let view: SKView
        let scene: SnowScene
        let key: String
        let name: String
        var shown = false

        init(window: NSWindow, view: SKView, scene: SnowScene, key: String, name: String) {
            self.window = window
            self.view = view
            self.scene = scene
            self.key = key
            self.name = name
        }
    }

    private(set) var overlays: [Overlay] = []
    /// 전체 화면 앱이 떠 있는 화면
    private(set) var fullScreenKeys: Set<String> = []

    var enabled = true
    var ruleActive = false
    /// 미션 컨트롤이나 스크린샷 선택 화면이 떠 있는 동안은 오버레이를 화면에서 완전히 내린다.
    /// 띄워 두면 데스크탑 미리보기에서 다른 창들이 사라지고, 창 스크린샷에 이 투명 창이 대신 찍힌다.
    private var systemUI = false
    var onFullScreenChange: (() -> Void)?

    private var lastTick = CACurrentMediaTime()
    private var activity: NSObjectProtocol?

    init() {
        let tracker = WindowTracker.shared
        tracker.onUpdate = { [weak self] in self?.tick() }
        tracker.onSystemUIChange = { [weak self] active in
            guard let self else { return }
            self.systemUI = active
            // 열릴 때는 즉시 내리고, 닫히면 부드럽게 다시 띄운다
            self.applyState(animated: !active)
        }
        tracker.onShed = { [weak self] id, fraction, velocity in
            self?.shed(id, fraction: fraction, velocity: velocity)
        }
        SnowWorld.shared.onSpill = { [weak self] point, area, id, dir in
            self?.overlays.forEach { $0.scene.spill(at: point, area: area, from: id, direction: dir) }
        }
    }

    static func displayKey(_ screen: NSScreen) -> String {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           let str = CFUUIDCreateString(nil, uuid) {
            return str as String
        }
        return "display-\(id)"
    }

    func rebuild() {
        for o in overlays {
            o.view.presentScene(nil)
            o.window.orderOut(nil)
        }
        overlays.removeAll()
        fullScreenKeys.removeAll()

        for screen in NSScreen.screens {
            let key = OverlayController.displayKey(screen)
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.level = .floating
            // transient: 미션 컨트롤에서는 오버레이를 숨긴다.
            // (stationary로 두면 화면 전체를 덮는 이 창 때문에 데스크탑 미리보기에서 다른 창들이 사라진다)
            window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone]
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.setFrame(screen.frame, display: false)
            window.alphaValue = 0

            let view = SKView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.allowsTransparency = true
            view.ignoresSiblingOrder = true
            view.preferredFramesPerSecond = 60
            view.shouldCullNonVisibleNodes = false
            let scene = SnowScene(screen: screen, key: key)
            view.presentScene(scene)
            view.isPaused = true
            window.contentView = view

            overlays.append(Overlay(window: window, view: view, scene: scene, key: key,
                                    name: screen.localizedName))
        }
        applyState(animated: false)
    }

    private func shouldShow(_ o: Overlay) -> Bool {
        let s = Settings.shared
        guard enabled, !ruleActive, !systemUI, s.isDisplayEnabled(o.key) else { return false }
        if s.pauseInFullScreen && fullScreenKeys.contains(o.key) { return false }
        return true
    }

    var anyVisible: Bool { overlays.contains { $0.shown } }

    /// 켜 둔 화면이 모두 전체 화면 앱 때문에 쉬고 있는지 (그럴 때는 소리도 멈춘다)
    var allEnabledDisplaysFullScreen: Bool {
        let s = Settings.shared
        guard s.pauseInFullScreen else { return false }
        let enabledOnes = overlays.filter { s.isDisplayEnabled($0.key) }
        return !enabledOnes.isEmpty && enabledOnes.allSatisfy { fullScreenKeys.contains($0.key) }
    }

    func applyState(animated: Bool = true) {
        for o in overlays {
            let show = shouldShow(o)
            guard show != o.shown else { continue }
            o.shown = show
            if show {
                o.scene.resetClock()
                o.view.isPaused = false
                o.window.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = animated ? 0.6 : 0
                o.window.animator().alphaValue = show ? 1 : 0
            }, completionHandler: {
                if !o.shown {
                    o.view.isPaused = true
                    o.window.orderOut(nil)
                }
            })
        }
        // 눈이 보이는 동안에는 App Nap이 애니메이션을 재우지 않게 한다
        let wantsActivity = overlays.contains { $0.shown }
        if wantsActivity && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "눈 애니메이션")
        } else if !wantsActivity, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }

        // 창 추적은 눈이 켜져 있는 동안 계속 돌린다 (전체 화면 감지를 위해)
        let tracker = WindowTracker.shared
        if enabled && !ruleActive {
            tracker.start()
        } else {
            tracker.stop()
        }
    }

    // MARK: - 30Hz

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.2, now - lastTick))
        lastTick = now
        let windows = WindowTracker.shared.windows
        SnowWorld.shared.tick(windows: windows, dt: dt)
        detectFullScreen(windows)
    }

    private func detectFullScreen(_ windows: [TrackedWindow]) {
        var keys = Set<String>()
        for o in overlays {
            let sf = o.scene.screenFrame
            // 이 화면에서 가장 앞에 있는 창이 화면 전체를 덮으면 전체 화면으로 본다
            guard let top = windows.first(where: { $0.frame.intersects(sf.insetBy(dx: 2, dy: 2)) }) else { continue }
            let f = top.frame
            if abs(f.minX - sf.minX) < 2, abs(f.minY - sf.minY) < 2,
               abs(f.width - sf.width) < 2, abs(f.height - sf.height) < 2 {
                keys.insert(o.key)
            }
        }
        if keys != fullScreenKeys {
            fullScreenKeys = keys
            applyState()
            onFullScreenChange?()
        }
    }

    // MARK: - 털기

    private func shed(_ id: CGWindowID, fraction: Float, velocity: CGVector) {
        guard let w = WindowTracker.shared.window(id),
              let removed = SnowWorld.shared.shed(id, fraction: fraction) else { return }
        for o in overlays where o.shown && o.scene.screenFrame.intersects(w.frame) {
            o.scene.release(window: w, removed: removed, velocity: velocity)
        }
    }

    func clearSnow() {
        SnowWorld.shared.clearAll()
        for o in overlays { o.scene.forcePileRedraw() }
    }
}
