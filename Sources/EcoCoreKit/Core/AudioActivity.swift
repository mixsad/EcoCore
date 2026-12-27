import Foundation
import CoreAudio

/// Detects audio output activity. Two levels of detail are available:
/// - `isOutputActive()`: whether any output-capable device is currently running audio IO.
/// - `activeOutputPIDs()`: which processes are producing output (macOS 14.4+ HAL process objects).
///   Empty when audio is inactive or attribution is unavailable, in which case callers should
///   fall back to the conservative whole-system pause.
public enum AudioActivity {
    public static func isOutputActive() -> Bool {
        // Check every output-capable device, not just the default one: an app can play to a
        // non-default device (USB DAC, Bluetooth, aggregate) while the default device is idle.
        let system = AudioObjectID(kAudioObjectSystemObject)
        var listAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        if AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &dataSize) == noErr, dataSize > 0 {
            let capacity = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
            var devices = [AudioDeviceID](repeating: 0, count: capacity)
            if AudioObjectGetPropertyData(system, &listAddress, 0, nil, &dataSize, &devices) == noErr {
                let count = min(capacity, Int(dataSize) / MemoryLayout<AudioDeviceID>.size)
                for device in devices.prefix(count) where deviceHasOutputStreams(device) {
                    if deviceIsRunningSomewhere(device) { return true }
                }
                return false
            }
        }
        return defaultOutputDeviceIsRunning()
    }

    private static func deviceHasOutputStreams(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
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

    /// PIDs of processes currently running audio output. Requires macOS 14.4+ (HAL process objects).
    public static func activeOutputPIDs() -> Set<pid_t> {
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
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(object, &runningAddress, 0, nil, &runningSize, &running) == noErr,
                  running != 0
            else { continue }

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