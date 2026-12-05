import CoreGraphics
import Foundation
import QuartzCore

/// 표면 위에 쌓인 눈. 3pt 너비 기둥들의 높이로 표현한다.
final class Pile {
    static let colWidth: CGFloat = 3

    private(set) var heights: [Float]
    let maxHeight: Float
    private(set) var version = 0
    var lastSeen: CFTimeInterval = CACurrentMediaTime()
    private var needsSettle = false
    private(set) var peak: Float = 0

    /// 가장자리로 넘쳐 흘러내린 양 (아직 눈송이로 내보내지 않은 것)
    var spillLeft: Float = 0
    var spillRight: Float = 0

    init(width: CGFloat, maxHeight: Float) {
        heights = Array(repeating: 0, count: Pile.columns(for: width))
        self.maxHeight = maxHeight
    }

    static func columns(for width: CGFloat) -> Int {
        max(1, Int(width / colWidth))
    }

    var count: Int { heights.count }
    var isEmpty: Bool { peak < 0.05 }

    func resize(to width: CGFloat) {
        let n = Pile.columns(for: width)
        guard n != heights.count else { return }
        let old = heights
        let m = old.count
        heights = (0..<n).map { i in
            let t = (Float(i) + 0.5) / Float(n) * Float(m) - 0.5
            let i0 = max(0, min(m - 1, Int(t.rounded(.down))))
            let i1 = min(m - 1, i0 + 1)
            let f = max(0, min(1, t - Float(i0)))
            return old[i0] * (1 - f) + old[i1] * f
        }
        needsSettle = true
        touch()
    }

    func height(atLocalX x: CGFloat) -> CGFloat {
        let i = Int(x / Pile.colWidth)
        guard i >= 0 && i < heights.count else { return 0 }
        return CGFloat(heights[i])
    }

    /// 면적(pt²)만큼의 눈을 x 근처에 더한다. limit: 이 창 위로 남은 공간 (메뉴 막대까지)
    func add(atLocalX x: CGFloat, area: Float, radius: CGFloat, limit: Float = .greatestFiniteMagnitude) {
        let c = Int(x / Pile.colWidth)
        let r = max(0, Int(radius / Pile.colWidth))
        let lo = max(0, c - r), hi = min(heights.count - 1, c + r)
        guard lo <= hi else { return }
        let per = area / Float(Pile.colWidth) / Float(hi - lo + 1)
        let cap = min(maxHeight, limit)
        for i in lo...hi {
            heights[i] = min(cap, heights[i] + per)
        }
        needsSettle = true
        touch()
    }

    /// 안식각에 맞춰 경사를 고른다. 가장자리로 넘친 양은 spill에 쌓인다.
    func settle(maxSlope: Float = 1.5) {
        guard needsSettle, heights.count > 1 else { return }
        let n = heights.count
        var moved = false
        for _ in 0..<2 {
            for i in 0..<(n - 1) { moved = relax(i, i + 1, maxSlope) || moved }
            for i in stride(from: n - 2, through: 0, by: -1) { moved = relax(i, i + 1, maxSlope) || moved }
        }
        let edgeMax = maxSlope * 2.2
        if heights[0] > edgeMax {
            spillLeft += (heights[0] - edgeMax) * Float(Pile.colWidth)
            heights[0] = edgeMax
            moved = true
        }
        if heights[n - 1] > edgeMax {
            spillRight += (heights[n - 1] - edgeMax) * Float(Pile.colWidth)
            heights[n - 1] = edgeMax
            moved = true
        }
        if moved { touch() } else { needsSettle = false }
    }

    @inline(__always)
    private func relax(_ a: Int, _ b: Int, _ maxSlope: Float) -> Bool {
        let d = heights[a] - heights[b]
        guard abs(d) > maxSlope + 0.01 else { return false }
        let m = (abs(d) - maxSlope) * 0.5 * (d > 0 ? 1 : -1)
        heights[a] -= m
        heights[b] += m
        return true
    }

    /// 비율만큼 걷어내고 기둥별로 걷어낸 높이를 돌려준다.
    func take(fraction: Float) -> [Float] {
        var removed = [Float](repeating: 0, count: heights.count)
        for i in heights.indices {
            let a = heights[i] * fraction
            heights[i] -= a
            removed[i] = a
        }
        touch()
        return removed
    }

    /// limit보다 높은 부분을 걷어내고 기둥별로 걷어낸 높이를 돌려준다. 걷어낼 게 없으면 nil.
    func trim(to limit: Float) -> [Float]? {
        guard peak > limit + 0.5 else { return nil }
        var removed = [Float](repeating: 0, count: heights.count)
        for i in heights.indices where heights[i] > limit {
            removed[i] = heights[i] - limit
            heights[i] = limit
        }
        touch()
        return removed
    }

    func melt(_ amount: Float) {
        guard !isEmpty else { return }
        for i in heights.indices where heights[i] > 0 {
            heights[i] = max(0, heights[i] - amount)
        }
        touch()
    }

    func clear() {
        for i in heights.indices { heights[i] = 0 }
        spillLeft = 0
        spillRight = 0
        touch()
    }

    private func touch() {
        version &+= 1
        peak = heights.max() ?? 0
    }
}
