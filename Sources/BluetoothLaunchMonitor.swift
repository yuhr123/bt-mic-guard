import Foundation

/// A positive launch request is stronger evidence than an audio-route change.
struct BluetoothLaunchRequest {
    let date: Date

    static func parse(_ data: Data) -> BluetoothLaunchRequest? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["eventMessage"] as? String,
              let path = object["processImagePath"] as? String, path.hasSuffix("/mediaremoted"),
              message.contains("Destination app com.apple.Music not available for command"),
              message.contains("command = Play,"),
              message.contains("SenderBundleIdentifier = <com.apple.bluetoothd>"),
              message.contains("command requested a launch"),
              let timestamp = object["timestamp"] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZZZZZ"
        guard let date = formatter.date(from: timestamp) else { return nil }
        return BluetoothLaunchRequest(date: date)
    }

    func matches(launchDate: Date) -> Bool {
        // The command must precede the application launch, not a later button press.
        let delay = launchDate.timeIntervalSince(date)
        return delay >= 0 && delay <= 3
    }
}

/// All mutable state and callbacks run on the main queue. No unfiltered logs are saved.
final class BluetoothLaunchMonitor {
    private static var activeProcess: Process?
    private var process: Process?
    private var output: Pipe?
    private var buffer = Data()
    private var stopped = false
    private let onRequest: (BluetoothLaunchRequest) -> Void
    private let log: (String) -> Void

    init(onRequest: @escaping (BluetoothLaunchRequest) -> Void, log: @escaping (String) -> Void) {
        self.onRequest = onRequest
        self.log = log
    }

    static func shutdown() {
        if let process = activeProcess, process.isRunning { process.terminate() }
    }

    func start() {
        guard !stopped, process == nil else { return }
        let child = Process()
        let pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        child.arguments = ["stream", "--style", "ndjson", "--level", "info", "--predicate",
            "process == \"mediaremoted\" AND eventMessage CONTAINS \"command requested a launch\" AND eventMessage CONTAINS \"com.apple.Music\" AND eventMessage CONTAINS \"com.apple.bluetoothd\""]
        child.standardOutput = pipe
        child.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(data) }
        }
        child.terminationHandler = { [weak self] child in
            DispatchQueue.main.async {
                guard let self, !self.stopped else { return }
                self.output?.fileHandleForReading.readabilityHandler = nil
                self.output = nil
                self.process = nil
                self.buffer.removeAll()
                self.log("[bluetooth-launch] Log stream exited (status \(child.terminationStatus)); state-based guard remains active; retrying in 5s")
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
            }
        }
        do {
            try child.run()
            process = child
            output = pipe
            Self.activeProcess = child
            log("[bluetooth-launch] Listening for Bluetooth Play requests that launch Music")
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            log("[bluetooth-launch] Cannot start log stream; state-based guard remains active: \(error.localizedDescription)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if let request = BluetoothLaunchRequest.parse(line) { onRequest(request) }
        }
        if buffer.count > 262_144 {
            buffer.removeAll()
            log("[bluetooth-launch] Discarded oversized log record")
        }
    }
}
