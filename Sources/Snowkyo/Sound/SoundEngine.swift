import AVFoundation
import Foundation

/// 세 가지 소리를 섞어 재생한다. 모두 꺼져 있으면 오디오 엔진을 멈춰 전력을 아낀다.
final class SoundEngine {
    private let engine = AVAudioEngine()
    private var generators: [SoundKind: Generator] = [:]
    private var configured = false
    private var stopWork: DispatchWorkItem?
    private var wantsRunning = false

    init() {
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                               object: engine, queue: .main) { [weak self] _ in
            self?.restartIfNeeded()
        }
    }

    static func makeGenerator(_ kind: SoundKind, sampleRate: Float) -> Generator {
        switch kind {
        case .wind: return WindGenerator(sampleRate: sampleRate)
        case .forest: return ForestGenerator(sampleRate: sampleRate)
        case .fire: return FireGenerator(sampleRate: sampleRate)
        }
    }

    private func configure() {
        guard !configured else { return }
        configured = true
        let outRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = outRate > 0 ? outRate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }

        for kind in SoundKind.allCases {
            let gen = SoundEngine.makeGenerator(kind, sampleRate: Float(sampleRate))
            generators[kind] = gen
            let node = AVAudioSourceNode(format: format) { _, _, frameCount, abl -> OSStatus in
                let buffers = UnsafeMutableAudioBufferListPointer(abl)
                guard let l = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                let r = buffers.count > 1 ? (buffers[1].mData?.assumingMemoryBound(to: Float.self) ?? l) : l
                gen.render(l, r, Int(frameCount))
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = 1
        engine.prepare()
    }

    /// active가 거짓이면 천천히 소리를 줄이고 엔진을 멈춘다.
    func update(active: Bool, master: Double, volumes: [SoundKind: Double]) {
        let gains = volumes.mapValues { v -> Float in
            let g = v * master
            return Float(g * g) * 0.9
        }
        let anyOn = active && gains.values.contains { $0 > 0.00001 }
        wantsRunning = anyOn

        if anyOn {
            configure()
            stopWork?.cancel()
            stopWork = nil
            for (kind, gen) in generators { gen.targetGain = gains[kind] ?? 0 }
            if !engine.isRunning {
                do { try engine.start() } catch { NSLog("Snowkyo: 오디오 엔진 시작 실패 \(error)") }
            }
        } else {
            for gen in generators.values { gen.targetGain = 0 }
            guard engine.isRunning, stopWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.wantsRunning else { return }
                self.engine.stop()
                self.stopWork = nil
            }
            stopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
        }
    }

    private func restartIfNeeded() {
        guard wantsRunning, configured, !engine.isRunning else { return }
        do { try engine.start() } catch { NSLog("Snowkyo: 오디오 엔진 재시작 실패 \(error)") }
    }
}

/// `Snowkyo --sound-check`: 각 소리를 몇 초씩 만들어 음량을 확인한다 (스피커로 내보내지 않음).
enum SoundCheck {
    static func run(seconds: Int = 20) {
        let sr: Float = 48_000
        let block = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }

        for kind in SoundKind.allCases {
            let gen = SoundEngine.makeGenerator(kind, sampleRate: sr)
            gen.targetGain = 1
            var sum: Double = 0
            var peak: Float = 0
            var count = 0
            let blocks = Int(sr) * seconds / block
            let start = Date()
            for b in 0..<blocks {
                gen.render(l, r, block)
                guard b > Int(sr) * 2 / block else { continue } // 처음 2초(음량 올라가는 중) 제외
                for i in 0..<block {
                    sum += Double(l[i] * l[i] + r[i] * r[i]) / 2
                    peak = max(peak, abs(l[i]), abs(r[i]))
                    count += 1
                }
            }
            let elapsed = Date().timeIntervalSince(start)
            let rms = sqrt(sum / Double(max(count, 1)))
            let db = 20 * log10(max(rms, 1e-9))
            let cpu = elapsed / Double(seconds) * 100
            print(String(format: "%@  RMS %.3f (%.1f dBFS)  peak %.3f  CPU %.2f%%",
                         kind.title, rms, db, peak, cpu))
        }
    }
}
