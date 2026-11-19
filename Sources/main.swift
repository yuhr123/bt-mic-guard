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

// MARK: - Guard Controller

final class OutputGuard {
    private let blockedPatterns: [String]
    private let preferredFallback: String?
    private let queue = DispatchQueue(label: "com.herald.bt-mic-guard.queue")
    private var lastValidOutputID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    init(blockedPatterns: [String], preferredFallback: String?) {
        self.blockedPatterns = blockedPatterns
        self.preferredFallback = preferredFallback
    }

    func start(once: Bool = false) {
        queue.sync {
            initializeLastValidOutput()
            enforceOutputIfNeeded(trigger: "startup")
        }

        if once { return }

        registerListener(for: kAudioHardwarePropertyDefaultOutputDevice, label: "default-output")
        registerListener(for: kAudioHardwarePropertyDefaultSystemOutputDevice, label: "system-output")

        log("Watching output changes. Blocked patterns: \(blockedPatterns.joined(separator: ", "))")
        RunLoop.main.run()
    }

    private func registerListener(for selector: AudioObjectPropertySelector, label: String) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectAddPropertyListenerBlock(
            AudioHelper.systemObject,
            &address,
            queue
        ) { [weak self] _, _ in
            self?.enforceOutputIfNeeded(trigger: label)
        }
        if status != noErr {
            log("Warning: failed to register listener for \(label) (OSStatus: \(status))")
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
    var listOnly = false
    var runOnce = false
    var showHelp = false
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
    bt-mic-guard - Prevent Bluetooth microphones from hijacking macOS audio output.

    USAGE:
      bt-mic-guard [OPTIONS]

    OPTIONS:
      -b, --block <PATTERN>      Device name substring to block from becoming audio output.
                                 Can be specified multiple times. (Default: "DJI Mic Mini")
      -f, --fallback <PATTERN>   Preferred output device name substring to restore to.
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

signal(SIGINT) { _ in exit(0) }
signal(SIGTERM) { _ in exit(0) }

let outputGuard = OutputGuard(
    blockedPatterns: config.blockedPatterns,
    preferredFallback: config.preferredFallback
)
outputGuard.start(once: config.runOnce)
