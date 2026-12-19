import Foundation

/// Retargets from the current interpolated value, so rapid mode changes never jump.
nonisolated struct MixerModeTween {
    private var start: Float = 0
    private var target: Float = 0
    private var startTime: Double = 0
    private var initialized = false
    static let duration = 0.95

    mutating func value(toward next: Float, at time: Double, instant: Bool = false) -> Float {
        if !initialized || instant {
            initialized = true
            start = next; target = next; startTime = time
            return next
        }
        let current = sample(time)
        if next != target {
            start = current; target = next; startTime = time
            return current
        }
        return current
    }

    private func sample(_ time: Double) -> Float {
        let t = Float(min(1,max(0,(time-startTime)/Self.duration)))
        let eased = t*t*(3-2*t)
        return start+(target-start)*eased
    }
}
