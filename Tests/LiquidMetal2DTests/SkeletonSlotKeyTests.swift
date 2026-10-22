import XCTest
@testable import LiquidMetal2D

/// A clip's slot keys through the component: variant images, keyed
/// visibility beside the caller's flag, keyed draw order, and a placed pose.
///
/// The rig is one bone of length 2 with two slots: `arm` (variants `default`
/// and `lit`) and `badge` (draw order 6, variants `default` and `gold`).
private func makeVariantRig() -> SkeletonDefinition {
    SkeletonDefinition(
        bones: [Bone(name: "arm", parent: nil, length: 2, rest: RigidTransform2D())],
        slots: [
            Slot(name: "arm", bone: 0, variants: ["default", "lit"]),
            Slot(name: "badge", bone: 0, drawOrder: 6, variants: ["default", "gold"]),
        ])
}

/// `arm` as a 16 × 8 box from the bone's origin, white by default and texture `red` when lit; no `badge`.
private func makeVariantSkin() -> Skin {
    Skin(name: "variants", parts: ["arm": SkinPart(
        size: Vec2(16, 8), offset: Vec2(8, 4),
        images: ["default": SkinImage(), "lit": SkinImage(textureName: "red")])])
}

private let arm = 0
private let badge = 1
private let lit = 1

private func makeRoot(at position: Vec2 = Vec2(10, 5)) -> GameObj {
    let root = GameObj()
    root.position = position
    return root
}

private func makeSkeleton(
    parent: GameObj, definition: SkeletonDefinition = makeVariantRig(), skin: Skin = makeVariantSkin(),
    defaultTextureID: Int = 0, textureIDs: [String: Int] = ["red": 2]
) throws -> SkeletonComponent {
    try SkeletonComponent(parent: parent, definition: definition, skin: skin,
                          defaultTextureID: defaultTextureID, textureIDs: textureIDs)
}

/// A one-second looping clip with one slot track.
private func makeSlotClip(_ track: SlotTrack, in rig: SkeletonDefinition) throws -> ResolvedClip {
    try AnimationClip(name: "slots", duration: 1, loops: true, tracks: [], slots: [track]).resolved(for: rig)
}

final class SkeletonSlotKeyTests: XCTestCase {

    private let epsilon: Float = 0.0001

    private func textureID(of skeleton: SkeletonComponent, slot: Int) -> Int? {
        skeleton.parts[slot].get(AlphaBlendComponent.self)?.textureID
    }

    /// Through the real shader: the clip's variant key picks the texture the part draws.
    @MainActor
    func testKeyedVariantChangesTheTextureAPartDraws() throws {
        let renderCore = try ShaderTestSupport.makeRenderCore()
        let shader = AlphaBlendShader(renderCore: renderCore, maxObjects: 4)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        let texture = try XCTUnwrap(renderCore.device.makeTexture(descriptor: descriptor))
        var bgra: [UInt8] = [0, 0, 255, 255]
        texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &bgra, bytesPerRow: 4)
        let red = renderCore.textureManager.addTexture(texture)
        let rig = makeVariantRig()
        let root = makeRoot(at: Vec2(0, 0))
        let skeleton = try makeSkeleton(
            parent: root, definition: rig, skin: makeVariantSkin(),
            defaultTextureID: renderCore.textureManager.defaultTextureId, textureIDs: ["red": red])
        let light = try makeSlotClip(SlotTrack(slot: "arm", variant: [StepKey(time: 0.5, value: "lit")]), in: rig)

        skeleton.animator.play(light)
        skeleton.update(dt: 0)
        let before = try OffscreenRenderTests.render(shader, objects: skeleton.parts, renderCore: renderCore)
        XCTAssertEqual(before.pixel(at: Vec2(8.5, 4.5)), SIMD4<UInt8>(255, 255, 255, 255))

        skeleton.update(dt: 0.5)
        let after = try OffscreenRenderTests.render(shader, objects: skeleton.parts, renderCore: renderCore)
        XCTAssertEqual(after.pixel(at: Vec2(8.5, 4.5)), SIMD4<UInt8>(255, 0, 0, 255))
    }

    func testKeyedVariantTheSkinHasNoImageForDrawsDefault() throws {
        let rig = makeVariantRig()
        let root = makeRoot()
        let plain = Skin(name: "plain", parts: [
            "arm": SkinPart(size: Vec2(2, 0.5), offset: Vec2(1, 0), textureName: "a")])
        let skeleton = try makeSkeleton(parent: root, definition: rig, skin: plain, textureIDs: ["a": 1])

        let light = try makeSlotClip(SlotTrack(slot: "arm", variant: [StepKey(time: 0, value: "lit")]), in: rig)
        skeleton.animator.play(light)
        skeleton.update(dt: 0)

        XCTAssertEqual(skeleton.animator.pose.slots[arm].variant, lit)
        XCTAssertEqual(textureID(of: skeleton, slot: arm), 1)
    }

    func testKeyedVisibleFalseDeactivatesThePart() throws {
        let rig = makeVariantRig()
        let root = makeRoot()
        let skeleton = try makeSkeleton(parent: root, definition: rig, skin: makeVariantSkin(), textureIDs: ["red": 2])
        let hide = try makeSlotClip(SlotTrack(slot: "arm", visible: [
            StepKey(time: 0, value: false), StepKey(time: 0.5, value: true),
        ]), in: rig)

        skeleton.animator.play(hide)
        skeleton.update(dt: 0)
        XCTAssertFalse(skeleton.parts[arm].isActive)
        XCTAssertTrue(skeleton.isVisible(slot: arm), "the caller's flag is untouched")

        skeleton.update(dt: 0.5)
        XCTAssertTrue(skeleton.parts[arm].isActive)
    }

    func testKeyedDrawOrderMovesZAndAnUnkeyedSlotKeepsItsRigOrder() throws {
        let root = makeRoot()
        root.zOrder = 1
        let rig = makeVariantRig()
        var skin = makeVariantSkin()
        skin.parts["badge"] = SkinPart(size: Vec2(1, 1), offset: Vec2(), images: ["default": SkinImage()])
        let skeleton = try makeSkeleton(parent: root, definition: rig, skin: skin, textureIDs: ["red": 2])
        let step = SkeletonComponent.zStep

        let raise = try makeSlotClip(SlotTrack(slot: "arm", drawOrder: [StepKey(time: 0, value: 9)]), in: rig)
        skeleton.animator.play(raise)
        skeleton.update(dt: 0)

        XCTAssertEqual(skeleton.parts[arm].zOrder, 1 + 9 * step, accuracy: epsilon)
        XCTAssertEqual(skeleton.parts[badge].zOrder, 1 + 6 * step, accuracy: epsilon)
    }

    func testASlotTheSkinOmitsStaysInactiveWhileThePoseRecordsTheVariant() throws {
        let rig = makeVariantRig()
        let root = makeRoot()
        let skeleton = try makeSkeleton(parent: root, definition: rig, skin: makeVariantSkin(), textureIDs: ["red": 2])

        let gild = try makeSlotClip(SlotTrack(slot: "badge", variant: [StepKey(time: 0, value: "gold")]), in: rig)
        skeleton.animator.play(gild)
        skeleton.update(dt: 0)

        XCTAssertFalse(skeleton.parts[badge].isActive)
        XCTAssertEqual(skeleton.animator.pose.slots[badge].variant, 1)
    }

    /// A part draws only when the clip, the caller and the root all say so.
    func testPartDrawsOnlyWhenTheClipTheCallerAndTheRootAgree() throws {
        let root = makeRoot()
        let rig = makeVariantRig()
        let skeleton = try makeSkeleton(parent: root, definition: rig, skin: makeVariantSkin(), textureIDs: ["red": 2])
        let hidden = try makeSlotClip(SlotTrack(slot: "arm", visible: [StepKey(time: 0, value: false)]), in: rig)
        let shown = try makeSlotClip(SlotTrack(slot: "arm", visible: [StepKey(time: 0, value: true)]), in: rig)

        skeleton.setVisible(true, slot: arm)
        skeleton.animator.play(hidden)
        skeleton.update(dt: 0)
        XCTAssertFalse(skeleton.parts[arm].isActive, "keyed hidden, caller visible")

        skeleton.animator.play(shown)
        skeleton.update(dt: 0)
        XCTAssertTrue(skeleton.parts[arm].isActive, "keyed visible, caller visible")

        skeleton.setVisible(false, slot: arm)
        XCTAssertFalse(skeleton.parts[arm].isActive, "keyed visible, caller hidden")
        skeleton.update(dt: 0)
        XCTAssertFalse(skeleton.parts[arm].isActive)

        skeleton.setVisible(true, slot: arm)
        root.isActive = false
        skeleton.update(dt: 0)
        XCTAssertFalse(skeleton.parts[arm].isActive, "both flags true, root inactive")
    }

    /// A tool's pose carries slot state too; the parts show it at once, and
    /// the stored state (not the animator's pose) is what later calls read.
    func testPlacePoseShowsItsSlotsWithoutAnUpdate() throws {
        let root = makeRoot()
        let rig = makeVariantRig()
        let skeleton = try makeSkeleton(parent: root, definition: rig, skin: makeVariantSkin(), textureIDs: ["red": 2])
        let step = SkeletonComponent.zStep
        var pose = Pose(restOf: rig)
        pose.slots[arm] = SlotState(variant: lit, visible: true, drawOrder: 9)

        skeleton.place(pose: pose)
        XCTAssertEqual(textureID(of: skeleton, slot: arm), 2)
        XCTAssertEqual(skeleton.parts[arm].zOrder, root.zOrder + 9 * step, accuracy: epsilon)
        XCTAssertTrue(skeleton.parts[arm].isActive)

        pose.slots[arm].visible = false
        skeleton.place(pose: pose)
        XCTAssertFalse(skeleton.parts[arm].isActive)
        skeleton.setVisible(true, slot: arm)
        XCTAssertFalse(skeleton.parts[arm].isActive, "setVisible reads the placed state, not the animator's")

        skeleton.update(dt: 0)
        XCTAssertEqual(textureID(of: skeleton, slot: arm), 0, "back at rest: nothing is playing")
        XCTAssertEqual(skeleton.parts[arm].zOrder, root.zOrder, accuracy: epsilon)
        XCTAssertTrue(skeleton.parts[arm].isActive)
    }
}
