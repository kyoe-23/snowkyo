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
    /// 마지막으로 읽은, 전체 화면 공간을 보여 주는 화면
    private var spaceFullScreenKeys: Set<String> = []
    private var spaceCheckGeneration = -1
    private var spaceCheckedAt: CFTimeInterval = 0
    /// 창 배치가 그대로여도 이 간격마다 공간 종류를 다시 읽는다 (놓친 공간 전환을 늦게라도 잡도록)
    private static let spaceRecheckInterval: CFTimeInterval = 1

    var enabled = true
    var ruleActive = false
    /// 잠깐 눈 창을 화면에서 완전히 내리는 때 (끝나면 그동안 내렸을 눈을 흘려보내고 다시 띄운다)
    /// - 미션 컨트롤·스크린샷 선택 화면이 떠 있는 동안: 띄워 두면 미션 컨트롤 미리보기에서 다른 창들이 사라진다.
    /// - ⌘⇧를 누르고 있는 동안: 스크린샷 도구는 켜지는 순간의 창 목록으로 창 선택 캡처를 한다.
    ///   그때 화면 전체를 덮는 눈 창이 목록에 있으면 클릭한 창 대신 눈 창을 찍으려다 실패한다.
    ///   도구가 뜬 걸 보고 숨기면 이미 늦다. 권한 없이는 숫자 키를 읽을 수 없어서,
    ///   스크린샷 단축키(⌘⇧3·4·5)의 앞부분인 ⌘⇧가 눌리는 순간 먼저 숨긴다.
    private var systemUI = false
    private var screenshotKey = false
    private var chordSeenAt: CFTimeInterval = 0
    private var pausedSince: CFTimeInterval = 0
    private var hiddenForPause: [Overlay] = []
    private var briefPause: Bool { systemUI || screenshotKey }
    private var keyWatch: Timer?
    var onFullScreenChange: (() -> Void)?

    private var lastTick = CACurrentMediaTime()
    private var activity: NSObjectProtocol?

    init() {
        let tracker = WindowTracker.shared
        tracker.onUpdate = { [weak self] in self?.tick() }
        tracker.onSystemUIChange = { [weak self] active in
            self?.setBriefPause(systemUI: active)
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
        hiddenForPause = []
        for o in overlays {
            o.view.presentScene(nil)
            o.window.orderOut(nil)
        }
        overlays.removeAll()
        fullScreenKeys.removeAll()
        spaceCheckGeneration = -1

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
            // fullScreenAuxiliary: 다른 앱의 전체 화면 공간에도 함께 뜬다. 없으면 '전체 화면 앱에서 쉬기'를 꺼도
            // 전체 화면 공간에는 눈 창이 들어가지 못해 눈이 보이지 않는다.
            window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            // 스크린샷·화면 녹화·화면 공유에 찍히지 않게 한다.
            // 창을 골라 찍을 때 이 투명 창이 대신 찍히는 문제도 막는다.
            window.sharingType = Settings.shared.showInScreenshots ? .readOnly : .none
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

    /// 시작할 때는 즉시 내리고, 끝나면 숨어 있던 시간만큼 눈을 흘려보낸 뒤 빠르게 다시 띄운다
    private func setBriefPause(systemUI s: Bool? = nil, screenshotKey k: Bool? = nil) {
        let was = briefPause
        if let s { systemUI = s }
        if let k { screenshotKey = k }
        guard briefPause != was else { return }
        if briefPause {
            pausedSince = CACurrentMediaTime()
            hiddenForPause = overlays.filter { $0.shown }
            applyState(animated: false)
        } else {
            let hiddenFor = CACurrentMediaTime() - pausedSince
            for o in hiddenForPause { o.scene.fastForward(hiddenFor) }
            hiddenForPause = []
            applyState(fadeDuration: 0.25)
        }
    }

    /// 눈이 보이는 동안 120Hz로 ⌘⇧가 눌렸는지 살핀다 (보조 키 상태는 권한 없이 읽을 수 있다)
    private func watchScreenshotKeys() {
        let flags = NSEvent.modifierFlags
        let chord = flags.contains(.command) && flags.contains(.shift) && !flags.contains(.option)
        let now = CACurrentMediaTime()
        if chord {
            chordSeenAt = now
            if !screenshotKey {
                Log.state.notice("⌘⇧ 눌림: 스크린샷에 대비해 눈을 잠깐 내림")
                setBriefPause(screenshotKey: true)
            }
        } else if screenshotKey && now - chordSeenAt > 0.3 {
            // 스크린샷 선택 화면이 떴다면 그쪽(systemUI)이 닫힐 때까지 계속 숨긴다
            setBriefPause(screenshotKey: false)
        }
    }

    private func shouldShow(_ o: Overlay) -> Bool {
        let s = Settings.shared
        guard enabled, !ruleActive, !briefPause, s.isDisplayEnabled(o.key) else { return false }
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

    func applyState(animated: Bool = true, fadeDuration: TimeInterval = 0.6) {
        for o in overlays {
            let show = shouldShow(o)
            guard show != o.shown else { continue }
            o.shown = show
            if !show && !animated {
                // 미션 컨트롤 같은 시스템 화면은 한 프레임만 늦어도 미리보기에 눈 창이 끼므로
                // 애니메이션 완료를 기다리지 않고 그 자리에서 내린다
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0
                    o.window.animator().alphaValue = 0
                }
                o.view.isPaused = true
                o.window.orderOut(nil)
                continue
            }
            if show {
                o.scene.resetClock()
                o.view.isPaused = false
                o.window.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = animated ? fadeDuration : 0
                o.window.animator().alphaValue = show ? 1 : 0
            }, completionHandler: {
                if !o.shown {
                    o.view.isPaused = true
                    o.window.orderOut(nil)
                }
            })
        }
        // 전체 화면 공간에서 눈이 보이면 미션 컨트롤을 빨리 알아채도록 창 목록을 60Hz로 읽는다
        WindowTracker.shared.fastPolling = overlays.contains { $0.shown && fullScreenKeys.contains($0.key) }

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

        // 단축키 살피기는 눈이 보이거나 단축키 때문에 숨어 있는 동안만
        if wantsActivity || screenshotKey {
            if keyWatch == nil {
                let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                    self?.watchScreenshotKeys()
                }
                RunLoop.main.add(t, forMode: .common)
                keyWatch = t
            }
        } else {
            keyWatch?.invalidate()
            keyWatch = nil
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
        scrapePiles(windows)
        detectFullScreen(windows)
    }

    /// 창 위에 쌓인 눈 가운데 둘 자리가 없어진 것을 떨어뜨린다
    /// - 눈이 쌓인 창을 메뉴 막대 아래까지 올리면(최대화 등) 메뉴 막대에 걸린 만큼
    /// - 전체 화면 앱이 뜬 화면에서는 그 앱 창에 쌓인 눈 전부 (전체 화면에서는 창 위에 쌓지 않는다)
    private func scrapePiles(_ windows: [TrackedWindow]) {
        let world = SnowWorld.shared
        // 전체 화면인 화면의 맨 앞 앱. 그 뒤에 가려진 다른 앱 창의 눈은 남겨 둔다
        // (창 크기로 판정한 경우에는 화면을 덮는 게임 창 같은 것 뒤에 일반 창들이 그대로 있다)
        var fullScreenApps: [String: pid_t] = [:]
        for o in overlays where fullScreenKeys.contains(o.key) {
            if let front = windows.first(where: { $0.frame.intersects(o.scene.screenFrame) }) {
                fullScreenApps[o.key] = front.pid
            }
        }
        for w in windows {
            guard let pile = world.existingPile(w.id), !pile.isEmpty else { continue }
            let topMid = CGPoint(x: w.frame.midX, y: w.frame.maxY - 1)
            guard let home = overlays.first(where: { $0.scene.screenFrame.contains(topMid) }) else { continue }
            let removed: [Float]
            if fullScreenApps[home.key] == w.pid {
                removed = pile.take(fraction: 1)
            } else {
                let room = max(0, Float(home.scene.ceilingY - w.frame.maxY))
                guard let trimmed = pile.trim(to: room) else { continue }
                removed = trimmed
            }
            for o in overlays where o.shown && o.scene.screenFrame.intersects(w.frame) {
                o.scene.scrape(window: w, removed: removed)
            }
        }
    }

    /// 전체 화면인 화면을 찾는다. 둘 중 하나면 전체 화면이다.
    /// - 지금 보이는 공간이 전체 화면 앱의 공간 (초록 버튼 등으로 들어가는 macOS 전체 화면)
    /// - 맨 앞 창이 화면 전체를 덮음 (공간을 따로 만들지 않고 화면을 덮는 게임 창 등)
    /// 노치가 있는 화면의 전체 화면 창은 노치 아래만 덮어 최대화한 창과 크기가 같으므로 둘째 방법으로는 못 잡는다.
    private func detectFullScreen(_ windows: [TrackedWindow]) {
        // 공간 종류는 창 배치가 바뀔 때만 다시 읽는다. 전체 화면에 들어가거나 나오면 보이는 창 목록이 바뀐다.
        let tracker = WindowTracker.shared
        let now = CACurrentMediaTime()
        if tracker.generation != spaceCheckGeneration || now - spaceCheckedAt > OverlayController.spaceRecheckInterval {
            spaceCheckGeneration = tracker.generation
            spaceCheckedAt = now
            spaceFullScreenKeys = SpaceInfo.fullScreenKeys(among: overlays.map(\.key)) ?? []
        }
        var keys = spaceFullScreenKeys
        for o in overlays where !keys.contains(o.key) {
            let sf = o.scene.screenFrame
            guard let top = windows.first(where: { $0.frame.intersects(sf.insetBy(dx: 2, dy: 2)) }) else { continue }
            let f = top.frame
            if abs(f.minX - sf.minX) < 2, abs(f.minY - sf.minY) < 2,
               abs(f.width - sf.width) < 2, abs(f.height - sf.height) < 2 {
                keys.insert(o.key)
            }
        }
        if keys != fullScreenKeys {
            fullScreenKeys = keys
            for o in overlays { o.scene.windowPilesAllowed = !keys.contains(o.key) }
            Log.state.notice("전체 화면인 모니터: \(keys.count)개")
            applyState()
            onFullScreenChange?()
        }
    }

    // MARK: - 털기

    private func shed(_ id: CGWindowID, fraction: Float, velocity: CGVector) {
        guard let w = WindowTracker.shared.window(id),
              let removed = SnowWorld.shared.shed(id, fraction: fraction) else { return }
        Log.state.notice("창 털기: 창 \(id) \(Int(fraction * 100))%")
        for o in overlays where o.shown && o.scene.screenFrame.intersects(w.frame) {
            o.scene.release(window: w, removed: removed, velocity: velocity)
        }
    }

    func clearSnow() {
        SnowWorld.shared.clearAll()
        for o in overlays { o.scene.forcePileRedraw() }
    }
}
