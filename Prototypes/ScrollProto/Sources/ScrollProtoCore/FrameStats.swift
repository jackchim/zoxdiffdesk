/// Frame-time statistics for the scroll benchmark.
public struct FrameStats: Sendable {
    /// Frame durations in milliseconds.
    public private(set) var frames: [Double] = []
    /// Budget for one frame at the target rate (60 fps → 16.67 ms).
    public let budget: Double

    public init(targetFPS: Double = 60) { budget = 1000 / targetFPS }

    public mutating func record(milliseconds: Double) { frames.append(milliseconds) }

    public var count: Int { frames.count }
    public var mean: Double { frames.isEmpty ? 0 : frames.reduce(0, +) / Double(frames.count) }
    public func percentile(_ p: Double) -> Double {
        guard !frames.isEmpty else { return 0 }
        let s = frames.sorted()
        let i = min(s.count - 1, max(0, Int((p / 100 * Double(s.count)).rounded(.up)) - 1))
        return s[i]
    }
    /// A frame counts as missed when it took more than 1.5 refresh intervals, i.e. the display
    /// showed the previous frame again. Small jitter around one interval is not a hitch.
    public var hitchThreshold: Double { budget * 1.5 }
    /// Frames that missed the display refresh.
    public var hitches: Int { frames.filter { $0 > hitchThreshold }.count }
    /// Share of frames on budget, 0…1.
    public var onBudgetRatio: Double { frames.isEmpty ? 0 : Double(count - hitches) / Double(count) }

    public func report(title: String) -> String {
        return """
        ## \(title)
        frames: \(count)  budget: \(f2(budget)) ms
        mean: \(f2(mean)) ms  p50: \(f2(percentile(50))) ms  p95: \(f2(percentile(95))) ms  p99: \(f2(percentile(99))) ms  max: \(f2(frames.max() ?? 0)) ms
        missed refreshes (> \(f2(hitchThreshold)) ms): \(hitches) (\(f2((1 - onBudgetRatio) * 100))%)

        """
    }

    private func f2(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return String(r)
    }
}
