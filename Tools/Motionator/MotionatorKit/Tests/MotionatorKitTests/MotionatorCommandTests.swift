import XCTest
import Metal
import LiquidMetal2D
@testable import MotionatorKit

@MainActor
final class MotionatorCommandTests: XCTestCase {

    private struct Result {
        var code: Int32
        var out: String
        var err: String
    }

    private func run(_ arguments: [String]) -> Result {
        var out = ""
        var err = ""
        let code = MotionatorCommand.run(arguments, out: { out += $0 + "\n" }, err: { err += $0 + "\n" })
        return Result(code: code, out: out, err: err)
    }

    func testNoArgumentsPrintsUsage() {
        let result = run([])
        XCTAssertEqual(result.code, MotionatorCommand.ExitCode.badArguments)
        XCTAssertTrue(result.err.contains("usage:"))
    }

    func testInfoListsBonesSlotsSkinsAndClips() {
        let result = run(["info", Fixtures.rigURL.path])
        XCTAssertEqual(result.code, 0, result.err)
        XCTAssertTrue(result.out.contains("thighNear"))
        XCTAssertTrue(result.out.contains("slots (24)"), result.out)
        XCTAssertTrue(result.out.contains("  sword lowerArmNear 23 default"), result.out)
        XCTAssertTrue(result.out.contains("skins (1)"), result.out)
        XCTAssertTrue(result.out.contains("  default 24 parts"), result.out)
        XCTAssertTrue(result.out.contains("    head 1.40×1.40 default=disc"), result.out)
        XCTAssertTrue(result.out.contains("walk 1.0s loops"))
        XCTAssertTrue(result.out.contains("keys 0 slot keys"), result.out)
    }

    func testValidateIsOkForTheStickFigure() {
        let result = run(["validate", Fixtures.rigURL.path])
        XCTAssertEqual(result.code, 0, result.err)
        XCTAssertTrue(result.out.hasPrefix("ok: 11 bones, 24 slots, 1 skins, 5 clips, 1 images"), result.out)
    }

    func testValidateNamesASkinMissingItsDefaultImage() throws {
        let character = try Fixtures.stickFigure()
        let folder = try Fixtures.temporaryFolder().appendingPathComponent("Bad.character")
        try CharacterFiles.save(character, to: folder)
        let skinFile = folder.appendingPathComponent("skins/default.skin.json")
        let text = try String(contentsOf: skinFile, encoding: .utf8)
        try text.replacingOccurrences(of: "\"default\" : {", with: "\"lit\" : {")
            .write(to: skinFile, atomically: true, encoding: .utf8)

        let result = run(["validate", folder.path])

        XCTAssertEqual(result.code, MotionatorCommand.ExitCode.failed)
        XCTAssertTrue(result.err.contains("skin default does not fit the rig"), result.err)
        XCTAssertTrue(result.err.contains("skinMissingDefault") || result.err.contains("default"), result.err)
    }

    func testSheetWritesAPng() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device on this host") }
        let out = try Fixtures.temporaryFolder().appendingPathComponent("walk.png")
        let result = run(["sheet", Fixtures.rigURL.path, "walk", "--frames", "3", "--size", "48", "--out", out.path])
        XCTAssertEqual(result.code, 0, result.err)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        XCTAssertTrue(result.out.contains("3 frames of walk in default, 144×"), result.out)

        let named = run(["sheet", Fixtures.rigURL.path, "walk", "--skin", "default", "--frames", "1", "--size", "32",
                         "--out", out.path])
        XCTAssertEqual(named.code, 0, named.err)
        let missing = run(["sheet", Fixtures.rigURL.path, "walk", "--skin", "nope", "--out", out.path])
        XCTAssertEqual(missing.code, MotionatorCommand.ExitCode.failed)
        XCTAssertTrue(missing.err.contains("no skin named nope"), missing.err)
    }

    func testAMissingClipFails() {
        let result = run(["sheet", Fixtures.rigURL.path, "moonwalk"])
        XCTAssertEqual(result.code, MotionatorCommand.ExitCode.failed)
        XCTAssertTrue(result.err.contains("moonwalk"))
    }
}
