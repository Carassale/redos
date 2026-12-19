import AVFoundation
import CoreAudio

/// The microphones of this Mac, and the one an always-on listener should use. A Bluetooth headset's microphone
/// switches it to its call profile for as long as it is open: multipoint headphones then stay with the Mac and
/// the user's other devices lose them. Nothing here changes the system's devices: only RedOS's own engine.
public enum Microphones {
    public enum Transport: Equatable, Sendable {
        case builtIn
        /// Bluetooth headsets and an iPhone used as a wireless microphone.
        case wireless
        /// Virtual devices (meeting apps, aggregate devices).
        case virtual
        case wired
    }

    public struct Input: Equatable, Sendable {
        public let id: AudioDeviceID
        public let transport: Transport
        public let isDefault: Bool

        public init(id: AudioDeviceID, transport: Transport, isDefault: Bool) {
            self.id = id
            self.transport = transport
            self.isDefault = isDefault
        }
    }

    /// The built-in microphone, else the default one or another wired one; never a wireless one, so nil means
    /// that listening waits until there is one.
    public static func forAlwaysOn(_ inputs: [Input]) -> AudioDeviceID? {
        if let builtIn = inputs.first(where: { $0.transport == .builtIn }) { return builtIn.id }
        if let chosen = inputs.first(where: { $0.isDefault && $0.transport != .wireless }) { return chosen.id }
        return inputs.first { $0.transport == .wired }?.id
    }

    public static func transport(of type: UInt32) -> Transport {
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
             kAudioDeviceTransportTypeContinuityCaptureWireless, kAudioDeviceTransportTypeAirPlay: .wireless
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
             kAudioDeviceTransportTypeAutoAggregate, kAudioDeviceTransportTypeUnknown: .virtual
        default: .wired
        }
    }

    /// The input devices CoreAudio knows now.
    public static func current() -> [Input] {
        let defaultInput: AudioDeviceID? = value(of: kAudioHardwarePropertyDefaultInputDevice)
        return devices().compactMap { id in
            guard hasInput(id), let type: UInt32 = value(of: kAudioDevicePropertyTransportType, on: id) else {
                return nil
            }
            return Input(id: id, transport: transport(of: type), isDefault: id == defaultInput)
        }
    }

    /// Makes `engine` record from `device` instead of the system's default input.
    public static func use(_ device: AudioDeviceID, on engine: AVAudioEngine) throws {
        guard let unit = engine.inputNode.audioUnit else { throw VoiceError.microphoneUnavailable }
        var device = device
        let status = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else { throw VoiceError.microphoneUnavailable }
    }

    /// Calls `onChange` on the main queue when a microphone is added or removed or the default one changes,
    /// until the result is stopped or released.
    public static func watch(_ onChange: @escaping @Sendable () -> Void) -> Watch {
        Watch(onChange)
    }

    public final class Watch {
        private let block: AudioObjectPropertyListenerBlock
        private var addresses: [AudioObjectPropertyAddress]

        init(_ onChange: @escaping @Sendable () -> Void) {
            block = { _, _ in onChange() }
            addresses = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].map(address)
            for var address in addresses {
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
            }
        }

        public func stop() {
            for var address in addresses {
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
            }
            addresses = []
        }

        deinit { stop() }
    }

    fileprivate static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func devices() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func value<Value>(
        of selector: AudioObjectPropertySelector, on object: AudioObjectID = AudioObjectID(kAudioObjectSystemObject)
    ) -> Value? where Value: FixedWidthInteger {
        var address = address(selector)
        var value: Value = 0
        var size = UInt32(MemoryLayout<Value>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
