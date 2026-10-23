import XCTest
import LiquidMetal2D
@testable import MotionatorKit

final class RigEditorTests: XCTestCase {

    private func assertSameWorld(
        _ a: [RigidTransform2D], _ b: [RigidTransform2D], file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(a.count, b.count, file: file, line: line)
        for (x, y) in zip(a, b) {
            XCTAssertEqual(x.position.x, y.position.x, accuracy: 1e-4, file: file, line: line)
            XCTAssertEqual(x.position.y, y.position.y, accuracy: 1e-4, file: file, line: line)
            XCTAssertEqual(x.rotation, y.rotation, accuracy: 1e-4, file: file, line: line)
        }
    }

    func testRemovingABoneReparentsItsChildrenInPlace() throws {
        let character = try Fixtures.stickFigure()
        let rig = character.rig
        let spine = try rig.boneIndex(named: "spine")
        let head = try rig.boneIndex(named: "head")
        let before = RigEditor.restWorld(of: rig)

        let (edited, clips, skins) = try RigEditor.removingBone(
            rig, spine, in: character.clips, skins: character.skins)

        let newHead = try edited.boneIndex(named: "head")
        XCTAssertEqual(edited.bones[newHead].parent, rig.bones[spine].parent, "to the grandparent")
        assertSameWorld([RigEditor.restWorld(of: edited)[newHead]], [before[head]])
        XCTAssertFalse(edited.slots.contains { edited.bones[$0.bone].name == "spine" })
        let onSpine = rig.slots.filter { $0.bone == spine }
        XCTAssertEqual(onSpine.map(\.name), ["spine"])
        XCTAssertEqual(edited.slots.count, rig.slots.count - onSpine.count)
        XCTAssertNil(skins[0].parts["spine"], "the skin lost the part")
        XCTAssertEqual(skins[0].parts.count, character.skins[0].parts.count - 1)
        XCTAssertFalse(clips.contains { $0.tracks.contains { $0.bone == "spine" } })
        XCTAssertNoThrow(try CharacterFiles.validate(Character(rig: edited, clips: clips, skins: skins)))
    }

    func testReparentingKeepsTheWorldRestPose() throws {
        let rig = try Fixtures.stickFigure().rig
        let hand = try rig.boneIndex(named: "lowerArmNear")
        let head = try rig.boneIndex(named: "head")
        let before = RigEditor.restWorld(of: rig)

        let edited = try RigEditor.reparenting(rig, hand, to: head)

        let newHand = try edited.boneIndex(named: "lowerArmNear")
        XCTAssertEqual(edited.bones[newHand].parent, try edited.boneIndex(named: "head"))
        let after = RigEditor.restWorld(of: edited)
        for bone in rig.bones {
            assertSameWorld([after[try edited.boneIndex(named: bone.name)]],
                            [before[try rig.boneIndex(named: bone.name)]])
        }
        XCTAssertNoThrow(try edited.validate(), "parents before children after the reorder")
        let sword = try XCTUnwrap(edited.slots.first { $0.name == "sword" })
        XCTAssertEqual(edited.bones[sword.bone].name, "lowerArmNear", "slots follow their bone through the reorder")
    }

    func testReparentingToADescendantIsRefused() throws {
        let rig = try Fixtures.stickFigure().rig
        let spine = try rig.boneIndex(named: "spine")
        let head = try rig.boneIndex(named: "head")
        XCTAssertThrowsError(try RigEditor.reparenting(rig, spine, to: head)) { error in
            XCTAssertEqual(error as? RigEditError, .cycle(bone: "spine", parent: "head"))
        }
    }

    func testRenamingABoneRenamesItsTracks() throws {
        let character = try Fixtures.stickFigure()
        let thigh = try character.rig.boneIndex(named: "thighNear")

        let (rig, clips) = try RigEditor.renamingBone(character.rig, thigh, to: "legNear", in: character.clips)

        XCTAssertEqual(rig.bones[thigh].name, "legNear")
        let walk = try XCTUnwrap(clips.first { $0.name == "walk" })
        XCTAssertTrue(walk.tracks.contains { $0.bone == "legNear" })
        XCTAssertFalse(walk.tracks.contains { $0.bone == "thighNear" })
        XCTAssertThrowsError(try RigEditor.renamingBone(rig, thigh, to: "head", in: clips)) { error in
            XCTAssertEqual(error as? RigEditError, .duplicateBoneName("head"))
        }
    }

    func testAddingABoneAppendsAChild() throws {
        let rig = Fixtures.twoBones()
        let edited = try RigEditor.addingBone(
            rig, named: "tip", parent: 1, length: 0.5, rest: RigidTransform2D(position: Vec2(1, 0)))
        XCTAssertEqual(edited.bones.count, 3)
        XCTAssertEqual(edited.bones[2].parent, 1)
        XCTAssertThrowsError(try RigEditor.addingBone(edited, named: "tip", parent: nil, length: 1, rest: .identity))
    }

    // MARK: - Slots

    func testAddingASlotFromAnImageSizesItsPartFromPixels() throws {
        let rig = Fixtures.twoBones()
        let skins = [Fixtures.twoBonesSkin(), Fixtures.twoBonesSkin(named: "other")]

        let (edited, editedSkins) = try RigEditor.addingSlot(
            rig, fromImage: "arm", pixelSize: Vec2(200, 50), pixelsPerUnit: 100, bone: 0, in: skins, skin: 0)

        let arm = try XCTUnwrap(edited.slots.last)
        XCTAssertEqual(arm.name, "arm")
        XCTAssertEqual(arm.bone, 0)
        XCTAssertEqual(arm.drawOrder, 2, "on top")
        XCTAssertEqual(arm.variants, ["default"])
        let part = try XCTUnwrap(editedSkins[0].parts["arm"])
        XCTAssertEqual(part.images["default"]?.textureName, "arm")
        XCTAssertEqual(part.size, Vec2(2, 0.5))
        XCTAssertEqual(part.offset, Vec2(1, 0), "centred on the bone")
        XCTAssertNil(editedSkins[1].parts["arm"], "only the active skin got a part")

        let (again, _) = try RigEditor.addingSlot(
            edited, fromImage: "arm", pixelSize: Vec2(10, 10), pixelsPerUnit: 10, bone: 1, in: editedSkins, skin: 1)
        XCTAssertEqual(again.slots.last?.name, "arm 2")
        XCTAssertThrowsError(try RigEditor.addingSlot(edited, named: "arm", bone: 0)) { error in
            XCTAssertEqual(error as? RigEditError, .duplicateSlotName("arm"))
        }
    }

    func testRemovingASlotDropsItFromEverySkinAndClip() throws {
        let character = Fixtures.twoBonesCharacter(clips: [Fixtures.litClip()])
        let skins = [Fixtures.twoBonesSkin(), Fixtures.twoBonesSkin(named: "other")]
        let lower = try character.rig.slotIndex(named: "lowerPart")

        let (rig, clips, editedSkins) = try RigEditor.removingSlot(
            character.rig, lower, in: character.clips, skins: skins)

        XCTAssertEqual(rig.slots.map(\.name), ["upperPart"])
        XCTAssertTrue(clips[0].slots.isEmpty, "the lit track went with the slot")
        XCTAssertEqual(editedSkins.map { $0.parts.keys.sorted() }, [["upperPart"], ["upperPart"]])
        XCTAssertNoThrow(try CharacterFiles.validate(Character(rig: rig, clips: clips, skins: editedSkins)))
    }

    func testRenamingASlotRenamesItsPartsAndTracks() throws {
        let character = Fixtures.twoBonesCharacter(clips: [Fixtures.litClip()])
        let lower = try character.rig.slotIndex(named: "lowerPart")

        let (rig, clips, skins) = try RigEditor.renamingSlot(
            character.rig, lower, to: "shin", in: character.clips, skins: character.skins)

        XCTAssertEqual(rig.slots[lower].name, "shin")
        XCTAssertEqual(clips[0].slots.map(\.slot), ["shin"])
        XCTAssertEqual(skins[0].parts.keys.sorted(), ["shin", "upperPart"])
        XCTAssertEqual(skins[0].parts["shin"], character.skins[0].parts["lowerPart"])
        XCTAssertThrowsError(try RigEditor.renamingSlot(rig, lower, to: "upperPart", in: clips, skins: skins)) {
            XCTAssertEqual($0 as? RigEditError, .duplicateSlotName("upperPart"))
        }
    }

    func testSettingVariantsRefusesToDropOneAClipKeys() throws {
        let character = Fixtures.twoBonesCharacter(clips: [Fixtures.litClip()])
        let lower = try character.rig.slotIndex(named: "lowerPart")

        XCTAssertThrowsError(try RigEditor.settingVariants(
            of: lower, character.rig, to: ["default"], in: character.clips, skins: character.skins)
        ) { error in
            XCTAssertEqual(error as? RigEditError, .variantKeyed(slot: "lowerPart", variant: "lit", clip: "lit"))
        }
        XCTAssertThrowsError(try RigEditor.settingVariants(
            of: lower, character.rig, to: ["lit", "default"], in: character.clips, skins: character.skins),
            "default stays first")

        var skins = character.skins
        skins[0].parts["lowerPart"]?.images["dim"] = SkinImage(textureName: "dim")
        let (rig, editedSkins) = try RigEditor.settingVariants(
            of: lower, character.rig, to: ["default", "lit", "dim"], in: character.clips, skins: skins)
        XCTAssertEqual(rig.slots[lower].variants, ["default", "lit", "dim"])
        XCTAssertEqual(editedSkins[0].parts["lowerPart"]?.images.keys.sorted(), ["default", "dim"])

        let (trimmed, trimmedSkins) = try RigEditor.settingVariants(
            of: lower, rig, to: ["default", "lit"], in: character.clips, skins: editedSkins)
        XCTAssertEqual(trimmed.slots[lower].variants, ["default", "lit"])
        XCTAssertEqual(trimmedSkins[0].parts["lowerPart"]?.images.keys.sorted(), ["default"],
                       "the image for the dropped variant went with it")
    }

    func testRenamingAVariantRenamesKeysAndImages() throws {
        var character = Fixtures.twoBonesCharacter(clips: [Fixtures.litClip()])
        character.skins[0].parts["lowerPart"]?.images["lit"] = SkinImage(textureName: "glow")
        let lower = try character.rig.slotIndex(named: "lowerPart")

        let (rig, clips, skins) = try RigEditor.renamingVariant(
            of: lower, character.rig, from: "lit", to: "bright", in: character.clips, skins: character.skins)

        XCTAssertEqual(rig.slots[lower].variants, ["default", "bright"])
        XCTAssertEqual(clips[0].slots[0].variant.map(\.value), ["default", "bright"])
        XCTAssertEqual(skins[0].parts["lowerPart"]?.images["bright"]?.textureName, "glow")
        XCTAssertNil(skins[0].parts["lowerPart"]?.images["lit"])
        XCTAssertThrowsError(try RigEditor.renamingVariant(
            of: lower, rig, from: "default", to: "base", in: clips, skins: skins)
        ) { XCTAssertEqual($0 as? RigEditError, .defaultVariantIsFixed(slot: "lowerPart")) }
    }

    func testMovingSlotsRenumbersTheDrawOrder() throws {
        let rig = try Fixtures.stickFigure().rig
        let before = RigEditor.slotsByDrawOrder(rig)
        let moved = RigEditor.movingSlots(rig, from: IndexSet(integer: 0), to: 3)

        let after = RigEditor.slotsByDrawOrder(moved)
        XCTAssertEqual(after, [before[1], before[2], before[0]] + Array(before[3...]), "the first part now draws third")
        XCTAssertEqual(moved.slots.map(\.drawOrder).sorted(), Array(0..<rig.slots.count), "0… again")
        XCTAssertEqual(moved.slots.map(\.name), rig.slots.map(\.name), "the array order is untouched")
    }

    // MARK: - Skins

    func testDuplicatingASkinCopiesEveryPart() throws {
        let character = try Fixtures.stickFigure()

        let skins = try RigEditor.duplicatingSkin(character.skins, 0, named: "thug2")

        XCTAssertEqual(skins.map(\.name), ["default", "thug2"])
        XCTAssertEqual(skins[1].parts, skins[0].parts)
        XCTAssertEqual(RigEditor.freeSkinName("default", in: skins), "default 2")
        XCTAssertThrowsError(try RigEditor.duplicatingSkin(skins, 0, named: "thug2")) {
            XCTAssertEqual($0 as? RigEditError, .duplicateSkinName("thug2"))
        }

        let removed = try RigEditor.removingSkin(skins, 0)
        XCTAssertEqual(removed.map(\.name), ["thug2"])
        XCTAssertThrowsError(try RigEditor.removingSkin(removed, 0)) {
            XCTAssertEqual($0 as? RigEditError, .lastSkin)
        }
        XCTAssertEqual(try RigEditor.renamingSkin(removed, 0, to: "boss").map(\.name), ["boss"])
        XCTAssertEqual(try RigEditor.addingSkin(removed, named: "empty").last?.parts.count, 0)
    }

    func testSettingAPartAndItsImagesIsCheckedAgainstTheRig() throws {
        let rig = Fixtures.twoBones()
        var skins = [Fixtures.twoBonesSkin()]

        skins = try RigEditor.settingImage(
            in: skins, skin: 0, slot: "lowerPart", variant: "lit", image: SkinImage(textureName: "glow"), rig: rig)
        XCTAssertEqual(skins[0].parts["lowerPart"]?.images["lit"]?.textureName, "glow")

        XCTAssertThrowsError(try RigEditor.settingImage(
            in: skins, skin: 0, slot: "lowerPart", variant: "default", image: nil, rig: rig), "default is required")
        XCTAssertThrowsError(try RigEditor.settingImage(
            in: skins, skin: 0, slot: "lowerPart", variant: "nope", image: SkinImage(), rig: rig))
        XCTAssertThrowsError(try RigEditor.settingImage(
            in: skins, skin: 0, slot: "noSuchSlot", variant: "default", image: SkinImage(), rig: rig)
        ) { XCTAssertEqual($0 as? RigEditError, .slotNotInSkin(slot: "noSuchSlot", skin: "default")) }

        skins = try RigEditor.settingImage(in: skins, skin: 0, slot: "lowerPart", variant: "lit", image: nil, rig: rig)
        XCTAssertEqual(skins[0].parts["lowerPart"]?.images.keys.sorted(), ["default"])

        skins = try RigEditor.removingPart(in: skins, skin: 0, slot: "lowerPart")
        XCTAssertEqual(skins[0].parts.keys.sorted(), ["upperPart"])
        XCTAssertThrowsError(try RigEditor.settingPart(
            in: skins, skin: 0, slot: "ghost", SkinPart(size: Vec2(1, 1), offset: Vec2()), rig: rig),
            "a slot the rig lacks")
    }

    func testInvertedUndoesATransform() {
        let transform = RigidTransform2D(position: Vec2(3, -2), rotation: 0.7)
        let identity = transform.composed(with: transform.inverted)
        XCTAssertEqual(identity.position.x, 0, accuracy: 1e-6)
        XCTAssertEqual(identity.position.y, 0, accuracy: 1e-6)
        XCTAssertEqual(identity.rotation, 0, accuracy: 1e-6)
    }
}
