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
    /// 시스템 화면이 떠 있는지. 둘 다 화면 전체를 덮는 창을 띄우는 것으로 알아본다.
    /// - 미션 컨트롤: Dock이 Dock 층(20)에 띄운다
    /// - 스크린샷 선택(⌘⇧4, ⌘⇧5): screencapture가 그보다 훨씬 위 층에 띄운다
    private(set) var systemUIActive = false
    private static let dockLayer = Int(CGWindowLevelForKey(.dockWindow))
    private var bundleIDs: [pid_t: String] = [:]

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
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.timerFired()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        history.removeAll()
        velocities.removeAll()
    }

    func window(_ id: CGWindowID) -> TrackedWindow? {
        windows.first { $0.id == id }
    }

    private var tickCount = 0
    private var lastChange: CFTimeInterval = 0

    /// 창이 움직이는 동안은 30Hz, 가만히 있으면 10Hz로 읽는다
    private func timerFired() {
        tickCount &+= 1
        let busy = CACurrentMediaTime() - lastChange < 1.0
        if busy || tickCount % 3 == 0 { poll() }
    }

    private static let ignoredOwners: Set<String> = ["Window Server", "Dock", "WindowManager", "Control Center"]

    func poll() {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly],
                                                    kCGNullWindowID) as? [[String: Any]] else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let screenSizes = NSScreen.screens.map { $0.frame.size }
        var result: [TrackedWindow] = []
        result.reserveCapacity(32)
        var systemUI = false

        for info in list {
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            guard layer == 0 || layer >= WindowTracker.dockLayer else { continue }
            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            if layer != 0 {
                if !systemUI,
                   screenSizes.contains(where: { b.width >= $0.width - 1 && b.height >= $0.height - 1 }),
                   isSystemUI(layer: layer, owner: owner, pid: pid) {
                    systemUI = true
                }
                continue
            }
            guard pid != 0, pid != myPID else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            if WindowTracker.ignoredOwners.contains(owner) { continue }
            if b.width < 80 || b.height < 40 { continue }
            let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            let frame = CGRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height)
            result.append(TrackedWindow(id: id, pid: pid, frame: frame))
        }

        if result != windows {
            windows = result
            generation &+= 1
            lastChange = CACurrentMediaTime()
        }
        if systemUI != systemUIActive {
            systemUIActive = systemUI
            lastChange = CACurrentMediaTime()
            onSystemUIChange?(systemUI)
        }
        if !systemUI { detectShakes() }
        onUpdate?()
    }

    /// 화면 전체를 덮는 높은 층 창이 미션 컨트롤이나 스크린샷 선택 화면인지
    private func isSystemUI(layer: Int, owner: String, pid: pid_t) -> Bool {
        if layer == WindowTracker.dockLayer { return owner == "Dock" }
        if owner.lowercased().contains("screencapture") { return true }
        // 창 주인 이름은 시스템 언어에 따라 바뀔 수 있어 번들 ID로도 확인한다
        let bundleID: String
        if let cached = bundleIDs[pid] {
            bundleID = cached
        } else {
            bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
            bundleIDs[pid] = bundleID
        }
        return bundleID.hasPrefix("com.apple.screencapture") || bundleID == "com.apple.Screenshot"
    }

    // MARK: - 흔들기 감지

    private func detectShakes() {
        let now = CACurrentMediaTime()
        var alive = Set<CGWindowID>()

        for w in windows {
            alive.insert(w.id)
            var samples = history[w.id] ?? []
            let s = Sample(t: now, origin: w.frame.origin, size: w.frame.size)
            if let last = samples.last, last.size != s.size {
                // 크기 조절 중에는 흔들기로 보지 않는다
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
