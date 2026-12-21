import AppKit
import CoreAudio

// MARK: - CoreAudio helpers

private let systemObject = AudioObjectID(kAudioObjectSystemObject)

private func address(_ selector: AudioObjectPropertySelector,
                     scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var size = UInt32(MemoryLayout<CFString?>.size)
    var value: CFString?

    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
    }

    guard status == noErr, let value else {
        return nil
    }

    return value as String
}

struct AudioDevice {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    var modelUID = ""
    var relatedUIDs: [String] = []

    // What the decision code is allowed to know about an input.
    var mic: Mic {
        Mic(uid: uid, name: name, transport: Transport(coreAudio: transport),
            modelUID: modelUID, relatedUIDs: relatedUIDs)
    }

    // Transport tells the user more than the name often does — "BlackHole 2ch"
    // and "iPhone 12 mini Microphone" are far easier to tell apart by kind.
    var symbolName: String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return "laptopcomputer"
        case kAudioDeviceTransportTypeUSB:
            return "cable.connector"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return "wave.3.right"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate:
            return "square.stack.3d.up"
        case kAudioDeviceTransportTypeContinuityCaptureWired,
             kAudioDeviceTransportTypeContinuityCaptureWireless:
            return "iphone"
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI:
            return "display"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        case kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypePCI:
            return "bolt.horizontal"
        default:
            return "mic"
        }
    }
}

extension Transport {
    init(coreAudio value: UInt32) {
        switch value {
        case kAudioDeviceTransportTypeBuiltIn:
            self = .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            self = .bluetooth
        case kAudioDeviceTransportTypeUSB:
            self = .usb
        case kAudioDeviceTransportTypeContinuityCaptureWired,
             kAudioDeviceTransportTypeContinuityCaptureWireless:
            self = .continuity
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate:
            self = .virtual
        default:
            self = .other
        }
    }
}

extension State {
    /// The machine and the preferences as they are right now.
    static func current(_ devices: [AudioDevice]) -> State {
        let mics = devices.map(\.mic)
        let currentID = Audio.defaultInputID

        return State(isPaused: Prefs.isPaused,
                     mics: mics,
                     output: Audio.defaultOutput(),
                     rules: Prefs.rules,
                     reserve: Prefs.reserve ?? defaultReserve(mics),
                     blocked: Prefs.blocked,
                     override: Prefs.override,
                     lastManual: Prefs.lastManual,
                     currentMicUID: devices.first { $0.id == currentID }?.uid,
                     now: Date())
    }
}

/// Everything `--devices` shows about one device.
struct DeviceReport {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    let inputChannels: UInt32
    let outputChannels: UInt32
    let sampleRate: Double?
    /// Empty when the input volume cannot be adjusted; 0 is the main control.
    let volumeElements: [AudioObjectPropertyElement]
    let volume: Float?
}

enum Audio {
    static var defaultInputID: AudioDeviceID {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &id)

        return id
    }

    static func setDefaultInput(_ id: AudioDeviceID) -> Bool {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var device = id
        let status = AudioObjectSetPropertyData(systemObject, &addr, 0, nil,
                                               UInt32(MemoryLayout<AudioDeviceID>.size), &device)

        return status == noErr
    }

    static func reports() -> [DeviceReport] {
        deviceIDs().compactMap { id in
            guard let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else {
                return nil
            }

            return DeviceReport(id: id, uid: uid,
                                name: stringProperty(id, kAudioObjectPropertyName) ?? uid,
                                transport: transportType(id),
                                inputChannels: channelCount(id, scope: kAudioObjectPropertyScopeInput),
                                outputChannels: channelCount(id, scope: kAudioObjectPropertyScopeOutput),
                                sampleRate: sampleRate(id),
                                volumeElements: volumeElements(id),
                                volume: inputVolume(id))
        }
    }

    private static func sampleRate(_ id: AudioDeviceID) -> Double? {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var value: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)

        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else {
            return nil
        }

        return value
    }

    private static func deviceIDs() -> [AudioDeviceID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0

        guard AudioObjectGetPropertyDataSize(systemObject, &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }

        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)

        guard AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }

        return ids
    }

    static func inputDevices() -> [AudioDevice] {
        deviceIDs().compactMap { id in
            guard channelCount(id, scope: kAudioObjectPropertyScopeInput) > 0 else {
                return nil
            }

            guard let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else {
                return nil
            }

            let name = stringProperty(id, kAudioObjectPropertyName) ?? uid

            return AudioDevice(id: id, uid: uid, name: name, transport: transportType(id),
                               modelUID: stringProperty(id, kAudioDevicePropertyModelUID) ?? "",
                               relatedUIDs: relatedUIDs(id))
        }
    }

    // Volume is a plain property: reading or writing it starts no audio IO.

    /// 0...1, or nil when the device offers no adjustable input volume.
    static func inputVolume(_ id: AudioDeviceID) -> Float? {
        let values = volumeElements(id).compactMap { element -> Float? in
            var addr = volumeAddress(element)
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)

            guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else {
                return nil
            }

            return value
        }

        return values.max()
    }

    @discardableResult
    static func setInputVolume(_ volume: Float, _ id: AudioDeviceID) -> Bool {
        let elements = volumeElements(id)
        var succeeded = !elements.isEmpty

        for element in elements {
            var addr = volumeAddress(element)
            var value = Float32(min(max(volume, 0), 1))
            let status = AudioObjectSetPropertyData(id, &addr, 0, nil,
                                                    UInt32(MemoryLayout<Float32>.size), &value)
            succeeded = succeeded && status == noErr
        }

        return succeeded
    }

    private static func volumeAddress(_ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                   mScope: kAudioObjectPropertyScopeInput, mElement: element)
    }

    // The main control where there is one; some USB mics only have per-channel
    // controls.
    static func volumeElements(_ id: AudioDeviceID) -> [AudioObjectPropertyElement] {
        func isSettable(_ element: AudioObjectPropertyElement) -> Bool {
            var addr = volumeAddress(element)
            var settable: DarwinBoolean = false

            return AudioObjectHasProperty(id, &addr)
                && AudioObjectIsPropertySettable(id, &addr, &settable) == noErr
                && settable.boolValue
        }

        if isSettable(kAudioObjectPropertyElementMain) {
            return [kAudioObjectPropertyElementMain]
        }

        let channels = channelCount(id, scope: kAudioObjectPropertyScopeInput)

        return channels == 0 ? [] : (1...channels).filter(isSettable)
    }

    // Read only: the output tells which headset is in use, and is never set.
    static var defaultOutputID: AudioDeviceID {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &id)

        return id
    }

    static func defaultOutput() -> Output? {
        output(defaultOutputID)
    }

    static func output(_ id: AudioDeviceID) -> Output? {
        guard let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else {
            return nil
        }

        let transport = transportType(id)

        // The built-in output is either the speakers or whatever is in the
        // headphone jack, and only the data source tells them apart.
        let isInternalSpeaker = transport == kAudioDeviceTransportTypeBuiltIn
            && outputDataSource(id) != headphonesDataSource

        return Output(uid: uid,
                      name: stringProperty(id, kAudioObjectPropertyName) ?? uid,
                      transport: Transport(coreAudio: transport),
                      modelUID: stringProperty(id, kAudioDevicePropertyModelUID) ?? "",
                      relatedUIDs: relatedUIDs(id),
                      isInternalSpeaker: isInternalSpeaker)
    }

    // 'hdpn'
    private static let headphonesDataSource: UInt32 = 0x6864_706E

    private static func outputDataSource(_ id: AudioDeviceID) -> UInt32? {
        var addr = address(kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)

        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else {
            return nil
        }

        return value
    }

    // CoreAudio answers with object IDs, which do not survive a reconnect.
    private static func relatedUIDs(_ id: AudioDeviceID) -> [String] {
        var addr = address(kAudioDevicePropertyRelatedDevices)
        var size: UInt32 = 0

        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }

        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)

        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }

        return ids.compactMap { stringProperty($0, kAudioDevicePropertyDeviceUID) }
    }

    private static func transportType(_ id: AudioDeviceID) -> UInt32 {
        var addr = address(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)

        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else {
            return 0
        }

        return value
    }

    private static func channelCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> UInt32 {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0

        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                     alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }

        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, buffer) == noErr else {
            return 0
        }

        let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))

        return list.reduce(0) { $0 + $1.mNumberChannels }
    }

    static func addSystemListener(_ selector: AudioObjectPropertySelector,
                                  handler: @escaping () -> Void) {
        var addr = address(selector)
        AudioObjectAddPropertyListenerBlock(systemObject, &addr, DispatchQueue.main) { _, _ in
            handler()
        }
    }
}
