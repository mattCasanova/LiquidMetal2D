import XCTest
import LiquidMetal2D
import MotionatorKit
@testable import Motionator

final class TimelineLayoutTests: XCTestCase {

    private let layout = TimelineLayout(width: 740, duration: 2)

    func testTimeAndXRoundTrip() {
        for time: Float in [0, 0.5, 1.25, 2] {
            XCTAssertEqual(layout.time(for: layout.x(for: time)), time, accuracy: 1e-4)
        }
        XCTAssertEqual(layout.x(for: 0), TimelineLayout.labelWidth)
        XCTAssertEqual(layout.x(for: 2), 740 - TimelineLayout.rightMargin)
        XCTAssertEqual(layout.time(for: -50), 0, "clamped before the start")
        XCTAssertEqual(layout.time(for: 10_000), 2, "clamped past the end")
    }

    func testHitsFindTheRulerEventsRowsAndHandle() {
        XCTAssertEqual(layout.hit(CGPoint(x: 300, y: 5), rows: 3), .ruler)
        XCTAssertEqual(layout.hit(CGPoint(x: layout.x(for: 2) + 2, y: 5), rows: 3), .durationHandle)
        XCTAssertEqual(layout.hit(CGPoint(x: 300, y: TimelineLayout.rulerHeight + 4), rows: 3), .events)
        XCTAssertEqual(layout.hit(CGPoint(x: 300, y: layout.rowY(1) + 3), rows: 3), .row(1))
        XCTAssertEqual(layout.hit(CGPoint(x: 300, y: layout.rowY(3) + 3), rows: 3), .none, "past the last row")
        XCTAssertEqual(layout.hit(CGPoint(x: 20, y: layout.rowY(0) + 3), rows: 3), .labels)
    }

    func testTickStepKeepsLabelsAbout60PointsApart() {
        for duration: Float in [0.4, 1, 3, 10] {
            let layout = TimelineLayout(width: 740, duration: duration)
            let spacing = CGFloat(layout.tickStep / duration) * layout.trackWidth
            XCTAssertGreaterThanOrEqual(spacing, 60, "duration \(duration)")
            XCTAssertLessThan(spacing, 60 * 2.6, "duration \(duration): the next step down would fit")
        }
        XCTAssertGreaterThan(TimelineLayout(width: 740, duration: 10).tickStep,
                             TimelineLayout(width: 740, duration: 1).tickStep)
    }

    func testRowsPutKeyedSelectedOrDisclosedSlotsUnderTheirBone() {
        var rig = SkeletonDefinition(bones: [
            Bone(name: "root", parent: nil, length: 1, rest: .identity),
            Bone(name: "arm", parent: 0, length: 1, rest: .identity),
        ])
        rig.slots = [
            Slot(name: "torso", bone: 0, drawOrder: 0),
            Slot(name: "hand", bone: 1, drawOrder: 1),
            Slot(name: "sword", bone: 1, drawOrder: 2),
        ]
        var clip = AnimationClip(name: "draw", duration: 1, loops: true, tracks: [])
        clip = ClipEditor.settingSlotKey(clip, slot: "sword", time: 0.5, value: .visible(true))

        XCTAssertEqual(TimelineLayout.rows(rig: rig, clip: clip, selectedSlot: nil, expandedBones: []),
                       [.bone(0), .bone(1), .slot(2)], "only the keyed slot shows")
        XCTAssertEqual(TimelineLayout.rows(rig: rig, clip: clip, selectedSlot: 0, expandedBones: []),
                       [.bone(0), .slot(0), .bone(1), .slot(2)], "the selected slot shows under its bone")
        XCTAssertEqual(TimelineLayout.rows(rig: rig, clip: clip, selectedSlot: nil, expandedBones: ["arm"]),
                       [.bone(0), .bone(1), .slot(1), .slot(2)], "a disclosed bone shows every slot")
        XCTAssertEqual(TimelineLayout.rows(rig: rig, clip: nil, selectedSlot: nil, expandedBones: []),
                       [.bone(0), .bone(1)])

        let rows = TimelineLayout.rows(rig: rig, clip: clip, selectedSlot: nil, expandedBones: ["arm"])
        XCTAssertEqual(layout.hit(CGPoint(x: 300, y: layout.rowY(3) + 3), rows: rows.count), .row(3))
        XCTAssertEqual(rows[3], .slot(2), "the hit row is the sword's")
        XCTAssertEqual(layout.hit(CGPoint(x: 300, y: layout.rowY(4) + 3), rows: rows.count), .none)
    }
}
