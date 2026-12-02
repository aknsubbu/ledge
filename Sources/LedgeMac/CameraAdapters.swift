import CoreMediaIO
import Foundation

public protocol CameraMonitoring: Sendable {
    func deviceIDs() -> [UInt32]
    func isRunningSomewhere(_ id: UInt32) -> Bool
    var changes: AsyncStream<Void> { get }
}

/// Read-only CoreMediaIO camera monitor (`kCMIOHardwarePropertyDevices` + per-device
/// `kCMIODevicePropertyDeviceIsRunningSomewhere`). Never calls any `AVCaptureDevice` authorization API.
public final class CoreMediaIOCameraMonitor: CameraMonitoring, @unchecked Sendable {
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let queue = DispatchQueue(label: "ledge.camera.listeners")
    private let lock = NSLock()
    private var devicesBlock: CMIOObjectPropertyListenerBlock?
    private var runningBlock: CMIOObjectPropertyListenerBlock?
    private var boundDevices: [CMIODeviceID] = []

    public init() {
        (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let sysBlock: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.rebindDeviceListeners()
            self?.continuation.yield()
        }
        let devBlock: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.continuation.yield()
        }
        self.devicesBlock = sysBlock
        self.runningBlock = devBlock

        var addr = Self.address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &addr, queue, sysBlock)
        rebindDeviceListeners()
    }

    deinit {
        if let devicesBlock {
            var addr = Self.address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
            CMIOObjectRemovePropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &addr, queue, devicesBlock)
        }
        unbindDeviceListeners()
        continuation.finish()
    }

    public func deviceIDs() -> [UInt32] {
        var addr = Self.address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var ids = [CMIODeviceID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, dataSize, &used, &ids) == noErr else {
            return []
        }
        let actualCount = Int(used) / MemoryLayout<CMIODeviceID>.size
        return Array(ids.prefix(actualCount))
    }

    public func isRunningSomewhere(_ id: UInt32) -> Bool {
        var addr = Self.address(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        var value: UInt32 = 0
        var used: UInt32 = 0
        let status = CMIOObjectGetPropertyData(
            CMIOObjectID(id),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &used,
            &value
        )
        return status == noErr && value != 0
    }

    private func rebindDeviceListeners() {
        unbindDeviceListeners()
        guard let runningBlock else { return }
        let current = deviceIDs()
        var addr = Self.address(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        for id in current {
            CMIOObjectAddPropertyListenerBlock(CMIOObjectID(id), &addr, queue, runningBlock)
        }
        lock.withLock { boundDevices = current }
    }

    private func unbindDeviceListeners() {
        guard let runningBlock else { return }
        let old = lock.withLock { () -> [CMIODeviceID] in
            let list = boundDevices
            boundDevices = []
            return list
        }
        var addr = Self.address(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        for id in old {
            CMIOObjectRemovePropertyListenerBlock(CMIOObjectID(id), &addr, queue, runningBlock)
        }
    }

    private static func address(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: selector,
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
    }
}
