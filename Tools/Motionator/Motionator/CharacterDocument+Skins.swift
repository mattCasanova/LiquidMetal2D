//
//  CharacterDocument+Skins.swift
//  Motionator
//
//  Created by Matt Casanova on 10/23/26.
//

import Foundation
import LiquidMetal2D
import MotionatorKit

/// The edits the sidebar, the inspector and a dropped PNG make, as document
/// methods so the views share them and tests can call them. Each is one
/// undo step; a refused edit leaves the character alone and puts its reason
/// in the session's `problem`.
@MainActor
extension CharacterDocument {
    /// One undoable change; a refused edit shows its reason in the inspector.
    func edit(
        _ name: String, session: EditorSession, undoManager: UndoManager?,
        _ change: (inout Character) throws -> Void
    ) {
        do {
            try apply({ character in
                var character = character
                try change(&character)
                return character
            }, named: name, undoManager: undoManager)
            session.problem = nil
        } catch {
            session.problem = "\(error)"
        }
    }

    // MARK: - Skins

    /// An empty skin named `skin` (then `skin 2`…), made active.
    func addSkin(session: EditorSession, undoManager: UndoManager?) {
        let name = RigEditor.freeSkinName("skin", in: character.skins)
        edit("Add Skin", session: session, undoManager: undoManager) {
            $0.skins = try RigEditor.addingSkin($0.skins, named: name)
        }
        if character.skin(named: name) != nil { session.skinName = name }
    }

    /// A copy of the skin with every part, named `name 2` (then `name 3`…), made active.
    func duplicateSkin(_ index: Int, session: EditorSession, undoManager: UndoManager?) {
        guard character.skins.indices.contains(index) else { return }
        let name = RigEditor.freeSkinName(character.skins[index].name, in: character.skins)
        edit("Duplicate Skin", session: session, undoManager: undoManager) {
            $0.skins = try RigEditor.duplicatingSkin($0.skins, index, named: name)
        }
        if character.skin(named: name) != nil { session.skinName = name }
    }

    /// Removes the skin (never the last); the first remaining one is active if it was.
    func deleteSkin(_ index: Int, session: EditorSession, undoManager: UndoManager?) {
        guard character.skins.indices.contains(index) else { return }
        let wasActive = session.skinIndex(in: character) == index
        edit("Delete Skin", session: session, undoManager: undoManager) {
            $0.skins = try RigEditor.removingSkin($0.skins, index)
        }
        if wasActive { session.skinName = nil }
    }

    func renameSkin(_ index: Int, to name: String, session: EditorSession, undoManager: UndoManager?) {
        guard character.skins.indices.contains(index), !name.isEmpty, character.skins[index].name != name else {
            return
        }
        let wasActive = session.skinIndex(in: character) == index
        edit("Rename Skin", session: session, undoManager: undoManager) {
            $0.skins = try RigEditor.renamingSkin($0.skins, index, to: name)
        }
        if wasActive, character.skin(named: name) != nil { session.skinName = name }
    }

    // MARK: - Images

    /// A PNG dropped on a slot: the image joins the document and becomes
    /// the slot's `default` image in the active skin. A slot the skin leaves
    /// out gets a part sized from the pixels, centred on the bone.
    func setImage(
        _ data: Data, named name: String, pixelSize: Vec2, ontoSlot slot: Int,
        session: EditorSession, undoManager: UndoManager?
    ) {
        guard character.rig.slots.indices.contains(slot), let skin = session.skinIndex(in: character) else { return }
        let slotName = character.rig.slots[slot].name
        let bone = character.rig.slots[slot].bone
        let pixelsPerUnit = session.pixelsPerUnit
        edit("Set Image", session: session, undoManager: undoManager) { character in
            character.images[name] = data
            if character.skins[skin].parts[slotName] == nil {
                let part = RigEditor.part(
                    fromImage: name, pixelSize: pixelSize, pixelsPerUnit: pixelsPerUnit, bone: bone, rig: character.rig)
                character.skins = try RigEditor.settingPart(
                    in: character.skins, skin: skin, slot: slotName, part, rig: character.rig)
            } else {
                character.skins = try RigEditor.settingImage(
                    in: character.skins, skin: skin, slot: slotName, variant: Slot.defaultVariant,
                    image: SkinImage(textureName: name), rig: character.rig)
            }
        }
    }

    /// A PNG dropped on the viewport: a new slot on `bone`, named after the
    /// image, with a part in the active skin sized from the pixels. Returns
    /// the new slot's index.
    @discardableResult
    func addSlot(
        image data: Data, named name: String, pixelSize: Vec2, bone: Int,
        session: EditorSession, undoManager: UndoManager?
    ) -> Int? {
        guard let skin = session.skinIndex(in: character) else { return nil }
        let pixelsPerUnit = session.pixelsPerUnit
        let before = character.rig.slots.count
        edit("Add Part", session: session, undoManager: undoManager) { character in
            character.images[name] = data
            (character.rig, character.skins) = try RigEditor.addingSlot(
                character.rig, fromImage: name, pixelSize: pixelSize, pixelsPerUnit: pixelsPerUnit, bone: bone,
                in: character.skins, skin: skin)
        }
        return character.rig.slots.count > before ? character.rig.slots.count - 1 : nil
    }
}
