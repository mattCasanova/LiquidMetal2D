import Metal
import XCTest
@testable import LiquidMetal2D

/// One pass that draws with both projections, through a real `DefaultRenderer`
/// into a readable 64×64 target. Each draw must keep the projection that was
/// in use when it was submitted: the world in perspective, a HUD over it in
/// orthographic.
@MainActor
final class ProjectionSwitchTests: XCTestCase {

    private static let white = SIMD4<UInt8>(255, 255, 255, 255)
    private static let clear = SIMD4<UInt8>(0, 0, 0, 0)

    /// The orthographic projection is one world unit per pixel, centred on the
    /// origin. So is the perspective one at z = 0 (90° from a distance of 32),
    /// but its camera sits 16 units to the right, so the same world point
    /// lands 16 pixels further left. A sprite drawn through the wrong
    /// projection is 16 pixels out.
    func testEachSubmitKeepsTheProjectionItWasDrawnWith() throws {
        let renderer = try makeRenderer()
        let world = Self.whiteSprite(renderer, at: Vec2(16, 0))
        let hud = Self.whiteSprite(renderer, at: Vec2(16, 16))

        XCTAssertTrue(renderer.beginPass())
        renderer.usePerspective()
        renderer.submit(objects: [world])
        renderer.useOrthographic()
        renderer.submit(objects: [hud])
        renderer.endPass()

        let image = try Self.readScene()
        XCTAssertEqual(image.pixel(at: Vec2(0.5, 0.5)), Self.white, "the world sprite, through the camera")
        XCTAssertEqual(image.pixel(at: Vec2(16.5, 0.5)), Self.clear, "the world sprite drawn orthographic")
        XCTAssertEqual(image.pixel(at: Vec2(16.5, 16.5)), Self.white, "the HUD sprite, orthographic")
        XCTAssertEqual(image.pixel(at: Vec2(0.5, 16.5)), Self.clear, "the HUD sprite drawn through the camera")
    }

    /// The other order: orthographic first, then the camera.
    func testSwitchingBackToPerspectiveMidPass() throws {
        let renderer = try makeRenderer()
        let hud = Self.whiteSprite(renderer, at: Vec2(16, 16))
        let world = Self.whiteSprite(renderer, at: Vec2(16, 0))

        XCTAssertTrue(renderer.beginPass())
        renderer.useOrthographic()
        renderer.submit(objects: [hud])
        renderer.usePerspective()
        renderer.submit(objects: [world])
        renderer.endPass()

        let image = try Self.readScene()
        XCTAssertEqual(image.pixel(at: Vec2(16.5, 16.5)), Self.white, "the HUD sprite, orthographic")
        XCTAssertEqual(image.pixel(at: Vec2(0.5, 16.5)), Self.clear, "the HUD sprite drawn through the camera")
        XCTAssertEqual(image.pixel(at: Vec2(0.5, 0.5)), Self.white, "the world sprite, through the camera")
        XCTAssertEqual(image.pixel(at: Vec2(16.5, 0.5)), Self.clear, "the world sprite drawn orthographic")
    }

    // MARK: - Helpers

    private func makeRenderer() throws -> DefaultRenderer {
        _ = try ShaderTestSupport.makeDevice()
        let renderer = SwitchingRenderer(parentView: PlatformView(), maxObjects: 4)
        renderer.renderCore.resize(scale: 1, layerSize: CGSize(width: 64, height: 64))
        renderer.setOrthographic(left: -32, right: 32, bottom: -32, top: 32, nearZ: -100, farZ: 100)
        renderer.setPerspective(
            fov: Float.pi / 2, aspect: 1,
            nearZ: PerspectiveProjection.defaultNearZ, farZ: PerspectiveProjection.defaultFarZ)
        renderer.setCamera(point: Vec3(16, 0, 32))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: renderer.renderCore.layer.pixelFormat, width: 64, height: 64, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        OffscreenRenderPass.target = try XCTUnwrap(renderer.renderCore.device.makeTexture(descriptor: descriptor))
        return renderer
    }

    /// An 8×8 white square.
    private static func whiteSprite(_ renderer: DefaultRenderer, at position: Vec2) -> GameObj {
        let sprite = GameObj()
        sprite.position = position
        sprite.scale = Vec2(8, 8)
        sprite.add(AlphaBlendComponent(parent: sprite, textureID: renderer.defaultTextureId))
        return sprite
    }

    /// Waits for the GPU, then reads the target back as bytes.
    private static func readScene() throws -> OffscreenRenderTests.Image {
        defer { OffscreenRenderPass.target = nil }
        let target = try XCTUnwrap(OffscreenRenderPass.target, "no target was set")
        let finished = try XCTUnwrap(OffscreenRenderPass.lastPass, "no pass was begun")
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success, "the GPU never finished the pass")
        var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
        target.getBytes(&bytes, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
        return OffscreenRenderTests.Image(bytes: bytes)
    }
}

/// A renderer whose passes draw into `OffscreenRenderPass.target`.
@MainActor
private final class SwitchingRenderer: DefaultRenderer {
    override func makeRenderPass() -> RenderPass? {
        guard let pass = OffscreenRenderPass(renderCore: renderCore) else { return nil }
        let finished = DispatchSemaphore(value: 0)
        pass.addCompletedHandler { _ in finished.signal() }
        OffscreenRenderPass.lastPass = finished
        return pass
    }
}
