//
//  RigEditor.swift
//  MotionatorKit
//
//  Created by Matt Casanova on 10/6/26.
//

import Foundation
import LiquidMetal2D

public enum RigEditError: Error, CustomStringConvertible, Equatable {
    case noSuchBone(Int)
    case noSuchSlot(Int)
    case noSuchSkin(Int)
    case noSuchVariant(slot: String, variant: String)
    case duplicateBoneName(String)
    case duplicateSlotName(String)
    case duplicateSkinName(String)
    case cycle(bone: String, parent: String)
    /// A clip keys the variant, so it cannot go.
    case variantKeyed(slot: String, variant: String, clip: String)
    case defaultVariantIsFixed(slot: String)
    case lastSkin
    case slotNotInSkin(slot: String, skin: String)

    public var description: String {
        switch self {
        case .noSuchBone(let index): "there is no bone \(index)"
        case .noSuchSlot(let index): "there is no slot \(index)"
        case .noSuchSkin(let index): "there is no skin \(index)"
        case .noSuchVariant(let slot, let variant): "\(slot) has no variant \(variant)"
        case .duplicateBoneName(let name): "a bone named \(name) exists"
        case .duplicateSlotName(let name): "a slot named \(name) exists"
        case .duplicateSkinName(let name): "a skin named \(name) exists"
        case .cycle(let bone, let parent): "\(parent) descends from \(bone); it cannot be its parent"
        case .variantKeyed(let slot, let variant, let clip):
            "\(clip) keys \(slot) to \(variant); remove those keys first"
        case .defaultVariantIsFixed(let slot): "\(slot)'s default variant keeps its name"
        case .lastSkin: "a character keeps at least one skin"
        case .slotNotInSkin(let slot, let skin): "skin \(skin) has no part for \(slot)"
        }
    }
}

/// Edits on a rig and its skins. Each returns the new value, validated;
/// bones stay parents-before-children, and slots, skins and clips follow a
/// renamed, removed or reordered bone or slot.
public enum RigEditor {
    public static func addingBone(
        _ rig: SkeletonDefinition, named name: String, parent: Int?, length: Float, rest: RigidTransform2D
    ) throws -> SkeletonDefinition {
        guard !rig.bones.contains(where: { $0.name == name }) else { throw RigEditError.duplicateBoneName(name) }
        if let parent { try checkBone(parent, in: rig) }
        var rig = rig
        rig.bones.append(Bone(name: name, parent: parent, length: length, rest: rest))
        try rig.validate()
        return rig
    }

    /// Removes a bone. Its children move to its parent and keep their world
    /// rest pose; its slots go, from every skin and clip; the clips lose its tracks.
    public static func removingBone(
        _ rig: SkeletonDefinition, _ index: Int, in clips: [AnimationClip], skins: [Skin]
    ) throws -> (rig: SkeletonDefinition, clips: [AnimationClip], skins: [Skin]) {
        try checkBone(index, in: rig)
        let removed = rig.bones[index]
        var rig = rig
        for child in rig.bones.indices where rig.bones[child].parent == index {
            rig.bones[child].parent = removed.parent
            rig.bones[child].rest = removed.rest.composed(with: rig.bones[child].rest)
        }
        let goneSlots = rig.slots.filter { $0.bone == index }.map(\.name)
        rig.slots.removeAll { $0.bone == index }
        rig.bones.remove(at: index)
        for bone in rig.bones.indices {
            if let parent = rig.bones[bone].parent, parent > index { rig.bones[bone].parent = parent - 1 }
        }
        for slot in rig.slots.indices where rig.slots[slot].bone > index {
            rig.slots[slot].bone -= 1
        }
        try rig.validate()
        var clips = clips
        for clip in clips.indices {
            clips[clip].tracks.removeAll { $0.bone == removed.name }
            clips[clip].slots.removeAll { goneSlots.contains($0.slot) }
        }
        var skins = skins
        for skin in skins.indices {
            for name in goneSlots { skins[skin].parts[name] = nil }
        }
        return (rig, clips, skins)
    }

    /// Moves a bone under another parent (nil: a root), keeping its world
    /// rest pose. The bones are reordered if the new parent came after it.
    public static func reparenting(
        _ rig: SkeletonDefinition, _ index: Int, to parent: Int?
    ) throws -> SkeletonDefinition {
        try checkBone(index, in: rig)
        if let parent {
            try checkBone(parent, in: rig)
            var ancestor: Int? = parent
            while let current = ancestor {
                guard current != index else {
                    throw RigEditError.cycle(bone: rig.bones[index].name, parent: rig.bones[parent].name)
                }
                ancestor = rig.bones[current].parent
            }
        }
        let world = restWorld(of: rig)
        var rig = rig
        rig.bones[index].parent = parent
        rig.bones[index].rest = parent.map { world[$0].inverted.composed(with: world[index]) } ?? world[index]
        return try reordered(rig)
    }

    /// Renames a bone; the clips' tracks follow.
    public static func renamingBone(
        _ rig: SkeletonDefinition, _ index: Int, to name: String, in clips: [AnimationClip]
    ) throws -> (rig: SkeletonDefinition, clips: [AnimationClip]) {
        try checkBone(index, in: rig)
        guard !rig.bones.contains(where: { $0.name == name }) else { throw RigEditError.duplicateBoneName(name) }
        let old = rig.bones[index].name
        var rig = rig
        rig.bones[index].name = name
        var clips = clips
        for clip in clips.indices {
            for track in clips[clip].tracks.indices where clips[clip].tracks[track].bone == old {
                clips[clip].tracks[track].bone = name
            }
        }
        return (rig, clips)
    }

    public static func settingRest(
        _ rig: SkeletonDefinition, _ index: Int, _ rest: RigidTransform2D
    ) throws -> SkeletonDefinition {
        try checkBone(index, in: rig)
        var rig = rig
        rig.bones[index].rest = rest
        return rig
    }

    public static func settingLength(
        _ rig: SkeletonDefinition, _ index: Int, _ length: Float
    ) throws -> SkeletonDefinition {
        try checkBone(index, in: rig)
        var rig = rig
        rig.bones[index].length = length
        try rig.validate()
        return rig
    }

    // MARK: - Slots

    /// A slot on `bone`, drawn on top of the others, with the `default`
    /// variant only. No skin fills it yet.
    public static func addingSlot(
        _ rig: SkeletonDefinition, named name: String, bone: Int
    ) throws -> SkeletonDefinition {
        try checkBone(bone, in: rig)
        guard !rig.slots.contains(where: { $0.name == name }) else { throw RigEditError.duplicateSlotName(name) }
        var rig = rig
        rig.slots.append(Slot(name: name, bone: bone, drawOrder: (rig.slots.map(\.drawOrder).max() ?? -1) + 1))
        try rig.validate()
        return rig
    }

    /// A slot from an image dropped on the viewport: the slot is named after
    /// the image (`arm`, then `arm 2`) and `skin` gets a part for it, sized
    /// from the image's pixels and centred on the bone.
    public static func addingSlot(
        _ rig: SkeletonDefinition, fromImage image: String, pixelSize: Vec2, pixelsPerUnit: Float, bone: Int,
        in skins: [Skin], skin: Int
    ) throws -> (rig: SkeletonDefinition, skins: [Skin]) {
        try checkSkin(skin, in: skins)
        var name = image
        var suffix = 2
        while rig.slots.contains(where: { $0.name == name }) {
            name = "\(image) \(suffix)"
            suffix += 1
        }
        let rig = try addingSlot(rig, named: name, bone: bone)
        let part = part(fromImage: image, pixelSize: pixelSize, pixelsPerUnit: pixelsPerUnit, bone: bone, rig: rig)
        return (rig, try settingPart(in: skins, skin: skin, slot: name, part, rig: rig))
    }

    /// A part showing `image` for `default`: sized from its pixels, centred on the bone.
    public static func part(
        fromImage image: String, pixelSize: Vec2, pixelsPerUnit: Float, bone: Int, rig: SkeletonDefinition
    ) -> SkinPart {
        precondition(pixelsPerUnit > 0, "pixelsPerUnit must be above zero")
        return SkinPart(
            size: pixelSize / pixelsPerUnit, offset: Vec2(rig.bones[bone].length / 2, 0), textureName: image)
    }

    /// Removes a slot: every skin loses its part for it and every clip its
    /// track for it.
    public static func removingSlot(
        _ rig: SkeletonDefinition, _ index: Int, in clips: [AnimationClip], skins: [Skin]
    ) throws -> (rig: SkeletonDefinition, clips: [AnimationClip], skins: [Skin]) {
        try checkSlot(index, in: rig)
        let name = rig.slots[index].name
        var rig = rig
        rig.slots.remove(at: index)
        var clips = clips
        for clip in clips.indices {
            clips[clip].slots.removeAll { $0.slot == name }
        }
        var skins = skins
        for skin in skins.indices {
            skins[skin].parts[name] = nil
        }
        return (rig, clips, skins)
    }

    /// Renames a slot; the skins' parts and the clips' tracks follow.
    public static func renamingSlot(
        _ rig: SkeletonDefinition, _ index: Int, to name: String, in clips: [AnimationClip], skins: [Skin]
    ) throws -> (rig: SkeletonDefinition, clips: [AnimationClip], skins: [Skin]) {
        try checkSlot(index, in: rig)
        guard !rig.slots.contains(where: { $0.name == name }) else { throw RigEditError.duplicateSlotName(name) }
        let old = rig.slots[index].name
        var rig = rig
        rig.slots[index].name = name
        var clips = clips
        for clip in clips.indices {
            for track in clips[clip].slots.indices where clips[clip].slots[track].slot == old {
                clips[clip].slots[track].slot = name
            }
        }
        var skins = skins
        for skin in skins.indices {
            if let part = skins[skin].parts.removeValue(forKey: old) { skins[skin].parts[name] = part }
        }
        return (rig, clips, skins)
    }

    /// Moves a slot to another bone. The skins' parts keep their placement,
    /// now relative to the new bone.
    public static func settingSlotBone(
        _ rig: SkeletonDefinition, _ index: Int, to bone: Int
    ) throws -> SkeletonDefinition {
        try checkSlot(index, in: rig)
        try checkBone(bone, in: rig)
        var rig = rig
        rig.slots[index].bone = bone
        return rig
    }

    /// Replaces a slot's variant list (`default` first, names unique). A
    /// variant a clip keys cannot go; a variant a skin has an image for
    /// loses that image.
    public static func settingVariants(
        of index: Int, _ rig: SkeletonDefinition, to variants: [String], in clips: [AnimationClip], skins: [Skin]
    ) throws -> (rig: SkeletonDefinition, skins: [Skin]) {
        try checkSlot(index, in: rig)
        let name = rig.slots[index].name
        var rig = rig
        rig.slots[index].variants = variants
        try rig.validate()
        for clip in clips {
            for track in clip.slots where track.slot == name {
                for key in track.variant where !variants.contains(key.value) {
                    throw RigEditError.variantKeyed(slot: name, variant: key.value, clip: clip.name)
                }
            }
        }
        var skins = skins
        for skin in skins.indices {
            guard var part = skins[skin].parts[name] else { continue }
            part.images = part.images.filter { variants.contains($0.key) }
            skins[skin].parts[name] = part
        }
        return (rig, skins)
    }

    /// Renames a variant; the clips' keys and the skins' images follow.
    /// `default` keeps its name.
    public static func renamingVariant(
        of index: Int, _ rig: SkeletonDefinition, from old: String, to new: String,
        in clips: [AnimationClip], skins: [Skin]
    ) throws -> (rig: SkeletonDefinition, clips: [AnimationClip], skins: [Skin]) {
        try checkSlot(index, in: rig)
        let name = rig.slots[index].name
        guard old != Slot.defaultVariant else { throw RigEditError.defaultVariantIsFixed(slot: name) }
        guard let position = rig.slots[index].variants.firstIndex(of: old) else {
            throw RigEditError.noSuchVariant(slot: name, variant: old)
        }
        var rig = rig
        rig.slots[index].variants[position] = new
        try rig.validate()
        var clips = clips
        for clip in clips.indices {
            for track in clips[clip].slots.indices where clips[clip].slots[track].slot == name {
                for key in clips[clip].slots[track].variant.indices
                where clips[clip].slots[track].variant[key].value == old {
                    clips[clip].slots[track].variant[key].value = new
                }
            }
        }
        var skins = skins
        for skin in skins.indices {
            guard var part = skins[skin].parts[name], let image = part.images.removeValue(forKey: old) else { continue }
            part.images[new] = image
            skins[skin].parts[name] = part
        }
        return (rig, clips, skins)
    }

    /// Sets one slot's draw order as typed; the others keep theirs.
    public static func settingDrawOrder(
        _ rig: SkeletonDefinition, _ index: Int, _ drawOrder: Int
    ) throws -> SkeletonDefinition {
        try checkSlot(index, in: rig)
        var rig = rig
        rig.slots[index].drawOrder = drawOrder
        return rig
    }

    /// Moves slots within the draw order (a list's move) and renumbers every
    /// `drawOrder` 0… in the new order. Indices are into ``slotsByDrawOrder(_:)``.
    public static func movingSlots(
        _ rig: SkeletonDefinition, from source: IndexSet, to destination: Int
    ) -> SkeletonDefinition {
        var ordered = slotsByDrawOrder(rig)
        ordered.move(fromOffsets: source, toOffset: destination)
        var rig = rig
        for (order, index) in ordered.enumerated() {
            rig.slots[index].drawOrder = order
        }
        return rig
    }

    /// Slot indices sorted by draw order, back to front.
    public static func slotsByDrawOrder(_ rig: SkeletonDefinition) -> [Int] {
        rig.slots.indices.sorted { rig.slots[$0].drawOrder < rig.slots[$1].drawOrder }
    }

    // MARK: - Skins

    /// An empty skin: no slot is drawn until it gets parts.
    public static func addingSkin(_ skins: [Skin], named name: String) throws -> [Skin] {
        try checkSkinName(name, in: skins)
        return skins + [Skin(name: name, parts: [:])]
    }

    /// A copy of a skin with every part: the way a second enemy starts.
    public static func duplicatingSkin(_ skins: [Skin], _ index: Int, named name: String) throws -> [Skin] {
        try checkSkin(index, in: skins)
        try checkSkinName(name, in: skins)
        var copy = skins[index]
        copy.name = name
        return skins + [copy]
    }

    /// A name no skin has: `name`, else `name 2`, `name 3`…
    public static func freeSkinName(_ name: String, in skins: [Skin]) -> String {
        var candidate = name
        var suffix = 2
        while skins.contains(where: { $0.name == candidate }) {
            candidate = "\(name) \(suffix)"
            suffix += 1
        }
        return candidate
    }

    /// Removes a skin; the last one stays.
    public static func removingSkin(_ skins: [Skin], _ index: Int) throws -> [Skin] {
        try checkSkin(index, in: skins)
        guard skins.count > 1 else { throw RigEditError.lastSkin }
        var skins = skins
        skins.remove(at: index)
        return skins
    }

    public static func renamingSkin(_ skins: [Skin], _ index: Int, to name: String) throws -> [Skin] {
        try checkSkin(index, in: skins)
        guard skins[index].name != name else { return skins }
        try checkSkinName(name, in: skins)
        var skins = skins
        skins[index].name = name
        return skins
    }

    /// Sets a skin's part for a slot, checked against the rig.
    public static func settingPart(
        in skins: [Skin], skin: Int, slot: String, _ part: SkinPart, rig: SkeletonDefinition
    ) throws -> [Skin] {
        try checkSkin(skin, in: skins)
        var skins = skins
        skins[skin].parts[slot] = part
        try skins[skin].validate(for: rig)
        return skins
    }

    /// Takes a slot out of a skin: that skin no longer draws it.
    public static func removingPart(in skins: [Skin], skin: Int, slot: String) throws -> [Skin] {
        try checkSkin(skin, in: skins)
        var skins = skins
        skins[skin].parts[slot] = nil
        return skins
    }

    /// Sets (or, with nil, removes) a part's image for a variant, checked
    /// against the rig: `default` cannot be removed and the variant must be
    /// one the slot names.
    public static func settingImage(
        in skins: [Skin], skin: Int, slot: String, variant: String, image: SkinImage?, rig: SkeletonDefinition
    ) throws -> [Skin] {
        try checkSkin(skin, in: skins)
        guard var part = skins[skin].parts[slot] else {
            throw RigEditError.slotNotInSkin(slot: slot, skin: skins[skin].name)
        }
        part.images[variant] = image
        return try settingPart(in: skins, skin: skin, slot: slot, part, rig: rig)
    }

    // MARK: - Helpers

    /// Every bone's rest transform in the rig's space.
    public static func restWorld(of rig: SkeletonDefinition) -> [RigidTransform2D] {
        var world: [RigidTransform2D] = []
        world.reserveCapacity(rig.bones.count)
        for bone in rig.bones {
            world.append(bone.parent.map { world[$0].composed(with: bone.rest) } ?? bone.rest)
        }
        return world
    }

    /// Bones in an order where every parent comes before its children
    /// (depth first from the roots), with slots and parents remapped.
    static func reordered(_ rig: SkeletonDefinition) throws -> SkeletonDefinition {
        var order: [Int] = []
        func visit(childrenOf parent: Int?) {
            for (index, bone) in rig.bones.enumerated() where bone.parent == parent {
                order.append(index)
                visit(childrenOf: index)
            }
        }
        visit(childrenOf: nil)
        guard order.count == rig.bones.count else {
            throw RigEditError.cycle(bone: rig.bones[order.count].name, parent: "?")
        }
        var newIndex = [Int](repeating: 0, count: rig.bones.count)
        for (position, old) in order.enumerated() { newIndex[old] = position }
        var reordered = rig
        reordered.bones = order.map { old in
            var bone = rig.bones[old]
            bone.parent = bone.parent.map { newIndex[$0] }
            return bone
        }
        for slot in reordered.slots.indices {
            reordered.slots[slot].bone = newIndex[reordered.slots[slot].bone]
        }
        try reordered.validate()
        return reordered
    }

    private static func checkBone(_ index: Int, in rig: SkeletonDefinition) throws {
        guard rig.bones.indices.contains(index) else { throw RigEditError.noSuchBone(index) }
    }

    private static func checkSlot(_ index: Int, in rig: SkeletonDefinition) throws {
        guard rig.slots.indices.contains(index) else { throw RigEditError.noSuchSlot(index) }
    }

    private static func checkSkin(_ index: Int, in skins: [Skin]) throws {
        guard skins.indices.contains(index) else { throw RigEditError.noSuchSkin(index) }
    }

    private static func checkSkinName(_ name: String, in skins: [Skin]) throws {
        guard !skins.contains(where: { $0.name == name }) else { throw RigEditError.duplicateSkinName(name) }
    }
}

public extension RigidTransform2D {
    /// The transform that undoes this one.
    var inverted: RigidTransform2D {
        let cosine = cos(-rotation)
        let sine = sin(-rotation)
        let position = Vec2(-(self.position.x * cosine - self.position.y * sine),
                            -(self.position.x * sine + self.position.y * cosine))
        return RigidTransform2D(position: position, rotation: -rotation)
    }
}
