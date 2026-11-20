import Foundation
import HuanxianCore

#if canImport(AppKit) && canImport(Carbon)
import Carbon

final class HotkeyCenter {
    var onFire: () -> Void = {}
    private(set) var lastError: String?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func setEnabled(_ enabled: Bool) {
        unregister()
        guard enabled else {
            lastError = nil
            return
        }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { center.onFire() }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handler
        )
        if status != noErr {
            lastError = "全局快捷键监听没有装上（\(status)）"
            return
        }
        let hotKeyID = EventHotKeyID(signature: OSType(0x4858_4E31), id: 1)
        let modifiers = UInt32(cmdKey | optionKey | controlKey)
        let registered = RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        if registered != noErr {
            lastError = "未能注册 \(HotkeySpec.display)（\(registered)）。可能已被别的软件占用。"
        } else {
            lastError = nil
        }
    }

    private func unregister() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }
}

#elseif canImport(AppKit)

final class HotkeyCenter {
    var onFire: () -> Void = {}
    private(set) var lastError: String? = "当前系统没有 Carbon 热键"
    func setEnabled(_ enabled: Bool) {}
}

#endif
