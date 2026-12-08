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

func requestRecord(message: String, timestamp: String = "2026-12-08 17:08:52.142921+0800",
                   process: String = "/system/mediaremoted") -> Data {
    try! JSONSerialization.data(withJSONObject: ["eventMessage": message, "timestamp": timestamp,
                                               "processImagePath": process])
}
let requestMessage = "Destination app com.apple.Music not available for command <command = Play, SenderBundleIdentifier = <com.apple.bluetoothd>>, and command requested a launch."
let request = BluetoothLaunchRequest.parse(requestRecord(message: requestMessage))
expect(request != nil, "Unified log timestamp and launch request must parse")
if let request {
    expect(request.matches(launchDate: request.date), "Command immediately preceding launch should match")
    expect(request.matches(launchDate: request.date.addingTimeInterval(2)), "Delayed launch should match")
    expect(!request.matches(launchDate: request.date.addingTimeInterval(-0.01)), "A later Play must not kill an earlier manual launch")
    expect(!request.matches(launchDate: request.date.addingTimeInterval(3.01)), "An old Play must not kill a new manual launch")
}
expect(BluetoothLaunchRequest.parse(requestRecord(message: requestMessage.replacingOccurrences(of: "com.apple.bluetoothd", with: "com.example.player"))) == nil, "Other senders must not trigger")
expect(BluetoothLaunchRequest.parse(requestRecord(message: requestMessage.replacingOccurrences(of: "com.apple.Music", with: "com.example.player"))) == nil, "Other destinations must not trigger")
expect(BluetoothLaunchRequest.parse(requestRecord(message: requestMessage.replacingOccurrences(of: "Play,", with: "Pause,"))) == nil, "Pause must not trigger")
expect(BluetoothLaunchRequest.parse(requestRecord(message: requestMessage, timestamp: "invalid")) == nil, "Missing causality timestamp must fail closed")
expect(BluetoothLaunchRequest.parse(requestRecord(message: requestMessage, process: "/other/process")) == nil, "Wrong process must not trigger")
expect(BluetoothLaunchRequest.parse(Data("Filtering the log data".utf8)) == nil, "Stream headers must be ignored")
print("Passed \(checks) total checks")
if CommandLine.arguments.contains("--replay") {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let count = input.split(separator: 10).filter { BluetoothLaunchRequest.parse(Data($0)) != nil }.count
    expect(count > 0, "Actual incident log should be recognized")
    print("Recognized \(count) actual incident launch request(s)")
}
