//
//  ClipEditor+SlotKeys.swift
//  MotionatorKit
//
//  Created by Matt Casanova on 10/23/26.
//

import Foundation
import LiquidMetal2D

/// Slot keys: a slot's variant, visibility and draw order step from key to
/// key (`StepKey`, no easing), so these never touch the bone tracks' easing.
public extension ClipEditor {
    /// A slot's stepped channels.
    enum SlotChannel: Hashable, Sendable, CaseIterable {
        case variant, visible, drawOrder
    }

    /// A slot key's value; it says which channel it belongs to.
    enum SlotKeyValue: Equatable, Sendable {
        case variant(String)
        case visible(Bool)
        case drawOrder(Int)

        public var channel: SlotChannel {
            switch self {
            case .variant: .variant
            case .visible: .visible
            case .drawOrder: .drawOrder
            }
        }
    }

    /// A key's value; it says which channel it belongs to.
    public enum KeyValue: Equatable, Sendable {
        case rotation(Float)
        case position(Vec2)

        public var channel: Channel {
            switch self {
            case .rotation: .rotation
            case .position: .position
            }
        }
    }

    /// Writes a slot key, replacing one at the same time; the keys stay in
    /// time order. A slot with no track gets one. Step keys have no easing.
    static func settingSlotKey(
        _ clip: AnimationClip, slot: String, time: Float, value: SlotKeyValue
    ) -> AnimationClip {
        var clip = clip
        let index = indexOfSlotTrack(for: slot, in: &clip)
        switch value {
        case .variant(let variant):
            clip.slots[index].variant = insertingStep(
                StepKey(time: time, value: variant), into: clip.slots[index].variant)
        case .visible(let visible):
            clip.slots[index].visible = insertingStep(
                StepKey(time: time, value: visible), into: clip.slots[index].visible)
        case .drawOrder(let order):
            clip.slots[index].drawOrder = insertingStep(
                StepKey(time: time, value: order), into: clip.slots[index].drawOrder)
        }
        return clip
    }

    static func removingSlotKeys(_ clip: AnimationClip, _ keys: Set<SlotKeyRef>) -> AnimationClip {
        var clip = clip
        for key in keys {
            guard let index = clip.slots.firstIndex(where: { $0.slot == key.slot }) else { continue }
            switch key.channel {
            case .variant: clip.slots[index].variant.removeAll { isSameTime($0.time, key.time) }
            case .visible: clip.slots[index].visible.removeAll { isSameTime($0.time, key.time) }
            case .drawOrder: clip.slots[index].drawOrder.removeAll { isSameTime($0.time, key.time) }
            }
        }
        clip.slots.removeAll(where: hasNoKeys)
        return clip
    }

    /// Shifts the slot keys by `delta`, clamped to the clip; a moved key
    /// replaces a stationary one it lands on.
    static func movingSlotKeys(
        _ clip: AnimationClip, _ keys: Set<SlotKeyRef>, by delta: Float
    ) -> AnimationClip {
        var moved = removingSlotKeys(clip, keys)
        for key in keys {
            guard let value = slotKey(in: clip, key) else { continue }
            let time = GameMath.clamp(value: key.time + delta, low: 0, high: clip.duration)
            moved = settingSlotKey(moved, slot: key.slot, time: time, value: value)
        }
        return moved
    }

    /// Copies the slot keys `delta` later (or earlier), replacing what they land on.
    static func duplicatingSlotKeys(
        _ clip: AnimationClip, _ keys: Set<SlotKeyRef>, by delta: Float
    ) -> AnimationClip {
        var clip = clip
        for key in keys {
            guard let value = slotKey(in: clip, key) else { continue }
            let time = GameMath.clamp(value: key.time + delta, low: 0, high: clip.duration)
            clip = settingSlotKey(clip, slot: key.slot, time: time, value: value)
        }
        return clip
    }

    /// Every slot key within `tolerance` of `time`.
    static func slotKeys(
        in clip: AnimationClip, at time: Float, tolerance: Float = timeTolerance
    ) -> Set<SlotKeyRef> {
        allSlotKeys(in: clip).filter { abs($0.time - time) <= tolerance }
    }

    /// All the clip's slot keys.
    static func allSlotKeys(in clip: AnimationClip) -> Set<SlotKeyRef> {
        var found: Set<SlotKeyRef> = []
        for track in clip.slots {
            for key in track.variant { found.insert(SlotKeyRef(slot: track.slot, channel: .variant, time: key.time)) }
            for key in track.visible { found.insert(SlotKeyRef(slot: track.slot, channel: .visible, time: key.time)) }
            for key in track.drawOrder {
                found.insert(SlotKeyRef(slot: track.slot, channel: .drawOrder, time: key.time))
            }
        }
        return found
    }

    /// The slot key's value, if it exists.
    static func slotKey(in clip: AnimationClip, _ ref: SlotKeyRef) -> SlotKeyValue? {
        guard let track = clip.slots.first(where: { $0.slot == ref.slot }) else { return nil }
        switch ref.channel {
        case .variant: return track.variant.first { isSameTime($0.time, ref.time) }.map { .variant($0.value) }
        case .visible: return track.visible.first { isSameTime($0.time, ref.time) }.map { .visible($0.value) }
        case .drawOrder: return track.drawOrder.first { isSameTime($0.time, ref.time) }.map { .drawOrder($0.value) }
        }
    }

    /// Keys `slot`'s variant (and its visibility and draw order when they
    /// are off the rig default or the track already keys them) from `state`
    /// at `time`: a manual key, the slot's `keyingBone`.
    static func keyingSlot(
        _ clip: AnimationClip, slot index: Int, state: SlotState, rig: SkeletonDefinition, at time: Float
    ) -> AnimationClip {
        let slot = rig.slots[index]
        guard slot.variants.indices.contains(state.variant) else { return clip }
        var clip = settingSlotKey(clip, slot: slot.name, time: time, value: .variant(slot.variants[state.variant]))
        let track = clip.slots.first { $0.slot == slot.name }
        if !state.visible || track.map({ !$0.visible.isEmpty }) == true {
            clip = settingSlotKey(clip, slot: slot.name, time: time, value: .visible(state.visible))
        }
        if state.drawOrder != slot.drawOrder || track.map({ !$0.drawOrder.isEmpty }) == true {
            clip = settingSlotKey(clip, slot: slot.name, time: time, value: .drawOrder(state.drawOrder))
        }
        return clip
    }

    /// Whether the slot's track keys `channel` anywhere.
    static func keys(_ channel: SlotChannel, of slot: String, in clip: AnimationClip) -> Bool {
        guard let track = clip.slots.first(where: { $0.slot == slot }) else { return false }
        switch channel {
        case .variant: return !track.variant.isEmpty
        case .visible: return !track.visible.isEmpty
        case .drawOrder: return !track.drawOrder.isEmpty
        }
    }

    // MARK: - Private

    private static func indexOfSlotTrack(for slot: String, in clip: inout AnimationClip) -> Int {
        if let index = clip.slots.firstIndex(where: { $0.slot == slot }) { return index }
        clip.slots.append(SlotTrack(slot: slot))
        return clip.slots.count - 1
    }

    static func hasNoKeys(_ track: SlotTrack) -> Bool {
        track.variant.isEmpty && track.visible.isEmpty && track.drawOrder.isEmpty
    }

    /// A step key in time order, replacing one at the same time.
    private static func insertingStep<Value>(_ key: StepKey<Value>, into keys: [StepKey<Value>]) -> [StepKey<Value>] {
        var keys = keys
        if let existing = keys.firstIndex(where: { isSameTime($0.time, key.time) }) {
            keys[existing] = key
            return keys
        }
        keys.insert(key, at: keys.firstIndex { $0.time > key.time } ?? keys.count)
        return keys
    }
}

/// One slot key: a slot, a stepped channel and a time.
public struct SlotKeyRef: Hashable, Sendable {
    public var slot: String
    public var channel: ClipEditor.SlotChannel
    public var time: Float

    public init(slot: String, channel: ClipEditor.SlotChannel, time: Float) {
        self.slot = slot
        self.channel = channel
        self.time = time
    }
}
