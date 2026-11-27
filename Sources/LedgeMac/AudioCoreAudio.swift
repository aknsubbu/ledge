import CoreAudio
import Foundation
import LedgeCore

/// Real CoreAudio adapter. Reads and writes the default output/input devices only; never needs a Microphone grant
/// for property access (to be confirmed in S4). Property listeners feed `changes`.
public final class CoreAudioController: AudioControlling, @unchecked Sendable {
    /// `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` ('vmvc'): the volume the system slider shows.
    private static let virtualMainVolume: AudioObjectPropertySelector = 0x766D7663

    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let queue = DispatchQueue(label: "ledge.audio.listeners")
    private let lock = NSLock()
    private var systemBlock: AudioObjectPropertyListenerBlock?
    private var deviceBlock: AudioObjectPropertyListenerBlock?
    private var boundDevices: [AudioObjectID] = []

    public init() {
        (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.rebindDeviceListeners()
            self?.continuation.yield()
        }
        systemBlock = block
        deviceBlock = { [weak self] _, _ in self?.continuation.yield() }
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            var a = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, queue, block)
        }
        rebindDeviceListeners()
    }

    deinit {
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            var a = Self.address(selector)
            if let systemBlock { AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, queue, systemBlock) }
        }
        unbindDeviceListeners()
        continuation.finish()
    }

    // MARK: AudioControlling

    public func outputVolume() throws -> Double? {
        guard let dev = defaultDevice(input: false) else { return nil }
        return Self.getFloat(dev, Self.virtualMainVolume, kAudioDevicePropertyScopeOutput, 0).map(Double.init)
    }

    public func setOutputVolume(_ v: Double) throws {
        guard let dev = defaultDevice(input: false), Self.setFloat(dev, Self.virtualMainVolume, kAudioDevicePropertyScopeOutput, 0, Float(v)) else {
            throw LedgeError(code: .unsupported, message: "Output device has no volume control")
        }
    }

    public func outputMuted() throws -> Bool? {
        guard let dev = defaultDevice(input: false) else { return nil }
        return Self.getUInt32(dev, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, 0).map { $0 != 0 }
    }

    public func setOutputMuted(_ m: Bool) throws {
        guard let dev = defaultDevice(input: false), Self.setUInt32(dev, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, 0, m ? 1 : 0) else {
            throw LedgeError(code: .unsupported, message: "Output device has no mute control")
        }
    }

    public func inputMuteSupport() -> InputMuteSupport {
        guard let dev = defaultDevice(input: true) else { return .none }
        if Self.isSettable(dev, kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, 0) { return .settable }
        return inputVolumeElements(dev).isEmpty ? .none : .volumeOnly
    }

    public func inputMuted() throws -> Bool? {
        guard let dev = defaultDevice(input: true) else { return nil }
        return Self.getUInt32(dev, kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, 0).map { $0 != 0 }
    }

    public func setInputMuted(_ m: Bool) throws {
        guard let dev = defaultDevice(input: true), Self.setUInt32(dev, kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, 0, m ? 1 : 0) else {
            throw LedgeError(code: .unsupported, message: "This microphone cannot be muted")
        }
    }

    public func inputVolume() throws -> Double? {
        guard let dev = defaultDevice(input: true), let e = inputVolumeElements(dev).first else { return nil }
        return Self.getFloat(dev, kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, e).map(Double.init)
    }

    public func setInputVolume(_ v: Double) throws {
        guard let dev = defaultDevice(input: true) else { throw LedgeError(code: .unsupported, message: "No input device") }
        let elements = inputVolumeElements(dev)
        guard !elements.isEmpty else { throw LedgeError(code: .unsupported, message: "This microphone has no volume control") }
        for e in elements where !Self.setFloat(dev, kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, e, Float(v)) {
            throw LedgeError(code: .internal, message: "Could not set the input volume")
        }
    }

    public func outputDevices() throws -> [AudioDevice] {
        var a = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else {
            throw LedgeError(code: .internal, message: "Could not list audio devices")
        }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else {
            throw LedgeError(code: .internal, message: "Could not list audio devices")
        }
        return ids.compactMap { id in
            guard let uid = Self.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return AudioDevice(id: uid, name: Self.string(id, kAudioObjectPropertyName) ?? uid, transport: Self.transport(id),
                               hasOutput: Self.streamCount(id, kAudioDevicePropertyScopeOutput) > 0)
        }
    }

    public func defaultOutputID() throws -> String? {
        defaultDevice(input: false).flatMap { Self.string($0, kAudioDevicePropertyDeviceUID) }
    }

    public func setDefaultOutput(id: String) throws {
        guard var dev = try deviceID(forUID: id) else { throw LedgeError(code: .notFound, message: "Output device not found") }
        var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &dev) == noErr else {
            throw LedgeError(code: .internal, message: "Could not switch the output device")
        }
    }

    // MARK: listeners

    /// Volume/mute listeners live on the current default devices, so they follow the default as it changes.
    private func rebindDeviceListeners() {
        lock.lock(); defer { lock.unlock() }
        unbindLocked()
        guard let deviceBlock else { return }
        let devices = [defaultDevice(input: false), defaultDevice(input: true)].compactMap { $0 }
        for dev in devices {
            for (selector, scope) in [(Self.virtualMainVolume, kAudioDevicePropertyScopeOutput), (kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput),
                                      (kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput), (kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput)] {
                var a = Self.address(selector, scope)
                AudioObjectAddPropertyListenerBlock(dev, &a, queue, deviceBlock)
            }
        }
        boundDevices = devices
    }

    private func unbindDeviceListeners() { lock.lock(); defer { lock.unlock() }; unbindLocked() }

    private func unbindLocked() {
        guard let deviceBlock else { boundDevices = []; return }
        for dev in boundDevices {
            for (selector, scope) in [(Self.virtualMainVolume, kAudioDevicePropertyScopeOutput), (kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput),
                                      (kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput), (kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput)] {
                var a = Self.address(selector, scope)
                AudioObjectRemovePropertyListenerBlock(dev, &a, queue, deviceBlock)
            }
        }
        boundDevices = []
    }

    // MARK: property helpers

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func defaultDevice(input: Bool) -> AudioObjectID? {
        var a = Self.address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        var dev = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr, dev != kAudioObjectUnknown else { return nil }
        return dev
    }

    private func deviceID(forUID uid: String) throws -> AudioObjectID? {
        var a = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { Self.string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    /// Main element if the device has one, else the per-channel elements (1, 2, …) that exist.
    private func inputVolumeElements(_ dev: AudioObjectID) -> [AudioObjectPropertyElement] {
        if Self.isSettable(dev, kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, 0) { return [0] }
        return (1...2).filter { Self.isSettable(dev, kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, AudioObjectPropertyElement($0)) }
            .map { AudioObjectPropertyElement($0) }
    }

    private static func isSettable(_ dev: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                   _ element: AudioObjectPropertyElement) -> Bool {
        var a = address(selector, scope, element)
        guard AudioObjectHasProperty(dev, &a) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(dev, &a, &settable) == noErr && settable.boolValue
    }

    private static func getFloat(_ dev: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                 _ element: AudioObjectPropertyElement) -> Float? {
        var a = address(selector, scope, element)
        guard AudioObjectHasProperty(dev, &a) else { return nil }
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr, v.isFinite else { return nil }
        return v
    }

    private static func setFloat(_ dev: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                 _ element: AudioObjectPropertyElement, _ value: Float) -> Bool {
        guard isSettable(dev, selector, scope, element) else { return false }
        var a = address(selector, scope, element)
        var v = Float32(value)
        return AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    private static func getUInt32(_ dev: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                  _ element: AudioObjectPropertyElement) -> UInt32? {
        var a = address(selector, scope, element)
        guard AudioObjectHasProperty(dev, &a) else { return nil }
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func setUInt32(_ dev: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                  _ element: AudioObjectPropertyElement, _ value: UInt32) -> Bool {
        guard isSettable(dev, selector, scope, element) else { return false }
        var a = address(selector, scope, element)
        var v = value
        return AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr
    }

    private static func string(_ dev: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func streamCount(_ dev: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &a, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    private static func transport(_ dev: AudioObjectID) -> AudioTransport {
        guard let t = getUInt32(dev, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain) else { return .unknown }
        switch t {
        case kAudioDeviceTransportTypeBuiltIn: return .builtIn
        case kAudioDeviceTransportTypeUSB: return .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeAirPlay: return .airplay
        case kAudioDeviceTransportTypeDisplayPort: return .displayPort
        case kAudioDeviceTransportTypeHDMI: return .hdmi
        case kAudioDeviceTransportTypeAggregate: return .aggregate
        case kAudioDeviceTransportTypeVirtual: return .virtual
        default: return .unknown
        }
    }
}
