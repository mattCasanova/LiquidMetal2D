import XCTest
@testable import LiquidMetal2D

/// Skins against rigs: what fits, what fails by name, and the file round trip.
final class SkinTests: XCTestCase {

    /// A rig with an `arm` slot of one variant and an `eye` slot that can close.
    private func makeRig() -> SkeletonDefinition {
        SkeletonDefinition(
            bones: [Bone(name: "body", parent: nil, length: 2, rest: .identity)],
            slots: [Slot(name: "arm", bone: 0, drawOrder: 1),
                    Slot(name: "eye", bone: 0, drawOrder: 2, variants: ["default", "closed"])])
    }

    private func makeSkin() -> Skin {
        Skin(name: "thug1", parts: [
            "arm": SkinPart(size: Vec2(2, 0.5), offset: Vec2(1, 0), textureName: "limbs"),
            "eye": SkinPart(size: Vec2(0.4, 0.2), offset: Vec2(0.3, 0.1), rotation: 0.1, tint: Vec4(1, 0, 0, 1),
                            images: ["default": SkinImage(textureName: "eye"),
                                     "closed": SkinImage(textureName: "eye", region: Vec4(0.5, 1, 0.5, 0))])
        ])
    }

    // MARK: - Validation

    func testSkinNamingEverySlotValidates() throws {
        XCTAssertNoThrow(try makeSkin().validate(for: makeRig()))
    }

    func testSkinMayLeaveASlotOut() throws {
        var skin = makeSkin()
        skin.parts["eye"] = nil
        XCTAssertNoThrow(try skin.validate(for: makeRig()))
    }

    func testPartNamingAnUnknownSlotFailsByName() {
        var skin = makeSkin()
        skin.parts["hat"] = SkinPart(size: Vec2(1, 1), offset: Vec2())

        XCTAssertThrowsError(try skin.validate(for: makeRig())) {
            XCTAssertEqual($0 as? SkeletonError, .unknownSlot("hat"))
        }
    }

    func testPartWithoutADefaultImageFails() {
        var skin = makeSkin()
        skin.parts["eye"]?.images["default"] = nil

        XCTAssertThrowsError(try skin.validate(for: makeRig())) {
            XCTAssertEqual($0 as? SkeletonError, .skinMissingDefault(slot: "eye"))
        }
    }

    func testImageForAVariantTheSlotLacksFailsByName() {
        var skin = makeSkin()
        skin.parts["arm"]?.images["closed"] = SkinImage()

        XCTAssertThrowsError(try skin.validate(for: makeRig())) {
            XCTAssertEqual($0 as? SkeletonError, .unknownVariant(slot: "arm", variant: "closed"))
        }
    }

    func testSlotVariantsMustStartWithDefault() {
        var rig = makeRig()
        rig.slots[1].variants = []
        XCTAssertThrowsError(try rig.validate()) {
            XCTAssertEqual($0 as? SkeletonError, .variantsNotStartingWithDefault(slot: "eye"))
        }

        rig.slots[1].variants = ["closed", "default"]
        XCTAssertThrowsError(try rig.validate()) {
            XCTAssertEqual($0 as? SkeletonError, .variantsNotStartingWithDefault(slot: "eye"))
        }

        rig.slots[1].variants = ["default", "closed", "closed"]
        XCTAssertThrowsError(try rig.validate()) {
            XCTAssertEqual($0 as? SkeletonError, .duplicateVariantName(slot: "eye", variant: "closed"))
        }
    }

    func testSlotLookups() throws {
        let rig = makeRig()
        XCTAssertEqual(try rig.slotIndex(named: "eye"), 1)
        XCTAssertEqual(rig.slots[1].variantIndex(named: "closed"), 1)
        XCTAssertNil(rig.slots[0].variantIndex(named: "closed"))
        XCTAssertEqual(rig.maxVariantCount, 2)
        XCTAssertThrowsError(try rig.slotIndex(named: "hat")) {
            XCTAssertEqual($0 as? SkeletonError, .unknownSlot("hat"))
        }
    }

    // MARK: - Files

    func testSkinRoundTripsWithSortedKeys() throws {
        let data = try AnimationFiles.data(for: makeSkin())
        let text = String(decoding: data, as: UTF8.self)

        XCTAssertEqual(try AnimationFiles.skin(from: data), makeSkin())
        let name = try XCTUnwrap(text.range(of: "\"name\""))
        let parts = try XCTUnwrap(text.range(of: "\"parts\""))
        XCTAssertLessThan(name.lowerBound, parts.lowerBound, "keys are sorted")
        for key in ["\"images\"", "\"region\"", "\"rotation\"", "\"textureName\"", "\"tint\""] {
            XCTAssertTrue(text.contains(key), "missing \(key)")
        }
        XCTAssertTrue(text.hasSuffix("\n"))
    }

    func testSkinFieldsLeftOutTakeTheirDefaults() throws {
        let skin = try AnimationFiles.skin(from: Data("""
            { name: "plain", parts: { arm: { size: [2, 0.5], offset: [1, 0], images: { default: {} } } } }
            """.utf8))

        XCTAssertEqual(skin, Skin(name: "plain", parts: [
            "arm": SkinPart(size: Vec2(2, 0.5), offset: Vec2(1, 0), rotation: 0, tint: Vec4(1, 1, 1, 1),
                            images: ["default": SkinImage(textureName: nil, region: Vec4(1, 1, 0, 0))])
        ]))
    }
}
