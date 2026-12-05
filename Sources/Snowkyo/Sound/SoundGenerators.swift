import Foundation

/// 바람: 핑크 노이즈를 돌풍에 따라 열리고 닫히는 필터에 통과시킨다.
final class WindGenerator: Generator, @unchecked Sendable {
    private var rng = Noise(seed: 0xA11CE)
    private var pinkL = Pink(), pinkR = Pink()
    private var lowL = SVF(), lowR = SVF(), bandL = SVF(), bandR = SVF(), whistle = SVF()
    private var gust: Float = 0.4, gustTarget: Float = 0.5
    private var gustTimer = 0
    private var pan: Float = 0, panTarget: Float = 0
    private var ctrl = 0

    override func generate(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        let block = 64
        let gustCoeff = 1 - expf(-Float(block) / (1.8 * sampleRate))
        let panCoeff = 1 - expf(-Float(block) / (3.0 * sampleRate))
        for i in 0..<n {
            if ctrl == 0 {
                ctrl = block
                gustTimer -= block
                if gustTimer <= 0 {
                    gustTarget = 0.12 + 0.88 * powf(rng.unit(), 0.8)
                    gustTimer = Int(sampleRate * rng.range(1.5, 5.5))
                    panTarget = rng.white() * 0.35
                }
                gust += (gustTarget - gust) * gustCoeff
                pan += (panTarget - pan) * panCoeff
                let lc = 160 + 520 * gust
                lowL.set(cutoff: lc, q: 0.6, sampleRate: sampleRate)
                lowR.set(cutoff: lc * 1.07, q: 0.6, sampleRate: sampleRate)
                let bc = 280 + 1100 * gust
                bandL.set(cutoff: bc, q: 2.2, sampleRate: sampleRate)
                bandR.set(cutoff: bc * 1.12, q: 2.2, sampleRate: sampleRate)
                whistle.set(cutoff: 650 + 900 * gust, q: 10, sampleRate: sampleRate)
            }
            ctrl -= 1
            let nl = pinkL.process(rng.white())
            let nr = pinkR.process(rng.white())
            let w = whistle.process((nl + nr) * 0.5).bp * 0.05 * gust * gust
            let sl = lowL.process(nl).lp + bandL.process(nl).bp * 0.35 * gust
            let sr = lowR.process(nr).lp + bandR.process(nr).bp * 0.35 * gust
            let amp = (0.25 + 0.95 * gust) * 0.9
            l[i] = (sl + w) * amp * (1 - pan)
            r[i] = (sr + w) * amp * (1 + pan)
        }
    }
}

/// 눈 오는 숲: 낮은 웅웅거림, 솔잎을 스치는 바람, 가끔 가지에서 떨어지는 눈덩이와 먼 새소리.
final class ForestGenerator: Generator, @unchecked Sendable {
    private var rng = Noise(seed: 0xF0E57)
    private var brownL = Brown(), brownR = Brown(), pink = Pink()
    private var hushL = SVF(), hushR = SVF(), needles = SVF()
    private var breeze: Float = 0.5, breezeTarget: Float = 0.5
    private var breezeTimer = 0
    private var ctrl = 0

    // 가지에서 떨어지는 눈덩이
    private var clumpTimer = 0
    private var clumpPos = 0
    private var clumpAttack = 1
    private var clumpEnv: Float = 0
    private var clumpDecay: Float = 0
    private var clumpAmp: Float = 0
    private var clumpPan: Float = 0
    private var clumpFilter = SVF()
    private var clumpActive = false

    // 새
    private var birdTimer = 0
    private var birdNotes = 0
    private var birdNoteLen = 0
    private var birdPos = 0
    private var birdGap = 0
    private var birdPhase: Float = 0
    private var birdF0: Float = 0, birdF1: Float = 0
    private var birdAmp: Float = 0, birdPan: Float = 0

    override init(sampleRate: Float) {
        super.init(sampleRate: sampleRate)
        hushL.set(cutoff: 520, q: 0.7, sampleRate: sampleRate)
        hushR.set(cutoff: 560, q: 0.7, sampleRate: sampleRate)
        needles.set(cutoff: 3200, q: 0.8, sampleRate: sampleRate)
        clumpTimer = Int(sampleRate * 3)
        birdTimer = Int(sampleRate * 12)
    }

    override func generate(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        let block = 64
        let breezeCoeff = 1 - expf(-Float(block) / (2.5 * sampleRate))
        for i in 0..<n {
            if ctrl == 0 {
                ctrl = block
                breezeTimer -= block
                if breezeTimer <= 0 {
                    breezeTarget = rng.range(0.2, 1)
                    breezeTimer = Int(sampleRate * rng.range(2, 7))
                }
                breeze += (breezeTarget - breeze) * breezeCoeff
            }
            ctrl -= 1

            var outL = hushL.process(brownL.process(rng.white())).lp * 0.55
            var outR = hushR.process(brownR.process(rng.white())).lp * 0.55
            let nd = needles.process(pink.process(rng.white())).bp * 0.06 * breeze
            outL += nd
            outR += nd

            // 눈덩이
            clumpTimer -= 1
            if clumpTimer <= 0 {
                clumpTimer = Int(sampleRate * rng.range(5, 16))
                clumpActive = true
                clumpPos = 0
                clumpAttack = Int(sampleRate * rng.range(0.004, 0.012))
                clumpEnv = 0
                clumpDecay = decay(seconds: rng.range(0.08, 0.22))
                clumpAmp = rng.range(0.25, 0.6)
                clumpPan = rng.white() * 0.7
                clumpFilter.set(cutoff: rng.range(380, 900), q: 0.8, sampleRate: sampleRate)
            }
            if clumpActive {
                if clumpPos < clumpAttack {
                    clumpEnv = Float(clumpPos) / Float(clumpAttack)
                } else {
                    clumpEnv *= clumpDecay
                    if clumpEnv < 0.0005 { clumpActive = false }
                }
                clumpPos += 1
                let c = clumpFilter.process(rng.white()).lp * clumpEnv * clumpAmp * 2.2
                outL += c * (1 - clumpPan)
                outR += c * (1 + clumpPan)
            }

            // 먼 새소리
            if birdNotes == 0 {
                birdTimer -= 1
                if birdTimer <= 0 {
                    birdTimer = Int(sampleRate * rng.range(18, 45))
                    birdNotes = Int(rng.range(2, 4.99))
                    birdPos = 0
                    birdGap = 0
                    birdAmp = rng.range(0.012, 0.03)
                    birdPan = rng.white() * 0.8
                    startBirdNote(first: true)
                }
            } else if birdGap > 0 {
                birdGap -= 1
                if birdGap == 0 { startBirdNote(first: false) }
            } else {
                let t = Float(birdPos) / Float(birdNoteLen)
                let f = birdF0 + (birdF1 - birdF0) * t
                birdPhase += 2 * Float.pi * f / sampleRate
                if birdPhase > 2 * Float.pi { birdPhase -= 2 * Float.pi }
                let env = sinf(Float.pi * t)
                let s = sinf(birdPhase) * env * env * birdAmp
                outL += s * (1 - birdPan)
                outR += s * (1 + birdPan)
                birdPos += 1
                if birdPos >= birdNoteLen {
                    birdNotes -= 1
                    birdGap = birdNotes > 0 ? Int(sampleRate * rng.range(0.06, 0.16)) : 0
                }
            }

            l[i] = outL
            r[i] = outR
        }
    }

    private func startBirdNote(first: Bool) {
        birdPos = 0
        birdNoteLen = Int(sampleRate * rng.range(0.08, 0.16))
        let base: Float = first ? rng.range(3600, 4300) : rng.range(2900, 3500)
        birdF0 = base
        birdF1 = base * rng.range(0.85, 1.02)
    }
}

/// 벽난로: 낮게 일렁이는 불길, 쉭쉭거림, 타닥거리는 소리와 가끔 '탁' 튀는 소리.
final class FireGenerator: Generator, @unchecked Sendable {
    private struct Voice {
        var active = false
        var env: Float = 0
        var decay: Float = 0
        var amp: Float = 0
        var pan: Float = 0
        var lowpass = false
        var filter = SVF()
    }

    private var rng = Noise(seed: 0xF12E)
    private var brownL = Brown(), brownR = Brown()
    private var roarL = SVF(), roarR = SVF(), hiss = SVF()
    private var flicker: Float = 0.5, flickerTarget: Float = 0.5
    private var flickerTimer = 0
    private var cluster: Float = 0
    private var voices = [Voice](repeating: Voice(), count: 12)
    private var ctrl = 0

    override init(sampleRate: Float) {
        super.init(sampleRate: sampleRate)
        roarL.set(cutoff: 200, q: 0.7, sampleRate: sampleRate)
        roarR.set(cutoff: 230, q: 0.7, sampleRate: sampleRate)
        hiss.set(cutoff: 2600, q: 0.7, sampleRate: sampleRate)
    }

    override func generate(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        let block = 32
        let flickerCoeff = 1 - expf(-Float(block) / (0.25 * sampleRate))
        let clusterDecay = expf(-Float(block) / (0.35 * sampleRate))
        var crackleProb: Float = 0
        let popProb: Float = 0.2 / sampleRate

        for i in 0..<n {
            if ctrl == 0 {
                ctrl = block
                flickerTimer -= block
                if flickerTimer <= 0 {
                    flickerTarget = rng.range(0.35, 1)
                    flickerTimer = Int(sampleRate * rng.range(0.08, 0.5))
                }
                flicker += (flickerTarget - flicker) * flickerCoeff
                cluster *= clusterDecay
            }
            ctrl -= 1
            crackleProb = (2.5 + 9 * flicker) * (1 + 7 * cluster) / sampleRate

            let roarAmp = 0.5 + 0.5 * flicker
            var outL = roarL.process(brownL.process(rng.white())).lp * 0.9 * roarAmp
            var outR = roarR.process(brownR.process(rng.white())).lp * 0.9 * roarAmp
            let hs = hiss.process(rng.white()).hp * 0.012 * flicker
            outL += hs
            outR += hs

            if rng.unit() < crackleProb { startVoice(pop: false) }
            if rng.unit() < popProb {
                startVoice(pop: true)
                cluster = 1
            }

            for v in 0..<voices.count where voices[v].active {
                let x = rng.white() * voices[v].env * voices[v].amp
                let f = voices[v].filter.process(x)
                let y = voices[v].lowpass ? f.lp : f.bp
                outL += y * (1 - voices[v].pan)
                outR += y * (1 + voices[v].pan)
                voices[v].env *= voices[v].decay
                if voices[v].env < 0.001 { voices[v].active = false }
            }

            l[i] = outL
            r[i] = outR
        }
    }

    private func startVoice(pop: Bool) {
        guard let slot = voices.firstIndex(where: { !$0.active }) else { return }
        var v = Voice()
        v.active = true
        v.env = 1
        v.pan = rng.white() * 0.6
        if pop {
            v.decay = decay(seconds: rng.range(0.006, 0.02))
            v.amp = rng.range(0.3, 0.55)
            v.lowpass = true
            v.filter.set(cutoff: rng.range(1200, 2600), q: 0.9, sampleRate: sampleRate)
        } else {
            v.decay = decay(seconds: rng.range(0.0004, 0.0018))
            let u = rng.unit()
            v.amp = 0.15 + 0.75 * u * u * u
            v.lowpass = false
            v.filter.set(cutoff: rng.range(1400, 5200), q: 1.1, sampleRate: sampleRate)
        }
        voices[slot] = v
    }
}
