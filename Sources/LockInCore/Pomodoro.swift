import Foundation

public enum PomodoroPhase: Equatable, Sendable {
    case work(cycle: Int, remaining: TimeInterval)
    case rest(cycle: Int, remaining: TimeInterval)
    case done
}

public enum Pomodoro {
    public static func total(work: TimeInterval, rest: TimeInterval, cycles: Int) -> TimeInterval {
        TimeInterval(cycles) * work + TimeInterval(max(0, cycles - 1)) * rest
    }

    /// Phase at `elapsed` seconds since start. Derived from elapsed time only, so it survives restarts.
    public static func phase(elapsed: TimeInterval, work: TimeInterval, rest: TimeInterval, cycles: Int) -> PomodoroPhase {
        guard elapsed < total(work: work, rest: rest, cycles: cycles) else { return .done }
        let cycleLen = work + rest
        let idx = Int(elapsed / cycleLen), inCycle = elapsed - TimeInterval(idx) * cycleLen
        return inCycle < work ? .work(cycle: idx + 1, remaining: work - inCycle)
                              : .rest(cycle: idx + 1, remaining: cycleLen - inCycle)
    }

    /// Seconds of work (breaks excluded) within the first `elapsed` seconds.
    public static func workSeconds(elapsed: TimeInterval, work: TimeInterval, rest: TimeInterval, cycles: Int) -> TimeInterval {
        let e = min(max(0, elapsed), total(work: work, rest: rest, cycles: cycles))
        let cycleLen = work + rest
        let idx = Int(e / cycleLen), inCycle = e - TimeInterval(idx) * cycleLen
        return TimeInterval(idx) * work + min(inCycle, work)
    }
}
