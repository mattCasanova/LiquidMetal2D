import LiquidMetal2D
import MotionatorKit
import XCTest
@testable import Motionator

/// Keying a slot from the inspector through `CharacterDocument+SlotKeys`.
@MainActor
final class SlotKeyEditTests: XCTestCase {

    /// A root bone with an `eye` slot (`default`, `closed`) and a one-second looping `blink` clip.
    private func makeDocument(loops: Bool = true) -> (CharacterDocument, EditorSession) {
        let document = CharacterDocument()
        document.apply({ character in
            var character = character
            character.rig.slots = [Slot(name: "eye", bone: 0, drawOrder: 3, variants: ["default", "closed"])]
            character.skins = [Skin(name: "default", parts: ["eye": SkinPart(size: Vec2(1, 1), offset: Vec2())])]
            character.clips = [AnimationClip(name: "blink", duration: 1, loops: loops, tracks: [])]
            return character
        }, named: "Setup", undoManager: nil)
        let session = EditorSession()
        session.mode = .animate
        session.clipName = "blink"
        return (document, session)
    }

    private func track(_ document: CharacterDocument) -> SlotTrack? {
        document.character.clips[0].slots.first { $0.slot == "eye" }
    }

    func testAVariantChangeWithAutoKeyOnWritesOneSlotKeyAtThePlayhead() throws {
        let (document, session) = makeDocument(loops: false)
        session.playhead = 0.5
        XCTAssertEqual(document.slotState(0, session: session), SlotState(drawOrder: 3))

        document.keySlot(0, value: .variant("closed"), session: session, undoManager: nil)

        let eye = try XCTUnwrap(track(document))
        XCTAssertEqual(eye.variant.map(\.time), [0.5])
        XCTAssertEqual(eye.variant.map(\.value), ["closed"])
        XCTAssertTrue(eye.visible.isEmpty)
        XCTAssertTrue(eye.drawOrder.isEmpty)
        XCTAssertEqual(document.slotState(0, session: session)?.variant, 1)
        session.playhead = 0.25
        XCTAssertEqual(document.slotState(0, session: session)?.variant, 0, "before the first key: the default")
    }

    func testTheFirstKeyOnALoopAlsoKeysTheOldValueAtTimeZero() throws {
        let (document, session) = makeDocument()
        session.playhead = 0.5

        document.keySlot(0, value: .variant("closed"), session: session, undoManager: nil)
        document.keySlot(0, value: .visible(false), session: session, undoManager: nil)

        var eye = try XCTUnwrap(track(document))
        XCTAssertEqual(eye.variant.map(\.time), [0, 0.5])
        XCTAssertEqual(eye.variant.map(\.value), ["default", "closed"], "the lap starts as it showed before")
        XCTAssertEqual(eye.visible.map(\.value), [true, false])

        session.playhead = 0.75
        document.keySlot(0, value: .variant("default"), session: session, undoManager: nil)
        eye = try XCTUnwrap(track(document))
        XCTAssertEqual(eye.variant.map(\.time), [0, 0.5, 0.75], "a channel already keyed gets no second time-0 key")

        session.keysLoopStart = false
        document.keySlot(0, value: .drawOrder(9), session: session, undoManager: nil)
        eye = try XCTUnwrap(track(document))
        XCTAssertEqual(eye.drawOrder.map(\.time), [0.75], "turned off: no key at 0")
    }

    func testWithAutoKeyOffAnEditWaitsForKey() throws {
        let (document, session) = makeDocument()
        session.autoKey = false
        session.playhead = 0.5

        document.keySlot(0, value: .variant("closed"), session: session, undoManager: nil)
        document.keySlot(0, value: .variant("default"), session: session, undoManager: nil)
        document.keySlot(0, value: .visible(false), session: session, undoManager: nil)

        XCTAssertNil(track(document), "nothing written yet")
        XCTAssertTrue(session.hasPendingKeys)
        XCTAssertEqual(session.pendingSlotValues["eye"], [.variant("default"), .visible(false)],
                       "the later edit on a channel replaces the earlier")
        XCTAssertEqual(document.slotState(0, session: session), SlotState(variant: 0, visible: false, drawOrder: 3),
                       "the viewport shows the pending state")

        document.writePendingSlotKeys(session: session, undoManager: nil)

        let eye = try XCTUnwrap(track(document))
        XCTAssertEqual(eye.variant.map(\.value), ["default", "default"], "the loop start key, then the edit")
        XCTAssertEqual(eye.visible.map(\.time), [0, 0.5])
        XCTAssertTrue(session.pendingSlotValues.isEmpty)
        XCTAssertFalse(session.hasPendingKeys)
    }
}
