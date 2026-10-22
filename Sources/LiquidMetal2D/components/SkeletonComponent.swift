//
//  SkeletonComponent.swift
//  LiquidMetal2D
//
//  Created by Matt Casanova on 9/21/26.
//

import Foundation

/// Puts an animated skeleton on a ``GameObj``.
///
/// The object this is attached to is the skeleton's root: its `position`,
/// `rotation`, `zOrder` and `isActive` place the whole figure. It is never
/// drawn itself. Each ``Slot`` in the rig becomes one ordinary ``GameObj``
/// in ``parts``, carrying an ``AlphaBlendComponent`` that shows what the
/// ``skin`` puts there; every ``update(dt:)`` writes those parts' position,
/// rotation, scale and zOrder. Submit the parts with the rest of the scene:
///
/// ```swift
/// skeleton.update(dt: dt)
/// renderer.submit(objects: world + skeleton.parts)
/// ```
///
/// Size the figure with ``scale``, not the root object's `scale` — a fresh
/// `GameObj` has a scale of (0, 0), and the root is not drawn anyway.
///
/// A clip's slot keys (``SlotTrack``) drive each part's variant image,
/// visibility and draw order through the animator's pose. A part draws when
/// the root is active, the clip (or rig default) says it is visible,
/// ``setVisible(_:slot:)`` hasn't hidden it, and the skin has art for it.
public final class SkeletonComponent: Component {
    public unowned let parent: GameObj
    public let definition: SkeletonDefinition
    public let animator: Animator
    /// One drawn object per slot, in the rig's slot order.
    public let parts: [GameObj]
    /// The art the parts show. Change it with ``use(skin:)``.
    public private(set) var skin: Skin

    /// Uniform size multiplier for the whole figure.
    public var scale: Float = 1
    /// Mirrors the figure left to right about the root. Rigs face +x.
    public var flipX = false
    /// Two-bone IK chains, applied in order on top of the animation every
    /// ``update(dt:)``. The animator's own pose is left as the clips made it.
    /// Move a target in place (`ikConstraints[0].target = touch`); that
    /// doesn't allocate.
    public var ikConstraints: [IKConstraint] = []

    /// World-z step between draw orders. Small enough that perspective
    /// size changes are invisible; keep a character's parts within ±0.05 of its root.
    public static let zStep: Float = 0.001

    private let defaultTextureID: Int
    private let textureIDs: [String: Int]
    /// Each part's blend component, so the per-frame code never searches a component bag.
    private let blends: [AlphaBlendComponent]

    private var boneWorld: [RigidTransform2D]
    /// The animated pose with IK applied. Only used while there are constraints.
    private var ikPose: Pose
    /// One flag per slot. Hiding a part only stops it drawing; the bones keep animating.
    private var visible: [Bool]
    /// Each slot's variant, keyed visibility and draw order from the last pose
    /// placed: the animator's, or the one given to ``place(pose:)``.
    private var slotStates: [SlotState]

    // What the skin says about each slot, copied out so a frame reads plain arrays.
    private var partInSkin: [Bool]
    private var partSize: [Vec2]
    private var partOffset: [Vec2]
    private var partRotation: [Float]
    /// Texture id and region per slot and variant, `slot * variantStride + variant`.
    private var variantTextureIDs: [Int]
    private var variantRegions: [Vec4]
    private let variantStride: Int

    /// - Parameters:
    ///   - skin: The art for the rig's slots; a slot it leaves out is not drawn.
    ///   - defaultTextureID: Used for images with no `textureName` —
    ///     normally `renderer.defaultTextureId`, the 1×1 white texture.
    ///   - textureIDs: Texture ID for each `textureName` any skin this
    ///     component will wear uses.
    ///   - layerCount: Animator layers; 2 covers a base clip plus one override.
    /// - Throws: ``SkeletonError`` if the rig is invalid, the skin doesn't fit
    ///   it, or the skin names a texture missing from `textureIDs`.
    public init(
        parent: GameObj,
        definition: SkeletonDefinition,
        skin: Skin,
        defaultTextureID: Int,
        textureIDs: [String: Int] = [:],
        layerCount: Int = 2
    ) throws {
        try definition.validate()

        let slotCount = definition.slots.count
        self.parent = parent
        self.definition = definition
        self.animator = Animator(definition: definition, layerCount: layerCount)
        self.skin = skin
        self.defaultTextureID = defaultTextureID
        self.textureIDs = textureIDs
        self.boneWorld = Array(repeating: .identity, count: definition.bones.count)
        self.ikPose = Pose(restOf: definition)
        self.visible = Array(repeating: true, count: slotCount)
        self.slotStates = definition.slots.map { SlotState(drawOrder: $0.drawOrder) }
        self.partInSkin = Array(repeating: false, count: slotCount)
        self.partSize = Array(repeating: Vec2(), count: slotCount)
        self.partOffset = Array(repeating: Vec2(), count: slotCount)
        self.partRotation = Array(repeating: 0, count: slotCount)
        self.variantStride = max(definition.maxVariantCount, 1)
        self.variantTextureIDs = Array(repeating: defaultTextureID, count: slotCount * variantStride)
        self.variantRegions = Array(repeating: Vec4(1, 1, 0, 0), count: slotCount * variantStride)

        var parts: [GameObj] = []
        var blends: [AlphaBlendComponent] = []
        for _ in definition.slots {
            let part = GameObj()
            let blend = AlphaBlendComponent(parent: part, textureID: defaultTextureID)
            part.add(blend)
            parts.append(part)
            blends.append(blend)
        }
        self.parts = parts
        self.blends = blends

        try use(skin: skin)
        placeParts()
    }

    /// Advances the animation, applies ``ikConstraints``, and moves every part to match.
    public func update(dt: Float) {
        animator.update(dt: dt)
        placeParts()
    }

    /// Where bone `index` is in the world after the last update, with scale,
    /// flip and the root applied. The bone's tip is `apply(to: Vec2(length * scale, 0))`.
    /// Use it for muzzle points, hit tests, or placing an object in a hand.
    public func worldTransform(ofBone index: Int) -> RigidTransform2D {
        precondition(boneWorld.indices.contains(index),
                     "Rig has \(boneWorld.count) bones; there is no bone \(index)")
        return placeInWorld(RigidTransform2D(
            position: boneWorld[index].position * scale,
            rotation: boneWorld[index].rotation))
    }

    // MARK: - Skins

    /// Dresses the figure in another skin at once: every part takes the new
    /// skin's image, size, offset, angle and tint; a slot the skin leaves out
    /// stops drawing. Allocates nothing, so a game can switch every frame.
    /// - Throws: ``SkeletonError`` if the skin doesn't fit the rig or names a
    ///   texture missing from the `textureIDs` given at init. Nothing changes then.
    public func use(skin newSkin: Skin) throws {
        try newSkin.validate(for: definition)
        for part in newSkin.parts.values {
            for image in part.images.values {
                if let name = image.textureName, textureIDs[name] == nil {
                    throw SkeletonError.unknownTexture(name)
                }
            }
        }

        for (index, slot) in definition.slots.enumerated() {
            guard let part = newSkin.parts[slot.name] else {
                partInSkin[index] = false
                continue
            }
            partInSkin[index] = true
            partSize[index] = part.size
            partOffset[index] = part.offset
            partRotation[index] = part.rotation
            blends[index].tintColor = part.tint

            guard let fallback = part.images[Slot.defaultVariant] else {
                preconditionFailure(
                    "Skin \(newSkin.name) has no default image for \(slot.name); validate(for:) passed it")
            }
            for (variant, variantName) in slot.variants.enumerated() {
                let image = part.images[variantName] ?? fallback
                let table = index * variantStride + variant
                variantTextureIDs[table] = textureID(for: image)
                variantRegions[table] = image.region
            }
        }
        skin = newSkin
        layOutParts()
    }

    /// The id for an image's texture: the default texture when it names none.
    /// Only called after ``use(skin:)`` has checked every name, so a miss is a programmer error.
    private func textureID(for image: SkinImage) -> Int {
        guard let name = image.textureName else { return defaultTextureID }
        guard let id = textureIDs[name] else {
            preconditionFailure("Texture \(name) was checked a moment ago and is now missing from textureIDs")
        }
        return id
    }

    // MARK: - Visibility

    /// Shows or hides one part from game code — a sword that has been thrown,
    /// a sheathed weapon. Takes effect at once. The part still follows its
    /// bone while hidden. A clip's `visible` keys are a second switch: the
    /// part draws only when both say so.
    public func setVisible(_ isVisible: Bool, slot index: Int) {
        precondition(visible.indices.contains(index),
                     "Rig has \(visible.count) slots; there is no slot \(index)")
        visible[index] = isVisible
        parts[index].isActive = isDrawn(index)
    }

    /// Shows or hides one part by slot name.
    public func setVisible(_ isVisible: Bool, slot name: String) throws {
        setVisible(isVisible, slot: try definition.slotIndex(named: name))
    }

    /// The flag ``setVisible(_:slot:)`` set, not whether the part is drawn.
    public func isVisible(slot index: Int) -> Bool {
        precondition(visible.indices.contains(index),
                     "Rig has \(visible.count) slots; there is no slot \(index)")
        return visible[index]
    }

    private func isDrawn(_ index: Int) -> Bool {
        parent.isActive && visible[index] && partInSkin[index] && slotStates[index].visible
    }

    // MARK: - Placement

    /// Places the parts from `pose`, bones and slots, right now, bypassing
    /// the animator and the IK constraints: for a tool that samples or edits
    /// poses itself. The next ``update(dt:)`` places them from the animator again.
    public func place(pose: Pose) {
        precondition(pose.local.count == definition.bones.count && pose.slots.count == definition.slots.count,
                     "Pose has \(pose.local.count) bones and \(pose.slots.count) slots; "
                        + "the rig has \(definition.bones.count) and \(definition.slots.count)")
        copySlotStates(from: pose)
        SkeletonSolver.solveWorld(definition: definition, pose: pose, root: .identity, into: &boneWorld)
        layOutParts()
    }

    private func placeParts() {
        let pose = animator.pose
        copySlotStates(from: pose)
        if ikConstraints.isEmpty {
            SkeletonSolver.solveWorld(definition: definition, pose: pose, root: .identity, into: &boneWorld)
        } else {
            solveWithIK(from: pose)
        }
        layOutParts()
    }

    /// Element by element, so the stored array never shares the pose's storage.
    private func copySlotStates(from pose: Pose) {
        for index in slotStates.indices {
            slotStates[index] = pose.slots[index]
        }
    }

    /// Every part at its bone's place in `boneWorld`, sized and offset as the
    /// skin says, showing the variant, visibility and draw order of `slotStates`.
    private func layOutParts() {
        for (index, slot) in definition.slots.enumerated() {
            let part = parts[index]
            let bone = boneWorld[slot.bone]
            let size = partSize[index]
            let state = slotStates[index]
            let centre = (bone.position + partOffset[index].rotated(by: bone.rotation)) * scale
            let placed = placeInWorld(RigidTransform2D(
                position: centre, rotation: bone.rotation + partRotation[index]))

            precondition(state.variant >= 0 && state.variant < slot.variants.count,
                         "Slot \(slot.name) has \(slot.variants.count) variants; there is no variant \(state.variant)")
            let table = index * variantStride + state.variant
            blends[index].textureID = variantTextureIDs[table]
            blends[index].texTrans = variantRegions[table]
            part.transform = Transform2D(
                placed,
                scale: Vec2(size.x, flipX ? -size.y : size.y) * scale,
                zOrder: parent.zOrder + Float(state.drawOrder) * Self.zStep)
            part.isActive = isDrawn(index)
        }
    }

    // MARK: - IK

    /// Solves the bones once per constraint, since each chain starts where the
    /// chains before it left its parent, then once more for the parts. A
    /// dozen bones per solve: nothing next to drawing them.
    private func solveWithIK(from pose: Pose) {
        ikPose.copyValues(from: pose)
        for constraint in ikConstraints {
            SkeletonSolver.solveWorld(definition: definition, pose: ikPose, root: .identity, into: &boneWorld)
            apply(constraint)
        }
        SkeletonSolver.solveWorld(definition: definition, pose: ikPose, root: .identity, into: &boneWorld)
    }

    /// Rotates the chain's two bones in ``ikPose``, working in skeleton space
    /// (unscaled, unflipped, root at the origin) like the rest of the solve.
    private func apply(_ constraint: IKConstraint) {
        guard constraint.weight > 0 else { return }
        precondition(boneWorld.indices.contains(constraint.upper) && boneWorld.indices.contains(constraint.lower),
                     "IK constraint on bones \(constraint.upper) and \(constraint.lower); "
                        + "this rig has \(boneWorld.count). Was it built for another rig?")

        // The lower bone's joint, in the upper bone's space. It usually sits at
        // (upper length, 0); if it sits off that axis, turn the upper bone so
        // the joint still lands on the solved line.
        let joint = ikPose.local[constraint.lower].position
        let jointAngle = atan2(joint.y, joint.x)
        let solved = TwoBoneIK.solve(
            root: boneWorld[constraint.upper].position,
            upperLength: simd_length(joint),
            lowerLength: definition.bones[constraint.lower].length,
            target: skeletonSpace(constraint.target),
            bendPositive: constraint.bendPositive)
        let parentRotation = definition.bones[constraint.upper].parent.map { boneWorld[$0].rotation } ?? 0

        blend(bone: constraint.upper, to: solved.upper - jointAngle - parentRotation, weight: constraint.weight)
        blend(bone: constraint.lower, to: solved.lowerLocal + jointAngle, weight: constraint.weight)
    }

    private func blend(bone: Int, to rotation: Float, weight: Float) {
        let animated = ikPose.local[bone].rotation
        ikPose.local[bone].rotation = weight >= 1
            ? rotation
            : GameMath.lerpAngle(a: animated, b: rotation, t: weight)
    }

    /// World to skeleton space, the inverse of ``placeInWorld(_:)``: undo the
    /// root, mirror back if flipped, undo the scale.
    private func skeletonSpace(_ world: Vec2) -> Vec2 {
        precondition(scale != 0, "IK can't map a target onto a skeleton of scale 0")
        var local = (world - parent.position).rotated(by: -parent.rotation)
        if flipX {
            local.x = -local.x
        }
        return local / scale
    }

    /// Skeleton space to world: mirror if flipped, then the root's rotation and position.
    ///
    /// Mirroring a quad drawn with rotation θ and scale (sx, sy) gives rotation
    /// π − θ with scale (sx, −sy); ``placeParts()`` negates the y scale.
    private func placeInWorld(_ local: RigidTransform2D) -> RigidTransform2D {
        var position = local.position
        var rotation = local.rotation
        if flipX {
            position.x = -position.x
            rotation = GameMath.pi - rotation
        }
        return RigidTransform2D(
            position: parent.position + position.rotated(by: parent.rotation),
            rotation: rotation + parent.rotation)
    }
}
