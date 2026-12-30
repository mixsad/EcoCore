import Foundation
import CoreAudio

/// Detects audio/microphone IO activity. Two levels of detail are available:
/// - `isOutputActive()` / `isInputActive()` / `isAnyIOActive()`: whether any matching device is
///   currently running IO.
/// - `activeOutputPIDs()` / `activeInputPIDs()` / `activeIOPIDs()`: which processes are producing
///   or capturing audio (macOS 14.4+ HAL process objects). Empty when inactive or attribution is
///   unavailable, in which case callers fall back to the conservative whole-system pause.
///
/// Device lists and stream capabilities are cached and invalidated by a CoreAudio property
/// listener. The engine polls this at high frequency in extreme mode, and re-enumerating every
/// device on every call cost ~1.4 ms per poll.
public enum AudioActivity {
    private static let cacheLock = NSLock()
    private static var outputDeviceCache: [AudioDeviceID]?
    private static var inputDeviceCache: [AudioDeviceID]?
    private static var listenerInstalled = false
    private static let listenerQueue = DispatchQueue(
        label: "app.ecocore.audio-device-listener",
        qos: .utility
    )

    public static func isOutputActive() -> Bool {
        let devices = outputDeviceIDs()
        if devices.isEmpty { return defaultOutputDeviceIsRunning() }
        return devices.contains { deviceIsRunningSomewhere($0) }
    }

    public static func isInputActive() -> Bool {
        inputDeviceIDs().contains { deviceIsRunningSomewhere($0) }
    }

    /// True when any output or input-capable device is running IO. Input is included so an active
    /// call with a muted speaker (microphone only) is still recognised and protected.
    public static func isAnyIOActive() -> Bool {
        isOutputActive() || isInputActive()
    }

    // MARK: - Devices (cached with change listener)

    private static func outputDeviceIDs() -> [AudioDeviceID] {
        deviceIDs(scope: kAudioObjectPropertyScopeOutput)
    }

    private static func inputDeviceIDs() -> [AudioDeviceID] {
        deviceIDs(scope: kAudioObjectPropertyScopeInput)
    }

    private static func deviceIDs(scope: AudioObjectPropertyScope) -> [AudioDeviceID] {
        cacheLock.lock()
        if scope == kAudioObjectPropertyScopeOutput, let cached = outputDeviceCache {
            cacheLock.unlock()
            return cached
        }
        if scope == kAudioObjectPropertyScopeInput, let cached = inputDeviceCache {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let devices = queryDevices(scope: scope)

        cacheLock.lock()
        installListenerIfNeededLocked()
        if scope == kAudioObjectPropertyScopeOutput {
            outputDeviceCache = devices
        } else {
            inputDeviceCache = devices
        }
        cacheLock.unlock()
        return devices
    }

    /// The device list changes on plug/unplug and default-device switches; invalidate immediately
    /// so a newly connected output is never missed while a background app is frozen.
    private static func installListenerIfNeededLocked() {
        guard !listenerInstalled else { return }
        listenerInstalled = true
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            listenerQueue
        ) { _, _ in
            cacheLock.lock()
            outputDeviceCache = nil
            inputDeviceCache = nil
            cacheLock.unlock()
        }
    }

    private static func queryDevices(scope: AudioObjectPropertyScope) -> [AudioDeviceID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var listAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &dataSize) == noErr,
              dataSize > 0
        else { return [] }

        let capacity = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        guard capacity > 0 else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: capacity)
        guard AudioObjectGetPropertyData(system, &listAddress, 0, nil, &dataSize, &devices) == noErr else {
            return []
        }
        let count = min(capacity, Int(dataSize) / MemoryLayout<AudioDeviceID>.size)
        return devices.prefix(count).filter { deviceHasStreams($0, scope: scope) }
    }

    private static func deviceHasStreams(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func deviceIsRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool {
        var running: UInt32 = 0
        var runningSize = UInt32(MemoryLayout<UInt32>.size)
        var runningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            deviceID, &runningAddress, 0, nil, &runningSize, &running
        )
        return status == noErr && running != 0
    }

    /// Legacy fallback when the device list is unavailable.
    private static func defaultOutputDeviceIsRunning() -> Bool {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size, &deviceID
        )
        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else { return false }
        return deviceIsRunningSomewhere(deviceID)
    }

    // MARK: - Per-process attribution (macOS 14.4+ HAL process objects)

    /// PIDs of processes currently running audio output.
    public static func activeOutputPIDs() -> Set<pid_t> {
        activeProcessPIDs([kAudioProcessPropertyIsRunningOutput])
    }

    /// PIDs of processes currently capturing audio input (microphone).
    public static func activeInputPIDs() -> Set<pid_t> {
        activeProcessPIDs([kAudioProcessPropertyIsRunningInput])
    }

    /// PIDs running either audio output or input, enumerated in a single HAL pass.
    public static func activeIOPIDs() -> Set<pid_t> {
        activeProcessPIDs([kAudioProcessPropertyIsRunningOutput, kAudioProcessPropertyIsRunningInput])
    }

    private static func activeProcessPIDs(_ selectors: [AudioObjectPropertySelector]) -> Set<pid_t> {
        guard #available(macOS 14.4, *) else { return [] }
        let system = AudioObjectID(kAudioObjectSystemObject)

        var listAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &dataSize) == noErr,
              dataSize > 0
        else { return [] }

        let capacity = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        guard capacity > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: capacity)
        guard AudioObjectGetPropertyData(system, &listAddress, 0, nil, &dataSize, &objects) == noErr else {
            return []
        }
        let count = min(capacity, Int(dataSize) / MemoryLayout<AudioObjectID>.size)

        var result = Set<pid_t>()
        for object in objects.prefix(count) {
            var isActive = false
            for selector in selectors {
                var running: UInt32 = 0
                var runningSize = UInt32(MemoryLayout<UInt32>.size)
                var runningAddress = AudioObjectPropertyAddress(
                    mSelector: selector,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                if AudioObjectGetPropertyData(object, &runningAddress, 0, nil, &runningSize, &running) == noErr,
                   running != 0 {
                    isActive = true
                    break
                }
            }
            guard isActive else { continue }

            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr, pid > 0 {
                result.insert(pid)
            }
        }
        return result
    }
}
