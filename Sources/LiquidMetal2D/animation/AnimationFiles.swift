//
//  AnimationFiles.swift
//  LiquidMetal2D
//
//  Created by Matt Casanova on 9/29/26.
//

import Foundation

/// Rig, skin and clip files: one ``SkeletonDefinition`` per `name.rig.json`,
/// one ``Skin`` per `name.skin.json`, one ``AnimationClip`` per `name.clip.json`.
///
/// Inside a rig, a bone's `parent` and a slot's `bone` are indices into the
/// rig's `bones`. Skins and clips name slots and bones instead, so a clip
/// works with any rig that has bones of those names, and a skin with any rig
/// that has its slots.
///
/// Reading accepts JSON5 (comments, trailing commas, unquoted keys) for hand
/// edits. Writing gives plain JSON, pretty-printed with sorted keys so files
/// diff cleanly, listing every field that has a value. A file may leave out
/// any field that has a default in code:
/// - a key's `easing` (linear)
/// - a clip's `events`, `slots`, a bone track's `rotation` / `position` keys
///   and a slot track's `variant` / `visible` / `drawOrder` keys (none)
/// - a rig's `slots` (none); a slot's `drawOrder` (0) and `variants` (`["default"]`)
/// - a skin part's `rotation` (0) and `tint` (white); an image's `textureName`
///   (the default texture) and `region` (the whole texture)
/// - a bone's rest `position` and `rotation` (zero)
///
/// Angles are radians. Vectors are arrays: `[x, y]`, colours `[r, g, b, a]`.
///
/// **Versions.** A rig file carries `"version": 2`. A rig without a version is
/// version 1: `attachments` with the image fields and no skin. ``rig(from:)``
/// throws ``SkeletonError/rigNeedsMigration`` on one; ``migrate(rigV1:)``
/// turns it into a rig and a `default` skin. A clip file is written with
/// `"version": 2` and `slots` (step keys per slot); one without a version is
/// version 1, the same shape with no slot tracks, and loads as it is. Any
/// other clip version throws ``SkeletonError/unsupportedClipVersion(_:)``.
/// Skins have no version key yet.
public enum AnimationFiles {

    /// A decoder for rig, skin and clip files, JSON5 allowed.
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return decoder
    }

    /// An encoder for rig, skin and clip files: pretty-printed, keys sorted.
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    // MARK: - Reading

    /// Decodes a rig and checks it with ``SkeletonDefinition/validate()``.
    /// - Throws: `DecodingError` for malformed JSON or a missing field; a
    ///   ``SkeletonError`` for a rig that decodes but is invalid, or
    ///   ``SkeletonError/rigNeedsMigration`` for a version 1 file.
    public static func rig(from data: Data) throws -> SkeletonDefinition {
        let rig = try makeDecoder().decode(SkeletonDefinition.self, from: data)
        try rig.validate()
        return rig
    }

    /// Decodes a skin. Check it against its rig with ``Skin/validate(for:)``.
    /// - Throws: `DecodingError` for malformed JSON or a missing field.
    public static func skin(from data: Data) throws -> Skin {
        try makeDecoder().decode(Skin.self, from: data)
    }

    /// Decodes a clip. Its bones and keys are checked against a rig when it is
    /// resolved: ``AnimationClip/resolved(for:)``.
    /// - Throws: `DecodingError` for malformed JSON or a missing field.
    public static func clip(from data: Data) throws -> AnimationClip {
        try makeDecoder().decode(AnimationClip.self, from: data)
    }

    /// Reads and checks a rig file. See ``rig(from:)``.
    public static func loadRig(at url: URL) throws -> SkeletonDefinition {
        try rig(from: Data(contentsOf: url))
    }

    /// Reads a skin file. See ``skin(from:)``.
    public static func loadSkin(at url: URL) throws -> Skin {
        try skin(from: Data(contentsOf: url))
    }

    /// Reads a clip file. See ``clip(from:)``.
    public static func loadClip(at url: URL) throws -> AnimationClip {
        try clip(from: Data(contentsOf: url))
    }

    // MARK: - Writing

    /// A rig as file contents: every field with a value, ending in a newline.
    public static func data(for rig: SkeletonDefinition) throws -> Data {
        try fileContents(makeEncoder().encode(rig))
    }

    /// A skin as file contents: every field with a value, ending in a newline.
    public static func data(for skin: Skin) throws -> Data {
        try fileContents(makeEncoder().encode(skin))
    }

    /// A clip as file contents: every field with a value, ending in a newline.
    public static func data(for clip: AnimationClip) throws -> Data {
        try fileContents(makeEncoder().encode(clip))
    }

    private static func fileContents(_ json: Data) -> Data {
        json + Data("\n".utf8)
    }

    // MARK: - Migration

    /// Reads a version 1 rig file (no `version`; `attachments` carrying size,
    /// offset, rotation, texture, region and tint) as a version 2 rig plus
    /// the skin its attachments described, named `default`. Each attachment
    /// becomes a slot with one variant and a part whose `default` image is
    /// the attachment's texture and region.
    /// - Throws: `DecodingError` for malformed JSON or a missing field; a
    ///   ``SkeletonError`` for a rig that decodes but is invalid.
    public static func migrate(rigV1 data: Data) throws -> (rig: SkeletonDefinition, skin: Skin) {
        let old = try makeDecoder().decode(RigV1.self, from: data)
        let rig = SkeletonDefinition(
            bones: old.bones,
            slots: old.attachments.map { Slot(name: $0.name, bone: $0.bone, drawOrder: $0.drawOrder) })
        try rig.validate()
        var parts: [String: SkinPart] = [:]
        for attachment in old.attachments {
            parts[attachment.name] = SkinPart(
                size: attachment.size, offset: attachment.offset, rotation: attachment.rotation,
                tint: attachment.tint, textureName: attachment.textureName, region: attachment.region)
        }
        let skin = Skin(name: Slot.defaultVariant, parts: parts)
        try skin.validate(for: rig)
        return (rig, skin)
    }
}

/// The version 1 rig shape, read only by ``migrate(rigV1:)``.
private struct RigV1: Decodable {
    var bones: [Bone]
    var attachments: [AttachmentV1]
}

private struct AttachmentV1: Decodable {
    var name: String
    var bone: Int
    var size: Vec2
    var offset: Vec2
    var rotation: Float
    var textureName: String?
    var region: Vec4
    var tint: Vec4
    var drawOrder: Int

    private enum CodingKeys: String, CodingKey {
        case name, bone, size, offset, rotation, textureName, region, tint, drawOrder
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        bone = try container.decode(Int.self, forKey: .bone)
        size = try container.decode(Vec2.self, forKey: .size)
        offset = try container.decode(Vec2.self, forKey: .offset)
        rotation = try container.decodeIfPresent(Float.self, forKey: .rotation) ?? 0
        textureName = try container.decodeIfPresent(String.self, forKey: .textureName)
        region = try container.decodeIfPresent(Vec4.self, forKey: .region) ?? Vec4(1, 1, 0, 0)
        tint = try container.decodeIfPresent(Vec4.self, forKey: .tint) ?? Vec4(1, 1, 1, 1)
        drawOrder = try container.decodeIfPresent(Int.self, forKey: .drawOrder) ?? 0
    }
}
