//
//  AnimationClip.swift
//  LiquidMetal2D
//
//  Created by Matt Casanova on 9/21/26.
//

/// The keys for one bone. Either channel may be empty, which leaves that
/// part of the bone at its rest transform.
///
/// Values are the bone's full local rotation and position, not offsets from rest.
public struct BoneTrack: Codable, Equatable, Sendable {
    /// Bone name. Files refer to bones by name; ``AnimationClip/resolved(for:)`` turns it into an index.
    public var bone: String
    public var rotation: [Keyframe<Float>]
    public var position: [Keyframe<Vec2>]

    public init(bone: String, rotation: [Keyframe<Float>] = [], position: [Keyframe<Vec2>] = []) {
        self.bone = bone
        self.rotation = rotation
        self.position = position
    }
}

extension BoneTrack {
    private enum CodingKeys: String, CodingKey { case bone, rotation, position }

    /// A file may leave out either channel; it has no keys (``AnimationFiles``).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            bone: try container.decode(String.self, forKey: .bone),
            rotation: try container.decodeIfPresent([Keyframe<Float>].self, forKey: .rotation) ?? [],
            position: try container.decodeIfPresent([Keyframe<Vec2>].self, forKey: .position) ?? [])
    }
}

/// The step keys for one slot: which variant it shows, whether it is drawn,
/// and its draw order. Any channel may be empty, and a channel claims nothing
/// before its first key: until then the layer below, or the rig's default,
/// shows. A hold from the start of the clip is a key at time 0.
public struct SlotTrack: Codable, Equatable, Sendable {
    /// Slot name. Files refer to slots by name; ``AnimationClip/resolved(for:)`` turns it into an index.
    public var slot: String
    /// Variant names from the slot's ``Slot/variants``.
    public var variant: [StepKey<String>]
    public var visible: [StepKey<Bool>]
    public var drawOrder: [StepKey<Int>]

    public init(
        slot: String,
        variant: [StepKey<String>] = [],
        visible: [StepKey<Bool>] = [],
        drawOrder: [StepKey<Int>] = []
    ) {
        self.slot = slot
        self.variant = variant
        self.visible = visible
        self.drawOrder = drawOrder
    }
}

extension SlotTrack {
    private enum CodingKeys: String, CodingKey { case slot, variant, visible, drawOrder }

    /// A file may leave out any channel; it has no keys (``AnimationFiles``).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            slot: try container.decode(String.self, forKey: .slot),
            variant: try container.decodeIfPresent([StepKey<String>].self, forKey: .variant) ?? [],
            visible: try container.decodeIfPresent([StepKey<Bool>].self, forKey: .visible) ?? [],
            drawOrder: try container.decodeIfPresent([StepKey<Int>].self, forKey: .drawOrder) ?? [])
    }
}

/// A named, keyframed animation, as stored in a file.
///
/// Resolve it against a rig once at load time, then play the ``ResolvedClip``.
public struct AnimationClip: Codable, Equatable, Sendable {
    /// The `version` every clip file is written with. A file without one is
    /// version 1: the same shape with no `slots`.
    public static let fileVersion = 2

    public var name: String
    /// Length in seconds. Must be greater than zero.
    public var duration: Float
    public var loops: Bool
    public var tracks: [BoneTrack]
    /// At most one track per slot.
    public var slots: [SlotTrack]
    /// Named moments reported through ``Animator/onEvent``. Any order; sorted on resolve.
    public var events: [AnimationEvent]

    public init(
        name: String,
        duration: Float,
        loops: Bool,
        tracks: [BoneTrack],
        slots: [SlotTrack] = [],
        events: [AnimationEvent] = []
    ) {
        self.name = name
        self.duration = duration
        self.loops = loops
        self.tracks = tracks
        self.slots = slots
        self.events = events
    }

    /// Checks the clip against `definition` and swaps bone, slot and variant
    /// names for indices, so sampling does no string lookups. A skin is never
    /// consulted: a clip means the same thing in every skin.
    public func resolved(for definition: SkeletonDefinition) throws -> ResolvedClip {
        guard duration > 0 else { throw SkeletonError.invalidDuration(clip: name) }

        let resolvedTracks = try tracks.map { track in
            guard track.rotation.isSortedByTime(), track.position.isSortedByTime() else {
                throw SkeletonError.keysNotSorted(bone: track.bone)
            }
            return ResolvedClip.Track(
                boneIndex: try definition.boneIndex(named: track.bone),
                rotation: track.rotation,
                position: track.position)
        }

        var trackedSlots = Set<Int>()
        let resolvedSlots = try slots.map { track in
            let slotIndex = try definition.slotIndex(named: track.slot)
            guard trackedSlots.insert(slotIndex).inserted else {
                throw SkeletonError.duplicateSlotTrack(slot: track.slot)
            }
            guard track.variant.isSortedByTime(), track.visible.isSortedByTime(), track.drawOrder.isSortedByTime()
            else {
                throw SkeletonError.slotKeysNotSorted(slot: track.slot)
            }
            let slot = definition.slots[slotIndex]
            let variants = try track.variant.map { key in
                guard let variant = slot.variantIndex(named: key.value) else {
                    throw SkeletonError.unknownVariant(slot: track.slot, variant: key.value)
                }
                return StepKey(time: key.time, value: variant)
            }
            return ResolvedClip.SlotTrack(
                slotIndex: slotIndex, variant: variants, visible: track.visible, drawOrder: track.drawOrder)
        }

        for event in events where !(0...duration).contains(event.time) {
            throw SkeletonError.eventOutOfRange(clip: name, event: event.name)
        }

        return ResolvedClip(
            name: name, duration: duration, loops: loops,
            boneCount: definition.bones.count, slotCount: definition.slots.count,
            tracks: resolvedTracks, slotTracks: resolvedSlots,
            events: events.sorted { $0.time < $1.time })
    }
}

extension AnimationClip {
    private enum CodingKeys: String, CodingKey { case version, name, duration, loops, tracks, slots, events }

    /// Writes the version 2 shape, `version` included.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.fileVersion, forKey: .version)
        try container.encode(name, forKey: .name)
        try container.encode(duration, forKey: .duration)
        try container.encode(loops, forKey: .loops)
        try container.encode(tracks, forKey: .tracks)
        try container.encode(slots, forKey: .slots)
        try container.encode(events, forKey: .events)
    }

    /// Reads versions 1 (no `version` key, or 1) and 2. A file may leave out
    /// `slots` and `events`; the clip has none (``AnimationFiles``).
    /// - Throws: ``SkeletonError/unsupportedClipVersion(_:)`` for any other version.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard (1...Self.fileVersion).contains(version) else {
            throw SkeletonError.unsupportedClipVersion(version)
        }
        self.init(
            name: try container.decode(String.self, forKey: .name),
            duration: try container.decode(Float.self, forKey: .duration),
            loops: try container.decode(Bool.self, forKey: .loops),
            tracks: try container.decode([BoneTrack].self, forKey: .tracks),
            slots: try container.decodeIfPresent([SlotTrack].self, forKey: .slots) ?? [],
            events: try container.decodeIfPresent([AnimationEvent].self, forKey: .events) ?? [])
    }
}

/// A clip ready to play against one rig: bone, slot and variant names already
/// turned into indices.
public struct ResolvedClip: Equatable, Sendable {
    struct Track: Equatable, Sendable {
        let boneIndex: Int
        let rotation: [Keyframe<Float>]
        let position: [Keyframe<Vec2>]
    }

    struct SlotTrack: Equatable, Sendable {
        let slotIndex: Int
        let variant: [StepKey<Int>]
        let visible: [StepKey<Bool>]
        let drawOrder: [StepKey<Int>]
    }

    public let name: String
    public let duration: Float
    public let loops: Bool
    let boneCount: Int
    let slotCount: Int
    let tracks: [Track]
    let slotTracks: [SlotTrack]
    /// Sorted by time.
    public let events: [AnimationEvent]

    /// Writes the clip's pose at `time` into `pose`.
    ///
    /// Every bone starts from rest and every slot from its rig default, then
    /// keyed channels overwrite them. A looping clip wraps `time`; a one-shot
    /// clip clamps it to `0...duration`.
    public func sample(at time: Float, definition: SkeletonDefinition, into pose: inout Pose) {
        precondition(
            definition.bones.count == boneCount && definition.slots.count == slotCount,
            "Clip \(name) was resolved for \(boneCount) bones and \(slotCount) slots, "
                + "sampled with \(definition.bones.count) and \(definition.slots.count)")

        pose.reset(to: definition)
        apply(at: time, onto: &pose)
    }

    /// Overwrites only the channels this clip has keys for, leaving every other
    /// bone and slot as it was. This is how an override layer sits on top of
    /// the one below.
    ///
    /// A bone channel holds its first key's value before that key. A slot
    /// channel is left alone until its first key: a key at `duration` shows
    /// when a one-shot clamps to its end, never on a loop (it wraps to 0).
    public func apply(at time: Float, onto pose: inout Pose) {
        precondition(
            pose.local.count == boneCount && pose.slots.count == slotCount,
            "Clip \(name) was resolved for \(boneCount) bones and \(slotCount) slots, "
                + "applied to a pose of \(pose.local.count) and \(pose.slots.count)")

        let t = loops
            ? GameMath.wrap(value: time, low: 0, high: duration)
            : GameMath.clamp(value: time, low: 0, high: duration)

        for track in tracks {
            if let rotation = track.rotation.sample(at: t, lerp: { GameMath.lerp(a: $0, b: $1, t: $2) }) {
                pose.local[track.boneIndex].rotation = rotation
            }
            if let position = track.position.sample(at: t, lerp: { GameMath.lerp(a: $0, b: $1, t: $2) }) {
                pose.local[track.boneIndex].position = position
            }
        }
        for track in slotTracks {
            if let variant = track.variant.sampleStep(at: t) {
                pose.slots[track.slotIndex].variant = variant
            }
            if let visible = track.visible.sampleStep(at: t) {
                pose.slots[track.slotIndex].visible = visible
            }
            if let drawOrder = track.drawOrder.sampleStep(at: t) {
                pose.slots[track.slotIndex].drawOrder = drawOrder
            }
        }
    }
}
