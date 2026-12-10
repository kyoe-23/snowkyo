import IOSurface
import Metal
import SpriteKit

/// SpriteKit 장면을 지금 모습 그대로 GPU에서 IOSurface에 그린다 (정지 그림용).
/// `SKView.texture(from:)`을 CGImage로 바꾸면 CPU로 읽어 오느라 화면 하나에 130-160ms 걸려(실측 2026-12-10)
/// ⌘⇧를 누르고 51-128ms 뒤에 스크린샷 도구가 켜지는 ⌘⇧3에 늦는다. IOSurface에 바로 그려 레이어 내용으로 올리면
/// 화면 하나에 3-7ms면 된다(실측 2026-12-10, 설치한 앱 4번). IOSurface 레이어도 CGImage처럼 스크린샷 창 선택 도구가
/// 투명한 곳을 건너뛴다(실측).
final class SceneSnapshotter {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let renderer: SKRenderer
    /// IOSurface 픽셀 형식 'BGRA' (MTLPixelFormat.bgra8Unorm과 같은 배치)
    private static let pixelFormatBGRA: UInt32 = 0x4247_5241
    private static let bytesPerPixel = 4

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            Log.state.error("정지 그림: Metal 장치를 열 수 없어 CPU로 읽어 오는 느린 방식을 쓴다")
            return nil
        }
        self.device = device
        self.queue = queue
        renderer = SKRenderer(device: device)
    }

    /// 장면을 화면 배율대로 그린 IOSurface. 만들거나 그리지 못하면 nil (그때는 느린 방식으로 넘어간다)
    func snapshot(_ scene: SKScene, scale: CGFloat) -> IOSurface? {
        let width = Int((scene.size.width * scale).rounded())
        let height = Int((scene.size.height * scale).rounded())
        guard width > 0, height > 0,
              let surface = IOSurface(properties: [.width: width, .height: height,
                                                   .bytesPerElement: SceneSnapshotter.bytesPerPixel,
                                                   .pixelFormat: SceneSnapshotter.pixelFormatBGRA]) else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        // 외장 GPU 맥에서는 IOSurface 텍스처가 .shared로 안 만들어질 수 있다. 그때는 nil로 느린 방식으로 넘어간다
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0),
              let commands = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store

        // 장면은 점 좌표(화면 크기)로 짜여 있다. .resizeFill은 장면 크기를 그리는 영역(여기서는 픽셀 크기)에 맞추는
        // 방식이라, 그리는 동안만 .fill로 두어 점 좌표 장면을 픽셀 크기로 늘려 그린다. 장면 크기는 바뀌지 않는다(실측).
        let mode = scene.scaleMode
        scene.scaleMode = .fill
        renderer.scene = scene
        renderer.render(withViewport: CGRect(x: 0, y: 0, width: width, height: height),
                        commandBuffer: commands, renderPassDescriptor: pass)
        commands.commit()
        commands.waitUntilCompleted()
        renderer.scene = nil
        scene.scaleMode = mode
        guard commands.status == .completed else {
            Log.state.error("정지 그림: GPU 그리기 실패 (\(String(describing: commands.error), privacy: .public))")
            return nil
        }
        return surface
    }

    /// 처음 그릴 때는 준비에 70ms 넘게 걸리므로(실측) 눈을 캡처에 찍기로 하면 작은 장면으로 미리 한 번 그려 둔다.
    /// 쓰는 노드 종류(텍스처 스프라이트, 색 스프라이트)를 넣어 그리기 준비를 함께 끝내 둔다.
    func prewarm() {
        let size = CGSize(width: 64, height: 64)
        let scene = SKScene(size: size)
        scene.backgroundColor = .clear
        scene.anchorPoint = .zero
        let pixels = Data(count: 4 * 4 * SceneSnapshotter.bytesPerPixel)
        let dot = SKSpriteNode(texture: SKTexture(data: pixels, size: CGSize(width: 4, height: 4)))
        dot.position = CGPoint(x: 32, y: 32)
        scene.addChild(dot)
        scene.addChild(SKSpriteNode(color: .white, size: CGSize(width: 8, height: 8)))
        _ = snapshot(scene, scale: 1)
    }
}
