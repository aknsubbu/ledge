import Foundation
import LedgeCore
import LedgeProto

public enum AudioTransport: Sendable { case builtIn, usb, bluetooth, airplay, displayPort, hdmi, aggregate, virtual, unknown }

public struct AudioDevice: Sendable, Equatable {
    public var id: String   // device UID
    public var name: String
    public var transport: AudioTransport
    public var hasOutput: Bool
    public init(id: String, name: String, transport: AudioTransport, hasOutput: Bool) {
        self.id = id; self.name = name; self.transport = transport; self.hasOutput = hasOutput
    }
}

public enum InputMuteSupport: Sendable { case settable, volumeOnly, none }

public protocol AudioControlling: Sendable {
    func outputVolume() throws -> Double?            // VirtualMainVolume; nil = device has no software volume
    func setOutputVolume(_ v: Double) throws
    func outputMuted() throws -> Bool?
    func setOutputMuted(_ m: Bool) throws
    func inputMuteSupport() -> InputMuteSupport
    func inputMuted() throws -> Bool?
    func setInputMuted(_ m: Bool) throws             // native mute only
    func inputVolume() throws -> Double?
    func setInputVolume(_ v: Double) throws
    func outputDevices() throws -> [AudioDevice]
    func defaultOutputID() throws -> String?
    func setDefaultOutput(id: String) throws
    var changes: AsyncStream<Void> { get }
}

/// Stub (RED step): replaced in the implementation step.
public final class AudioService: LedgeService {
    public let name = "audio"
    public init() {}
    public init(audio: AudioControlling, clock: LedgeClock) {}
    public func start(hub: Hub) async {}
    public func stop() async {}
    public func handle(action: String, params: Data) async throws -> Data? { nil }
}
