import Foundation
import LiquidMetal2D
@testable import MotionatorKit

/// The demo's stick figure: rig, skin, clips and its one image.
enum Fixtures {
    static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { url.deleteLastPathComponent() }
        return url
    }

    static var animations: URL { repoRoot.appendingPathComponent("Demo/LiquidMetal2D-Demo/Animations") }
    static var rigURL: URL { animations.appendingPathComponent("stickfigure.rig.json") }
    static var discURL: URL { repoRoot.appendingPathComponent("Demo/LiquidMetal2D-Demo/disc.png") }
    /// The old demo rig, kept by the engine's tests: version 1, attachments carrying the art.
    static var rigV1URL: URL {
        repoRoot.appendingPathComponent("Tests/LiquidMetal2DTests/Fixtures/stickfigure-v1.rig.json")
    }

    static func stickFigure() throws -> Character {
        try CharacterFiles.load(rigAt: rigURL, clips: CharacterFiles.clipURLs(besideRig: rigURL))
    }

    static func walk() throws -> AnimationClip {
        try AnimationFiles.loadClip(at: animations.appendingPathComponent("walk.clip.json"))
    }

    /// A fresh folder under the temporary directory.
    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MotionatorKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A folder in the version 1 shape: the old rig as `Old.rig.json`, the
    /// demo's clips in `clips/` and `disc.png` in `images/`.
    static func version1Folder() throws -> URL {
        let folder = try temporaryFolder().appendingPathComponent("Old.character")
        let clips = folder.appendingPathComponent(CharacterFiles.clipsFolder)
        let images = folder.appendingPathComponent(CharacterFiles.imagesFolder)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: rigV1URL, to: folder.appendingPathComponent("Old.rig.json"))
        for url in CharacterFiles.clipURLs(besideRig: rigURL) {
            try FileManager.default.copyItem(at: url, to: clips.appendingPathComponent(url.lastPathComponent))
        }
        try FileManager.default.copyItem(at: discURL, to: images.appendingPathComponent("disc.png"))
        return folder
    }

    /// A two-bone rig: root (length 2) with a child (length 1) at its tip,
    /// one slot each; the lower slot has a `lit` variant.
    static func twoBones() -> SkeletonDefinition {
        SkeletonDefinition(
            bones: [
                Bone(name: "upper", parent: nil, length: 2,
                     rest: RigidTransform2D(position: Vec2(1, 1), rotation: 0.3)),
                Bone(name: "lower", parent: 0, length: 1, rest: RigidTransform2D(position: Vec2(2, 0), rotation: 0.5)),
            ],
            slots: [
                Slot(name: "upperPart", bone: 0, drawOrder: 0),
                Slot(name: "lowerPart", bone: 1, drawOrder: 1, variants: [Slot.defaultVariant, "lit"]),
            ])
    }

    /// A skin filling both of ``twoBones()``'s slots with white quads.
    static func twoBonesSkin(named name: String = Slot.defaultVariant) -> Skin {
        Skin(name: name, parts: [
            "upperPart": SkinPart(size: Vec2(2, 0.5), offset: Vec2(1, 0)),
            "lowerPart": SkinPart(size: Vec2(1, 0.5), offset: Vec2(0.5, 0)),
        ])
    }

    static func twoBonesCharacter(clips: [AnimationClip] = []) -> Character {
        Character(rig: twoBones(), clips: clips, skins: [twoBonesSkin()])
    }

    /// A one-second loop keying `lowerPart` to `lit` and hidden from 0.5 s.
    static func litClip() -> AnimationClip {
        AnimationClip(
            name: "lit", duration: 1, loops: true, tracks: [],
            slots: [SlotTrack(
                slot: "lowerPart",
                variant: [StepKey(time: 0, value: Slot.defaultVariant), StepKey(time: 0.5, value: "lit")],
                visible: [StepKey(time: 0.5, value: false)])])
    }
}
