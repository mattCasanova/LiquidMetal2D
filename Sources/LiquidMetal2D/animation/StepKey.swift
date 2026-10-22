//
//  StepKey.swift
//  LiquidMetal2D
//
//  Created by Matt Casanova on 10/22/26.
//

/// One key on a channel that holds its value until the next key: a slot's
/// variant, visibility or draw order. Nothing blends, so there is no easing.
///
/// Unlike a ``Keyframe`` channel, a step channel claims nothing before its
/// first key: ``Swift/Array/sampleStep(at:)`` is `nil` there, so an animation
/// layer leaves the layer below (or the rig's default) showing until the clip
/// says otherwise.
public struct StepKey<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    /// Seconds from the start of the clip.
    public var time: Float
    public var value: Value

    public init(time: Float, value: Value) {
        self.time = time
        self.value = value
    }
}

extension Array {

    /// The value in force at time `t`: the last key with `time <= t`, or `nil`
    /// when no key has come yet. Of two keys at one time, the later wins.
    func sampleStep<Value>(at t: Float) -> Value? where Element == StepKey<Value> {
        var current: Value?
        for key in self {
            guard key.time <= t else { break }
            current = key.value
        }
        return current
    }

    /// True when no key comes before the one ahead of it.
    func isSortedByTime<Value>() -> Bool where Element == StepKey<Value> {
        zip(self, dropFirst()).allSatisfy { $0.time <= $1.time }
    }
}
