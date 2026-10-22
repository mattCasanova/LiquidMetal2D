import XCTest
@testable import LiquidMetal2D

/// Two bones: `arm` (rest rotation 0.5, rest position (1, 1)) and `hand` on its tip.
/// Two slots: `eye` (draw order 6, variants `default` and `closed`) and `sword` (draw order 2).
private func makeRig() -> SkeletonDefinition {
    SkeletonDefinition(
        bones: [
            Bone(name: "arm", parent: nil, length: 2,
                 rest: RigidTransform2D(position: Vec2(1, 1), rotation: 0.5)),
            Bone(name: "hand", parent: 0, length: 1,
                 rest: RigidTransform2D(position: Vec2(2, 0), rotation: 0)),
        ],
        slots: [
            Slot(name: "eye", bone: 0, drawOrder: 6, variants: ["default", "closed"]),
            Slot(name: "sword", bone: 1, drawOrder: 2),
        ])
}

private let eye = 0
private let sword = 1
private let closed = 1

/// A one-second clip with one slot track and no bone tracks.
private func makeSlotClip(_ track: SlotTrack, loops: Bool = false) -> AnimationClip {
    AnimationClip(name: "slots", duration: 1, loops: loops, tracks: [], slots: [track])
}

/// A clip that turns `arm` from 0 to 1 radian over one second.
private func makeTurnClip(loops: Bool = false, easing: EasingType = .linear) -> AnimationClip {
    AnimationClip(
        name: "turn", duration: 1, loops: loops,
        tracks: [BoneTrack(bone: "arm", rotation: [
            Keyframe(time: 0, value: 0, easing: easing),
            Keyframe(time: 1, value: 1),
        ])])
}

final class AnimationClipTests: XCTestCase {

    private let epsilon: Float = 0.0001
    private let rig = makeRig()

    private func pose(of clip: AnimationClip, at time: Float) throws -> Pose {
        var pose = Pose(restOf: rig)
        try clip.resolved(for: rig).sample(at: time, definition: rig, into: &pose)
        return pose
    }

    private func armRotation(_ clip: AnimationClip, at time: Float) throws -> Float {
        try pose(of: clip, at: time).local[0].rotation
    }

    // MARK: - Sampling

    func testLinearKeysInterpolate() throws {
        XCTAssertEqual(try armRotation(makeTurnClip(), at: 0.5), 0.5, accuracy: epsilon)
        XCTAssertEqual(try armRotation(makeTurnClip(), at: 0.25), 0.25, accuracy: epsilon)
    }

    func testOneShotClampsBeforeStartAndAfterEnd() throws {
        XCTAssertEqual(try armRotation(makeTurnClip(), at: -1), 0, accuracy: epsilon)
        XCTAssertEqual(try armRotation(makeTurnClip(), at: 2), 1, accuracy: epsilon)
    }

    func testLoopingClipWraps() throws {
        let clip = makeTurnClip(loops: true)

        XCTAssertEqual(try armRotation(clip, at: 1.25), try armRotation(clip, at: 0.25), accuracy: epsilon)
        XCTAssertEqual(try armRotation(clip, at: -0.25), try armRotation(clip, at: 0.75), accuracy: epsilon)
    }

    func testEasingShapesTheSegment() throws {
        // easeInQuad at u = 0.5 is 0.25 of the way.
        XCTAssertEqual(try armRotation(makeTurnClip(easing: .easeInQuad), at: 0.5), 0.25, accuracy: epsilon)
    }

    func testEasingOnTheLastKeyIsIgnored() throws {
        // Easing belongs to the segment a key starts; the last key starts none.
        let clip = AnimationClip(
            name: "turn", duration: 1, loops: false,
            tracks: [BoneTrack(bone: "arm", rotation: [
                Keyframe(time: 0, value: 0),
                Keyframe(time: 1, value: 1, easing: .easeInQuad),
            ])])

        XCTAssertEqual(try armRotation(clip, at: 0.5), 0.5, accuracy: epsilon)
    }

    func testSameTimeKeysJump() throws {
        let clip = AnimationClip(
            name: "snap", duration: 1, loops: false,
            tracks: [BoneTrack(bone: "arm", rotation: [
                Keyframe(time: 0, value: 0),
                Keyframe(time: 0.5, value: 0),
                Keyframe(time: 0.5, value: 2),
                Keyframe(time: 1, value: 2),
            ])])

        XCTAssertEqual(try armRotation(clip, at: 0.49), 0, accuracy: epsilon)
        XCTAssertEqual(try armRotation(clip, at: 0.5), 2, accuracy: epsilon)
    }

    func testSingleKeyHoldsItsValue() throws {
        let clip = AnimationClip(
            name: "hold", duration: 1, loops: false,
            tracks: [BoneTrack(bone: "arm", rotation: [Keyframe(time: 0.3, value: 1.2)])])

        XCTAssertEqual(try armRotation(clip, at: 0), 1.2, accuracy: epsilon)
        XCTAssertEqual(try armRotation(clip, at: 0.9), 1.2, accuracy: epsilon)
    }

    // MARK: - Channels

    func testUntrackedBoneStaysAtRestEvenIfThePoseHeldJunk() throws {
        var pose = Pose(restOf: rig)
        pose.local[1] = RigidTransform2D(position: Vec2(99, 99), rotation: 9)

        try makeTurnClip().resolved(for: rig).sample(at: 0.5, definition: rig, into: &pose)

        XCTAssertEqual(pose.local[1], rig.bones[1].rest)
    }

    func testRotationTrackLeavesPositionAtRest() throws {
        let armPosition = try pose(of: makeTurnClip(), at: 0.5).local[0].position

        XCTAssertEqual(armPosition, rig.bones[0].rest.position)
    }

    func testPositionTrackLeavesRotationAtRest() throws {
        let clip = AnimationClip(
            name: "slide", duration: 1, loops: false,
            tracks: [BoneTrack(bone: "arm", position: [
                Keyframe(time: 0, value: Vec2(0, 0)),
                Keyframe(time: 1, value: Vec2(4, -2)),
            ])])
        let arm = try pose(of: clip, at: 0.5).local[0]

        XCTAssertEqual(arm.position.x, 2, accuracy: epsilon)
        XCTAssertEqual(arm.position.y, -1, accuracy: epsilon)
        XCTAssertEqual(arm.rotation, rig.bones[0].rest.rotation, accuracy: epsilon)
    }

    // MARK: - Resolving

    func testUnknownBoneIsRejected() {
        let clip = AnimationClip(
            name: "wag", duration: 1, loops: true,
            tracks: [BoneTrack(bone: "tail", rotation: [Keyframe(time: 0, value: 0)])])

        XCTAssertThrowsError(try clip.resolved(for: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .unknownBone("tail"))
        }
    }

    func testUnsortedKeysAreRejected() {
        let clip = AnimationClip(
            name: "bad", duration: 1, loops: false,
            tracks: [BoneTrack(bone: "hand", rotation: [
                Keyframe(time: 0.8, value: 0),
                Keyframe(time: 0.2, value: 1),
            ])])

        XCTAssertThrowsError(try clip.resolved(for: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .keysNotSorted(bone: "hand"))
        }
    }

    func testZeroDurationIsRejected() {
        let clip = AnimationClip(name: "empty", duration: 0, loops: true, tracks: [])

        XCTAssertThrowsError(try clip.resolved(for: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .invalidDuration(clip: "empty"))
        }
    }

    func testResolvedClipKeepsNameDurationAndLooping() throws {
        let resolved = try makeTurnClip(loops: true).resolved(for: rig)

        XCTAssertEqual(resolved.name, "turn")
        XCTAssertEqual(resolved.duration, 1)
        XCTAssertTrue(resolved.loops)
    }

    // MARK: - Slot tracks: resolving

    func testVariantNamesResolveToTheSlotsVariantIndices() throws {
        let clip = makeSlotClip(SlotTrack(slot: "eye", variant: [
            StepKey(time: 0, value: "default"), StepKey(time: 0.5, value: "closed"),
        ]))

        let resolved = try clip.resolved(for: rig)

        XCTAssertEqual(resolved.slotCount, 2)
        XCTAssertEqual(resolved.slotTracks.map(\.slotIndex), [eye])
        XCTAssertEqual(resolved.slotTracks[0].variant, [StepKey(time: 0, value: 0), StepKey(time: 0.5, value: closed)])
    }

    func testUnknownSlotInATrackIsRejected() {
        let clip = makeSlotClip(SlotTrack(slot: "tail", visible: [StepKey(time: 0, value: false)]))

        XCTAssertThrowsError(try clip.resolved(for: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .unknownSlot("tail"))
        }
    }

    func testUnknownVariantIsRejectedByName() {
        let clip = makeSlotClip(SlotTrack(slot: "eye", variant: [StepKey(time: 0, value: "winking")]))

        XCTAssertThrowsError(try clip.resolved(for: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .unknownVariant(slot: "eye", variant: "winking"))
        }
    }

    func testUnsortedSlotKeysAreRejected() {
        let clip = makeSlotClip(SlotTrack(slot: "eye", visible: [
            StepKey(time: 0.8, value: false), StepKey(time: 0.2, value: true),
        ]))

        XCTAssertThrowsError(try clip.resolved(for: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .slotKeysNotSorted(slot: "eye"))
        }
    }

    func testTwoTracksForOneSlotAreRejected() {
        let clip = AnimationClip(name: "twice", duration: 1, loops: false, tracks: [], slots: [
            SlotTrack(slot: "eye", visible: [StepKey(time: 0, value: false)]),
            SlotTrack(slot: "eye", variant: [StepKey(time: 0, value: "closed")]),
        ])

        XCTAssertThrowsError(try clip.resolved(for: rig)) {
            XCTAssertEqual($0 as? SkeletonError, .duplicateSlotTrack(slot: "eye"))
        }
    }

    // MARK: - Slot tracks: sampling

    private func slot(_ index: Int, of clip: AnimationClip, at time: Float) throws -> SlotState {
        try pose(of: clip, at: time).slots[index]
    }

    func testAStepKeyHoldsUntilTheNextKey() throws {
        let clip = makeSlotClip(SlotTrack(slot: "eye", variant: [
            StepKey(time: 0.2, value: "closed"), StepKey(time: 0.6, value: "default"),
        ]))

        XCTAssertEqual(try slot(eye, of: clip, at: 0.2).variant, closed)
        XCTAssertEqual(try slot(eye, of: clip, at: 0.5).variant, closed)
        XCTAssertEqual(try slot(eye, of: clip, at: 0.6).variant, 0)
        XCTAssertEqual(try slot(eye, of: clip, at: 1).variant, 0)
    }

    func testBeforeTheFirstKeyTheRigDefaultShowsAndApplyLeavesThePoseAlone() throws {
        let clip = makeSlotClip(SlotTrack(slot: "eye", drawOrder: [StepKey(time: 0.5, value: 9)]))
        let resolved = try clip.resolved(for: rig)

        XCTAssertEqual(try slot(eye, of: clip, at: 0.1).drawOrder, 6, "sample: the rig's draw order")

        var pose = Pose(restOf: rig)
        pose.slots[eye].drawOrder = 42  // what a layer below might say
        resolved.apply(at: 0.1, onto: &pose)
        XCTAssertEqual(pose.slots[eye].drawOrder, 42, "apply: unclaimed before the first key")
        resolved.apply(at: 0.5, onto: &pose)
        XCTAssertEqual(pose.slots[eye].drawOrder, 9)
    }

    func testTheLaterOfTwoSameTimeSlotKeysWins() throws {
        let closeThenOpen = makeSlotClip(SlotTrack(slot: "eye", variant: [
            StepKey(time: 0.5, value: "closed"), StepKey(time: 0.5, value: "default"),
        ]))
        let openThenClose = makeSlotClip(SlotTrack(slot: "eye", variant: [
            StepKey(time: 0.5, value: "default"), StepKey(time: 0.5, value: "closed"),
        ]))

        XCTAssertEqual(try slot(eye, of: closeThenOpen, at: 0.5).variant, 0)
        XCTAssertEqual(try slot(eye, of: openThenClose, at: 0.5).variant, closed)
    }

    func testLoopingSlotTrackWraps() throws {
        let blink = makeSlotClip(SlotTrack(slot: "eye", visible: [
            StepKey(time: 0, value: true), StepKey(time: 0.9, value: false),
        ]), loops: true)

        XCTAssertFalse(try slot(eye, of: blink, at: 0.95).visible)
        XCTAssertTrue(try slot(eye, of: blink, at: 1.05).visible, "just past the seam the key at 0 wins")
        XCTAssertTrue(try slot(eye, of: blink, at: -0.25).visible, "a negative time is the tail: 0.75")
        XCTAssertFalse(try slot(eye, of: blink, at: -0.05).visible, "0.95")
        XCTAssertFalse(try slot(eye, of: blink, at: 1.95).visible)
    }

    func testALoopingTrackWhoseFirstKeyIsAfterZeroShowsTheDefaultEveryLap() throws {
        let clip = makeSlotClip(SlotTrack(slot: "eye", variant: [StepKey(time: 0.3, value: "closed")]), loops: true)

        XCTAssertEqual(try slot(eye, of: clip, at: 0.1).variant, 0)
        XCTAssertEqual(try slot(eye, of: clip, at: 0.4).variant, closed)
        XCTAssertEqual(try slot(eye, of: clip, at: 1.1).variant, 0, "not a latch: open again on the next lap")
        XCTAssertEqual(try slot(eye, of: clip, at: 1.4).variant, closed)
    }

    func testAKeyAtDurationShowsOnlyWhenAOneShotClampsToItsEnd() throws {
        let track = SlotTrack(slot: "sword", visible: [StepKey(time: 1, value: false)])
        let oneShot = makeSlotClip(track)
        let loop = makeSlotClip(track, loops: true)

        XCTAssertTrue(try slot(sword, of: oneShot, at: 0.99).visible)
        XCTAssertFalse(try slot(sword, of: oneShot, at: 1).visible)
        XCTAssertFalse(try slot(sword, of: oneShot, at: 5).visible, "clamped to the end")
        XCTAssertTrue(try slot(sword, of: loop, at: 1).visible, "a loop wraps duration to 0")
        XCTAssertTrue(try slot(sword, of: loop, at: 2).visible)
    }

    func testVisibleAndDrawOrderChannelsStepFromTheRigDefaults() throws {
        let clip = makeSlotClip(SlotTrack(
            slot: "sword", visible: [StepKey(time: 0.3, value: false)], drawOrder: [StepKey(time: 0.3, value: 9)]))

        let before = try slot(sword, of: clip, at: 0.2)
        XCTAssertTrue(before.visible)
        XCTAssertEqual(before.drawOrder, 2, "the slot's rig order, not 0")
        let after = try slot(sword, of: clip, at: 0.3)
        XCTAssertFalse(after.visible)
        XCTAssertEqual(after.drawOrder, 9)
    }

    func testApplyOntoADirtyPoseLeavesUnkeyedSlotChannelsAlone() throws {
        let clip = makeSlotClip(SlotTrack(slot: "eye", variant: [StepKey(time: 0, value: "default")]))
        var pose = Pose(restOf: rig)
        pose.slots[eye] = SlotState(variant: closed, visible: false, drawOrder: 42)
        pose.slots[sword] = SlotState(variant: 0, visible: false, drawOrder: 7)

        try clip.resolved(for: rig).apply(at: 0.5, onto: &pose)

        XCTAssertEqual(pose.slots[eye], SlotState(variant: 0, visible: false, drawOrder: 42))
        XCTAssertEqual(pose.slots[sword], SlotState(variant: 0, visible: false, drawOrder: 7))
    }

    func testSampleResetsSlotsTheClipDoesNotKey() throws {
        var pose = Pose(restOf: rig)
        pose.slots[sword] = SlotState(variant: 0, visible: false, drawOrder: 7)

        try makeTurnClip().resolved(for: rig).sample(at: 0.5, definition: rig, into: &pose)

        XCTAssertEqual(pose.slots[sword], SlotState(variant: 0, visible: true, drawOrder: 2))
    }
}
