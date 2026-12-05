import Foundation

// 소리는 모두 코드로 합성한다. 오디오 파일이 필요 없다.

struct Noise {
    private var s: UInt64
    init(seed: UInt64) { s = seed | 1 }

    @inline(__always) mutating func next() -> UInt64 {
        s ^= s << 13
        s ^= s >> 7
        s ^= s << 17
        return s
    }
    /// -1 ..< 1
    @inline(__always) mutating func white() -> Float {
        Float(Int32(truncatingIfNeeded: next() >> 32)) / 2_147_483_648.0
    }
    /// 0 ..< 1
    @inline(__always) mutating func unit() -> Float {
        Float(next() >> 40) / 16_777_216.0
    }
    @inline(__always) mutating func range(_ lo: Float, _ hi: Float) -> Float {
        lo + (hi - lo) * unit()
    }
}

/// 핑크 노이즈 (Paul Kellet)
struct Pink {
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0
    private var b4: Float = 0, b5: Float = 0, b6: Float = 0

    @inline(__always) mutating func process(_ w: Float) -> Float {
        b0 = 0.99886 * b0 + w * 0.0555179
        b1 = 0.99332 * b1 + w * 0.0750759
        b2 = 0.96900 * b2 + w * 0.1538520
        b3 = 0.86650 * b3 + w * 0.3104856
        b4 = 0.55000 * b4 + w * 0.5329522
        b5 = -0.7616 * b5 - w * 0.0168980
        let out = b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362
        b6 = w * 0.115926
        return out * 0.11
    }
}

/// 브라운 노이즈
struct Brown {
    private var y: Float = 0
    @inline(__always) mutating func process(_ w: Float) -> Float {
        y = (y + 0.02 * w) / 1.02
        return y * 3.5
    }
}

/// 상태 변수 필터 (TPT). lp/bp/hp를 한 번에 낸다.
struct SVF {
    private var ic1: Float = 0, ic2: Float = 0
    private var a1: Float = 0, a2: Float = 0, a3: Float = 0
    private(set) var k: Float = 1

    init() {}
    init(cutoff: Float, q: Float, sampleRate: Float) {
        set(cutoff: cutoff, q: q, sampleRate: sampleRate)
    }

    mutating func set(cutoff: Float, q: Float, sampleRate: Float) {
        let fc = min(max(cutoff, 10), sampleRate * 0.45)
        let g = tanf(Float.pi * fc / sampleRate)
        k = 1 / q
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    @inline(__always) mutating func process(_ x: Float) -> (lp: Float, bp: Float, hp: Float) {
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return (v2, v1, x - k * v1 - v2)
    }
}

/// 소리 하나를 만드는 생성기. 음량은 부드럽게 따라간다.
class Generator: @unchecked Sendable {
    let sampleRate: Float
    /// 메인 스레드에서 쓰고 오디오 스레드에서 읽는다
    var targetGain: Float = 0
    private var gain: Float = 0
    private let gainCoeff: Float

    init(sampleRate: Float) {
        self.sampleRate = sampleRate
        gainCoeff = 1 - expf(-1 / (0.6 * sampleRate))
    }

    final func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        let target = targetGain
        if target == 0 && gain < 0.0001 {
            gain = 0
            l.update(repeating: 0, count: n)
            if r != l { r.update(repeating: 0, count: n) }
            return
        }
        generate(l, r, n)
        for i in 0..<n {
            gain += (target - gain) * gainCoeff
            l[i] = Generator.softClip(l[i] * gain)
            if r != l { r[i] = Generator.softClip(r[i] * gain) }
        }
    }

    /// 0.8을 넘는 부분만 부드럽게 눌러 찢어지는 소리를 막는다
    @inline(__always) static func softClip(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.8 else { return x }
        let y = 0.8 + 0.2 * tanhf((a - 0.8) / 0.2)
        return x < 0 ? -y : y
    }

    func generate(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {}

    /// 초 → 한 샘플당 지수 감쇠 계수
    @inline(__always) func decay(seconds: Float) -> Float {
        expf(-1 / (max(seconds, 0.00005) * sampleRate))
    }
}
