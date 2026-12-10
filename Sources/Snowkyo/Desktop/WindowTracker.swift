import AppKit
import CoreGraphics
import QuartzCore

struct TrackedWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    /// 전역 Cocoa 좌표 (주 화면 왼쪽 아래가 원점)
    let frame: CGRect
}

/// 다른 앱 창의 위치·크기와 소유 앱만 읽는다. 창 제목이나 내용은 읽지 않으므로 권한이 필요 없다.
final class WindowTracker {
    static let shared = WindowTracker()

    /// 앞에서 뒤 순서
    private(set) var windows: [TrackedWindow] = []
    /// 창 배치가 바뀔 때마다 증가
    private(set) var generation = 0

    /// 창을 흔들었을 때: (창 ID, 털어낼 비율, 창 속도 pt/s)
    var onShed: ((CGWindowID, Float, CGVector) -> Void)?
    /// 매 폴링 후 호출
    var onUpdate: (() -> Void)?
    /// 눈을 내려야 하는 시스템 화면(미션 컨트롤, 스크린샷 선택)이 열리거나 닫힐 때
    var onSystemUIChange: ((Bool) -> Void)?
    /// 스크린샷 고르기 화면이 열리거나 닫힐 때. `watchesScreenshotUI`와 상관없이 알린다
    /// (눈을 캡처에 찍을 때는 눈을 내리지 않고 정지 그림으로 바꾸는 데 쓴다)
    var onScreenshotUIChange: ((Bool) -> Void)?
    private(set) var screenshotUIActive = false
    /// 시스템 화면이 떠 있는지. 둘 다 화면에 붙는 큰 창을 띄우는 것으로 알아본다.
    /// - 미션 컨트롤: WindowManager가 화면 맨 위에 화면 폭의 데스크탑 막대(14층)를 띄운다. 미션 컨트롤에서만 뜨고
    ///   가장 먼저 나타난다. 막대를 못 찾는 경우를 위해 'Dock 20층 화면 크기 창 + 탐지 창 숨겨짐'도 본다.
    /// - 스크린샷 선택(⌘⇧4, ⌘⇧5, `watchesScreenshotUI`일 때만): 명령줄 도구 screencapture가 그보다 훨씬 위 층(1498)에
    ///   마우스를 받는 가림막을 띄운다.
    ///   찍은 뒤 썸네일을 보여 주는 동안 떠 있는 스크린샷 앱(screencaptureui)의 전체 화면 창(24층)은 고르기가 끝난 뒤라 무시한다.
    ///   이때 눈 창이 떠 있으면 '창 선택 캡처'가 원하는 창 대신 눈 창을 고르고 실패한다.
    private(set) var systemUIActive = false
    private static let dockLayer = Int(CGWindowLevelForKey(.dockWindow))
    /// 미션 컨트롤 데스크탑 막대의 층. 이름 붙은 창 층이 아니라 관찰한 값이다(2026-12-05).
    private static let spacesBarLayer = 14
    private var systemUITrigger = ""
    /// 늘 60Hz로 읽을지. 전체 화면 공간에서 눈이 보이는 동안 켠다:
    /// 미션 컨트롤은 전체 화면 공간을 데스크탑 막대의 썸네일로 줄이는데, 그 애니메이션이 시작되기 전에
    /// 눈 창을 내려야 썸네일이 까맣게 되지 않는다(캡처 제외 창이라 썸네일에 검게 들어가는 것으로 보인다).
    /// 데스크탑 막대가 뜬 뒤 애니메이션까지 27-30ms라(실측) 30Hz로는 놓칠 수 있다.
    var fastPolling = false {
        didSet { if fastPolling != oldValue && timer != nil { scheduleTimer() } }
    }
    private static let normalRate: Double = 30
    private static let fastRate: Double = 60

    /// 미션 컨트롤을 알아보는 1pt 투명 창. 눈 창과 같은 창 동작(transient)이라 미션 컨트롤이 열리면 시스템이
    /// 화면 목록에서 뺀다. 숨겨 둔 Dock이 올라올 때(포인터를 화면 끝에 대거나 앱 아이콘이 튀어 오를 때)도
    /// Dock은 미션 컨트롤과 똑같은 창(같은 창 번호, 20층, 화면 크기)을 띄우므로 Dock 창만으로는 둘을 가릴 수 없다.
    /// 눈 창은 숨었다 나타났다 하므로 늘 떠 있는 이 창을 따로 둔다.
    private var probe: NSWindow?
    /// 스크린샷 선택 화면도 시스템 화면으로 볼지. 눈을 캡처에 찍기로 했으면 꺼 둔다:
    /// 고르는 동안 눈을 내리면 ⌘⇧4 영역 캡처에 눈이 빠진다. 그때는 `onScreenshotUIChange`로 따로 알린다.
    var watchesScreenshotUI = true

    private var timer: Timer?
    private let myPID = getpid()

    private struct Sample {
        let t: CFTimeInterval
        let origin: CGPoint
        let size: CGSize
    }
    private var history: [CGWindowID: [Sample]] = [:]
    private var cooldown: [CGWindowID: CFTimeInterval] = [:]
    private(set) var velocities: [CGWindowID: CGVector] = [:]

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        showProbe()
        scheduleTimer()
        poll()
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let rate = fastPolling ? WindowTracker.fastRate : WindowTracker.normalRate
        let t = Timer(timeInterval: 1.0 / rate, repeats: true) { [weak self] _ in
            self?.timerFired()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        history.removeAll()
        velocities.removeAll()
        probe?.orderOut(nil)
    }

    private func showProbe() {
        let corner = NSScreen.screens.first?.frame.origin ?? .zero
        let w = probe ?? {
            let w = NSWindow(contentRect: CGRect(origin: corner, size: CGSize(width: 1, height: 1)),
                             styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
            w.sharingType = .none
            w.isReleasedWhenClosed = false
            w.animationBehavior = .none
            probe = w
            return w
        }()
        // 화면 구성이 바뀌었을 수 있으므로 켤 때마다 주 화면 구석으로 옮긴다
        w.setFrameOrigin(corner)
        w.orderFrontRegardless()
    }

    func window(_ id: CGWindowID) -> TrackedWindow? {
        windows.first { $0.id == id }
    }

    private var tickCount = 0
    private var lastChange: CFTimeInterval = 0

    /// 창이 움직이는 동안은 30Hz, 가만히 있으면 10Hz로 읽는다. fastPolling이면 타이머가 60Hz라 매번 읽는다.
    private func timerFired() {
        tickCount &+= 1
        if fastPolling { poll(); return }
        let busy = CACurrentMediaTime() - lastChange < 1.0
        if busy || tickCount % 3 == 0 { poll() }
    }

    /// screencapture: 창 선택 캡처 중 고른 창 테두리를 0층 창으로 그린다
    private static let ignoredOwners: Set<String> = ["Window Server", "Dock", "WindowManager", "Control Center", "screencapture"]

    func poll() {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly],
                                                    kCGNullWindowID) as? [[String: Any]] else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let screenSizes = NSScreen.screens.map { $0.frame.size }
        // 창 목록과 같은 좌표(왼쪽 위 원점)의 화면 영역
        let screenRects = NSScreen.screens.map {
            CGRect(x: $0.frame.minX, y: primaryHeight - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height)
        }
        var result: [TrackedWindow] = []
        result.reserveCapacity(32)
        var systemUI = false
        var dockCoversScreen = false
        var spacesBar = false
        var screenshotShieldLayer: Int?
        // 탐지 창을 만들지 못했으면 예전처럼 Dock 창만으로 미션 컨트롤로 본다
        let probeNumber = probe.map { CGWindowID($0.windowNumber) }
        var probeListed = false

        for info in list {
            let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            // 탐지 창은 floating 층이라 아래 층 거르기보다 먼저 본다
            if id == probeNumber { probeListed = true; continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            guard layer == 0 || layer == WindowTracker.spacesBarLayer || layer >= WindowTracker.dockLayer else { continue }
            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let frame = CGRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height)
            if layer != 0 {
                if layer == WindowTracker.spacesBarLayer {
                    if owner == "WindowManager", screenRects.contains(where: {
                        abs(b.minX - $0.minX) < 1 && abs(b.minY - $0.minY) < 1 && abs(b.width - $0.width) < 1
                    }) {
                        spacesBar = true
                    }
                    continue
                }
                guard screenSizes.contains(where: { b.width >= $0.width - 1 && b.height >= $0.height - 1 }) else { continue }
                if layer == WindowTracker.dockLayer && owner == "Dock" {
                    dockCoversScreen = true
                } else if owner == "screencapture" {
                    // 명령줄 도구라 이름이 시스템 언어와 상관없이 같다
                    screenshotShieldLayer = layer
                }
                continue
            }
            guard pid != 0, pid != myPID else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            if WindowTracker.ignoredOwners.contains(owner) { continue }
            if b.width < 80 || b.height < 40 { continue }
            result.append(TrackedWindow(id: id, pid: pid, frame: frame))
        }
        if watchesScreenshotUI, let layer = screenshotShieldLayer {
            systemUI = true
            systemUITrigger = "스크린샷 선택 (screencapture layer \(layer))"
        }
        if !systemUI && spacesBar {
            systemUI = true
            systemUITrigger = "미션 컨트롤 (데스크탑 막대, WindowManager layer 14)"
        }
        // 탐지 창은 Dock 창(20층)보다 아래 층이라 목록을 다 본 뒤에 판정한다
        if !systemUI && dockCoversScreen && !probeListed {
            systemUI = true
            systemUITrigger = probeNumber == nil ? "미션 컨트롤 (Dock layer 20)" : "미션 컨트롤 (Dock layer 20, 탐지 창 숨겨짐)"
        }

        if result != windows {
            windows = result
            generation &+= 1
            lastChange = CACurrentMediaTime()
        }
        if systemUI != systemUIActive {
            systemUIActive = systemUI
            if systemUI {
                Log.state.notice("시스템 화면 열림: \(self.systemUITrigger, privacy: .public)")
            } else {
                Log.state.notice("시스템 화면 닫힘")
            }
            lastChange = CACurrentMediaTime()
            onSystemUIChange?(systemUI)
        }
        let screenshotUI = screenshotShieldLayer != nil
        if screenshotUI != screenshotUIActive {
            screenshotUIActive = screenshotUI
            onScreenshotUIChange?(screenshotUI)
        }
        if !systemUI { detectShakes() }
        onUpdate?()
    }

    // MARK: - 흔들기 감지

    /// 시스템이 창들을 옮긴 직후에는 잠깐 흔들기를 보지 않는다
    private var systemMoveUntil: CFTimeInterval = 0

    private func detectShakes() {
        let now = CACurrentMediaTime()
        var alive = Set<CGWindowID>()

        // 사람은 창을 하나씩 잡고 흔든다. 여러 앱의 창이 한꺼번에 움직였다면
        // 데스크탑 보기·데스크탑 전환·스테이지 매니저처럼 시스템이 옮긴 것이다.
        var movedApps = Set<pid_t>()
        for w in windows {
            if let last = history[w.id]?.last, last.size == w.frame.size, last.origin != w.frame.origin {
                movedApps.insert(w.pid)
            }
        }
        let systemMove = movedApps.count > 1
        if systemMove { systemMoveUntil = now + 0.6 }
        // 마우스 버튼을 누르고 있을 때만 사람이 끄는 중이다 (단축키 타일링, 제스처 등은 제외)
        let dragging = NSEvent.pressedMouseButtons & 1 != 0
        let canShed = dragging && now >= systemMoveUntil

        for w in windows {
            alive.insert(w.id)
            var samples = history[w.id] ?? []
            let s = Sample(t: now, origin: w.frame.origin, size: w.frame.size)
            if systemMove || samples.last.map({ $0.size != s.size }) == true {
                // 크기 조절이나 시스템 이동은 흔들기 기록에 넣지 않는다
                samples.removeAll()
            }
            samples.append(s)
            samples.removeAll { now - $0.t > 0.9 }
            history[w.id] = samples

            guard samples.count >= 2 else { velocities[w.id] = .zero; continue }
            let a = samples[samples.count - 2], b = samples[samples.count - 1]
            let dt = max(1.0 / 120.0, b.t - a.t)
            let v = CGVector(dx: (b.origin.x - a.origin.x) / dt, dy: (b.origin.y - a.origin.y) / dt)
            velocities[w.id] = v

            guard canShed else { continue }
            if let until = cooldown[w.id], now < until { continue }

            let (reversals, peakSpeed) = analyze(samples)
            if reversals >= 3 && peakSpeed > 700 {
                cooldown[w.id] = now + 0.35
                history[w.id] = [s]
                let strength = Float(min(1.0, 0.55 + peakSpeed / 6000.0))
                onShed?(w.id, strength, v)
            } else if hypot(v.dx, v.dy) > 3500 {
                // 세게 휙 끌면 일부만 털린다
                cooldown[w.id] = now + 0.25
                onShed?(w.id, 0.3, v)
            }
        }

        for id in history.keys where !alive.contains(id) {
            history[id] = nil
            cooldown[id] = nil
            velocities[id] = nil
        }
    }

    /// 방향이 몇 번 뒤집혔는지와 최고 속도
    private func analyze(_ samples: [Sample]) -> (Int, CGFloat) {
        var lastSignX: CGFloat = 0, lastSignY: CGFloat = 0
        var revX = 0, revY = 0
        var peak: CGFloat = 0
        let threshold: CGFloat = 350
        for i in 1..<samples.count {
            let a = samples[i - 1], b = samples[i]
            let dt = max(1.0 / 120.0, b.t - a.t)
            let vx = (b.origin.x - a.origin.x) / dt
            let vy = (b.origin.y - a.origin.y) / dt
            peak = max(peak, hypot(vx, vy))
            if abs(vx) > threshold {
                let sgn: CGFloat = vx > 0 ? 1 : -1
                if lastSignX != 0 && sgn != lastSignX { revX += 1 }
                lastSignX = sgn
            }
            if abs(vy) > threshold {
                let sgn: CGFloat = vy > 0 ? 1 : -1
                if lastSignY != 0 && sgn != lastSignY { revY += 1 }
                lastSignY = sgn
            }
        }
        return (max(revX, revY), peak)
    }
}
