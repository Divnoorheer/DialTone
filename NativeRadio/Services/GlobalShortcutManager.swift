import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

@MainActor
final class GlobalShortcutManager: ObservableObject {
    @Published private(set) var binding: ShortcutBinding
    @Published private(set) var isRecording = false
    @Published private(set) var isShortcutRegistered = false
    var onToggle: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var recordingMonitor: Any?
    private let defaults: UserDefaults
    private let registrationOverride: ((ShortcutBinding) -> Bool)?

    init(
        defaults: UserDefaults = .standard,
        registrationOverride: ((ShortcutBinding) -> Bool)? = nil
    ) {
        self.defaults = defaults
        self.registrationOverride = registrationOverride
        if let data = defaults.data(forKey: ShortcutBinding.userDefaultsKey),
           let saved = try? JSONDecoder().decode(ShortcutBinding.self, from: data) {
            binding = saved
        } else {
            binding = .defaultBinding
        }
    }

    func start() {
        installEventHandlerIfNeeded()
        register(binding: binding)
    }

    func register(binding newBinding: ShortcutBinding) {
        if newBinding == binding, hotKeyRef != nil { return }

        if let registrationOverride {
            guard registrationOverride(newBinding) else { return }
            binding = newBinding
            isShortcutRegistered = true
            persist()
            return
        }

        let hotKeyID = EventHotKeyID(signature: 0x4E524144, id: 1)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            newBinding.keyCode,
            newBinding.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else { return }

        unregisterHotKey()
        hotKeyRef = reference
        binding = newBinding
        isShortcutRegistered = true
        persist()
    }

    func restoreDefault() {
        register(binding: .defaultBinding)
    }

    func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            Task { @MainActor in
                guard self.isRecording else { return }
                if let newBinding = ShortcutBinding(event: event) {
                    self.finishRecording(with: newBinding)
                }
            }
            return nil
        }
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
            self.recordingMonitor = nil
        }
    }

    private func finishRecording(with newBinding: ShortcutBinding) {
        cancelRecording()
        register(binding: newBinding)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(binding) {
            defaults.set(data, forKey: ShortcutBinding.userDefaultsKey)
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let manager = Unmanaged<GlobalShortcutManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.onToggle?()
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }

    func stop() {
        unregisterHotKey()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        cancelRecording()
    }

    private func unregisterHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        isShortcutRegistered = false
    }
}
