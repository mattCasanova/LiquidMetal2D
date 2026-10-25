# Motionator

The engine's Mac tool for skeletal animation and particle effects (plan: `~/workspace/LM2D/editor-tool.md`;
the Skeleton-mode design and the order of work: `~/workspace/LM2D/motionator-skeleton-mode.md`). Lives in the
engine repo and builds against the engine in this checkout: no tags, no version bumps.

## Layout

- `MotionatorKit/` — a plain SwiftPM package, macOS 26, depending on the engine at `../../..`:
  - `Sources/MotionatorKit` — the document model and the editing operations, pure and testable:
    `Character` (a rig, its clips, its skins (unique names, at least one; the first is what a sheet draws
    unless asked) and its PNG images) and `CharacterFiles` (the `.character` folder: `Name.rig.json`,
    `clips/*.clip.json`, `skins/*.skin.json`, `images/*.png`; the engine's own formats through
    `AnimationFiles`, nothing new on disk; a version 1 rig, `attachments` carrying the art, reads as a
    version 2 rig plus a skin named `default` through `AnimationFiles.migrate(rigV1:)`, on both the folder
    and the rig-path loaders, and the next save writes the new shape); `ClipEditor` (keys, easing, poses,
    duration, events; `+SlotKeys`: a slot's variant, visible and draw-order step keys, `SlotKeyRef` beside
    `KeyRef`, no easing on them; `keyTimes`, `settingDuration` and `pastingPose` see both kinds; each call
    returns a new clip, so undo is keeping the old value); `RigEditor` (bones, reparenting that keeps the
    world rest pose; slots: add from an image, remove, rename, move to a bone, variants (`default` fixed;
    one a clip keys cannot go; one a skin has an image for loses it), draw order; skins: add, duplicate,
    remove (never the last), rename, a part and its images per variant; every result validated, and a
    removed or renamed bone or slot is followed through every skin and clip); `PoseSampler` (world
    transforms, hit tests that take the pose's keyed draw order and visibility when given one, the IK solve
    and rotate-to-point as plain functions, the same arithmetic as `SkeletonComponent`); `ContactSheet`
    (N frames of a clip in one skin drawn headless by the real renderer into one PNG: how an agent looks
    at an animation); `MotionatorCommand` (the command line's logic, so tests can run it)
  - `Sources/motionator` — the executable: `swift run motionator sheet <Hero.character | rig.json> [clip]
    [--skin name] [--frames 8] [--size 256] [--ghost] [--no-labels] [--out file.png]`, `info <path>` (bones,
    slots with their variants, skins with each part's images, clips with bone and slot key counts),
    `validate <path>` (a skin missing a `default` image or naming a variant its slot lacks is named),
    `pack <rig.json> <Hero.character>`. A rig path takes the clips and skins beside it (or in `clips/` and
    `skins/`) and looks for images beside the rig, in `images/`, or one folder up, so the demo's
    `Animations/` works as is
  - `Tests/MotionatorKitTests` — `swift test` on the host; the GPU tests skip without a Metal device and
    use the demo's stick figure as the fixture
- `Motionator.xcodeproj` — the Mac app (SwiftUI, macOS 26, synchronized folders, ad-hoc signed like the demo's
  Mac build, App Sandbox with user-selected files). Depends on the engine at `../..` and on `MotionatorKit`:
  - `Motionator/MotionatorApp.swift` — `DocumentGroup` over `CharacterDocument`
  - `CharacterDocument` — `ReferenceFileDocument` (the old `ObservableObject`, which the protocol requires; not
    the `@Observable` macro) over a `Character`; reads and writes through `CharacterFiles`; `apply(_:named:undoManager:)`
    is the one way to edit: it keeps the old value for undo and ticks `version` so the viewport rebuilds.
    `+Skins` holds the edits the sidebar, the inspector and a dropped PNG share, as document methods tests
    call too: `edit` (one undo step; a refused edit's reason goes to the session), add, duplicate (`name 2`,
    made active), delete (never the last) and rename a skin, `setImage` (a PNG dropped on a slot: the
    active skin's `default` image, a part sized from the pixels when the skin lacked one) and `addSlot` (a
    PNG dropped on the viewport: a new slot named after the image with a part in the active skin).
    `+SlotKeys` keys a slot in Animate mode: `slotState` (the clip at the playhead with the pending edits
    over it), `keySlot` (auto-key on: a step key at the playhead now; off: pending until Key), and
    `writePendingSlotKeys`. The first key on a channel of a looping clip, placed after time 0, also keys the
    value the channel showed before it at 0 (`session.keysLoopStart`, a toggle in the inspector), because a
    channel is unclaimed before its first key every lap
    `reloadIfChanged(at:undoManager:)` takes a change made to the folder by someone else (the agent, a script):
    it remembers the folder's bytes as last read or handed to the system for a save, so a change on disk that
    matches is its own write and anything else is read again (the undo stack goes, its steps lead to a
    character no longer on disk). The `.character` type is declared in `Info.plist` (a package UTType) and
    excluded from the resources phase
  - `DocumentWatcher` / `CharacterEditorView+Reload` — the window watches its folder (`DispatchSource`s on the
    folder, `clips`, `images` and every file in them, re-armed after each event because a safe save replaces
    the folder and files come and go; a file's own descriptor is what reports an in-place write) and, a
    moment after a change, reloads the document, keeps the session by name (`EditorSession.reconcile`) and
    tells the AppKit document behind the SwiftUI one (`NSDocumentController.shared.documents`, matched by
    `fileURL`) that the disk is current (`fileModificationDate`, change count cleared), or its next autosave
    would write the old character back. Edits not yet autosaved plus a change on disk ask: Reload or Keep Mine
  - `EditorSession` — what isn't saved: mode, the selection (`EditorSelection`: a bone or a slot), the active
    skin by name (`skinName`; nil is the first; `skin(in:)` / `skinIndex(in:)`; `reconcile` keeps it while it
    exists), camera, grid, pixels per unit for imports, the last refused edit's reason, the window's undo
    manager, the watcher; in Animate mode the selected bone keys and slot keys (`selectedKeys`,
    `selectedSlotKeys`; `clearKeySelection`), the pending bones and slot values (`pendingSlotValues` by slot
    name; `applyingPendingSlotValues(to:rig:)` lays them over a pose for the viewport and the inspector),
    and the bones whose timeline disclosure is open (`expandedBones`)
  - `CharacterEditorView` — the window: bones (indented by depth, context menu to add a child or delete),
    skins (the active one checked; click to switch, a `+` in the header adds an empty one, right-click to
    duplicate or delete), parts (the slots in draw order, drag to reorder; one the active skin leaves out is
    dimmed; a PNG dropped on a row becomes that slot's `default` image in the active skin) and clips in the
    sidebar; the viewport in the detail (PNGs dropped on it become slots with a part in the active skin); the
    mode picker, Add Bone, Add Part…, Delete, grid, Fit and the inspector toggle in the toolbar. Every edit
    goes through `CharacterDocument.edit`, which calls `RigEditor` and shows a refused edit's reason in the
    inspector
  - `InspectorView` — the selected bone's name, parent, length and rest pose (degrees shown, radians stored)
    or the selected slot: its name, bone, draw order and variant list (add, rename, remove; `default` fixed;
    one a clip keys cannot go), then under "In skin *name*" the active skin's part: an image per variant
    (`default` is white or an image, another variant may also be "Same as default"), tint, size, offset,
    angle, Remove from Skin, or "Not in this skin" with Add to Skin; in Setup mode an "Active skin" section
    (rename, Duplicate, Delete); in Animate mode the selected keys (time, value, easing, delete), the
    selected slot keys (time, value, delete; no easing), the selected event, the selected bone's pose at
    the playhead (editing it keys the bone there) or the selected slot's state there (variant picker,
    Visible, draw order: each change keys the slot with auto-key on or goes pending; the slot's key times
    listed); number fields commit on Return or focus loss, one undo step each. The slot and skin fields are
    in `+Slots`
  - `EditorViewController` / `EditorServices` / `EditorScene` (+`Pointer`, +`Overlay`) — the engine for one
    window, as the demo wires it. The scene draws the rig from a `SkeletonComponent` it rebuilds whenever the
    rig or the active skin changes, placing the parts with `place(pose:)` (its animator is never used), a unit grid, and
    an overlay of bone lines and joint dots (the selection in orange, bones pending a key in deeper orange).
    Pan by dragging empty space, zoom by scroll. **Setup mode:** a click on a bone selects it and a drag edits
    its rest pose: plain drag rotates it to point at the pointer, Command-drag moves it, Option-drag sets its
    length. **Animate mode:** the clip's pose at the playhead; a drag rotates the bone, Command-drag moves it,
    a drag on the ring at a hand, foot or head reaches with two-bone IK (Option flips the bend); with auto-key
    on the changed channels are keyed at the playhead when the button goes up, with it off the edit is kept as
    scratch and the bones go orange until Key (K) writes them or the playhead moves. Onion skins are two more
    skeletons at the previous and next key times, red and green. The reference image is a quad behind
    everything. A drag shows a draft and commits one undo step on release. The scene owns the figures' roots
    (components hold them unowned)
  - `TransportBar` — clip picker (new, delete), start, step, play (Space), end, time, length, loop, snap
    (free, 24, 30, 60 fps), auto-key, Key, onion skins
  - `TimelineView` (+`Drawing`, +`Gestures`; `TimelineLayout` is the pure geometry, tested) — a row per bone,
    a diamond per key time, and under a bone a row per slot the clip keys or that is selected (a square per
    step key, since it holds; the disclosure at the left of a bone's label shows every slot on it), an events
    row, the ruler with the playhead and the clip's end. `TimelineLayout.rows(rig:clip:selectedSlot:expandedBones:)`
    is the row list; a hit is a row index into it. Click the ruler to scrub, drag diamonds or squares to move
    keys (Shift adds to the selection, Option copies), drag empty space to box-select, double-click a row to
    key that bone or slot at that time, double-click the events row to add an event, drag the clip's end for
    its length, right-click for easing (bone keys only) and delete
  - `MotionatorTests` — XCTest with the app as host; `SWIFT_DEFAULT_ACTOR_ISOLATION` is off for the test target
    (it makes XCTest's inherited initialisers main-actor bound and the target fails to compile)
- `Examples/StickFigure.character` — the demo's stick figure packed by `motionator pack` (version 2 rig,
  `skins/default.skin.json`, clips written with `"version": 2`); open it in the app
- `Examples/Hero.character` — Gangnam Nights' hero, a copy of `~/workspace/LM2D/art/hero/Rider.character`
  (built there by `tools/buildrider.py`; the two are tweaked independently): the stick figure's rig and clips
  with the `sword` slot moved just under `lowerArmNear`, and a `rider` skin beside `default`. Every limb is one
  capsule texture whose round ends sit on its joints (the quad is the bone plus one width), Tokyo Night body
  with neon bands, the far side lighter, no joint discs, Grok Imagine's helmet on the head and a katana held
  across the near fist in every clip, edge down. `motionator sheet Examples/Hero.character walk --skin rider`
  shows it. The 2026-10-23 painted cutout it replaces (part-track and variant proofs: a `draw` clip and a lit
  visor) is in the branch's history at `42379bc`; the Kit's tests cover those paths
- `Examples/Ninja.character` — Grok Bot's ninja (2026-10-25; sources and the fitter in
  `~/workspace/LM2D/art/hero/ninja/` and `tools/buildninja.py`): the stick figure's rig and clips with a
  `ninja` skin of SVG parts drawn for a rig (pivot at the joint, limbs hanging, caps both ends, a lighter near
  and darker far set), placed by pivot without stretching, rasterised at 240 px per unit. Slots gained
  variants the skin fills: `head` has seven helmets (`v1`…`v5`, `down`; the default is Grok's v6), `spine` a
  twisted `turn` torso, `lowerArmFar` a `grip` fist; a `scarf` slot sits on the spine between torso and head;
  the glowing katana is held across the near fist. The clips are the stick figure's, so the slash still swings
  for a stick: the animation work starts here
- In Animate mode a click in the viewport picks bones by the pose's keyed draw order; onion skins and the
  contact sheet show the keyed variants, visibility and draw order because both sample the clip into a pose

## Build and test

```bash
cd Tools/Motionator/MotionatorKit
swift build
swift test
swift run motionator sheet ../../../Demo/LiquidMetal2D-Demo/Animations/stickfigure.rig.json walk --out /tmp/walk.png
# the app, from the engine root
xcodebuild -project Tools/Motionator/Motionator.xcodeproj -scheme Motionator -destination 'platform=macOS' \
  -skipPackagePluginValidation build      # or test
```

## Notes

- Headless rendering: `ContactSheet` makes a `RenderCore` on an `NSView` in no window (as the engine's pixel
  tests do), a `DefaultRenderer` subclass whose `makeRenderPass()` draws into a readable texture
  (`TextureRenderPass`), and a `SkeletonComponent` posed by restarting the clip and advancing to each sample
  time, so the sheet shows exactly what the game draws. Images outside the bundle reach the GPU through
  `DefaultRenderer.addTexture(_ image: CGImage)`
- Components hold their `GameObj` unowned: anything that makes a `SkeletonComponent` keeps its root alive
  for as long as the parts are drawn (`withExtendedLifetime`)
- Hit tests prefer the bone drawn on top when two coincide (the near and far legs at rest)
- No third-party dependencies; the command line parses its own arguments
- Running the built app from a shell: start it as a job (`Motionator.app/Contents/MacOS/Motionator Some.character &`
  then `wait`), not in a subshell that exits, or it dies with the shell. A document opened by path that way shows
  as Locked: the sandbox only writes files the user picked in a panel. Launch Services (`open`) is the normal way
- `Info.plist` is hand-written for the document type; `GENERATE_INFOPLIST_FILE` still adds the usual keys
- The system's document never reloads a package another process changed (checked 2026-10-10: a new file,
  an in-place edit and a coordinated write all left it alone), hence `DocumentWatcher`. Watching
  `.attrib` events loops: reading the folder back touches attributes, which fires again, for seconds. The
  masks are write, extend, delete and rename only. An agent can now edit a clip while the window is open
  and see it in the viewport a moment later; a folder that does not read (a half-written file) is left for
  the next change and the reason shows in the inspector
