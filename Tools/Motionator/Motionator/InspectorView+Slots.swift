//
//  InspectorView+Slots.swift
//  Motionator
//
//  Created by Matt Casanova on 10/23/26.
//

import LiquidMetal2D
import MotionatorKit
import SwiftUI

extension InspectorView {
    // MARK: - Slot

    @ViewBuilder
    func slotFields(_ index: Int) -> some View {
        let rig = document.character.rig
        let slot = rig.slots[index]
        Section("Slot") {
            TextField("Name", text: Binding(get: { slot.name }, set: { name in
                guard !name.isEmpty, name != slot.name else { return }
                edit("Rename Part") { character in
                    (character.rig, character.clips, character.skins) = try RigEditor.renamingSlot(
                        character.rig, index, to: name, in: character.clips, skins: character.skins)
                }
            }))
            Picker("Bone", selection: Binding(get: { slot.bone }, set: { bone in
                guard bone != slot.bone else { return }
                edit("Move Part") { $0.rig = try RigEditor.settingSlotBone($0.rig, index, to: bone) }
            })) {
                ForEach(rig.bones.indices, id: \.self) { Text(rig.bones[$0].name).tag($0) }
            }
            TextField("Draw order", value: Binding(get: { slot.drawOrder }, set: { order in
                guard order != slot.drawOrder else { return }
                edit("Reorder Parts") { $0.rig = try RigEditor.settingDrawOrder($0.rig, index, order) }
            }), format: .number)
        }
        Section("Variants") {
            ForEach(slot.variants, id: \.self) { variant in
                HStack {
                    if variant == Slot.defaultVariant {
                        Text(variant)
                    } else {
                        TextField("Variant", text: Binding(get: { variant }, set: { name in
                            guard !name.isEmpty, name != variant else { return }
                            edit("Rename Variant") { character in
                                (character.rig, character.clips, character.skins) = try RigEditor.renamingVariant(
                                    of: index, character.rig, from: variant, to: name,
                                    in: character.clips, skins: character.skins)
                            }
                        }))
                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                            edit("Remove Variant") { character in
                                (character.rig, character.skins) = try RigEditor.settingVariants(
                                    of: index, character.rig, to: slot.variants.filter { $0 != variant },
                                    in: character.clips, skins: character.skins)
                            }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                    }
                }
            }
            Button("Add Variant", systemImage: "plus") {
                var name = "variant"
                var suffix = 2
                while slot.variants.contains(name) {
                    name = "variant \(suffix)"
                    suffix += 1
                }
                edit("Add Variant") { character in
                    (character.rig, character.skins) = try RigEditor.settingVariants(
                        of: index, character.rig, to: slot.variants + [name],
                        in: character.clips, skins: character.skins)
                }
            }
            Text("A clip keys a variant by name; a skin gives each one an image.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let skin = session.skinIndex(in: document.character) {
            partFields(slot: slot, skin: skin)
        }
    }

    /// The active skin's part for the slot: an image per variant and its placement.
    @ViewBuilder
    private func partFields(slot: Slot, skin: Int) -> some View {
        let skinName = document.character.skins[skin].name
        if let part = document.character.skins[skin].parts[slot.name] {
            Section("In skin \(skinName)") {
                ForEach(slot.variants, id: \.self) { variant in
                    imagePicker(for: variant, part: part, slot: slot.name, skin: skin)
                }
                ColorPicker("Tint", selection: Binding(get: { Color(part.tint) }, set: { colour in
                    var changed = part
                    changed.tint = colour.vec4
                    set(changed, slot: slot.name, skin: skin, named: "Tint Part")
                }))
            }
            Section("Placement") {
                TextField("Width", value: field(slot.name, skin, \.size.x),
                          format: .number.precision(.fractionLength(0...3)))
                TextField("Height", value: field(slot.name, skin, \.size.y),
                          format: .number.precision(.fractionLength(0...3)))
                TextField("Offset X", value: field(slot.name, skin, \.offset.x),
                          format: .number.precision(.fractionLength(0...3)))
                TextField("Offset Y", value: field(slot.name, skin, \.offset.y),
                          format: .number.precision(.fractionLength(0...3)))
                TextField("Angle (degrees)", value: Binding(get: { part.rotation * 180 / .pi }, set: { degrees in
                    var changed = part
                    changed.rotation = degrees * .pi / 180
                    set(changed, slot: slot.name, skin: skin, named: "Rotate Part")
                }), format: .number.precision(.fractionLength(0...1)))
                Button("Remove from Skin", role: .destructive) {
                    edit("Remove Part") { character in
                        character.skins = try RigEditor.removingPart(in: character.skins, skin: skin, slot: slot.name)
                    }
                }
            }
        } else {
            Section("In skin \(skinName)") {
                Text("Not in this skin: the slot is not drawn.").foregroundStyle(.secondary)
                Button("Add to Skin") {
                    let length = document.character.rig.bones[slot.bone].length
                    let part = SkinPart(size: Vec2(1, 1), offset: Vec2(length / 2, 0))
                    set(part, slot: slot.name, skin: skin, named: "Add Part")
                }
                Text("Or drop a PNG on the part in the sidebar.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// `default` picks white or an image; another variant may also leave it
    /// to `default`'s image.
    private func imagePicker(for variant: String, part: SkinPart, slot: String, skin: Int) -> some View {
        let isDefault = variant == Slot.defaultVariant
        let current = part.images[variant].map { $0.textureName ?? "" } ?? "-"
        return Picker("Image: \(variant)", selection: Binding(get: { current }, set: { choice in
            guard choice != current else { return }
            var changed = part
            if choice == "-" {
                changed.images[variant] = nil
            } else {
                changed.images[variant] = SkinImage(textureName: choice.isEmpty ? nil : choice)
            }
            set(changed, slot: slot, skin: skin, named: "Change Image")
        })) {
            if !isDefault { Text("Same as default").tag("-") }
            Text("White").tag("")
            ForEach(document.character.images.keys.sorted(), id: \.self) { Text($0).tag($0) }
        }
    }

    private func field(_ slot: String, _ skin: Int, _ keyPath: WritableKeyPath<SkinPart, Float>) -> Binding<Float> {
        Binding(get: { document.character.skins[skin].parts[slot]?[keyPath: keyPath] ?? 0 }, set: { value in
            guard var changed = document.character.skins[skin].parts[slot] else { return }
            changed[keyPath: keyPath] = value
            set(changed, slot: slot, skin: skin, named: "Edit Part")
        })
    }

    private func set(_ part: SkinPart, slot: String, skin: Int, named name: String) {
        guard part != document.character.skins[skin].parts[slot] else { return }
        edit(name) { character in
            character.skins = try RigEditor.settingPart(
                in: character.skins, skin: skin, slot: slot, part, rig: character.rig)
        }
    }

    // MARK: - Skin

    /// The active skin's name and the buttons the sidebar's menu also offers.
    @ViewBuilder
    func skinFields(_ index: Int) -> some View {
        let skin = document.character.skins[index]
        Section("Active skin") {
            TextField("Name", text: Binding(get: { skin.name }, set: { name in
                document.renameSkin(index, to: name, session: session, undoManager: undoManager)
            }))
            HStack {
                Button("Duplicate") { document.duplicateSkin(index, session: session, undoManager: undoManager) }
                Button("Delete", role: .destructive) {
                    document.deleteSkin(index, session: session, undoManager: undoManager)
                }
                .disabled(document.character.skins.count == 1)
            }
            Text("\(skin.parts.count) of \(document.character.rig.slots.count) parts have art in this skin.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Animate mode

    /// The slot's keyed state at the playhead; a change keys it there with
    /// auto-key on, or waits for Key with it off.
    @ViewBuilder
    func slotPoseFields(_ index: Int) -> some View {
        let rig = document.character.rig
        let slot = rig.slots[index]
        if let clip, let state = document.slotState(index, session: session) {
            let pending = session.pendingSlotValues[slot.name] != nil
            Section("\(slot.name) at \(String(format: "%.3f", session.playhead)) s\(pending ? " (pending)" : "")") {
                Picker("Variant", selection: Binding(get: { state.variant }, set: { variant in
                    guard variant != state.variant, slot.variants.indices.contains(variant) else { return }
                    document.keySlot(index, value: .variant(slot.variants[variant]), session: session,
                                     undoManager: undoManager)
                })) {
                    ForEach(slot.variants.indices, id: \.self) { Text(slot.variants[$0]).tag($0) }
                }
                Toggle("Visible", isOn: Binding(get: { state.visible }, set: { visible in
                    guard visible != state.visible else { return }
                    document.keySlot(index, value: .visible(visible), session: session, undoManager: undoManager)
                }))
                TextField("Draw order", value: Binding(get: { state.drawOrder }, set: { order in
                    guard order != state.drawOrder else { return }
                    document.keySlot(index, value: .drawOrder(order), session: session, undoManager: undoManager)
                }), format: .number)
                Toggle("First key on a loop also keys time 0", isOn: Bindable(session).keysLoopStart)
                    .disabled(!clip.loops)
                Text(session.autoKey
                     ? "Edits here key the part at the playhead; a step key holds until the next."
                     : "Auto-key is off: edits wait for Key.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            slotKeyList(for: slot.name, in: clip)
        } else {
            Text("No clip selected").foregroundStyle(.secondary)
        }
    }

    /// The slot's key times: click one to jump to it, delete beside each.
    @ViewBuilder
    private func slotKeyList(for slot: String, in clip: AnimationClip) -> some View {
        let keys = ClipEditor.allSlotKeys(in: clip).filter { $0.slot == slot }
        let times = Array(Set(keys.map { ($0.time * 1e4).rounded() / 1e4 })).sorted()
        let noun = times.count == 1 ? "key" : "keys"
        Section(times.isEmpty ? "No keys on \(slot)" : "\(times.count) \(noun) on \(slot)") {
            ForEach(times, id: \.self) { time in
                HStack {
                    Button(String(format: "%.3f s", time)) {
                        session.isPlaying = false
                        session.playhead = time
                        session.selectedKeys = []
                        session.selectedSlotKeys = keys.filter { abs($0.time - time) < 1e-3 }
                    }
                    .buttonStyle(.link)
                    Spacer()
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        replace(ClipEditor.removingSlotKeys(clip, keys.filter { abs($0.time - time) < 1e-3 }),
                                named: "Delete Keys")
                        session.selectedSlotKeys = []
                    }
                    .labelStyle(.iconOnly)
                }
            }
        }
    }

    /// The selected slot keys: one key's time and value, or a count, and delete.
    @ViewBuilder
    var slotKeySections: some View {
        if let clip, !session.selectedSlotKeys.isEmpty {
            let keys = session.selectedSlotKeys
            Section(keys.count == 1 ? "Slot key" : "\(keys.count) slot keys") {
                if keys.count == 1, let key = keys.first, let value = ClipEditor.slotKey(in: clip, key) {
                    Text("\(key.slot), \(Self.name(of: key.channel))")
                    TextField("Time", value: Binding(get: { key.time }, set: { time in
                        let delta = ClipEditor.snapped(time, fps: session.fps) - key.time
                        guard abs(delta) > 1e-5 else { return }
                        replace(ClipEditor.movingSlotKeys(clip, [key], by: delta), named: "Move Key")
                        session.selectedSlotKeys = [
                            SlotKeyRef(slot: key.slot, channel: key.channel, time: key.time + delta)
                        ]
                    }), format: .number.precision(.fractionLength(0...3)))
                    slotKeyValueField(key, value, clip: clip)
                }
                Button("Delete \(keys.count == 1 ? "Key" : "Keys")", role: .destructive) {
                    replace(ClipEditor.removingSlotKeys(clip, keys), named: "Delete Keys")
                    session.selectedSlotKeys = []
                }
            }
        }
    }

    @ViewBuilder
    private func slotKeyValueField(
        _ key: SlotKeyRef, _ value: ClipEditor.SlotKeyValue, clip: AnimationClip
    ) -> some View {
        let variants = document.character.rig.slots.first { $0.name == key.slot }?.variants ?? []
        switch value {
        case .variant(let variant):
            Picker("Variant", selection: Binding(get: { variant }, set: { chosen in
                replace(ClipEditor.settingSlotKey(clip, slot: key.slot, time: key.time, value: .variant(chosen)),
                        named: "Edit Key")
            })) {
                ForEach(variants, id: \.self) { Text($0).tag($0) }
            }
        case .visible(let visible):
            Toggle("Visible", isOn: Binding(get: { visible }, set: { chosen in
                replace(ClipEditor.settingSlotKey(clip, slot: key.slot, time: key.time, value: .visible(chosen)),
                        named: "Edit Key")
            }))
        case .drawOrder(let order):
            TextField("Draw order", value: Binding(get: { order }, set: { chosen in
                replace(ClipEditor.settingSlotKey(clip, slot: key.slot, time: key.time, value: .drawOrder(chosen)),
                        named: "Edit Key")
            }), format: .number)
        }
    }

    static func name(of channel: ClipEditor.SlotChannel) -> String {
        switch channel {
        case .variant: "variant"
        case .visible: "visible"
        case .drawOrder: "draw order"
        }
    }
}
