import Foundation

var checks = 0
func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
    checks += 1
}

var policy = MusicWindowPolicy()
expect(policy.reason(at: 100, window: 10) == nil, "Startup must not create a window")
expect(policy.record(time: 100, reason: "connect", isIOResume: false, musicRunning: false), "Connection should arm")
expect(policy.reason(at: 100, window: 10) != nil, "Window includes initial instant")
expect(policy.reason(at: 110, window: 10) != nil, "Window includes boundary")
expect(policy.reason(at: 110.01, window: 10) == nil, "Expired window must allow")
expect(policy.reason(at: 99, window: 10) == nil, "Later signals must not justify earlier launches")
expect(!policy.record(time: 200, reason: "Music I/O", isIOResume: true, musicRunning: true), "Music I/O must not arm")
expect(policy.reason(at: 201, window: 10) == nil, "Ignored I/O must not refresh expired window")
expect(policy.record(time: 300, reason: "handoff I/O", isIOResume: true, musicRunning: false), "I/O without Music should arm")
expect(policy.reason(at: 301, window: 10)?.contains("handoff I/O") == true, "Reason must identify signal")
expect(policy.record(time: 400, reason: "route change", isIOResume: false, musicRunning: true), "Independent route change may arm while Music runs")
expect(policy.reason(at: 401, window: 10)?.contains("route change") == true, "Latest signal should replace prior signal")

let idle = BluetoothAudioState(alive: true, running: false)
let active = BluetoothAudioState(alive: true, running: true)
expect(active.resumeSignals(from: idle).count == 1, "I/O resume should produce one signal")
expect(active.resumeSignals(from: idle).first?.isIO == true, "I/O signal must carry suppression flag")
expect(idle.resumeSignals(from: active).isEmpty, "Stopping I/O must not arm")
expect(active.resumeSignals(from: active).isEmpty, "Repeated notifications must not arm")
let unavailable = BluetoothAudioState(alive: false, running: false)
expect(idle.resumeSignals(from: unavailable).first?.reason == "available", "Availability recovery should arm")
expect(active.resumeSignals(from: unavailable).count == 2, "Simultaneous recovery should preserve both signals")
let unknown = BluetoothAudioState(alive: nil, running: nil)
expect(active.resumeSignals(from: unknown).isEmpty, "Failed property reads must not imply a recovery")
expect(unknown.resumeSignals(from: active).isEmpty, "Property read failures must not arm")
print("Passed \(checks) policy/state checks")
