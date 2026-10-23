import CoreGraphics
import ImageIO
import LiquidMetal2D
import MotionatorKit
import UniformTypeIdentifiers
import XCTest
@testable import Motionator

/// The skin edits the window makes through `CharacterDocument+Skins`.
@MainActor
final class SkinEditTests: XCTestCase {

    /// A root bone with a `head` slot; `default` and `red` skins, each with a white head.
    private func makeDocument() -> CharacterDocument {
        let document = CharacterDocument()
        document.apply({ character in
            var character = character
            character.rig.slots = [Slot(name: "head", bone: 0), Slot(name: "hat", bone: 0, drawOrder: 1)]
            let head = SkinPart(size: Vec2(1, 1), offset: Vec2(0.5, 0))
            character.skins = [
                Skin(name: "default", parts: ["head": head]),
                Skin(name: "red", parts: ["head": head]),
            ]
            return character
        }, named: "Setup", undoManager: nil)
        return document
    }

    /// A solid PNG of the given size.
    private func png(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testTheActiveSkinSurvivesAReloadWhileItExists() throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("MotionatorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let folder = parent.appendingPathComponent("Hero.character")
        try CharacterFiles.save(makeDocument().character, to: folder)
        let document = try CharacterDocument(contentsOf: folder)
        let session = EditorSession()
        session.skinName = "red"
        XCTAssertEqual(session.skin(in: document.character)?.name, "red")

        var outside = document.character
        outside.clips.append(AnimationClip(name: "idle", duration: 1, loops: true, tracks: []))
        try CharacterFiles.save(outside, to: folder)
        let previous = try XCTUnwrap(try document.reloadIfChanged(at: folder, undoManager: nil))
        session.reconcile(from: previous, to: document.character)
        XCTAssertEqual(session.skinName, "red")
        XCTAssertEqual(session.skin(in: document.character)?.name, "red")

        outside.skins.removeLast()
        try CharacterFiles.save(outside, to: folder)
        let before = try XCTUnwrap(try document.reloadIfChanged(at: folder, undoManager: nil))
        session.reconcile(from: before, to: document.character)
        XCTAssertNil(session.skinName)
        XCTAssertEqual(session.skin(in: document.character)?.name, "default", "the first skin stands in")
    }

    func testDuplicateSkinNamesTheCopyAndSelectsIt() throws {
        let document = makeDocument()
        let session = EditorSession()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        undoManager.beginUndoGrouping()
        document.duplicateSkin(1, session: session, undoManager: undoManager)
        undoManager.endUndoGrouping()

        XCTAssertEqual(document.character.skins.map(\.name), ["default", "red", "red 2"])
        XCTAssertEqual(document.character.skins[2].parts, document.character.skins[1].parts)
        XCTAssertEqual(session.skinName, "red 2")
        XCTAssertNil(session.problem)
        XCTAssertEqual(undoManager.undoActionName, "Duplicate Skin")
        undoManager.undo()
        XCTAssertEqual(document.character.skins.map(\.name), ["default", "red"])
        undoManager.redo()
        XCTAssertEqual(document.character.skins.map(\.name), ["default", "red", "red 2"])

        document.deleteSkin(2, session: session, undoManager: nil)
        XCTAssertEqual(document.character.skins.map(\.name), ["default", "red"])
        XCTAssertNil(session.skinName, "the deleted skin was active: back to the first")

        document.deleteSkin(1, session: session, undoManager: nil)
        document.deleteSkin(0, session: session, undoManager: nil)
        XCTAssertEqual(document.character.skins.count, 1, "the last skin stays")
        XCTAssertNotNil(session.problem)

        document.addSkin(session: session, undoManager: nil)
        XCTAssertEqual(document.character.skins.map(\.name), ["default", "skin"])
        XCTAssertEqual(session.skinName, "skin")
        document.renameSkin(1, to: "boss", session: session, undoManager: nil)
        XCTAssertEqual(session.skinName, "boss")
    }

    func testADroppedImageSetsTheActiveSkinsDefaultImageAndNothingElse() throws {
        let document = makeDocument()
        let session = EditorSession()
        session.skinName = "red"
        session.pixelsPerUnit = 2
        let data = try png(width: 4, height: 2)

        document.setImage(data, named: "face", pixelSize: Vec2(4, 2), ontoSlot: 0, session: session, undoManager: nil)

        XCTAssertEqual(document.character.images["face"], data)
        let red = document.character.skins[1].parts["head"]
        XCTAssertEqual(red?.images["default"]?.textureName, "face")
        XCTAssertEqual(red?.size, Vec2(1, 1), "a part that was there keeps its placement")
        XCTAssertNil(document.character.skins[0].parts["head"]?.images["default"]?.textureName, "default untouched")

        // The hat is in no skin: it gets a part sized from the pixels.
        document.setImage(data, named: "cap", pixelSize: Vec2(4, 2), ontoSlot: 1, session: session, undoManager: nil)
        let hat = try XCTUnwrap(document.character.skins[1].parts["hat"])
        XCTAssertEqual(hat.images["default"]?.textureName, "cap")
        XCTAssertEqual(hat.size, Vec2(2, 1))
        XCTAssertEqual(hat.offset, Vec2(0.5, 0), "centred on the root bone")
        XCTAssertNil(document.character.skins[0].parts["hat"])

        let added = document.addSlot(
            image: data, named: "face", pixelSize: Vec2(4, 2), bone: 0, session: session, undoManager: nil)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(document.character.rig.slots[2].name, "face")
        XCTAssertEqual(document.character.skins[1].parts["face"]?.images["default"]?.textureName, "face")
        XCTAssertNil(document.character.skins[0].parts["face"])
    }
}
