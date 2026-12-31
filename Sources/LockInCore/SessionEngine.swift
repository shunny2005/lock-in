import Foundation

public enum SessionError: Error, Equatable {
    case alreadyActive, noActiveSession
    case endForbidden(String)
    case confirmationRequired
    case blocklistWeakening
}

/// Pure-ish state machine. All time comes from the injected Clock; state is persisted after every mutation,
/// so a relaunch/reboot resumes exactly where it left off (remaining time derives from absolute `endsAt`).
public final class SessionEngine {
    public private(set) var state: AppState
    private let store: JSONStore<AppState>
    private let clock: Clock

    public init(store: JSONStore<AppState>, clock: Clock = SystemClock()) throws {
        self.store = store; self.clock = clock
        self.state = try store.load() ?? AppState()
        reconcile()
    }

    public var current: Session? { state.current }

    /// Wall clock that never runs backwards relative to what we've already seen.
    public func effectiveNow() -> Date {
        max(clock.now, state.current?.highWater ?? .distantPast)
    }

    public func remaining() -> TimeInterval? {
        guard let s = state.current, let end = s.endsAt else { return nil }
        return max(0, end.timeIntervalSince(effectiveNow()))
    }

    public func elapsed() -> TimeInterval {
        guard let s = state.current else { return 0 }
        return max(0, effectiveNow().timeIntervalSince(s.startedAt))
    }

    @discardableResult
    public func start(objective: String, kind: SessionKind, intensity: Intensity, blocklist: Blocklist,
                      profileName: String? = nil, endsAt fixedEnd: Date? = nil) throws -> Session {
        guard state.current == nil else { throw SessionError.alreadyActive }
        let now = clock.now
        var end: Date? = nil
        switch kind {
        case .countdown(let secs): end = now.addingTimeInterval(secs)
        case .pomodoro(let w, let r, let c): end = now.addingTimeInterval(Pomodoro.total(work: w, rest: r, cycles: c))
        case .stopwatch: break
        }
        if let fixedEnd { end = fixedEnd }
        let s = Session(id: UUID(), objective: objective, kind: kind, intensity: intensity, blocklist: blocklist,
                        startedAt: now, endsAt: end, highWater: now, status: .active, endedAt: nil,
                        endRequestedAt: nil, endReason: nil, blockedAttempts: 0, profileName: profileName, attemptsByTarget: [:])
        state.current = s
        try persist()
        return s
    }

    /// Advance bookkeeping: bump the high-water mark and complete expired countdowns.
    /// Returns true if the session just finished.
    @discardableResult
    public func reconcile() -> Bool {
        guard var s = state.current else { return false }
        let now = max(clock.now, s.highWater)
        s.highWater = now
        state.current = s
        if let end = s.endsAt, now >= end {
            finish(.completed, at: end)
            try? persist()
            return true
        }
        try? persist()
        return false
    }

    public func recordBlockedAttempt(target: String? = nil) throws {
        guard state.current != nil else { return }
        state.current!.blockedAttempts += 1
        if let target { state.current!.attemptsByTarget = (state.current!.attemptsByTarget ?? [:]).merging([target: 1], uniquingKeysWith: +) }
        try persist()
    }

    /// Stopwatch sessions are ended by the user; Lockdown still refuses.
    public func requestEnd() throws {
        guard let s = state.current else { throw SessionError.noActiveSession }
        if s.intensity == .lockdown, s.endsAt != nil { throw SessionError.endForbidden("Lockdown sessions run until they expire.") }
        if s.endRequestedAt == nil { state.current!.endRequestedAt = effectiveNow(); try persist() }
    }

    /// Current Pomodoro phase, nil for other kinds.
    public func pomodoroPhase() -> PomodoroPhase? {
        guard let s = state.current, case .pomodoro(let w, let r, let c) = s.kind else { return nil }
        return Pomodoro.phase(elapsed: elapsed(), work: w, rest: r, cycles: c)
    }

    public func cancelEndRequest() throws {
        state.current?.endRequestedAt = nil
        try persist()
    }

    /// Soft: immediate. Focus: needs `requestEnd()` first (the UI asks twice). Lockdown: refused (countdown).
    public func end() throws {
        guard let s = state.current else { throw SessionError.noActiveSession }
        let now = effectiveNow()
        switch s.intensity {
        case .soft: break
        case .focus:
            guard s.endRequestedAt != nil else { throw SessionError.confirmationRequired }
        case .lockdown:
            if s.endsAt != nil { throw SessionError.endForbidden("Lockdown sessions run until they expire.") }
        }
        finish(.abandoned, at: now)
        if s.endsAt == nil { state.history[state.history.count - 1].status = .completed } // stopwatch stop = completed
        try persist()
    }

    /// Documented recovery path (`lockinctl recover`): ends any session, whatever its intensity.
    public func emergencyEnd() throws {
        guard state.current != nil else { return }
        finish(.abandoned, at: effectiveNow())
        try persist()
    }

    /// Blocklists may be extended but never weakened in Focus/Lockdown.
    public func updateBlocklist(_ new: Blocklist) throws {
        guard let s = state.current else { throw SessionError.noActiveSession }
        if s.intensity != .soft, s.blocklist.isWeakened(by: new) {
            throw SessionError.blocklistWeakening
        }
        state.current!.blocklist = new
        try persist()
    }

    private func finish(_ status: SessionStatus, at date: Date) {
        guard var s = state.current else { return }
        s.status = status; s.endedAt = date
        state.history.append(s); state.current = nil
    }

    private func persist() throws { try store.save(state) }
}
