//
//  SkeletonDefinition.swift
//  LiquidMetal2D
//
//  Created by Matt Casanova on 9/21/26.
//

/// One bone in a ``SkeletonDefinition``.
///
/// A bone points along its own +x axis. `rest.position` is measured in the
/// parent bone's space from the parent's origin, so a child hung off the tip
/// of its parent has `rest.position == Vec2(parentLength, 0)`.
public struct Bone: Codable, Equatable, Sendable {
    public var name: String
    /// Index of the parent bone in ``SkeletonDefinition/bones``, or `nil` for a root.
    /// Must be lower than this bone's own index.
    public var parent: Int?
    public var length: Float
    /// The bone's local transform in the rest pose.
    public var rest: RigidTransform2D

    public init(name: String, parent: Int?, length: Float, rest: RigidTransform2D) {
        self.name = name
        self.parent = parent
        self.length = length
        self.rest = rest
    }
}

/// A named place on a bone where a ``Skin`` puts a quad.
///
/// The rig keeps only what the animation needs: which bone, the draw order
/// (clips key it, so it must mean the same thing on every skin) and the
/// names of the variants a clip may switch between (`default`, `closed`,
/// `open`). Size, offset and images live in the skin's ``SkinPart``.
public struct Slot: Codable, Equatable, Sendable {
    /// The variant every slot has, at index 0: what a skin must supply.
    public static let defaultVariant = "default"

    public var name: String
    /// Index of the bone this slot follows.
    public var bone: Int
    /// Higher draws later, on top.
    public var drawOrder: Int
    /// Variant names, `default` first. A clip keys these by name.
    public var variants: [String]

    public init(name: String, bone: Int, drawOrder: Int = 0, variants: [String] = [Slot.defaultVariant]) {
        self.name = name
        self.bone = bone
        self.drawOrder = drawOrder
        self.variants = variants
    }

    /// The index of a variant by name, or `nil`.
    public func variantIndex(named variant: String) -> Int? {
        variants.firstIndex(of: variant)
    }
}

extension Slot {
    private enum CodingKeys: String, CodingKey {
        case name, bone, drawOrder, variants
    }

    /// A file may leave out `drawOrder` (0) and `variants` (`["default"]`) (``AnimationFiles``).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            bone: try container.decode(Int.self, forKey: .bone),
            drawOrder: try container.decodeIfPresent(Int.self, forKey: .drawOrder) ?? 0,
            variants: try container.decodeIfPresent([String].self, forKey: .variants) ?? [Slot.defaultVariant])
    }
}

/// Everything that goes wrong with a rig, a skin or a clip, by name.
public enum SkeletonError: Error, Equatable {
    case noBones
    case parentNotBeforeChild(bone: String)
    case duplicateBoneName(String)
    case unknownBone(String)
    case slotBoneOutOfRange(slot: String)
    case keysNotSorted(bone: String)
    /// A clip's slot track has keys out of time order on one of its channels.
    case slotKeysNotSorted(slot: String)
    /// A clip has two slot tracks naming the same slot.
    case duplicateSlotTrack(slot: String)
    case invalidDuration(clip: String)
    case unknownTexture(String)
    case eventOutOfRange(clip: String, event: String)
    case duplicateSlotName(String)
    case unknownSlot(String)
    /// A slot's variant list is empty or doesn't start with `default`.
    case variantsNotStartingWithDefault(slot: String)
    case duplicateVariantName(slot: String, variant: String)
    /// A skin or a clip names a variant the slot doesn't have.
    case unknownVariant(slot: String, variant: String)
    /// A skin part has no image for the `default` variant.
    case skinMissingDefault(slot: String)
    /// A rig file in the version 1 shape (no `version`, `attachments` carrying
    /// the image fields). Read it with ``AnimationFiles/migrate(rigV1:)``.
    case rigNeedsMigration
    /// A rig file from a newer engine than this one.
    case unsupportedRigVersion(Int)
    /// A clip file whose `version` this engine doesn't read (it reads 1 and 2).
    case unsupportedClipVersion(Int)
    /// An ``IKConstraint``'s lower bone isn't a child of its upper bone.
    case ikBonesNotChained(upper: String, lower: String)
    /// An ``IKConstraint`` segment is zero long: the lower bone sits on the
    /// upper bone's origin, or the lower bone has no length.
    case ikBoneHasNoLength(String)
}

/// A rig: bones stored parents-before-children, plus the slots a skin fills.
///
/// Pure data. Load it, call ``validate()``, then hand it to the solver or a
/// component with a ``Skin``.
public struct SkeletonDefinition: Codable, Equatable, Sendable {
    /// The rig file shape this engine writes. A file without a `version` is
    /// version 1 and needs ``AnimationFiles/migrate(rigV1:)``.
    public static let fileVersion = 2

    public var bones: [Bone]
    public var slots: [Slot]

    public init(bones: [Bone], slots: [Slot] = []) {
        self.bones = bones
        self.slots = slots
    }

    /// Throws the first problem found. A valid rig can be solved in one forward pass.
    public func validate() throws {
        guard !bones.isEmpty else { throw SkeletonError.noBones }

        var seenNames = Set<String>()
        for (index, bone) in bones.enumerated() {
            guard seenNames.insert(bone.name).inserted else {
                throw SkeletonError.duplicateBoneName(bone.name)
            }
            if let parent = bone.parent, !(0..<index).contains(parent) {
                throw SkeletonError.parentNotBeforeChild(bone: bone.name)
            }
        }

        var seenSlots = Set<String>()
        for slot in slots {
            guard bones.indices.contains(slot.bone) else {
                throw SkeletonError.slotBoneOutOfRange(slot: slot.name)
            }
            guard seenSlots.insert(slot.name).inserted else {
                throw SkeletonError.duplicateSlotName(slot.name)
            }
            guard slot.variants.first == Slot.defaultVariant else {
                throw SkeletonError.variantsNotStartingWithDefault(slot: slot.name)
            }
            var seenVariants = Set<String>()
            for variant in slot.variants where !seenVariants.insert(variant).inserted {
                throw SkeletonError.duplicateVariantName(slot: slot.name, variant: variant)
            }
        }
    }

    /// Looks up a slot by name.
    public func slotIndex(named name: String) throws -> Int {
        guard let index = slots.firstIndex(where: { $0.name == name }) else {
            throw SkeletonError.unknownSlot(name)
        }
        return index
    }

    /// Looks up a bone by name. Files refer to bones by name; runtime code by index.
    public func boneIndex(named name: String) throws -> Int {
        guard let index = bones.firstIndex(where: { $0.name == name }) else {
            throw SkeletonError.unknownBone(name)
        }
        return index
    }

    /// The longest variant list of any slot: a component sizes its per-variant tables by it.
    public var maxVariantCount: Int {
        slots.reduce(0) { max($0, $1.variants.count) }
    }
}

extension SkeletonDefinition {
    private enum CodingKeys: String, CodingKey {
        case version, bones, slots
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.fileVersion, forKey: .version)
        try container.encode(bones, forKey: .bones)
        try container.encode(slots, forKey: .slots)
    }

    /// Reads the version 2 shape. A file without a `version` is version 1 and
    /// throws ``SkeletonError/rigNeedsMigration`` rather than half-loading;
    /// `slots` may be left out (none).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard version >= Self.fileVersion else { throw SkeletonError.rigNeedsMigration }
        guard version == Self.fileVersion else { throw SkeletonError.unsupportedRigVersion(version) }
        self.init(
            bones: try container.decode([Bone].self, forKey: .bones),
            slots: try container.decodeIfPresent([Slot].self, forKey: .slots) ?? [])
    }
}
