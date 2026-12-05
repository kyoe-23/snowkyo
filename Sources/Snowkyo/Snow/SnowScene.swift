import AppKit
import SpriteKit

/// 화면 하나에 눈을 내리는 장면. 좌표는 모두 전역 Cocoa 좌표로 계산하고 그릴 때만 화면 좌표로 바꾼다.
final class SnowScene: SKScene {
    let screenFrame: CGRect
    let displayKey: String
    /// 눈이 쌓일 수 있는 가장 높은 곳. 메뉴 막대 아랫부분까지다.
    /// 메뉴 막대가 투명해서 그 뒤에 눈이 높이 쌓이면 메뉴 글자와 아이콘이 안 보인다.
    /// 글자는 막대 가운데에 있으므로 아래쪽 여백(막대 높이의 1/4쯤, 최대 9pt)까지만 쌓이게 해서
    /// 최대화한 창 위에도 얇게 쌓인다.
    let ceilingY: CGFloat

    private let flakeLayer = SKNode()
    let pileLayer = SKNode()

    enum Mode {
        case falling
        case sliding(win: CGWindowID, relX: CGFloat)
        case settling(win: CGWindowID, relX: CGFloat, relY: CGFloat)
    }

    struct Flake {
        let node: SKSpriteNode
        var x: CGFloat, y: CGFloat
        var vx: CGFloat, vy: CGFloat
        var size: CGFloat
        var fall: CGFloat
        var swayAmp: CGFloat, swayW: CGFloat, phase: CGFloat
        var spin: CGFloat
        /// 0 모든 창 앞, 1 맨 앞 창 뒤, 2 모든 창 뒤
        var layer: UInt8
        var alpha: CGFloat
        var area: Float
        var canBounce: Bool
        var windResponse: CGFloat
        var age: CGFloat = 0
        var fade: CGFloat = 1
        var bounces: UInt8 = 0
        var ignoreWindow: CGWindowID = 0
        var mode: Mode = .falling
        var hidden = false
    }

    private var flakes: [Flake] = []
    private var pool: [SKSpriteNode] = []
    private var lastTime: TimeInterval = 0
    private(set) var simTime: CGFloat = 0
    private var spawnAcc: Double = 0
    private var didPrefill = false

    /// 이 화면에 걸친 창들 (앞에서 뒤 순서)
    var wins: [TrackedWindow] = []
    /// 창 위에 눈이 쌓여도 되는지. 전체 화면 앱이 뜬 화면에서는 끈다:
    /// 창 윗변이 화면 맨 위(노치 바로 아래)라 쌓인 눈이 앱 내용을 가린다.
    var windowPilesAllowed = true

    // 쌓인 눈 그리기 상태 (SnowScene+Piles.swift)
    var pileShapes: [UInt64: SKSpriteNode] = [:]
    var pileStamps: [UInt64: PileStamp] = [:]
    var pileOffsets: [UInt64: CGPoint] = [:]
    var lastPileRefresh: CGFloat = -1
    var lastPileGeneration = -1

    static let maxFlakes = 2600
    private static let gravity: CGFloat = 700

    init(screen: NSScreen, key: String) {
        screenFrame = screen.frame
        displayKey = key
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        ceilingY = screen.visibleFrame.maxY + min(9, menuBar * 0.27)
        super.init(size: screen.frame.size)
        backgroundColor = .clear
        scaleMode = .resizeFill
        anchorPoint = .zero
        pileLayer.zPosition = 1
        flakeLayer.zPosition = 2
        addChild(pileLayer)
        addChild(flakeLayer)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 다시 보일 때 시간이 튀지 않도록
    func resetClock() { lastTime = 0 }

    // MARK: - 프레임

    override func update(_ currentTime: TimeInterval) {
        var dt = lastTime == 0 ? 1.0 / 60.0 : currentTime - lastTime
        lastTime = currentTime
        dt = min(max(dt, 0), 1.0 / 20.0)
        advance(dt)
        refreshPiles()
    }

    /// 잠깐 숨겨져 있던 동안에도 눈이 계속 내린 것처럼 시간을 흘려보낸다.
    /// 다시 나타날 때 멈춰 있던 눈이 그 자리에서 이어지면 눈이 멈췄던 것처럼 보이기 때문이다.
    func fastForward(_ seconds: TimeInterval) {
        var left = min(seconds, 10)
        while left > 0 {
            let d = min(1.0 / 30.0, left)
            advance(d)
            left -= d
        }
        resetClock()
    }

    private func advance(_ dt: TimeInterval) {
        let fdt = CGFloat(dt)
        simTime += fdt

        let settings = Settings.shared
        let all = WindowTracker.shared.windows
        wins = all.filter { $0.frame.intersects(screenFrame) }

        let style = SnowStyle.of(settings.snowType)
        let textures = SnowTextures.textures(for: settings.snowType)
        let wind = currentWind(settings.wind)

        if !didPrefill {
            didPrefill = true
            prefill(style: style, textures: textures, wind: wind, intensity: settings.intensity)
        }

        let drift = abs(screenFrame.height / style.speed.lowerBound * wind * style.windResponse)
        let width = Double(screenFrame.width + 80 + min(drift, 2000))
        spawnAcc += style.rate * settings.intensity * width * dt
        while spawnAcc >= 1 {
            spawnAcc -= 1
            spawn(style: style, textures: textures, wind: wind)
        }

        step(fdt, wind: wind, accumulate: settings.accumulate, all: all)
    }

    private func currentWind(_ setting: Double) -> CGFloat {
        let t = simTime
        let gust = 16 * sin(0.21 * t) * sin(0.067 * t + 1.3) + 7 * sin(0.53 * t + 0.4)
        return CGFloat(setting) * 75 + gust * (0.4 + CGFloat(abs(setting)))
    }

    // MARK: - 눈송이 만들기

    private func makeNode(_ tex: SKTexture) -> SKSpriteNode {
        let n: SKSpriteNode
        if let p = pool.popLast() {
            n = p
            n.isHidden = false
        } else {
            n = SKSpriteNode()
            flakeLayer.addChild(n)
        }
        n.texture = tex
        return n
    }

    private func recycle(_ n: SKSpriteNode) {
        n.isHidden = true
        pool.append(n)
    }

    private func spawn(style: SnowStyle, textures: [SKTexture], wind: CGFloat, atY: CGFloat? = nil) {
        guard flakes.count < SnowScene.maxFlakes, let tex = textures.randomElement() else { return }
        let r = CGFloat.random(in: 0...1)
        let layer: UInt8 = r < 0.4 ? 0 : (r < 0.62 ? 1 : 2)
        let depth: CGFloat = layer == 0 ? 1.0 : (layer == 1 ? 0.88 : 0.72)
        let size = CGFloat.random(in: style.size) * depth
        let fall = CGFloat.random(in: style.speed) * (0.7 + 0.3 * depth)
        let windResp = style.windResponse * depth
        let x: CGFloat
        let y: CGFloat
        if let atY {
            x = CGFloat.random(in: screenFrame.minX...screenFrame.maxX)
            y = atY
        } else {
            let travel = screenFrame.height / fall * wind * windResp
            x = CGFloat.random(in: (screenFrame.minX - 40)...(screenFrame.maxX + 40)) - travel
            y = screenFrame.maxY + size
        }
        let alpha = CGFloat.random(in: style.alpha) * (layer == 2 ? 0.8 : 1)
        let f = Flake(node: makeNode(tex), x: x, y: y, vx: wind * windResp, vy: -fall,
                      size: size, fall: fall,
                      swayAmp: CGFloat.random(in: style.sway),
                      swayW: 2 * .pi * CGFloat.random(in: style.swayFreq),
                      phase: CGFloat.random(in: 0...(2 * .pi)),
                      spin: CGFloat.random(in: style.spin),
                      layer: layer, alpha: alpha,
                      area: Float(.pi / 4 * size * size) * style.compaction,
                      canBounce: style.bounces, windResponse: windResp)
        configure(f)
        flakes.append(f)
    }

    private func configure(_ f: Flake) {
        f.node.size = CGSize(width: f.size * 1.25, height: f.size * 1.25)
        f.node.alpha = f.alpha
        f.node.zRotation = CGFloat.random(in: 0...(2 * .pi))
        f.node.position = CGPoint(x: f.x - screenFrame.minX, y: f.y - screenFrame.minY)
    }

    private func prefill(style: SnowStyle, textures: [SKTexture], wind: CGFloat, intensity: Double) {
        let avgSpeed = (style.speed.lowerBound + style.speed.upperBound) / 2
        let lifetime = Double(screenFrame.height / avgSpeed)
        let count = Int(style.rate * intensity * Double(screenFrame.width) * lifetime * 0.6)
        for _ in 0..<min(count, SnowScene.maxFlakes / 2) {
            spawn(style: style, textures: textures, wind: wind,
                  atY: CGFloat.random(in: (screenFrame.minY + screenFrame.height * 0.15)...screenFrame.maxY))
        }
    }

    /// 털린 눈 덩어리 하나
    private func spawnChunk(x: CGFloat, y: CGFloat, area: Float, from id: CGWindowID, mode: Mode,
                            vx: CGFloat, vy: CGFloat) {
        guard flakes.count < SnowScene.maxFlakes + 800,
              let tex = SnowTextures.chunk.randomElement() else { return }
        let size = min(8, max(2.5, sqrt(CGFloat(area) / 0.785 / 0.6)))
        var f = Flake(node: makeNode(tex), x: x, y: y, vx: vx, vy: vy, size: size,
                      fall: CGFloat.random(in: 70...120),
                      swayAmp: CGFloat.random(in: 2...8), swayW: 2 * .pi * CGFloat.random(in: 0.3...0.8),
                      phase: CGFloat.random(in: 0...(2 * .pi)), spin: CGFloat.random(in: -2...2),
                      layer: 0, alpha: CGFloat.random(in: 0.85...1), area: area,
                      canBounce: false, windResponse: 0.5)
        f.ignoreWindow = id
        f.mode = mode
        configure(f)
        flakes.append(f)
    }

    /// 메뉴 막대에 걸려 긁혀 나온 눈. 창 앞으로 떨어진다.
    func scrape(window w: TrackedWindow, removed: [Float]) {
        let cw = Pile.colWidth
        var total: Float = 0
        for (c, h) in removed.enumerated() {
            let gx = w.frame.minX + (CGFloat(c) + 0.5) * cw
            if gx >= screenFrame.minX && gx < screenFrame.maxX { total += h * Float(cw) }
        }
        guard total > 1 else { return }
        let unit = max(10, total / 500)
        var acc: Float = 0
        for (c, h) in removed.enumerated() where h > 0 {
            let gx = w.frame.minX + (CGFloat(c) + 0.5) * cw
            guard gx >= screenFrame.minX && gx < screenFrame.maxX else { continue }
            acc += h * Float(cw)
            while acc >= unit {
                acc -= unit
                spawnChunk(x: gx + CGFloat.random(in: -cw...cw), y: min(w.frame.maxY, ceilingY) - CGFloat.random(in: 1...6),
                           area: unit, from: w.id, mode: .falling,
                           vx: CGFloat.random(in: -40...40), vy: CGFloat.random(in: -30...20))
            }
        }
    }

    /// 흔든 창에서 걷어낸 눈을 덩어리로 내보낸다. 일부는 창 윗변을 미끄러지다 떨어진다.
    func release(window w: TrackedWindow, removed: [Float], velocity: CGVector) {
        let cw = Pile.colWidth
        var total: Float = 0
        for (c, h) in removed.enumerated() {
            let gx = w.frame.minX + (CGFloat(c) + 0.5) * cw
            if gx >= screenFrame.minX && gx < screenFrame.maxX { total += h * Float(cw) }
        }
        guard total > 1 else { return }
        let unit = max(10, total / 650)
        let remaining = SnowWorld.shared.existingPile(w.id)
        let biasDir: CGFloat = abs(velocity.dx) > 200 ? (velocity.dx > 0 ? 1 : -1) : 0
        var acc: Float = 0
        for (c, h) in removed.enumerated() where h > 0 {
            let relX = (CGFloat(c) + 0.5) * cw
            let gx = w.frame.minX + relX
            guard gx >= screenFrame.minX && gx < screenFrame.maxX else { continue }
            acc += h * Float(cw)
            while acc >= unit {
                acc -= unit
                let base = w.frame.maxY + (remaining?.height(atLocalX: relX) ?? 0)
                let y = base + CGFloat(h) * CGFloat.random(in: 0.2...1)
                if CGFloat.random(in: 0...1) < 0.6 {
                    var dir: CGFloat = Bool.random() ? 1 : -1
                    if biasDir != 0 && CGFloat.random(in: 0...1) < 0.7 { dir = biasDir }
                    spawnChunk(x: gx, y: y, area: unit, from: w.id, mode: .sliding(win: w.id, relX: relX),
                               vx: dir * CGFloat.random(in: 60...300), vy: 0)
                } else {
                    spawnChunk(x: gx, y: y, area: unit, from: w.id, mode: .falling,
                               vx: CGFloat.random(in: -110...110) + velocity.dx * 0.15,
                               vy: CGFloat.random(in: 40...240))
                }
            }
        }
    }

    /// 창 가장자리에서 넘쳐 떨어지는 눈
    func spill(at p: CGPoint, area: Float, from id: CGWindowID, direction: CGFloat) {
        guard screenFrame.contains(p) else { return }
        spawnChunk(x: p.x, y: p.y, area: area, from: id, mode: .falling,
                   vx: direction * CGFloat.random(in: 8...35), vy: CGFloat.random(in: 0...20))
    }

    // MARK: - 움직임

    private func window(_ id: CGWindowID, in all: [TrackedWindow]) -> TrackedWindow? {
        for w in all where w.id == id { return w }
        return nil
    }

    /// 떨어지는 눈송이가 이번 프레임에 내려앉을 창
    private func landing(_ f: Flake, prevY: CGFloat) -> (TrackedWindow, CGFloat)? {
        guard f.layer < 2 else { return nil }
        let k = Int(f.layer)
        let world = SnowWorld.shared
        for i in wins.indices where i >= k {
            let w = wins[i]
            guard w.id != f.ignoreWindow, f.x >= w.frame.minX, f.x <= w.frame.maxX else { continue }
            let h = world.existingPile(w.id)?.height(atLocalX: f.x - w.frame.minX) ?? 0
            // 메뉴 막대 바로 아래에 붙은 창(최대화한 창 등)에는 쌓이지 않고 앞으로 지나간다
            let room = ceilingY - w.frame.maxY
            guard room >= 2, h < room - 0.5 else { continue }
            let top = w.frame.maxY + h
            guard prevY >= top && f.y < top else { continue }
            var occluded = false
            for j in k..<i where wins[j].frame.contains(CGPoint(x: f.x, y: top)) {
                occluded = true
                break
            }
            if !occluded { return (w, top) }
        }
        return nil
    }

    private func isHidden(_ f: Flake) -> Bool {
        switch f.layer {
        case 0:
            return false
        case 1:
            return wins.first?.frame.contains(CGPoint(x: f.x, y: f.y)) ?? false
        default:
            let p = CGPoint(x: f.x, y: f.y)
            for w in wins where w.frame.contains(p) { return true }
            return false
        }
    }

    private func step(_ dt: CGFloat, wind: CGFloat, accumulate: Bool, all: [TrackedWindow]) {
        let world = SnowWorld.shared
        let velocities = WindowTracker.shared.velocities

        var i = 0
        while i < flakes.count {
            var f = flakes[i]
            f.age += dt
            var dead = false

            switch f.mode {
            case .falling:
                if f.vy > -f.fall {
                    f.vy = max(f.vy - SnowScene.gravity * dt, -f.fall)
                } else {
                    f.vy += (-f.fall - f.vy) * min(1, 3 * dt)
                }
                f.vx += (wind * f.windResponse - f.vx) * min(1, 1.2 * dt)
                let sway = f.swayAmp * sin(f.swayW * f.age + f.phase)
                let prevY = f.y
                f.x += (f.vx + sway) * dt
                f.y += f.vy * dt
                if f.spin != 0 { f.node.zRotation += f.spin * dt }

                if accumulate && windowPilesAllowed && f.vy < 0 {
                    if let (w, top) = landing(f, prevY: prevY) {
                        if f.canBounce && f.bounces == 0 && CGFloat.random(in: 0...1) < 0.7 {
                            f.bounces = 1
                            f.y = top + 0.5
                            f.vy = f.fall * CGFloat.random(in: 0.18...0.4)
                            f.vx += CGFloat.random(in: -45...45)
                        } else {
                            let relX = f.x - w.frame.minX
                            world.pile(for: w).add(atLocalX: relX, area: f.area, radius: f.size * 0.5,
                                                   limit: Float(ceilingY - w.frame.maxY))
                            f.y = top
                            f.mode = .settling(win: w.id, relX: relX, relY: top - w.frame.maxY)
                        }
                    }
                }
                if f.y < screenFrame.minY - 30 || f.x < screenFrame.minX - 600 || f.x > screenFrame.maxX + 600 {
                    dead = true
                }

            case .sliding(let id, var relX):
                if windowPilesAllowed, let w = window(id, in: all) {
                    relX += f.vx * dt
                    f.vx *= max(0, 1 - 1.1 * dt)
                    let pile = world.existingPile(id)
                    f.x = w.frame.minX + relX
                    f.y = w.frame.maxY + (pile?.height(atLocalX: relX) ?? 0) + f.size * 0.3
                    if relX < 0 || relX > w.frame.width {
                        let v = velocities[id] ?? .zero
                        f.vx += v.dx * 0.3
                        f.vy = CGFloat.random(in: 0...50) + max(0, v.dy * 0.2)
                        f.mode = .falling
                    } else if abs(f.vx) < 12 {
                        pile?.add(atLocalX: relX, area: f.area, radius: f.size * 0.5,
                                  limit: Float(ceilingY - w.frame.maxY))
                        f.mode = .settling(win: id, relX: relX, relY: f.y - w.frame.maxY)
                    } else {
                        f.mode = .sliding(win: id, relX: relX)
                    }
                } else {
                    f.mode = .falling
                }

            case .settling(let id, let relX, let relY):
                f.fade -= dt * 3
                if let w = window(id, in: all) {
                    f.x = w.frame.minX + relX
                    f.y = w.frame.maxY + relY
                }
                if f.fade <= 0 { dead = true }
            }

            if dead {
                recycle(f.node)
                flakes[i] = flakes[flakes.count - 1]
                flakes.removeLast()
                continue
            }

            f.node.position = CGPoint(x: f.x - screenFrame.minX, y: f.y - screenFrame.minY)
            // 바뀔 때만 건드린다 (SpriteKit이 바뀐 노드마다 일을 한다)
            if f.fade < 1 { f.node.alpha = f.alpha * max(0, f.fade) }
            let hidden = isHidden(f)
            if hidden != f.hidden {
                f.hidden = hidden
                f.node.isHidden = hidden
            }
            flakes[i] = f
            i += 1
        }
    }

    /// 모든 눈송이를 지운다
    func removeAllFlakes() {
        for f in flakes { recycle(f.node) }
        flakes.removeAll()
    }
}
