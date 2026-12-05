import SpriteKit

/// 쌓인 눈 비트맵을 다시 그려야 하는지 판단하는 값
struct PileStamp: Equatable {
    var version: Int
    var size: CGSize
    var clipLo: CGFloat
    var clipHi: CGFloat
    var occlusion: Int
}

/// 쌓인 눈 그리기. 앞에 있는 창에 가려지는 부분은 잘라낸다.
extension SnowScene {
    private static let cornerRadius: CGFloat = 11

    func refreshPiles() {
        let world = SnowWorld.shared
        let generation = WindowTracker.shared.generation
        let geometryChanged = generation != lastPileGeneration
        // 창이 움직이면 바로, 눈이 쌓이기만 할 때는 초당 5번까지만 확인한다
        guard geometryChanged || simTime - lastPileRefresh >= 1.0 / 5.0 else { return }
        lastPileRefresh = simTime
        lastPileGeneration = generation
        var used = Set<UInt64>()
        let sx = screenFrame.minX, sy = screenFrame.minY

        for (i, w) in wins.enumerated() {
            guard let pile = world.existingPile(w.id), !pile.isEmpty else { continue }
            let key = UInt64(w.id)
            used.insert(key)
            let origin = CGPoint(x: w.frame.minX, y: w.frame.maxY)
            let region = CGRect(x: w.frame.minX, y: w.frame.maxY - SnowScene.cornerRadius - 1,
                                width: w.frame.width,
                                height: CGFloat(pile.maxHeight) + SnowScene.cornerRadius + 3)
            let stamp = PileStamp(version: pile.version, size: w.frame.size,
                                  clipLo: max(0, sx - w.frame.minX),
                                  clipHi: min(w.frame.width, screenFrame.maxX - w.frame.minX),
                                  occlusion: occlusionHash(region, origin: origin, occluders: wins[0..<i]))
            update(key, stamp: stamp, anchor: CGPoint(x: origin.x - sx, y: origin.y - sy)) {
                buildPath(pile: pile, originX: w.frame.minX, baseY: w.frame.maxY,
                          occluders: wins[0..<i], corner: SnowScene.cornerRadius)
            }
        }

        for key in pileShapes.keys where !used.contains(key) {
            pileShapes[key]?.removeFromParent()
            pileShapes[key] = nil
            pileStamps[key] = nil
            pileOffsets[key] = nil
        }
    }

    /// 모양이 같으면 비트맵은 그대로 두고 위치만 옮긴다 (창을 끌 때)
    private func update(_ key: UInt64, stamp: PileStamp, anchor: CGPoint, build: () -> CGPath) {
        let node = sprite(for: key)
        if pileStamps[key] == stamp, let off = pileOffsets[key] {
            node.position = CGPoint(x: anchor.x + off.x, y: anchor.y + off.y)
            return
        }
        pileStamps[key] = stamp
        if let origin = draw(build(), into: node) {
            pileOffsets[key] = CGPoint(x: origin.x - anchor.x, y: origin.y - anchor.y)
        } else {
            pileOffsets[key] = .zero
        }
    }

    /// 쌓인 눈 근처를 가리는 창들의 상대 위치
    private func occlusionHash(_ region: CGRect, origin: CGPoint, occluders: ArraySlice<TrackedWindow>) -> Int {
        var h = Hasher()
        for o in occluders where o.frame.intersects(region) {
            h.combine(o.frame.minX - origin.x)
            h.combine(o.frame.minY - origin.y)
            h.combine(o.frame.width)
            h.combine(o.frame.height)
        }
        return h.finalize()
    }

    func forcePileRedraw() {
        pileStamps.removeAll()
        lastPileGeneration = -1
    }

    private func sprite(for key: UInt64) -> SKSpriteNode {
        if let s = pileShapes[key] { return s }
        let s = SKSpriteNode()
        s.anchorPoint = .zero
        pileLayer.addChild(s)
        pileShapes[key] = s
        return s
    }

    private static let fillTop = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.98)
    private static let fillBottom = CGColor(srgbRed: 0.86, green: 0.9, blue: 0.96, alpha: 0.98)
    private static let outline = CGColor(srgbRed: 0.58, green: 0.65, blue: 0.76, alpha: 0.7)
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// 모양을 비트맵으로 한 번 그려 스프라이트 텍스처로 쓴다 (매 프레임 다시 그리지 않음)
    @discardableResult
    private func draw(_ path: CGPath, into node: SKSpriteNode) -> CGPoint? {
        let bounds = path.boundingBoxOfPath.insetBy(dx: -1.5, dy: -1.5).integral
        guard !path.isEmpty, bounds.width >= 1, bounds.height >= 1 else {
            node.isHidden = true
            return nil
        }
        // 눈 가장자리는 부드러워도 괜찮으니 1배 해상도로 그려 비용을 줄인다
        let scale: CGFloat = 1
        let w = Int(bounds.width * scale), h = Int(bounds.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: SnowScene.colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        ctx.setShouldAntialias(true)

        // 위는 하얗고 아래로 갈수록 살짝 푸른 그늘
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let g = CGGradient(colorsSpace: SnowScene.colorSpace,
                              colors: [SnowScene.fillBottom, SnowScene.fillTop] as CFArray,
                              locations: [0, 0.75]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: bounds.minY), end: CGPoint(x: 0, y: bounds.maxY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()

        ctx.addPath(path)
        ctx.setStrokeColor(SnowScene.outline)
        ctx.setLineWidth(0.8)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        guard let image = ctx.makeImage() else { return nil }
        let tex = SKTexture(cgImage: image)
        node.texture = tex
        node.size = bounds.size
        node.position = bounds.origin
        node.isHidden = false
        return bounds.origin
    }

    /// 기둥 높이를 매끈한 곡선 모양으로 만든다. 가려진 기둥에서 끊어 여러 조각이 될 수 있다.
    private func buildPath(pile: Pile, originX: CGFloat, baseY: CGFloat,
                           occluders: ArraySlice<TrackedWindow>, corner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let cw = Pile.colWidth
        let n = pile.count
        let heights = pile.heights
        let sx = screenFrame.minX, sy = screenFrame.minY

        var tops: [CGPoint] = []
        var bases: [CGPoint] = []
        tops.reserveCapacity(n)
        bases.reserveCapacity(n)

        func flush() {
            defer {
                tops.removeAll(keepingCapacity: true)
                bases.removeAll(keepingCapacity: true)
            }
            guard tops.count >= 2 else { return }
            let first = bases[0], last = bases[bases.count - 1]
            path.move(to: CGPoint(x: first.x - cw / 2, y: first.y - 1))
            path.addLine(to: CGPoint(x: first.x - cw / 2, y: first.y))
            path.addLine(to: tops[0])
            for k in 1..<tops.count {
                let a = tops[k - 1], b = tops[k]
                path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
            path.addLine(to: tops[tops.count - 1])
            path.addLine(to: CGPoint(x: last.x + cw / 2, y: last.y))
            path.addLine(to: CGPoint(x: last.x + cw / 2, y: last.y - 1))
            for k in stride(from: bases.count - 1, through: 0, by: -1) {
                path.addLine(to: CGPoint(x: bases[k].x, y: bases[k].y - 1))
            }
            path.closeSubpath()
        }

        for c in 0..<n {
            let localX = (CGFloat(c) + 0.5) * cw
            let gx = originX + localX
            guard gx >= sx - cw && gx <= screenFrame.maxX + cw else { flush(); continue }
            var h = CGFloat(heights[c])

            // 창 모서리의 둥근 부분을 따라 내려간다
            var drop: CGFloat = 0
            if corner > 0 {
                let e = min(localX, CGFloat(n) * cw - localX)
                if e < corner {
                    let d = corner - e
                    drop = corner - sqrt(max(0, corner * corner - d * d))
                    h *= 0.55 + 0.45 * (e / corner)
                }
            }
            let base = baseY - drop

            var visible = h > 0.3
            if visible {
                for o in occluders {
                    let f = o.frame
                    guard gx >= f.minX && gx <= f.maxX else { continue }
                    if f.minY <= base + 0.5 && f.maxY >= base + 0.5 {
                        visible = false
                        break
                    }
                    if f.minY > base && f.minY < base + h {
                        h = f.minY - base
                    }
                }
            }

            if visible && h > 0.3 {
                tops.append(CGPoint(x: gx - sx, y: base + h - sy))
                bases.append(CGPoint(x: gx - sx, y: base - sy))
            } else {
                flush()
            }
        }
        flush()
        return path
    }
}
