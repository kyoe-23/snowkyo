import CoreGraphics
import QuartzCore

/// 모든 화면이 함께 쓰는 쌓인 눈 저장소.
final class SnowWorld {
    static let shared = SnowWorld()

    static let windowPileMax: Float = 18

    private(set) var windowPiles: [CGWindowID: Pile] = [:]

    /// 창 가장자리에서 넘쳐 떨어지는 눈: (전역 위치, 면적, 원래 창, 방향 -1/1)
    var onSpill: ((CGPoint, Float, CGWindowID, CGFloat) -> Void)?

    func pile(for w: TrackedWindow) -> Pile {
        if let p = windowPiles[w.id] {
            p.resize(to: w.frame.width)
            return p
        }
        let p = Pile(width: w.frame.width, maxHeight: SnowWorld.windowPileMax)
        windowPiles[w.id] = p
        return p
    }

    func existingPile(_ id: CGWindowID) -> Pile? { windowPiles[id] }

    /// 30Hz로 호출: 경사 고르기, 넘친 눈 내보내기, 오래 안 보인 창 정리
    func tick(windows: [TrackedWindow], dt: Float) {
        let now = CACurrentMediaTime()
        let spillUnit: Float = 9

        for w in windows {
            guard let p = windowPiles[w.id] else { continue }
            p.lastSeen = now
            p.resize(to: w.frame.width)
            p.settle()
            while p.spillLeft >= spillUnit {
                p.spillLeft -= spillUnit
                let h = p.height(atLocalX: 1)
                onSpill?(CGPoint(x: w.frame.minX + 1, y: w.frame.maxY + h + 1), spillUnit, w.id, -1)
            }
            while p.spillRight >= spillUnit {
                p.spillRight -= spillUnit
                let h = p.height(atLocalX: w.frame.width - 2)
                onSpill?(CGPoint(x: w.frame.maxX - 1, y: w.frame.maxY + h + 1), spillUnit, w.id, 1)
            }
        }

        // 아주 천천히 녹는다 (쌓인 눈이 고이지 않도록)
        meltAccumulator += dt
        if meltAccumulator >= 1 {
            meltAccumulator = 0
            for p in windowPiles.values { p.melt(0.004) }
        }

        // 15분 넘게 안 보인 창(닫힌 창)은 지운다
        if now - lastPurge > 30 {
            lastPurge = now
            windowPiles = windowPiles.filter { now - $0.value.lastSeen < 900 }
        }
    }

    private var meltAccumulator: Float = 0
    private var lastPurge: CFTimeInterval = 0

    /// 창의 눈을 털어낸다. 기둥별로 걷어낸 높이를 돌려준다.
    func shed(_ id: CGWindowID, fraction: Float) -> [Float]? {
        guard let p = windowPiles[id], !p.isEmpty else { return nil }
        return p.take(fraction: fraction)
    }

    func clearAll() {
        for p in windowPiles.values { p.clear() }
    }
}
