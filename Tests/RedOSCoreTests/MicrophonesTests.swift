import CoreAudio
import Testing
import RedOSVoice

/// "Hey Red" listens all the time: never through Bluetooth headphones, which would stay in their call profile
/// and be taken from the user's other devices.
@Suite struct MicrophonesTests {
    private func input(_ id: AudioDeviceID, _ transport: Microphones.Transport, default isDefault: Bool = false)
        -> Microphones.Input {
        Microphones.Input(id: id, transport: transport, isDefault: isDefault)
    }

    @Test func theBuiltInMicrophoneWinsOverHeadphonesThatAreTheDefault() {
        let inputs = [input(1, .wireless, default: true), input(2, .builtIn), input(3, .virtual)]
        #expect(Microphones.forAlwaysOn(inputs) == 2)
    }

    @Test func withoutABuiltInOneTheChosenWiredOneIsUsed() {
        #expect(Microphones.forAlwaysOn([input(1, .wireless), input(4, .wired, default: true)]) == 4)
        #expect(Microphones.forAlwaysOn([input(1, .wireless, default: true), input(4, .wired)]) == 4)
    }

    @Test func onlyHeadphonesMeansWaiting() {
        #expect(Microphones.forAlwaysOn([input(1, .wireless, default: true)]) == nil)
        #expect(Microphones.forAlwaysOn([input(1, .wireless, default: true), input(3, .virtual)]) == nil)
        #expect(Microphones.forAlwaysOn([]) == nil)
    }

    @Test func bluetoothAndIPhoneMicrophonesAreWireless() {
        for type in [
            kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
            kAudioDeviceTransportTypeContinuityCaptureWireless,
        ] {
            #expect(Microphones.transport(of: type) == .wireless)
        }
        #expect(Microphones.transport(of: kAudioDeviceTransportTypeBuiltIn) == .builtIn)
        #expect(Microphones.transport(of: kAudioDeviceTransportTypeUSB) == .wired)
        #expect(Microphones.transport(of: kAudioDeviceTransportTypeVirtual) == .virtual)
    }

    @Test func thisMacListsItsMicrophones() {
        // On a CI runner there may be none; here it only must not crash, and has no wireless default it picks.
        let inputs = Microphones.current()
        if let chosen = Microphones.forAlwaysOn(inputs) {
            #expect(inputs.first { $0.id == chosen }?.transport != .wireless)
        }
    }
}
