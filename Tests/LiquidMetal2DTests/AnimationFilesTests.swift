import XCTest
@testable import LiquidMetal2D

/// Rig, skin and clip files: round trips, hand-written JSON5, fields left out,
/// the exact key names (a file written today must still load after any
/// refactor), and the version 1 rig migration.
final class AnimationFilesTests: XCTestCase {

    private func data(_ text: String) -> Data { Data(text.utf8) }

    private func makeRig() -> SkeletonDefinition {
        SkeletonDefinition(
            bones: [
                Bone(name: "hips", parent: nil, length: 0, rest: RigidTransform2D()),
                Bone(name: "spine", parent: 0, length: 3, rest: RigidTransform2D(rotation: 1.5707964)),
                Bone(name: "arm", parent: 1, length: 1.6,
                     rest: RigidTransform2D(position: Vec2(2.7, 0), rotation: 3.1415927))
            ],
            slots: [
                Slot(name: "torso", bone: 1),
                Slot(name: "arm", bone: 2, drawOrder: 3, variants: ["default", "raised"])
            ])
    }

    private func makeSkin() -> Skin {
        Skin(name: "default", parts: [
            "torso": SkinPart(size: Vec2(3, 0.5), offset: Vec2(1.5, 0)),
            "arm": SkinPart(size: Vec2(1.6, 0.4), offset: Vec2(0.8, 0), rotation: 0.1, tint: Vec4(0.2, 0.4, 0.6, 1),
                            images: ["default": SkinImage(textureName: "limbs", region: Vec4(0.5, 0.5, 0, 0.5)),
                                     "raised": SkinImage(textureName: "limbs", region: Vec4(0.5, 0.5, 0.5, 0.5))])
        ])
    }

    private func makeClip() -> AnimationClip {
        AnimationClip(
            name: "wave", duration: 1.2, loops: true,
            tracks: [
                BoneTrack(bone: "arm", rotation: [Keyframe(time: 0, value: 3.1, easing: .easeInOutSine),
                                                  Keyframe(time: 0.6, value: 2.2)]),
                BoneTrack(bone: "hips", position: [Keyframe(time: 0, value: Vec2(0, 0)),
                                                   Keyframe(time: 1.2, value: Vec2(0, 0.3), easing: .easeOutBack)])
            ],
            slots: [
                SlotTrack(slot: "arm",
                          variant: [StepKey(time: 0, value: "default"), StepKey(time: 0.6, value: "raised")],
                          visible: [StepKey(time: 0.3, value: false)],
                          drawOrder: [StepKey(time: 0, value: 4)]),
                SlotTrack(slot: "torso", visible: [StepKey(time: 1, value: false)])  // two channels left out
            ],
            events: [AnimationEvent(time: 0.6, name: "peak")])
    }

    /// A rig in the version 1 shape: `attachments` carrying the image fields, no `version`.
    private let rigV1 = """
        {
          "attachments" : [
            { "bone" : 1, "drawOrder" : 0, "name" : "torso", "offset" : [ 1.5, 0 ], "region" : [ 1, 1, 0, 0 ],
              "rotation" : 0, "size" : [ 3, 0.5 ], "tint" : [ 1, 1, 1, 1 ] },
            { "bone" : 2, "drawOrder" : 3, "name" : "arm", "offset" : [ 0.8, 0 ], "region" : [ 0.5, 0.5, 0, 0.5 ],
              "rotation" : 0.1, "size" : [ 1.6, 0.4 ], "textureName" : "limbs", "tint" : [ 0.2, 0.4, 0.6, 1 ] }
          ],
          "bones" : [
            { "length" : 0, "name" : "hips", "rest" : { "position" : [ 0, 0 ], "rotation" : 0 } },
            { "length" : 3, "name" : "spine", "parent" : 0,
              "rest" : { "position" : [ 0, 0 ], "rotation" : 1.5707964 } },
            { "length" : 1.6, "name" : "arm", "parent" : 1,
              "rest" : { "position" : [ 2.7, 0 ], "rotation" : 3.1415927 } }
          ]
        }
        """

    // MARK: - Round trip

    func testRigSkinAndClipRoundTrip() throws {
        XCTAssertEqual(try AnimationFiles.rig(from: AnimationFiles.data(for: makeRig())), makeRig())
        XCTAssertEqual(try AnimationFiles.skin(from: AnimationFiles.data(for: makeSkin())), makeSkin())
        XCTAssertEqual(try AnimationFiles.clip(from: AnimationFiles.data(for: makeClip())), makeClip())
    }

    /// Written files spell out defaults too, and sort their keys so they diff cleanly.
    func testWritingListsEveryFieldInKeyOrder() throws {
        let text = String(decoding: try AnimationFiles.data(for: makeRig()), as: UTF8.self)

        for key in ["\"version\" : 2", "\"drawOrder\"", "\"variants\"", "\"rotation\"", "\"position\""] {
            XCTAssertTrue(text.contains(key), "missing \(key)")
        }
        let bones = try XCTUnwrap(text.range(of: "\"bones\""))
        let slots = try XCTUnwrap(text.range(of: "\"slots\""))
        XCTAssertLessThan(bones.lowerBound, slots.lowerBound, "keys are sorted")
        XCTAssertTrue(text.contains("\n"), "pretty-printed")
    }

    /// A clip is always written as version 2, with its slot tracks, even one that has none.
    func testAWrittenClipCarriesTheVersionAndItsSlotTracks() throws {
        let text = String(decoding: try AnimationFiles.data(for: makeClip()), as: UTF8.self)
        for key in ["\"version\" : 2", "\"slots\"", "\"slot\"", "\"variant\"", "\"visible\"", "\"drawOrder\""] {
            XCTAssertTrue(text.contains(key), "missing \(key)")
        }
        let slots = try XCTUnwrap(text.range(of: "\"slots\""))
        let tracks = try XCTUnwrap(text.range(of: "\"tracks\""))
        XCTAssertFalse(text[slots.upperBound..<tracks.lowerBound].contains("easing"), "step keys carry no easing")

        let bare = AnimationClip(name: "still", duration: 1, loops: true, tracks: [])
        let bareText = String(decoding: try AnimationFiles.data(for: bare), as: UTF8.self)
        XCTAssertTrue(bareText.contains("\"version\" : 2"))
        XCTAssertTrue(bareText.contains("\"slots\" : [\n\n  ]") || bareText.contains("\"slots\" : [ ]")
                      || bareText.contains("\"slots\" : []"), bareText)
    }

    // MARK: - Hand-written files

    func testJSON5CommentsTrailingCommasAndLeftOutFieldsLoad() throws {
        let rig = try AnimationFiles.rig(from: data("""
            // A one-bone rig, written by hand.
            {
              version: 2,
              bones: [
                { name: "arm", length: 2, rest: {}, },  // no parent: a root; rest at zero
              ],
              slots: [
                { name: "arm", bone: 0, },  // draw order 0, variants ["default"]
              ],
            }
            """))

        XCTAssertEqual(rig, SkeletonDefinition(
            bones: [Bone(name: "arm", parent: nil, length: 2, rest: .identity)],
            slots: [Slot(name: "arm", bone: 0, drawOrder: 0, variants: ["default"])]))
    }

    func testRigWithoutSlotsLoads() throws {
        let rig = try AnimationFiles.rig(
            from: data("{ version: 2, bones: [ { name: \"arm\", length: 2, rest: {} } ] }"))
        XCTAssertEqual(rig.slots, [])
    }

    /// A version 1 clip, with or without the key, is a version 2 clip with no slot tracks.
    func testClipFieldsLeftOutTakeTheirDefaults() throws {
        let versionless = try AnimationFiles.clip(from: data("""
            { name: "idle", duration: 1, loops: true,
              tracks: [ { bone: "arm", rotation: [ { time: 0, value: 0.5 } ] } ] }
            """))
        let version1 = try AnimationFiles.clip(from: data("""
            { version: 1, name: "idle", duration: 1, loops: true,
              tracks: [ { bone: "arm", rotation: [ { time: 0, value: 0.5 } ] } ] }
            """))

        let expected = AnimationClip(
            name: "idle", duration: 1, loops: true,
            tracks: [BoneTrack(bone: "arm", rotation: [Keyframe(time: 0, value: 0.5, easing: .linear)])],
            slots: [], events: [])
        XCTAssertEqual(versionless, expected)
        XCTAssertEqual(version1, expected)
    }

    func testSlotTrackChannelsLeftOutHaveNoKeys() throws {
        let clip = try AnimationFiles.clip(from: data("""
            { version: 2, name: "blink", duration: 1, loops: true, tracks: [],
              slots: [ { slot: "eye", variant: [ { time: 0.5, value: "closed" } ] } ] }
            """))

        XCTAssertEqual(clip.slots, [SlotTrack(slot: "eye", variant: [StepKey(time: 0.5, value: "closed")],
                                              visible: [], drawOrder: [])])
    }

    func testAStepKeyWithAStrayEasingStillLoads() throws {
        let clip = try AnimationFiles.clip(from: data("""
            { version: 2, name: "blink", duration: 1, loops: true, tracks: [],
              slots: [ { slot: "eye", visible: [ { time: 0.5, value: false, easing: "easeInQuad" } ] } ] }
            """))

        XCTAssertEqual(clip.slots[0].visible, [StepKey(time: 0.5, value: false)])
    }

    func testClipVersionsThisEngineDoesNotReadAreRefused() {
        for version in [0, 3] {
            let file = data("{ version: \(version), name: \"x\", duration: 1, loops: true, tracks: [] }")
            XCTAssertThrowsError(try AnimationFiles.clip(from: file)) { error in
                XCTAssertEqual(error as? SkeletonError, .unsupportedClipVersion(version))
            }
        }
    }

    // MARK: - The format, pinned

    /// Every key spelled out, as plain JSON. If a rename breaks this test, it
    /// breaks every rig, skin and clip file already written.
    func testFilesInTodaysShapeKeepLoading() throws {
        let rig = try AnimationFiles.rig(from: data("""
            {
              "version": 2,
              "bones": [
                { "name": "root", "length": 1, "rest": { "position": [0, 0], "rotation": 0 } },
                { "name": "arm", "parent": 0, "length": 2, "rest": { "position": [1, 0], "rotation": 0.5 } }
              ],
              "slots": [
                { "name": "arm", "bone": 1, "drawOrder": 2, "variants": ["default", "raised"] }
              ]
            }
            """))
        let skin = try AnimationFiles.skin(from: data("""
            {
              "name": "thug1",
              "parts": {
                "arm": { "size": [2, 0.5], "offset": [1, 0], "rotation": 0.25, "tint": [1, 0, 0, 1],
                         "images": { "default": { "textureName": "limbs", "region": [0.5, 1, 0.5, 0] },
                                     "raised": { "textureName": "limbs_up" } } }
              }
            }
            """))
        let clip = try AnimationFiles.clip(from: data("""
            {
              "version": 2,
              "name": "swing", "duration": 0.5, "loops": false,
              "tracks": [
                { "bone": "arm",
                  "rotation": [ { "time": 0, "value": 0.5, "easing": "easeOutQuad" } ],
                  "position": [ { "time": 0.25, "value": [1, 0.2], "easing": "linear" } ] }
              ],
              "slots": [
                { "slot": "arm",
                  "variant": [ { "time": 0, "value": "raised" } ],
                  "visible": [ { "time": 0.1, "value": false } ],
                  "drawOrder": [ { "time": 0.2, "value": 5 } ] }
              ],
              "events": [ { "time": 0.25, "name": "hit" } ]
            }
            """))

        XCTAssertEqual(rig, SkeletonDefinition(
            bones: [Bone(name: "root", parent: nil, length: 1, rest: .identity),
                    Bone(name: "arm", parent: 0, length: 2,
                         rest: RigidTransform2D(position: Vec2(1, 0), rotation: 0.5))],
            slots: [Slot(name: "arm", bone: 1, drawOrder: 2, variants: ["default", "raised"])]))
        XCTAssertEqual(skin, Skin(name: "thug1", parts: [
            "arm": SkinPart(size: Vec2(2, 0.5), offset: Vec2(1, 0), rotation: 0.25, tint: Vec4(1, 0, 0, 1),
                            images: ["default": SkinImage(textureName: "limbs", region: Vec4(0.5, 1, 0.5, 0)),
                                     "raised": SkinImage(textureName: "limbs_up")])]))
        XCTAssertEqual(clip, AnimationClip(
            name: "swing", duration: 0.5, loops: false,
            tracks: [BoneTrack(bone: "arm",
                               rotation: [Keyframe(time: 0, value: 0.5, easing: .easeOutQuad)],
                               position: [Keyframe(time: 0.25, value: Vec2(1, 0.2))])],
            slots: [SlotTrack(slot: "arm",
                              variant: [StepKey(time: 0, value: "raised")],
                              visible: [StepKey(time: 0.1, value: false)],
                              drawOrder: [StepKey(time: 0.2, value: 5)])],
            events: [AnimationEvent(time: 0.25, name: "hit")]))
    }

    // MARK: - Version 1 rigs

    /// A version 1 rig becomes the same bones, one single-variant slot per
    /// attachment, and a `default` skin with the attachments' placement and images.
    func testVersion1RigMigratesToARigAndADefaultSkin() throws {
        let (rig, skin) = try AnimationFiles.migrate(rigV1: data(rigV1))

        var expectedRig = makeRig()
        expectedRig.slots[1].variants = ["default"]
        var expectedSkin = makeSkin()
        expectedSkin.parts["arm"]?.images["raised"] = nil
        XCTAssertEqual(rig, expectedRig)
        XCTAssertEqual(skin, expectedSkin)
        XCTAssertEqual(skin.name, "default")
    }

    /// The demo's stick figure as it was written in version 1 (kept in `Fixtures/`)
    /// migrates to exactly the version 2 rig and the skin the demo ships now.
    func testTheStickFigureVersion1FileMigratesToTheDemosFiles() throws {
        let fixture = try XCTUnwrap(Bundle.module.url(
            forResource: "stickfigure-v1.rig", withExtension: "json", subdirectory: "Fixtures"))
        let animations = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Demo/LiquidMetal2D-Demo/Animations")

        let (rig, skin) = try AnimationFiles.migrate(rigV1: Data(contentsOf: fixture))

        XCTAssertEqual(rig.bones.count, 11)
        XCTAssertEqual(rig.slots.count, 24)
        XCTAssertEqual(rig.slots.map(\.drawOrder), Array(0..<24), "one slot per attachment, in draw order")
        XCTAssertTrue(rig.slots.allSatisfy { $0.variants == ["default"] })
        XCTAssertEqual(skin.parts.count, 24)
        XCTAssertEqual(skin.parts["head"]?.images["default"]?.textureName, "disc")
        XCTAssertNil(skin.parts["sword"]?.images["default"]?.textureName, "the sword is a tinted white quad")
        XCTAssertEqual(try AnimationFiles.data(for: rig),
                       try Data(contentsOf: animations.appendingPathComponent("stickfigure.rig.json")))
        XCTAssertEqual(try AnimationFiles.data(for: skin),
                       try Data(contentsOf: animations.appendingPathComponent("stickfigure.skin.json")))
    }

    func testVersion1RigIsRefusedByTheOrdinaryReader() {
        XCTAssertThrowsError(try AnimationFiles.rig(from: data(rigV1))) { error in
            XCTAssertEqual(error as? SkeletonError, .rigNeedsMigration)
        }
    }

    func testARigFromANewerEngineIsRefusedByVersion() {
        let file = data("{ version: 3, bones: [ { name: \"arm\", length: 2, rest: {} } ] }")

        XCTAssertThrowsError(try AnimationFiles.rig(from: file)) { error in
            XCTAssertEqual(error as? SkeletonError, .unsupportedRigVersion(3))
        }
    }

    // MARK: - Bad files

    func testAChildBeforeItsParentDecodesButFailsValidation() {
        let file = data("""
            { "version": 2,
              "bones": [ { "name": "child", "parent": 1, "length": 1, "rest": {} },
                         { "name": "root", "length": 1, "rest": {} } ] }
            """)

        XCTAssertNoThrow(try AnimationFiles.makeDecoder().decode(SkeletonDefinition.self, from: file))
        XCTAssertThrowsError(try AnimationFiles.rig(from: file)) { error in
            XCTAssertEqual(error as? SkeletonError, .parentNotBeforeChild(bone: "child"))
        }
    }

    func testAMissingRequiredFieldNamesTheKey() {
        let file = data("""
            { "version": 2, "bones": [ { "name": "arm", "length": 1, "rest": {} } ],
              "slots": [ { "name": "arm" } ] }
            """)

        XCTAssertThrowsError(try AnimationFiles.rig(from: file)) { error in
            guard case DecodingError.keyNotFound(let key, _) = error else {
                return XCTFail("expected keyNotFound, got \(error)")
            }
            XCTAssertEqual(key.stringValue, "bone")
        }
    }

    func testAClipNamingABoneTheRigLacksFailsWhenResolved() throws {
        let clip = try AnimationFiles.clip(from: data("""
            { name: "wag", duration: 1, loops: true, tracks: [ { bone: "tail", rotation: [ { time: 0, value: 1 } ] } ] }
            """))

        XCTAssertThrowsError(try clip.resolved(for: makeRig())) { error in
            XCTAssertEqual(error as? SkeletonError, .unknownBone("tail"))
        }
    }

    // MARK: - Files on disk

    func testLoadsRigSkinAndClipFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rigURL = folder.appendingPathComponent("figure.rig.json")
        let skinURL = folder.appendingPathComponent("default.skin.json")
        let clipURL = folder.appendingPathComponent("wave.clip.json")
        try AnimationFiles.data(for: makeRig()).write(to: rigURL)
        try AnimationFiles.data(for: makeSkin()).write(to: skinURL)
        try AnimationFiles.data(for: makeClip()).write(to: clipURL)

        XCTAssertEqual(try AnimationFiles.loadRig(at: rigURL), makeRig())
        XCTAssertEqual(try AnimationFiles.loadSkin(at: skinURL), makeSkin())
        XCTAssertEqual(try AnimationFiles.loadClip(at: clipURL), makeClip())
        XCTAssertThrowsError(try AnimationFiles.loadRig(at: folder.appendingPathComponent("missing.rig.json")))
    }
}
