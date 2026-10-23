//
//  CharacterEditorView.swift
//  Motionator
//
//  Created by Matt Casanova on 10/7/26.
//

import AppKit
import LiquidMetal2D
import MotionatorKit
import SwiftUI
import UniformTypeIdentifiers

/// The window: bones, skins, parts and clips on the left, the viewport in
/// the middle, the inspector on the right, the mode and camera in the toolbar.
struct CharacterEditorView: View {
    @ObservedObject var document: CharacterDocument
    /// The folder on disk; nil until an untitled document is first saved.
    var fileURL: URL?
    @State var session = EditorSession()
    @State private var isImportingParts = false
    @State private var isImportingReference = false
    @State private var timelineHeight: CGFloat = 260
    @State private var timelineHeightAtDragStart: CGFloat?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            // A plain stack with its own divider: SwiftUI's VSplitView throws
            // inside AppKit's constraint pass when it asks the engine's view
            // for a size (seen 2026-10-08 on every divider drag).
            VStack(spacing: 0) {
                ViewportView(document: document, session: session)
                    .ignoresSafeArea()
                    .dropDestination(for: URL.self) { urls, _ in
                        importParts(from: urls)
                        return true
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if session.mode == .animate {
                    timelineDivider
                    VStack(spacing: 0) {
                        TransportBar(document: document, session: session)
                        TimelineView(document: document, session: session)
                    }
                    .frame(height: timelineHeight)
                }
            }
        }
        .inspector(isPresented: $session.isInspectorShown) {
            InspectorView(document: document, session: session)
                .inspectorColumnWidth(min: 220, ideal: 260)
        }
        .toolbar { toolbar }
        .fileImporter(isPresented: $isImportingParts, allowedContentTypes: [.png], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { importParts(from: urls) }
        }
        .fileImporter(isPresented: $isImportingReference, allowedContentTypes: [.image]) {
            if case .success(let url) = $0 {
                let granted = url.startAccessingSecurityScopedResource()
                defer { if granted { url.stopAccessingSecurityScopedResource() } }
                session.referenceImage = try? Data(contentsOf: url)
            }
        }
        .onChange(of: session.mode) { _, mode in
            if mode == .animate, session.clipName == nil { session.clipName = document.character.clips.first?.name }
            session.clearKeySelection()
        }
        .onAppear { session.undoManager = undoManager }
        .onChange(of: fileURL, initial: true) { _, url in watch(url) }
        .frame(minWidth: 900, minHeight: 540)
    }

    /// A thin bar the timeline's height is dragged by.
    private var timelineDivider: some View {
        Rectangle()
            .fill(Color(white: 0.25))
            .frame(height: 5)
            .overlay(Rectangle().fill(Color(white: 0.4)).frame(width: 40, height: 1))
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                let start = timelineHeightAtDragStart ?? timelineHeight
                timelineHeightAtDragStart = start
                timelineHeight = min(600, max(120, start - value.translation.height))
            }.onEnded { _ in timelineHeightAtDragStart = nil })
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Mode", selection: $session.mode) {
                ForEach(EditorSession.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        ToolbarItemGroup {
            Button("Add Bone", systemImage: "plus") { addBone() }
                .help("Add a child of the selected bone (or a root)")
            Button("Add Part…", systemImage: "photo.badge.plus") { isImportingParts = true }
                .help("Import PNGs as new slots on the selected bone, dressed in the active skin")
            Button("Delete", systemImage: "trash") { deleteSelection() }
                .disabled(session.selection == nil)
        }
        ToolbarItemGroup {
            Button("Reference…", systemImage: "photo.on.rectangle") { isImportingReference = true }
                .help("A picture behind the viewport to pose against")
            Toggle("Grid", systemImage: "grid", isOn: $session.showGrid)
            Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { fitCamera() }
                .help("Centre the character and zoom to fit")
            Toggle("Inspector", systemImage: "sidebar.trailing", isOn: $session.isInspectorShown)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $session.selection) {
            Section("Bones") {
                ForEach(Array(document.character.rig.bones.enumerated()), id: \.offset) { index, bone in
                    Label(bone.name, systemImage: "line.diagonal")
                        .padding(.leading, CGFloat(depth(of: index)) * 12)
                        .tag(EditorSelection.bone(index))
                        .contextMenu {
                            Button("Add Child Bone") { addBone(under: index) }
                            Button("Delete Bone", role: .destructive) { deleteBone(index) }
                        }
                }
            }
            skinsSection
            Section("Parts (back to front)") {
                ForEach(RigEditor.slotsByDrawOrder(document.character.rig), id: \.self) { index in
                    let slot = document.character.rig.slots[index]
                    let part = activeSkin?.parts[slot.name]
                    Label(slot.name, systemImage: part == nil ? "square.dashed" : "photo")
                        .foregroundStyle(part == nil ? Color.secondary : Color.primary)
                        .help(part == nil ? "Not in the active skin; drop a PNG here to add it" : slot.name)
                        .tag(EditorSelection.slot(index))
                        .dropDestination(for: URL.self) { urls, _ in
                            importImage(from: urls, ontoSlot: index)
                            return true
                        }
                }
                .onMove { source, destination in
                    edit("Reorder Parts") {
                        $0.rig = RigEditor.movingSlots($0.rig, from: source, to: destination)
                    }
                }
            }
            Section("Clips") {
                ForEach(document.character.clips, id: \.name) { clip in
                    Label(clip.name, systemImage: "film")
                        .foregroundStyle(isCurrent(clip) ? Color.accentColor : Color.primary)
                        .onTapGesture {
                            session.mode = .animate
                            session.clipName = clip.name
                            session.playhead = 0
                            session.clearKeySelection()
                        }
                }
            }
        }
        .onDeleteCommand { deleteSelection() }
    }

    private var activeSkin: Skin? { session.skin(in: document.character) }

    /// The skins, the active one checked; click to switch, right-click to copy or delete.
    private var skinsSection: some View {
        Section {
            ForEach(Array(document.character.skins.enumerated()), id: \.element.name) { index, skin in
                let isActive = session.skinIndex(in: document.character) == index
                HStack {
                    Label(skin.name, systemImage: isActive ? "checkmark.circle.fill" : "circle")
                    Spacer()
                    Text("\(skin.parts.count)").foregroundStyle(.secondary).font(.caption)
                }
                .contentShape(Rectangle())
                .onTapGesture { session.skinName = skin.name }
                .contextMenu {
                    Button("Duplicate Skin") {
                        document.duplicateSkin(index, session: session, undoManager: undoManager)
                    }
                    Button("Delete Skin", role: .destructive) {
                        document.deleteSkin(index, session: session, undoManager: undoManager)
                    }
                    .disabled(document.character.skins.count == 1)
                }
            }
        } header: {
            HStack {
                Text("Skins")
                Spacer()
                Button("Add Skin", systemImage: "plus") {
                    document.addSkin(session: session, undoManager: undoManager)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .help("An empty skin; duplicate one instead to start from its parts")
            }
        }
    }

    private func isCurrent(_ clip: AnimationClip) -> Bool {
        session.mode == .animate && session.clip(in: document.character)?.name == clip.name
    }

    private func depth(of bone: Int) -> Int {
        var depth = 0
        var parent = document.character.rig.bones[bone].parent
        while let current = parent {
            depth += 1
            parent = document.character.rig.bones[current].parent
        }
        return depth
    }

    // MARK: - Edits

    /// One undoable change; a refused edit shows its reason in the inspector.
    private func edit(_ name: String, _ change: (inout Character) throws -> Void) {
        document.edit(name, session: session, undoManager: undoManager, change)
    }

    private func addBone(under parent: Int? = nil) {
        let rig = document.character.rig
        let parentIndex = parent ?? session.selectedBone
        var name = "bone"
        var suffix = 2
        while rig.bones.contains(where: { $0.name == name }) {
            name = "bone \(suffix)"
            suffix += 1
        }
        let rest = parentIndex.map { RigidTransform2D(position: Vec2(rig.bones[$0].length, 0)) } ?? .identity
        edit("Add Bone") {
            $0.rig = try RigEditor.addingBone($0.rig, named: name, parent: parentIndex, length: 1, rest: rest)
        }
        session.selection = .bone(document.character.rig.bones.count - 1)
    }

    private func deleteBone(_ index: Int) {
        edit("Delete Bone") { character in
            (character.rig, character.clips, character.skins) = try RigEditor.removingBone(
                character.rig, index, in: character.clips, skins: character.skins)
        }
        session.selection = nil
    }

    private func deleteSelection() {
        switch session.selection {
        case .bone(let index): deleteBone(index)
        case .slot(let index):
            edit("Delete Part") { character in
                (character.rig, character.clips, character.skins) = try RigEditor.removingSlot(
                    character.rig, index, in: character.clips, skins: character.skins)
            }
            session.selection = nil
        case nil: break
        }
    }

    /// The PNG's bytes and pixel size, or nil with the reason in the session.
    private func readPNG(at url: URL) -> (data: Data, pixelSize: Vec2)? {
        guard url.pathExtension.lowercased() == "png" else { return nil }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let image = ContactSheet.decode(data) else {
            session.problem = "\(url.lastPathComponent) is not a PNG the system can decode"
            return nil
        }
        return (data, Vec2(Float(image.width), Float(image.height)))
    }

    /// Each PNG becomes an image in the document and a new slot on the
    /// selected bone (or the root) with a part in the active skin.
    private func importParts(from urls: [URL]) {
        let bone = session.selectedBone ?? 0
        var last: Int?
        for url in urls {
            guard let png = readPNG(at: url) else { continue }
            let name = url.deletingPathExtension().lastPathComponent
            if let added = document.addSlot(
                image: png.data, named: name, pixelSize: png.pixelSize, bone: bone,
                session: session, undoManager: undoManager) {
                last = added
            }
        }
        if let last { session.selection = .slot(last) }
    }

    /// A PNG dropped on a slot row: its `default` image in the active skin.
    private func importImage(from urls: [URL], ontoSlot slot: Int) {
        guard let url = urls.first, let png = readPNG(at: url) else { return }
        let name = url.deletingPathExtension().lastPathComponent
        document.setImage(
            png.data, named: name, pixelSize: png.pixelSize, ontoSlot: slot, session: session, undoManager: undoManager)
        session.selection = .slot(slot)
    }

    /// Centres the rest pose and sets the distance from its extent.
    private func fitCamera() {
        let rig = document.character.rig
        let world = RigEditor.restWorld(of: rig)
        var low = Vec2(repeating: .greatestFiniteMagnitude)
        var high = Vec2(repeating: -.greatestFiniteMagnitude)
        for (index, bone) in rig.bones.enumerated() {
            for point in [world[index].position, world[index].apply(to: Vec2(bone.length, 0))] {
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
        }
        guard low.x <= high.x else { return }
        session.cameraCentre = (low + high) / 2
        session.cameraDistance = max(8, max(high.x - low.x, high.y - low.y) * 2.2)
    }
}

/// The engine's view for this document; its own file keeps the engine
/// import away from SwiftUI's `State`.
struct ViewportView: View {
    let document: CharacterDocument
    let session: EditorSession

    var body: some View {
        LiquidView { EditorViewController(document: document, session: session) }
    }
}
