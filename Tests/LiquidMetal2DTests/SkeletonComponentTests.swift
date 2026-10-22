import XCTest
@testable import LiquidMetal2D

private let degree = GameMath.pi / 180

/// One bone of length 2 with an `arm` slot on it.
private func makeOneBoneRig(restRotation: Float = 0, drawOrder: Int = 0) -> SkeletonDefinition {
    SkeletonDefinition(
        bones: [Bone(name: "arm", parent: nil, length: 2, rest: RigidTransform2D(rotation: restRotation))],
        slots: [Slot(name: "arm", bone: 0, drawOrder: drawOrder)])
}

/// A 2 × 0.5 box centred halfway along the arm.
private func makeSkin(textureName: String? = nil, size: Vec2 = Vec2(2, 0.5), offset: Vec2 = Vec2(1, 0)) -> Skin {
    Skin(name: "plain", parts: ["arm": SkinPart(size: size, offset: offset, textureName: textureName)])
}

private func makeRoot(at position: Vec2 = Vec2(10, 5), rotation: Float = 0) -> GameObj {
    let root = GameObj()
    root.position = position
    root.rotation = rotation
    return root
}

private func makeSkeleton(
    parent: GameObj, definition: SkeletonDefinition = makeOneBoneRig(), skin: Skin = makeSkin(),
    defaultTextureID: Int = 0, textureIDs: [String: Int] = [:]
) throws -> SkeletonComponent {
    try SkeletonComponent(parent: parent, definition: definition, skin: skin,
                          defaultTextureID: defaultTextureID, textureIDs: textureIDs)
}

/// The four corners of a part as the shader draws it: scale, then rotate, then move.
private func corners(of part: GameObj) -> [Vec2] {
    [Vec2(-1, -1), Vec2(1, -1), Vec2(1, 1), Vec2(-1, 1)].map { unit in
        part.position + Vec2(unit.x * part.scale.x / 2, unit.y * part.scale.y / 2).rotated(by: part.rotation)
    }
}

final class SkeletonComponentTests: XCTestCase {

    private let epsilon: Float = 0.0001

    private func assertEqual(_ lhs: Vec2, _ rhs: Vec2, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs.x, rhs.x, accuracy: epsilon, "x", file: file, line: line)
        XCTAssertEqual(lhs.y, rhs.y, accuracy: epsilon, "y", file: file, line: line)
    }

    // MARK: - Placement

    func testPartSitsHalfwayAlongItsBone() throws {
        let root = makeRoot()
        let skeleton = try makeSkeleton(parent: root)
        let part = skeleton.parts[0]

        assertEqual(part.position, Vec2(11, 5))
        XCTAssertEqual(part.rotation, 0, accuracy: epsilon)
        assertEqual(part.scale, Vec2(2, 0.5))
    }

    func testScaleAndRootRotationMoveThePart() throws {
        let root = makeRoot(rotation: 90 * degree)
        let skeleton = try makeSkeleton(parent: root)
        skeleton.scale = 2
        skeleton.update(dt: 0)
        let part = skeleton.parts[0]

        assertEqual(part.position, Vec2(10, 7))
        XCTAssertEqual(part.rotation, 90 * degree, accuracy: epsilon)
        assertEqual(part.scale, Vec2(4, 1))
    }

    func testFlipMirrorsEveryCornerAboutTheRoot() throws {
        let root = makeRoot()
        let skeleton = try makeSkeleton(parent: root, definition: makeOneBoneRig(restRotation: 30 * degree))
        let unflipped = corners(of: skeleton.parts[0])

        skeleton.flipX = true
        skeleton.update(dt: 0)
        let flipped = corners(of: skeleton.parts[0])

        let mirrored = unflipped.map { Vec2(2 * root.position.x - $0.x, $0.y) }
        for corner in flipped {
            XCTAssertTrue(mirrored.contains { simd_distance($0, corner) < epsilon }, "\(corner) not in \(mirrored)")
        }
        for corner in mirrored {
            XCTAssertTrue(flipped.contains { simd_distance($0, corner) < epsilon }, "\(corner) not in \(flipped)")
        }
    }

    func testDrawOrderStepsZAndPartsFollowTheRootsActiveFlag() throws {
        let root = makeRoot()
        root.zOrder = 1
        let skeleton = try makeSkeleton(parent: root, definition: makeOneBoneRig(drawOrder: 3))

        XCTAssertEqual(skeleton.parts[0].zOrder, 1 + 3 * SkeletonComponent.zStep, accuracy: epsilon)
        XCTAssertTrue(skeleton.parts[0].isActive)

        root.isActive = false
        skeleton.update(dt: 0)
        XCTAssertFalse(skeleton.parts[0].isActive)
    }

    func testUpdateDrivesThePartsFromTheAnimation() throws {
        let root = makeRoot()
        let rig = makeOneBoneRig()
        let skeleton = try makeSkeleton(parent: root, definition: rig)
        let raise = try AnimationClip(
            name: "raise", duration: 1, loops: true,
            tracks: [BoneTrack(bone: "arm", rotation: [Keyframe(time: 0, value: 90 * degree)])]
        ).resolved(for: rig)

        skeleton.animator.play(raise)
        skeleton.update(dt: 0)

        assertEqual(skeleton.parts[0].position, Vec2(10, 6))
        XCTAssertEqual(skeleton.parts[0].rotation, 90 * degree, accuracy: epsilon)
    }

    /// A tool hands the component a pose it sampled itself; the parts follow
    /// it at once, and the next update goes back to the animator.
    func testPlacePoseBypassesTheAnimator() throws {
        let root = makeRoot()
        let rig = makeOneBoneRig()
        let skeleton = try makeSkeleton(parent: root, definition: rig)
        var pose = Pose(restOf: rig)
        pose.local[0].rotation = 90 * degree

        skeleton.place(pose: pose)

        assertEqual(skeleton.parts[0].position, Vec2(10, 6))
        XCTAssertEqual(skeleton.parts[0].rotation, 90 * degree, accuracy: epsilon)
        XCTAssertEqual(skeleton.worldTransform(ofBone: 0).rotation, 90 * degree, accuracy: epsilon)

        skeleton.update(dt: 0)
        assertEqual(skeleton.parts[0].position, Vec2(11, 5))  // back at rest: nothing is playing
    }

    func testWorldTransformOfBoneGivesTheTip() throws {
        let root = makeRoot()
        let rig = SkeletonDefinition(
            bones: [
                Bone(name: "upper", parent: nil, length: 2, rest: RigidTransform2D(rotation: 90 * degree)),
                Bone(name: "lower", parent: 0, length: 1,
                     rest: RigidTransform2D(position: Vec2(2, 0), rotation: -90 * degree)),
            ])
        let skeleton = try makeSkeleton(parent: root, definition: rig, skin: Skin(name: "none", parts: [:]))
        skeleton.scale = 2
        skeleton.update(dt: 0)

        // Up 4 from the root to the elbow, then 2 to the right.
        let tip = skeleton.worldTransform(ofBone: 1).apply(to: Vec2(1 * skeleton.scale, 0))
        assertEqual(tip, Vec2(12, 9))

        skeleton.flipX = true
        let flippedTip = skeleton.worldTransform(ofBone: 1).apply(to: Vec2(1 * skeleton.scale, 0))
        assertEqual(flippedTip, Vec2(8, 9))
    }

    // MARK: - Visibility

    func testHiddenPartStopsDrawingButKeepsFollowingItsBone() throws {
        let root = makeRoot()
        let rig = makeOneBoneRig()
        let skeleton = try makeSkeleton(parent: root, definition: rig)
        let raise = try AnimationClip(
            name: "raise", duration: 1, loops: true,
            tracks: [BoneTrack(bone: "arm", rotation: [Keyframe(time: 0, value: 90 * degree)])]
        ).resolved(for: rig)

        try skeleton.setVisible(false, slot: "arm")
        XCTAssertFalse(skeleton.parts[0].isActive)
        XCTAssertFalse(skeleton.isVisible(slot: 0))

        skeleton.animator.play(raise)
        skeleton.update(dt: 0)
        XCTAssertFalse(skeleton.parts[0].isActive)
        assertEqual(skeleton.parts[0].position, Vec2(10, 6))

        try skeleton.setVisible(true, slot: "arm")
        XCTAssertTrue(skeleton.parts[0].isActive)
    }

    func testVisiblePartStillHidesWithAnInactiveRoot() throws {
        let root = makeRoot()
        let skeleton = try makeSkeleton(parent: root)
        root.isActive = false

        skeleton.setVisible(true, slot: 0)

        XCTAssertFalse(skeleton.parts[0].isActive)
    }

    func testUnknownSlotNameThrows() throws {
        let skeleton = try makeSkeleton(parent: makeRoot())

        XCTAssertThrowsError(try skeleton.setVisible(false, slot: "shield")) {
            XCTAssertEqual($0 as? SkeletonError, .unknownSlot("shield"))
        }
    }

    func testDuplicateSlotNamesAreRejected() {
        var rig = makeOneBoneRig()
        rig.slots.append(rig.slots[0])

        XCTAssertThrowsError(try makeSkeleton(parent: makeRoot(), definition: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .duplicateSlotName("arm"))
        }
    }

    // MARK: - Skins

    func testTextureNamesResolveAndNilUsesTheDefault() throws {
        let root = makeRoot()
        let named = try makeSkeleton(parent: root, skin: makeSkin(textureName: "sword"),
                                     defaultTextureID: 3, textureIDs: ["sword": 7])
        let plain = try makeSkeleton(parent: root, defaultTextureID: 3)

        XCTAssertEqual(named.parts[0].get(AlphaBlendComponent.self)?.textureID, 7)
        XCTAssertEqual(plain.parts[0].get(AlphaBlendComponent.self)?.textureID, 3)
    }

    func testMissingTextureThrows() {
        XCTAssertThrowsError(try makeSkeleton(parent: makeRoot(), skin: makeSkin(textureName: "sword"))) {
            XCTAssertEqual($0 as? SkeletonError, .unknownTexture("sword"))
        }
    }

    func testInvalidRigThrows() {
        XCTAssertThrowsError(try makeSkeleton(parent: makeRoot(), definition: SkeletonDefinition(bones: []))) {
            XCTAssertEqual($0 as? SkeletonError, .noBones)
        }
    }

    func testSkinThatDoesNotFitTheRigThrows() {
        let skin = Skin(name: "hat", parts: ["hat": SkinPart(size: Vec2(1, 1), offset: Vec2())])

        XCTAssertThrowsError(try makeSkeleton(parent: makeRoot(), skin: skin)) {
            XCTAssertEqual($0 as? SkeletonError, .unknownSlot("hat"))
        }
    }

    func testPartsCarryTheSkinsTintAndRegion() throws {
        var skin = makeSkin()
        skin.parts["arm"]?.tint = Vec4(1, 0, 0, 1)
        skin.parts["arm"]?.images["default"]?.region = Vec4(0.5, 0.5, 0.25, 0)
        let skeleton = try makeSkeleton(parent: makeRoot(), skin: skin)
        let component = try XCTUnwrap(skeleton.parts[0].get(AlphaBlendComponent.self))

        XCTAssertEqual(component.tintColor, Vec4(1, 0, 0, 1))
        XCTAssertEqual(component.texTrans, Vec4(0.5, 0.5, 0.25, 0))
    }

    /// Another skin: new texture and size at once; a slot it leaves out stops
    /// drawing; the first skin brings it back.
    func testUseSkinSwapsPartsAndDropsSlotsTheSkinLeavesOut() throws {
        let root = makeRoot()
        let first = makeSkin(textureName: "a")
        let second = makeSkin(textureName: "b", size: Vec2(4, 1), offset: Vec2(2, 0))
        let bare = Skin(name: "bare", parts: [:])
        let skeleton = try makeSkeleton(parent: root, skin: first, textureIDs: ["a": 1, "b": 2])

        try skeleton.use(skin: second)
        XCTAssertEqual(skeleton.skin, second)
        XCTAssertEqual(skeleton.parts[0].get(AlphaBlendComponent.self)?.textureID, 2)
        assertEqual(skeleton.parts[0].scale, Vec2(4, 1))
        assertEqual(skeleton.parts[0].position, Vec2(12, 5))

        try skeleton.use(skin: bare)
        XCTAssertFalse(skeleton.parts[0].isActive)
        skeleton.update(dt: 0)
        XCTAssertFalse(skeleton.parts[0].isActive, "a left-out slot stays off through updates")

        try skeleton.use(skin: first)
        XCTAssertTrue(skeleton.parts[0].isActive)
        XCTAssertEqual(skeleton.parts[0].get(AlphaBlendComponent.self)?.textureID, 1)
        assertEqual(skeleton.parts[0].scale, Vec2(2, 0.5))
    }

    func testUseSkinWithAMissingTextureThrowsAndChangesNothing() throws {
        let first = makeSkin(textureName: "a")
        let skeleton = try makeSkeleton(parent: makeRoot(), skin: first, textureIDs: ["a": 1])

        XCTAssertThrowsError(try skeleton.use(skin: makeSkin(textureName: "missing", size: Vec2(9, 9)))) {
            XCTAssertEqual($0 as? SkeletonError, .unknownTexture("missing"))
        }

        XCTAssertEqual(skeleton.skin, first)
        XCTAssertEqual(skeleton.parts[0].get(AlphaBlendComponent.self)?.textureID, 1)
        assertEqual(skeleton.parts[0].scale, Vec2(2, 0.5))
    }

    /// A variant with no image of its own shows the part's `default` image.
    func testVariantWithoutAnImageFallsBackToDefault() throws {
        var rig = makeOneBoneRig()
        rig.slots[0].variants = ["default", "closed"]
        let skin = makeSkin(textureName: "a")

        XCTAssertNoThrow(try makeSkeleton(parent: makeRoot(), definition: rig, skin: skin, textureIDs: ["a": 1]))
    }

    /// Through the real shader: a 16 × 8 part at offset (8, 4) on a bone at
    /// the origin covers x 0…16, y 0…8; the next skin's 8 × 4 part covers half that.
    @MainActor
    func testPartDrawsAtTheSkinsSizeAndOffset() throws {
        let renderCore = try ShaderTestSupport.makeRenderCore()
        let shader = AlphaBlendShader(renderCore: renderCore, maxObjects: 4)
        let root = makeRoot(at: Vec2(0, 0))
        let skeleton = try makeSkeleton(
            parent: root, skin: makeSkin(size: Vec2(16, 8), offset: Vec2(8, 4)),
            defaultTextureID: renderCore.textureManager.defaultTextureId)
        let white = SIMD4<UInt8>(255, 255, 255, 255)
        let clear = SIMD4<UInt8>(0, 0, 0, 0)

        let big = try OffscreenRenderTests.render(shader, objects: skeleton.parts, renderCore: renderCore)
        XCTAssertEqual(big.pixel(at: Vec2(0.5, 0.5)), white)
        XCTAssertEqual(big.pixel(at: Vec2(15.5, 7.5)), white)
        XCTAssertEqual(big.pixel(at: Vec2(16.5, 4.5)), clear)
        XCTAssertEqual(big.pixel(at: Vec2(8.5, 8.5)), clear)
        XCTAssertEqual(big.pixel(at: Vec2(-0.5, 4.5)), clear)

        try skeleton.use(skin: makeSkin(size: Vec2(8, 4), offset: Vec2(4, 2)))
        let small = try OffscreenRenderTests.render(shader, objects: skeleton.parts, renderCore: renderCore)
        XCTAssertEqual(small.pixel(at: Vec2(7.5, 3.5)), white)
        XCTAssertEqual(small.pixel(at: Vec2(8.5, 2.5)), clear)
        XCTAssertEqual(small.pixel(at: Vec2(4.5, 4.5)), clear)
    }
}
