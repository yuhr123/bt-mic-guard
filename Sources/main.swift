import AppKit
import CoreAudio
import Foundation

// MARK: - CoreAudio Helpers

enum AudioHelper {
    static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    static func defaultOutputDevice() -> AudioDeviceID {
        defaultDevice(selector: kAudioHardwarePropertyDefaultOutputDevice)
    }

    static func defaultSystemOutputDevice() -> AudioDeviceID {
        defaultDevice(selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
    }

    static func defaultInputDevice() -> AudioDeviceID {
        defaultDevice(selector: kAudioHardwarePropertyDefaultInputDevice)
    }

    private static func defaultDevice(selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : AudioDeviceID(kAudioObjectUnknown)
    }

    @discardableResult
    static func setDefaultOutputDevice(_ deviceID: AudioDeviceID) -> Bool {
        setDefaultDevice(deviceID, selector: kAudioHardwarePropertyDefaultOutputDevice)
    }

    @discardableResult
    static func setDefaultSystemOutputDevice(_ deviceID: AudioDeviceID) -> Bool {
        setDefaultDevice(deviceID, selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
    }

    private static func setDefaultDevice(
        _ deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var mutableID = deviceID
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectSetPropertyData(systemObject, &address, 0, nil, size, &mutableID)
        return status == noErr
    }

    static func allDevices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr,
              size > 0
        else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: AudioDeviceID(kAudioObjectUnknown), count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &devices) == noErr else {
            return []
        }
        return devices
    }

    static func deviceName(_ deviceID: AudioDeviceID) -> String? {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var nameRef: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &nameRef)
        guard status == noErr, let name = nameRef?.takeRetainedValue() else {
            return nil
        }
        return name as String
    }

    static func transportType(_ deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport)
        return status == noErr ? transport : 0
    }

    static func channelCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0
        else {
            return 0
        }
        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }

        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, rawBuffer) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func isValidOutputDevice(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return false }
        return allDevices().contains(deviceID)
            && channelCount(deviceID, scope: kAudioDevicePropertyScopeOutput) > 0
    }

    static func builtInSpeakerDevice() -> AudioDeviceID? {
        allDevices().first { deviceID in
            transportType(deviceID) == kAudioDeviceTransportTypeBuiltIn
                && channelCount(deviceID, scope: kAudioDevicePropertyScopeOutput) > 0
        }
    }

    static func isBluetoothDevice(_ deviceID: AudioDeviceID) -> Bool {
        let transport = transportType(deviceID)
        return transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    static func bluetoothDevices() -> Set<AudioDeviceID> {
        Set(allDevices().filter { isBluetoothDevice($0) })
    }

    static func findOutputDevice(matching substring: String) -> AudioDeviceID? {
        allDevices().first { deviceID in
            guard channelCount(deviceID, scope: kAudioDevicePropertyScopeOutput) > 0,
                  let name = deviceName(deviceID)
            else {
                return false
            }
            return name.localizedCaseInsensitiveContains(substring)
        }
    }
}

// MARK: - Music Launch Guard

enum MusicBlockMode: Equatable {
    case off
    case bluetooth(windowSeconds: TimeInterval)
    case always

    var description: String {
        switch self {
        case .off:
            return "off"
        case .bluetooth(let seconds):
            return String(format: "bluetooth (%.0fs window)", seconds)
        case .always:
            return "always"
        }
    }
}

final class MusicGuard {
    private let musicBundleID = "com.apple.Music"
    private let mode: MusicBlockMode
    private var policy = MusicWindowPolicy()
    // Freeze the first decision: Music's own later I/O must not change it at didLaunch.
    private var launchDecisions: [pid_t: String] = [:]
    private var terminatedPIDs: Set<pid_t> = []
    private var observers: [NSObjectProtocol] = []
    private var recentBluetoothRequest: BluetoothLaunchRequest?
    private var pendingLaunches: [pid_t: (app: NSRunningApplication, date: Date)] = [:]
    private lazy var launchMonitor = BluetoothLaunchMonitor(onRequest: { [weak self] request in
        self?.handleBluetoothLaunchRequest(request)
    }, log: log)
    private let log: (String) -> Void

    init(mode: MusicBlockMode, log: @escaping (String) -> Void) {
        self.mode = mode
        self.log = log
    }

    func start() {
        guard mode != .off else { return }
        if case .bluetooth = mode { launchMonitor.start() }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willLaunchApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                self?.handleAppLaunch(notification)
            })
        }
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                            object: nil, queue: .main) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == self?.musicBundleID else { return }
            self?.pendingLaunches.removeValue(forKey: app.processIdentifier)
            self?.launchDecisions.removeValue(forKey: app.processIdentifier)
            self?.terminatedPIDs.remove(app.processIdentifier)
        })
    }

    func noteBluetoothActivity(reason: String, isIOResume: Bool = false) {
        guard case .bluetooth(let window) = mode else { return }
        let musicRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: musicBundleID).isEmpty
        let armed = policy.record(time: ProcessInfo.processInfo.systemUptime, reason: reason,
                                  isIOResume: isIOResume, musicRunning: musicRunning)
        if armed {
            log(String(format: "[bluetooth-state] %@ -> blocking new Music launches for %.0fs", reason, window))
        } else {
            log("[bluetooth-state] \(reason) -> diagnostic only (Music already running)")
        }
    }

    private func handleAppLaunch(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == musicBundleID else { return }
        let pid = app.processIdentifier
        if launchDecisions[pid] == nil {
            let reason: String?
            switch mode {
            case .off: return
            case .always: reason = "always-block"
            case .bluetooth(let window):
                let date = app.launchDate ?? Date()
                reason = recentBluetoothRequest?.matches(launchDate: date) == true
                    ? "Bluetooth Play requested Music launch"
                    : policy.reason(at: ProcessInfo.processInfo.systemUptime, window: window)
                if reason == nil {
                    pendingLaunches[pid] = (app, date)
                    // Unified log delivery may follow willLaunch/didLaunch. Only explicit
                    // source evidence may change this decision; later I/O cannot.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        guard let self, self.pendingLaunches.removeValue(forKey: pid) != nil else { return }
                        self.log("[music-guard] Music launch (pid \(pid)): allow (no state window or correlated Bluetooth launch request)")
                    }
                }
            }
            launchDecisions[pid] = reason ?? ""
            if let reason { log("[music-guard] Music launch (pid \(pid)): block (\(reason))") }
            else { log("[music-guard] Music launch (pid \(pid)): awaiting source evidence (3s)") }
        }
        terminateIfBlocked(app)
    }

    private func handleBluetoothLaunchRequest(_ request: BluetoothLaunchRequest) {
        // Ignore stale or replayed log records; timestamps, not delivery order, establish causality.
        guard abs(Date().timeIntervalSince(request.date)) <= 5 else { return }
        recentBluetoothRequest = request
        log("[bluetooth-launch] Bluetooth Play requested Music launch")
        let matches = pendingLaunches.filter { request.matches(launchDate: $0.value.date) }
        for (pid, pending) in matches {
            pendingLaunches.removeValue(forKey: pid)
            launchDecisions[pid] = "Bluetooth Play requested Music launch (correlated log)"
            terminateIfBlocked(pending.app)
        }
    }

    private func terminateIfBlocked(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard let reason = launchDecisions[pid], !reason.isEmpty,
              !terminatedPIDs.contains(pid), !app.isTerminated else { return }
        if app.forceTerminate() {
            terminatedPIDs.insert(pid)
            log("[music-guard] Termination requested for Music.app (pid \(pid)) (\(reason))")
        } else {
            log("[music-guard] Failed to request Music termination (pid \(pid))")
        }
    }
}

// MARK: - Guard Controller

final class OutputGuard {
    private let blockedPatterns: [String]
    private let preferredFallback: String?
    private let musicBlockMode: MusicBlockMode
    // Serialize audio state and workspace launch decisions on the main queue.
    private let queue = DispatchQueue.main
    private var bluetoothStates: [AudioDeviceID: BluetoothAudioState] = [:]
    private var bluetoothListeners: [AudioDeviceID: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]] = [:]
    private var previousDefaultOutput = AudioDeviceID(kAudioObjectUnknown)
    private var lastValidOutputID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private var knownBluetoothDevices: Set<AudioDeviceID> = []
    private lazy var musicGuard = MusicGuard(mode: musicBlockMode) { [weak self] message in
        self?.log(message)
    }
    private let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    init(blockedPatterns: [String], preferredFallback: String?, musicBlockMode: MusicBlockMode) {
        self.blockedPatterns = blockedPatterns
        self.preferredFallback = preferredFallback
        self.musicBlockMode = musicBlockMode
    }

    func start(once: Bool = false) {
        initializeLastValidOutput()
        enforceOutputIfNeeded(trigger: "startup")
        previousDefaultOutput = AudioHelper.defaultOutputDevice()

        if once { return }

        registerListener(for: kAudioHardwarePropertyDefaultOutputDevice, label: "default-output") { [weak self] in
            self?.handleDefaultOutputChanged()
            self?.enforceOutputIfNeeded(trigger: "default-output")
        }
        registerListener(for: kAudioHardwarePropertyDefaultSystemOutputDevice, label: "system-output") { [weak self] in
            self?.enforceOutputIfNeeded(trigger: "system-output")
        }
        if case .bluetooth = musicBlockMode {
            registerListener(for: kAudioHardwarePropertyDevices, label: "devices") { [weak self] in
                self?.handleDevicesChanged()
            }
        }

        musicGuard.start()
        if case .bluetooth = musicBlockMode { refreshBluetoothDevices(armNewDevices: false) }

        log("Watching output changes. Blocked patterns: \(blockedPatterns.joined(separator: ", ")). Music guard: \(musicBlockMode.description)")
        RunLoop.main.run()
    }

    private func registerListener(
        for selector: AudioObjectPropertySelector,
        label: String,
        handler: @escaping () -> Void
    ) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectAddPropertyListenerBlock(
            AudioHelper.systemObject,
            &address,
            queue
        ) { _, _ in
            handler()
        }
        if status != noErr {
            log("Warning: failed to register listener for \(label) (OSStatus: \(status))")
        }
    }

    private func handleDevicesChanged() {
        refreshBluetoothDevices(armNewDevices: true)
    }

    private func handleDefaultOutputChanged() {
        let current = AudioHelper.defaultOutputDevice()
        defer { previousDefaultOutput = current }
        guard current != previousDefaultOutput, AudioHelper.isBluetoothDevice(current) else { return }
        musicGuard.noteBluetoothActivity(reason: "default-output -> \(AudioHelper.deviceName(current) ?? "unknown")")
    }

    private func bluetoothState(_ device: AudioDeviceID) -> BluetoothAudioState {
        func flag(_ selector: AudioObjectPropertySelector) -> Bool? {
            var address = AudioObjectPropertyAddress(mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
            return value != 0
        }
        return BluetoothAudioState(alive: flag(kAudioDevicePropertyDeviceIsAlive),
                                   running: flag(kAudioDevicePropertyDeviceIsRunningSomewhere))
    }

    private func refreshBluetoothDevices(armNewDevices: Bool) {
        let current = AudioHelper.bluetoothDevices()
        for device in knownBluetoothDevices.subtracting(current) {
            for (var address, block) in bluetoothListeners.removeValue(forKey: device) ?? [] {
                AudioObjectRemovePropertyListenerBlock(device, &address, queue, block)
            }
            bluetoothStates.removeValue(forKey: device)
            log("[bluetooth-state] device removed (ID \(device))")
        }
        for device in current.subtracting(knownBluetoothDevices) {
            let name = AudioHelper.deviceName(device) ?? "unknown"
            // Install before taking the baseline so subsequent notifications read current state.
            for selector in [kAudioDevicePropertyDeviceIsAlive, kAudioDevicePropertyDeviceIsRunningSomewhere] {
                var address = AudioObjectPropertyAddress(mSelector: selector,
                    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.handleBluetoothStateChanged(device)
                }
                let status = AudioObjectAddPropertyListenerBlock(device, &address, queue, block)
                if status == noErr {
                    bluetoothListeners[device, default: []].append((address, block))
                } else {
                    log("Warning: Bluetooth state listener failed (\(name), selector \(selector), OSStatus \(status))")
                }
            }
            let state = bluetoothState(device)
            bluetoothStates[device] = state
            log("[bluetooth-state] baseline \(name): alive=\(String(describing: state.alive)), running=\(String(describing: state.running))")
            if armNewDevices { musicGuard.noteBluetoothActivity(reason: "device-added: \(name)") }
        }
        knownBluetoothDevices = current
    }

    private func handleBluetoothStateChanged(_ device: AudioDeviceID) {
        guard let previous = bluetoothStates[device] else { return }
        let current = bluetoothState(device)
        bluetoothStates[device] = current
        guard previous.alive != current.alive || previous.running != current.running else { return }
        let name = AudioHelper.deviceName(device) ?? "unknown"
        log("[bluetooth-state] \(name): alive \(String(describing: previous.alive))->\(String(describing: current.alive)), running \(String(describing: previous.running))->\(String(describing: current.running))")
        for signal in current.resumeSignals(from: previous) {
            musicGuard.noteBluetoothActivity(reason: "\(signal.reason): \(name)", isIOResume: signal.isIO)
        }
    }

    private func initializeLastValidOutput() {
        let current = AudioHelper.defaultOutputDevice()
        if let name = AudioHelper.deviceName(current), !isBlocked(name) {
            lastValidOutputID = current
            return
        }
        if let fallback = resolveFallbackOutput() {
            lastValidOutputID = fallback
        }
    }

    private func enforceOutputIfNeeded(trigger: String) {
        let currentOut = AudioHelper.defaultOutputDevice()
        if let outName = AudioHelper.deviceName(currentOut) {
            if isBlocked(outName) {
                if let targetID = resolveFallbackOutput(), targetID != currentOut {
                    let targetName = AudioHelper.deviceName(targetID) ?? "ID \(targetID)"
                    if AudioHelper.setDefaultOutputDevice(targetID) {
                        log("[\(trigger)] Output hijacked by \"\(outName)\" -> restored to \"\(targetName)\"")
                    } else {
                        log("[\(trigger)] Failed to restore output from \"\(outName)\" to \"\(targetName)\"")
                    }
                } else {
                    log("[\(trigger)] Output hijacked by \"\(outName)\", but no valid fallback output found")
                }
            } else {
                lastValidOutputID = currentOut
            }
        }

        let currentSysOut = AudioHelper.defaultSystemOutputDevice()
        if let sysName = AudioHelper.deviceName(currentSysOut), isBlocked(sysName) {
            if let targetID = resolveFallbackOutput(), targetID != currentSysOut {
                let targetName = AudioHelper.deviceName(targetID) ?? "ID \(targetID)"
                if AudioHelper.setDefaultSystemOutputDevice(targetID) {
                    log("[\(trigger)] System output hijacked by \"\(sysName)\" -> restored to \"\(targetName)\"")
                }
            }
        }
    }

    private func resolveFallbackOutput() -> AudioDeviceID? {
        if let preferred = preferredFallback,
           let preferredID = AudioHelper.findOutputDevice(matching: preferred),
           let name = AudioHelper.deviceName(preferredID),
           !isBlocked(name) {
            return preferredID
        }
        if AudioHelper.isValidOutputDevice(lastValidOutputID),
           let name = AudioHelper.deviceName(lastValidOutputID),
           !isBlocked(name) {
            return lastValidOutputID
        }
        if let builtIn = AudioHelper.builtInSpeakerDevice(),
           let name = AudioHelper.deviceName(builtIn),
           !isBlocked(name) {
            return builtIn
        }
        return nil
    }

    private func isBlocked(_ deviceName: String) -> Bool {
        blockedPatterns.contains { pattern in
            deviceName.localizedCaseInsensitiveContains(pattern)
        }
    }

    private func log(_ message: String) {
        let ts = dateFormatter.string(from: Date())
        print("\(ts) [bt-mic-guard] \(message)")
        fflush(stdout)
    }
}

// MARK: - CLI Entrypoint

struct Config {
    var blockedPatterns: [String] = []
    var preferredFallback: String?
    var musicBlockModeName = "bluetooth"
    var musicWindowSeconds: TimeInterval = 10
    var listOnly = false
    var runOnce = false
    var showHelp = false

    var musicBlockMode: MusicBlockMode {
        switch musicBlockModeName.lowercased() {
        case "off", "none", "false":
            return .off
        case "always":
            return .always
        default:
            return .bluetooth(windowSeconds: musicWindowSeconds)
        }
    }
}

func parseArgs() -> Config {
    var config = Config()
    var iterator = CommandLine.arguments.dropFirst().makeIterator()

    while let arg = iterator.next() {
        switch arg {
        case "--block", "-b":
            if let value = iterator.next(), !value.isEmpty {
                config.blockedPatterns.append(value)
            }
        case "--fallback", "-f":
            if let value = iterator.next(), !value.isEmpty {
                config.preferredFallback = value
            }
        case "--block-music":
            if let value = iterator.next(),
               ["off", "none", "false", "bluetooth", "always"].contains(value.lowercased()) {
                config.musicBlockModeName = value.lowercased()
            } else {
                fputs("Invalid value for --block-music. Expected: bluetooth, always, or off.\n", stderr)
                config.showHelp = true
            }
        case "--music-window":
            if let value = iterator.next(), let seconds = TimeInterval(value), seconds > 0 {
                config.musicWindowSeconds = seconds
            } else {
                fputs("Invalid value for --music-window. Expected a positive number of seconds.\n", stderr)
                config.showHelp = true
            }
        case "--list", "-l":
            config.listOnly = true
        case "--once":
            config.runOnce = true
        case "--help", "-h":
            config.showHelp = true
        default:
            fputs("Unknown option: \(arg)\n", stderr)
            config.showHelp = true
        }
    }

    if config.blockedPatterns.isEmpty {
        config.blockedPatterns = ["DJI Mic Mini"]
    }
    return config
}

func printHelp() {
    print("""
    bt-mic-guard - Prevent Bluetooth microphones from hijacking macOS audio output,
                   and block Music.app from auto-launching on Bluetooth connect.

    USAGE:
      bt-mic-guard [OPTIONS]

    OPTIONS:
      -b, --block <PATTERN>      Device name substring to block from becoming audio output.
                                 Can be specified multiple times. (Default: "DJI Mic Mini")
      -f, --fallback <PATTERN>   Preferred output device name substring to restore to.
          --block-music <MODE>   Block Music.app auto-launch: bluetooth (default), always, or off.
          --music-window <SEC>   Seconds after Bluetooth connect or activity to block Music.app
                                 in bluetooth mode. (Default: 10)
      -l, --list                 List all current audio devices and exit.
          --once                 Check and restore once, then exit.
      -h, --help                 Show this help message.
    """)
}

func printDevices() {
    let defaultOut = AudioHelper.defaultOutputDevice()
    let defaultIn = AudioHelper.defaultInputDevice()

    for deviceID in AudioHelper.allDevices() {
        let name = AudioHelper.deviceName(deviceID) ?? "(unknown)"
        let inCh = AudioHelper.channelCount(deviceID, scope: kAudioDevicePropertyScopeInput)
        let outCh = AudioHelper.channelCount(deviceID, scope: kAudioDevicePropertyScopeOutput)
        var tags: [String] = []
        if deviceID == defaultOut { tags.append("default-out") }
        if deviceID == defaultIn { tags.append("default-in") }
        let tagStr = tags.isEmpty ? "" : " [\(tags.joined(separator: ", "))]"
        print(String(format: "ID %-4d | in:%-2d out:%-2d | %@%@", deviceID, inCh, outCh, name, tagStr))
    }
}

let config = parseArgs()
if config.showHelp {
    printHelp()
    exit(0)
}
if config.listOnly {
    printDevices()
    exit(0)
}

atexit { BluetoothLaunchMonitor.shutdown() }

signal(SIGINT) { _ in exit(0) }
signal(SIGTERM) { _ in exit(0) }

let outputGuard = OutputGuard(
    blockedPatterns: config.blockedPatterns,
    preferredFallback: config.preferredFallback,
    musicBlockMode: config.musicBlockMode
)
outputGuard.start(once: config.runOnce)
