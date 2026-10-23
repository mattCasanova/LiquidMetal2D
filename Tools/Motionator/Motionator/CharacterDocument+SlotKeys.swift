//
//  CharacterDocument+SlotKeys.swift
//  Motionator
//
//  Created by Matt Casanova on 10/23/26.
//

import Foundation
import LiquidMetal2D
import MotionatorKit

/// Keying a slot from the inspector in Animate mode, as document methods
/// so the inspector, the viewport's Key button and tests share them.
@MainActor
extension CharacterDocument {
    /// The slot's state at the playhead as shown: the clip sampled there
    /// with the pending (auto-key off) edits laid over it.
    func slotState(_ slot: Int, session: EditorSession) -> SlotState? {
        guard let clip = session.clip(in: character), character.rig.slots.indices.contains(slot),
              var pose = try? ClipEditor.pose(of: clip, rig: character.rig, at: session.playhead) else { return nil }
        session.applyingPendingSlotValues(to: &pose, rig: character.rig)
        return pose.slots[slot]
    }

    /// A slot edit in the inspector: with auto-key on it is a key at the
    /// playhead now; with it off it waits for Key.
    func keySlot(_ slot: Int, value: ClipEditor.SlotKeyValue, session: EditorSession, undoManager: UndoManager?) {
        guard character.rig.slots.indices.contains(slot), let clip = session.clip(in: character) else { return }
        let name = character.rig.slots[slot].name
        guard session.autoKey else {
            session.addPendingSlotValue(value, slot: name)
            return
        }
        let keyed = Self.keying(clip, slot: slot, values: [value], rig: character.rig, session: session)
        replaceClip(keyed, named: "Key Part", session: session, undoManager: undoManager)
    }

    /// The Key button's slot half: writes every pending slot value at the playhead.
    func writePendingSlotKeys(session: EditorSession, undoManager: UndoManager?) {
        guard !session.pendingSlotValues.isEmpty, var clip = session.clip(in: character) else {
            session.pendingSlotValues = [:]
            return
        }
        for (name, values) in session.pendingSlotValues.sorted(by: { $0.key < $1.key }) {
            guard let slot = character.rig.slots.firstIndex(where: { $0.name == name }) else { continue }
            clip = Self.keying(clip, slot: slot, values: values, rig: character.rig, session: session)
        }
        replaceClip(clip, named: "Key Pose", session: session, undoManager: undoManager)
        session.pendingSlotValues = [:]
    }

    /// Writes the values at the playhead. The first key on a channel of a
    /// looping clip, placed after time 0, also keys the value the channel
    /// showed before it at 0 (`keysLoopStart`), so the hold reads the same
    /// every lap.
    static func keying(
        _ clip: AnimationClip, slot index: Int, values: [ClipEditor.SlotKeyValue], rig: SkeletonDefinition,
        session: EditorSession
    ) -> AnimationClip {
        let slot = rig.slots[index]
        let before = try? ClipEditor.pose(of: clip, rig: rig, at: session.playhead)
        var clip = clip
        for value in values {
            if session.keysLoopStart, clip.loops, session.playhead > ClipEditor.timeTolerance,
               !ClipEditor.keys(value.channel, of: slot.name, in: clip), let state = before?.slots[index] {
                let shown: ClipEditor.SlotKeyValue? = switch value.channel {
                case .variant:
                    slot.variants.indices.contains(state.variant) ? .variant(slot.variants[state.variant]) : nil
                case .visible: .visible(state.visible)
                case .drawOrder: .drawOrder(state.drawOrder)
                }
                if let shown { clip = ClipEditor.settingSlotKey(clip, slot: slot.name, time: 0, value: shown) }
            }
            clip = ClipEditor.settingSlotKey(clip, slot: slot.name, time: session.playhead, value: value)
        }
        return clip
    }

    func replaceClip(_ edited: AnimationClip, named name: String, session: EditorSession, undoManager: UndoManager?) {
        edit(name, session: session, undoManager: undoManager) { character in
            if let index = character.clips.firstIndex(where: { $0.name == edited.name }) {
                character.clips[index] = edited
            }
        }
    }
}
