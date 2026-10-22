//
//  Skin.swift
//  LiquidMetal2D
//
//  Created by Matt Casanova on 10/22/26.
//

/// One image a ``SkinPart`` can show: a texture, or a region of one.
public struct SkinImage: Codable, Equatable, Sendable {
    /// Texture to draw with; `nil` means the engine's default white texture.
    public var textureName: String?
    /// Texture region as `texTrans` (scaleU, scaleV, offsetU, offsetV). The whole texture is `(1, 1, 0, 0)`.
    public var region: Vec4

    public init(textureName: String? = nil, region: Vec4 = Vec4(1, 1, 0, 0)) {
        self.textureName = textureName
        self.region = region
    }
}

extension SkinImage {
    private enum CodingKeys: String, CodingKey {
        case textureName, region
    }

    /// Both fields may be left out: the white texture, whole.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            textureName: try container.decodeIfPresent(String.self, forKey: .textureName),
            region: try container.decodeIfPresent(Vec4.self, forKey: .region) ?? Vec4(1, 1, 0, 0))
    }
}

/// How a skin fills one ``Slot``: the quad's placement on the bone and an
/// image per variant the slot names.
public struct SkinPart: Codable, Equatable, Sendable {
    /// Quad size in world units, before the skeleton's scale.
    public var size: Vec2
    /// Quad centre in bone space. A box that runs along the bone uses `Vec2(length / 2, 0)`.
    public var offset: Vec2
    /// Extra rotation relative to the bone, usually 0.
    public var rotation: Float
    public var tint: Vec4
    /// One image per variant name. ``Slot/defaultVariant`` is required.
    public var images: [String: SkinImage]

    public init(
        size: Vec2,
        offset: Vec2,
        rotation: Float = 0,
        tint: Vec4 = Vec4(1, 1, 1, 1),
        images: [String: SkinImage]
    ) {
        self.size = size
        self.offset = offset
        self.rotation = rotation
        self.tint = tint
        self.images = images
    }

    /// A part with one image for the `default` variant.
    public init(
        size: Vec2,
        offset: Vec2,
        rotation: Float = 0,
        tint: Vec4 = Vec4(1, 1, 1, 1),
        textureName: String? = nil,
        region: Vec4 = Vec4(1, 1, 0, 0)
    ) {
        self.init(size: size, offset: offset, rotation: rotation, tint: tint,
                  images: [Slot.defaultVariant: SkinImage(textureName: textureName, region: region)])
    }
}

extension SkinPart {
    private enum CodingKeys: String, CodingKey {
        case size, offset, rotation, tint, images
    }

    /// `rotation` and `tint` may be left out (``AnimationFiles``).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            size: try container.decode(Vec2.self, forKey: .size),
            offset: try container.decode(Vec2.self, forKey: .offset),
            rotation: try container.decodeIfPresent(Float.self, forKey: .rotation) ?? 0,
            tint: try container.decodeIfPresent(Vec4.self, forKey: .tint) ?? Vec4(1, 1, 1, 1),
            images: try container.decode([String: SkinImage].self, forKey: .images))
    }
}

/// The art for a rig: one ``SkinPart`` per slot it fills, keyed by slot name.
///
/// A rig's clips name bones and slots, never images, so one rig with one set
/// of clips plays every skin: `thug1`, `thug2`, `boss`. A slot the skin
/// leaves out is not drawn. Pure data; check it against a rig with
/// ``validate(for:)``.
public struct Skin: Codable, Equatable, Sendable {
    public var name: String
    public var parts: [String: SkinPart]

    public init(name: String, parts: [String: SkinPart]) {
        self.name = name
        self.parts = parts
    }

    /// Throws a problem if there is one: a part naming a slot the rig lacks,
    /// a part without an image for `default`, or an image for a variant the
    /// slot doesn't name. A variant a part has no image for shows `default`.
    /// Allocates nothing (``SkeletonComponent/use(skin:)`` runs it every switch).
    public func validate(for definition: SkeletonDefinition) throws {
        for (slotName, part) in parts {
            guard let slot = definition.slots.first(where: { $0.name == slotName }) else {
                throw SkeletonError.unknownSlot(slotName)
            }
            guard part.images[Slot.defaultVariant] != nil else {
                throw SkeletonError.skinMissingDefault(slot: slotName)
            }
            for variant in part.images.keys where !slot.variants.contains(variant) {
                throw SkeletonError.unknownVariant(slot: slotName, variant: variant)
            }
        }
    }
}
