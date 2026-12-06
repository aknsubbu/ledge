import Carbon

@MainActor
final class HotKeyController {
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var spec: HotKeySpec?
    private let toggle: () -> Void

    init(toggle: @escaping () -> Void) {
        self.toggle = toggle
    }

    func update(_ value: String) {
        let next = HotKeySpec.parse(value) ?? .fallback
        guard next != spec else { return }
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard result == noErr, id.signature == 0x4c454447, id.id == 1, let context else {
                    return OSStatus(eventNotHandledErr)
                }
                MainActor.assumeIsolated {
                    Unmanaged<HotKeyController>.fromOpaque(context).takeUnretainedValue().toggle()
                }
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard result == noErr else { return }
        }
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        spec = nil
        if RegisterEventHotKey(next.keyCode, next.carbonModifiers, EventHotKeyID(signature: 0x4c454447, id: 1),
                               GetApplicationEventTarget(), 0, &registration) == noErr {
            spec = next
        }
    }

    func stop() {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
        registration = nil
        handler = nil
        spec = nil
    }
}
