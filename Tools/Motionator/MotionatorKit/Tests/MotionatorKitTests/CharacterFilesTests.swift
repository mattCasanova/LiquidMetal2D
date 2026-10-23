import XCTest
import LiquidMetal2D
@testable import MotionatorKit

final class CharacterFilesTests: XCTestCase {

    func testACharacterRoundTripsThroughItsFolder() throws {
        var original = try Fixtures.stickFigure()
        XCTAssertEqual(original.clips.count, 5)
        XCTAssertEqual(original.skins.map(\.name), ["default"])
        XCTAssertEqual(original.images.keys.sorted(), ["disc"])
        original.skins = try RigEditor.duplicatingSkin(original.skins, 0, named: "thug2")
        original.skins[1].parts["head"]?.tint = Vec4(1, 0, 0, 1)
        let folder = try Fixtures.temporaryFolder().appendingPathComponent("Stick.character")

        try CharacterFiles.save(original, to: folder)
        let loaded = try CharacterFiles.load(at: folder)

        XCTAssertEqual(loaded, original)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, ["Stick.rig.json", "clips", "images", "skins"])
        let clipNames = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("clips").path)
        XCTAssertEqual(clipNames.sorted(),
                       ["idle.clip.json", "jump.clip.json", "slash.clip.json", "throw.clip.json", "walk.clip.json"])
        let skinNames = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("skins").path)
        XCTAssertEqual(skinNames.sorted(), ["default.skin.json", "thug2.skin.json"])
        // The same bytes the engine writes: no second format.
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Stick.rig.json")),
                       try AnimationFiles.data(for: original.rig))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("skins/thug2.skin.json")),
                       try AnimationFiles.data(for: original.skins[1]))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("images/disc.png")), original.images["disc"])
    }

    func testAFolderContentsListEveryKnownFileByPath() throws {
        let character = try Fixtures.stickFigure()
        let folder = try Fixtures.temporaryFolder().appendingPathComponent("Stick.character")
        try CharacterFiles.save(character, to: folder)
        try Data("not ours".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try Data("not ours".utf8).write(to: folder.appendingPathComponent("clips/readme.md"))
        try Data("not ours".utf8).write(to: folder.appendingPathComponent("skins/readme.md"))

        let onDisk = try CharacterFiles.contents(at: folder)
        let written = CharacterFiles.contents(of: try CharacterFiles.wrapper(for: character, rigName: "Stick"))

        XCTAssertEqual(onDisk.keys.sorted(), [
            "Stick.rig.json", "clips/idle.clip.json", "clips/jump.clip.json", "clips/slash.clip.json",
            "clips/throw.clip.json", "clips/walk.clip.json", "images/disc.png", "skins/default.skin.json"
        ])
        XCTAssertEqual(onDisk, written, "what the wrapper holds is what lands on disk")

        try Data("{}".utf8).write(to: folder.appendingPathComponent("skins/default.skin.json"))
        XCTAssertNotEqual(try CharacterFiles.contents(at: folder), written)
    }

    func testAVersion1FolderOpensAsARigAndADefaultSkin() throws {
        let folder = try Fixtures.version1Folder()

        let loaded = try CharacterFiles.load(at: folder)

        let demo = try Fixtures.stickFigure()
        XCTAssertEqual(loaded.rig, demo.rig, "the demo's rig came from the same migration")
        XCTAssertEqual(loaded.skins, demo.skins)
        XCTAssertEqual(loaded.clips.count, 5)
        XCTAssertEqual(loaded.images.keys.sorted(), ["disc"])

        let rigURL = folder.appendingPathComponent("Old.rig.json")
        let byRig = try CharacterFiles.load(rigAt: rigURL, clips: CharacterFiles.clipURLs(besideRig: rigURL))
        XCTAssertEqual(byRig, loaded)
    }

    @MainActor
    func testPackWritesAVersion1RigAsVersion2WithADefaultSkin() throws {
        let folder = try Fixtures.version1Folder()
        let rigURL = folder.appendingPathComponent("Old.rig.json")
        let packed = try Fixtures.temporaryFolder().appendingPathComponent("New.character")
        var out = ""
        var err = ""

        let code = MotionatorCommand.run(
            ["pack", rigURL.path, packed.path], out: { out += $0 + "\n" }, err: { err += $0 + "\n" })

        XCTAssertEqual(code, 0, err)
        XCTAssertTrue(out.contains("5 clips, 1 skins, 1 images"), out)
        let rigText = try String(contentsOf: packed.appendingPathComponent("New.rig.json"), encoding: .utf8)
        XCTAssertTrue(rigText.contains("\"version\" : 2"), "a version 2 rig")
        XCTAssertTrue(rigText.contains("\"slots\""))
        XCTAssertFalse(rigText.contains("\"attachments\""))
        let skinPath = packed.appendingPathComponent("skins/default.skin.json").path
        XCTAssertTrue(FileManager.default.fileExists(atPath: skinPath))
        XCTAssertEqual(try CharacterFiles.load(at: packed).skins, try Fixtures.stickFigure().skins)
    }

    func testAClipThatDoesNotFitTheRigIsNamed() throws {
        var character = try Fixtures.stickFigure()
        var bad = try Fixtures.walk()
        bad.name = "broken"
        bad.tracks[0].bone = "noSuchBone"
        character.clips.append(bad)
        let folder = try Fixtures.temporaryFolder().appendingPathComponent("Bad.character")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try AnimationFiles.data(for: character.rig).write(to: folder.appendingPathComponent("Bad.rig.json"))
        let clips = folder.appendingPathComponent("clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try AnimationFiles.data(for: bad).write(to: clips.appendingPathComponent("broken.clip.json"))
        let skins = folder.appendingPathComponent("skins")
        try FileManager.default.createDirectory(at: skins, withIntermediateDirectories: true)
        try AnimationFiles.data(for: character.skins[0]).write(to: skins.appendingPathComponent("default.skin.json"))

        XCTAssertThrowsError(try CharacterFiles.load(at: folder)) { error in
            guard case CharacterError.clipDoesNotFit(let clip, let reason) = error else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(clip, "broken")
            XCTAssertTrue(reason.contains("noSuchBone"), reason)
        }
    }

    func testASkinThatDoesNotFitTheRigIsNamedAndNoSkinIsRefused() throws {
        var character = try Fixtures.stickFigure()
        character.skins[0].parts["head"]?.images = ["lit": SkinImage(textureName: "disc")]
        XCTAssertThrowsError(try CharacterFiles.validate(character)) { error in
            guard case CharacterError.skinDoesNotFit(let skin, let reason) = error else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(skin, "default")
            XCTAssertTrue(reason.contains("head"), reason)
        }
        character.skins = []
        XCTAssertThrowsError(try CharacterFiles.validate(character)) {
            XCTAssertEqual($0 as? CharacterError, .noSkins)
        }
        let skin = try Fixtures.stickFigure().skins[0]
        character.skins = [skin, skin]
        XCTAssertThrowsError(try CharacterFiles.validate(character)) {
            XCTAssertEqual($0 as? CharacterError, .duplicateSkin("default"))
        }
    }

    func testAFolderWithNoRigIsRefused() throws {
        let folder = try Fixtures.temporaryFolder().appendingPathComponent("Empty.character")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertThrowsError(try CharacterFiles.load(at: folder)) { error in
            XCTAssertEqual(error as? CharacterError, .noRig("Empty.character"))
        }
    }

    func testMissingImagesAreListedNotFatal() throws {
        var character = try Fixtures.stickFigure()
        character.images = [:]
        XCTAssertEqual(character.textureNames, ["disc"])
        XCTAssertEqual(character.missingImages, ["disc"])
        XCTAssertNoThrow(try CharacterFiles.validate(character))
    }
}
