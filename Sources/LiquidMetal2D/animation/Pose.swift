//
//  Pose.swift
//  LiquidMetal2D
//
//  Created by Matt Casanova on 9/21/26.
//

/// What one ``Slot`` shows at one moment: which variant, whether it is drawn,
/// and where it draws in the stack.
public struct SlotState: Equatable, Sendable {
    /// Index into the slot's ``Slot/variants``; 0 is `default`.
    public var variant: Int
    public var visible: Bool
    /// Higher draws later, on top. At rest it is the slot's ``Slot/drawOrder``.
    public var drawOrder: Int

    public init(variant: Int = 0, visible: Bool = true, drawOrder: Int) {
        self.variant = variant
        self.visible = visible
        self.drawOrder = drawOrder
    }
}

/// Each bone's local transform and each slot's state at one moment. One
/// entry per bone in ``local`` and one per slot in ``slots``, in the same
/// order as ``SkeletonDefinition/bones`` and ``SkeletonDefinition/slots``.
///
/// Sized once from a definition; every mutating call writes in place, so
/// animating a pose each frame allocates nothing.
public struct Pose: Equatable, Sendable {
    public var local: [RigidTransform2D]
    public var slots: [SlotState]

    /// A pose with every bone at its rest transform and every slot showing
    /// `default`, visible, at the slot's own draw order.
    public init(restOf definition: SkeletonDefinition) {
        local = definition.bones.map(\.rest)
        slots = definition.slots.map { SlotState(drawOrder: $0.drawOrder) }
    }

    /// Puts every bone back at its rest transform and every slot back to its
    /// rig default.
    public mutating func reset(to definition: SkeletonDefinition) {
        precondition(
            local.count == definition.bones.count,
            "Pose has \(local.count) bones but the definition has \(definition.bones.count)")
        precondition(
            slots.count == definition.slots.count,
            "Pose has \(slots.count) slots but the definition has \(definition.slots.count)")
        for index in local.indices {
            local[index] = definition.bones[index].rest
        }
        for index in slots.indices {
            slots[index] = SlotState(drawOrder: definition.slots[index].drawOrder)
        }
    }

    /// Copies every bone and slot from `other` in place, without reallocating.
    public mutating func copyValues(from other: Pose) {
        precondition(
            other.local.count == local.count,
            "Copying a pose of \(other.local.count) bones into one of \(local.count)")
        precondition(
            other.slots.count == slots.count,
            "Copying a pose of \(other.slots.count) slots into one of \(slots.count)")
        for index in local.indices {
            local[index] = other.local[index]
        }
        for index in slots.indices {
            slots[index] = other.slots[index]
        }
    }

    /// Sets this pose part way from `a` to `b`: positions blend linearly,
    /// rotations the short way round. Slots can't blend, so they step: up to
    /// and including the midpoint they are `a`'s, past it `b`'s.
    ///
    /// At `t <= 0` and `t >= 1` the ends are copied exactly, so a full-weight
    /// blend hands back a key of 4 rad as 4, not as the equivalent -2.28.
    public mutating func setBlend(from a: Pose, to b: Pose, t: Float) {
        precondition(
            a.local.count == local.count && b.local.count == local.count,
            "Blending poses of different sizes: \(a.local.count), \(b.local.count) into \(local.count)")
        precondition(
            a.slots.count == slots.count && b.slots.count == slots.count,
            "Blending poses of different slot counts: \(a.slots.count), \(b.slots.count) into \(slots.count)")
        if t <= 0 {
            copyValues(from: a)
            return
        }
        if t >= 1 {
            copyValues(from: b)
            return
        }
        for index in local.indices {
            local[index] = RigidTransform2D(
                position: GameMath.lerp(a: a.local[index].position, b: b.local[index].position, t: t),
                rotation: GameMath.lerpAngle(a: a.local[index].rotation, b: b.local[index].rotation, t: t))
        }
        let takeB = t > 0.5
        for index in slots.indices {
            slots[index] = takeB ? b.slots[index] : a.slots[index]
        }
    }
}
