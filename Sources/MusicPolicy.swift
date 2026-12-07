import Foundation

/// Uses monotonic time. A launch decision only considers signals preceding that launch.
struct MusicWindowPolicy {
    var lastSignal: (time: TimeInterval, reason: String)?

    mutating func record(time: TimeInterval, reason: String, isIOResume: Bool, musicRunning: Bool) -> Bool {
        // Starting Music itself can start audio I/O; that is not evidence of a handoff.
        guard !isIOResume || !musicRunning else { return false }
        lastSignal = (time, reason)
        return true
    }

    func reason(at time: TimeInterval, window: TimeInterval) -> String? {
        guard let signal = lastSignal else { return nil }
        let elapsed = time - signal.time
        guard elapsed >= 0, elapsed <= window else { return nil }
        return String(format: "%.1fs after %@", elapsed, signal.reason)
    }
}

struct BluetoothAudioState {
    let alive: Bool?
    let running: Bool?

    func resumeSignals(from previous: BluetoothAudioState) -> [(reason: String, isIO: Bool)] {
        var signals: [(String, Bool)] = []
        if previous.alive == false && alive == true { signals.append(("available", false)) }
        if previous.running == false && running == true { signals.append(("io-resumed", true)) }
        return signals
    }
}
