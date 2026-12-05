import AppKit
import SpriteKit

/// 눈 종류별 생김새와 움직임.
struct SnowStyle {
    var size: ClosedRange<CGFloat>
    /// 낙하 속도 pt/s
    var speed: ClosedRange<CGFloat>
    /// 좌우 흔들림 속도 pt/s
    var sway: ClosedRange<CGFloat>
    /// 흔들림 주기 Hz
    var swayFreq: ClosedRange<CGFloat>
    var alpha: ClosedRange<CGFloat>
    /// 회전 rad/s
    var spin: ClosedRange<CGFloat>
    /// 화면 너비 1pt당 초당 생기는 눈송이 수 (양 1.0 기준)
    var rate: Double
    /// 쌓일 때 면적 배율
    var compaction: Float
    var bounces: Bool
    var windResponse: CGFloat

    static func of(_ type: SnowType) -> SnowStyle {
        switch type {
        case .powder:
            return SnowStyle(size: 2...5, speed: 35...75, sway: 6...22, swayFreq: 0.2...0.7,
                             alpha: 0.55...0.95, spin: 0...0, rate: 0.045, compaction: 0.3,
                             bounces: false, windResponse: 1.2)
        case .graupel:
            return SnowStyle(size: 2.5...4.5, speed: 150...240, sway: 0...5, swayFreq: 0.5...1.5,
                             alpha: 0.85...1, spin: 0...0, rate: 0.035, compaction: 0.32,
                             bounces: true, windResponse: 0.45)
        case .flakes:
            return SnowStyle(size: 7...15, speed: 28...58, sway: 14...38, swayFreq: 0.12...0.4,
                             alpha: 0.75...1, spin: -1.4...1.4, rate: 0.008, compaction: 0.13,
                             bounces: false, windResponse: 0.9)
        }
    }
}

/// 눈송이 텍스처를 코드로 그린다.
enum SnowTextures {
    static let powder: [SKTexture] = [softDot(edge: 0.0), softDot(edge: 0.15)]
    static let graupel: [SKTexture] = [pellet()]
    static let flakes: [SKTexture] = (0..<5).map { clump(seed: UInt64($0) &* 7919 &+ 17) }
    static let chunk: [SKTexture] = (0..<3).map { clump(seed: UInt64($0) &* 104_729 &+ 3, blobs: 4) }

    static func textures(for type: SnowType) -> [SKTexture] {
        switch type {
        case .powder: return powder
        case .graupel: return graupel
        case .flakes: return flakes
        }
    }

    private static func draw(_ px: Int, _ body: (CGContext, CGFloat) -> Void) -> SKTexture {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        body(ctx, CGFloat(px))
        let tex = SKTexture(cgImage: ctx.makeImage()!)
        tex.filteringMode = .linear
        return tex
    }

    private static func radial(_ ctx: CGContext, center: CGPoint, radius: CGFloat,
                               colors: [CGColor], locations: [CGFloat]) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: colors as CFArray, locations: locations)!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center,
                               endRadius: radius, options: [])
    }

    private static func white(_ a: CGFloat) -> CGColor { CGColor(red: 1, green: 1, blue: 1, alpha: a) }
    private static func shade(_ a: CGFloat) -> CGColor { CGColor(red: 0.35, green: 0.42, blue: 0.55, alpha: a) }

    /// 가루눈: 부드러운 점. 밝은 배경에서도 보이도록 옅은 테두리 그림자를 둔다.
    static func softDot(edge: CGFloat) -> SKTexture {
        draw(32) { ctx, s in
            let c = CGPoint(x: s / 2, y: s / 2)
            radial(ctx, center: c, radius: s / 2,
                   colors: [shade(0.22), shade(0.12), shade(0)], locations: [0, 0.6, 1])
            radial(ctx, center: c, radius: s * 0.42,
                   colors: [white(1), white(0.9 - edge), white(0)], locations: [0, 0.55, 1])
        }
    }

    /// 싸락눈: 단단하고 동그란 알갱이
    static func pellet() -> SKTexture {
        draw(32) { ctx, s in
            let c = CGPoint(x: s / 2, y: s / 2)
            radial(ctx, center: c, radius: s / 2,
                   colors: [shade(0.35), shade(0.2), shade(0)], locations: [0, 0.75, 1])
            let r = s * 0.38
            ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ctx.clip()
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [white(1), CGColor(red: 0.86, green: 0.9, blue: 0.96, alpha: 1)] as CFArray,
                               locations: [0, 1])!
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: c.x - r * 0.35, y: c.y + r * 0.35), startRadius: 0,
                                   endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
        }
    }

    /// 함박눈: 여러 송이가 뭉친 솜뭉치
    static func clump(seed: UInt64, blobs: Int = 7) -> SKTexture {
        var rng = SplitMix(seed: seed)
        return draw(64) { ctx, s in
            let c = CGPoint(x: s / 2, y: s / 2)
            var parts: [(CGPoint, CGFloat)] = []
            for i in 0..<blobs {
                let ang = rng.unit() * .pi * 2
                let dist = i == 0 ? 0 : s * (0.08 + 0.16 * rng.unit())
                let r = s * (i == 0 ? 0.24 : 0.12 + 0.1 * rng.unit())
                parts.append((CGPoint(x: c.x + cos(ang) * dist, y: c.y + sin(ang) * dist), r))
            }
            for (p, r) in parts {
                radial(ctx, center: p, radius: r * 1.35, colors: [shade(0.16), shade(0)], locations: [0.5, 1])
            }
            for (p, r) in parts {
                radial(ctx, center: p, radius: r,
                       colors: [white(1), white(0.85), white(0)], locations: [0, 0.6, 1])
            }
        }
    }
}

/// 텍스처용 결정적 난수
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
}
