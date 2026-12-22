import Carbon.HIToolbox

/// Registers Control-Option-1 to 9 system-wide. Carbon hot keys need no Accessibility permission.
@MainActor
final class HotKeys {
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let action: (Int) -> Void

    private static let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                 kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    /// `action` gets the setup index, counted from zero. Keep this object for the app's lifetime.
    init(action: @escaping (Int) -> Void) {
        self.action = action

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            let index = Int(id.id)
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated { keys.action(index) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)

        for (index, key) in Self.digits.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4D4F_4F52), id: UInt32(index)) // "MOOR"
            RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey), id,
                                GetApplicationEventTarget(), 0, &ref)
            if let ref { refs.append(ref) }
        }
    }
}
