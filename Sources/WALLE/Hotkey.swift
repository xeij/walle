import Carbon.HIToolbox
import AppKit

/// One global hotkey, with both key down and key up, so it can be tapped or held.
/// Carbon hotkeys need no Accessibility permission.
final class Hotkey {
    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    static func modifierMask(_ names: [String]) -> UInt32 {
        var mask: UInt32 = 0
        for name in names {
            switch name.lowercased() {
            case "control", "ctrl": mask |= UInt32(controlKey)
            case "option", "alt", "opt": mask |= UInt32(optionKey)
            case "command", "cmd": mask |= UInt32(cmdKey)
            case "shift": mask |= UInt32(shiftKey)
            default: break
            }
        }
        return mask
    }

    static func label(keyCode: Int, modifiers: [String]) -> String {
        let keys: [Int: String] = [49: "SPACE", 36: "RETURN", 38: "J", 40: "K", 50: "`", 53: "ESC"]
        let mods = modifiers.map { name -> String in
            switch name.lowercased() {
            case "control", "ctrl": return "CTRL"
            case "option", "alt", "opt": return "OPT"
            case "command", "cmd": return "CMD"
            default: return name.uppercased()
            }
        }
        return (mods + [keys[keyCode] ?? "KEY \(keyCode)"]).joined(separator: "+")
    }

    @discardableResult
    func register(keyCode: Int, modifiers: [String]) -> Bool {
        var spec = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                    EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let this = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return noErr }
            let hotkey = Unmanaged<Hotkey>.fromOpaque(userData).takeUnretainedValue()
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { down ? hotkey.onDown() : hotkey.onUp() }
            return noErr
        }, 2, &spec, this, &handler)
        let id = EventHotKeyID(signature: OSType(0x57414C4C), id: 1)  // 'WALL'
        let status = RegisterEventHotKey(UInt32(keyCode), Hotkey.modifierMask(modifiers), id,
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr { log("hotkey could not be registered (\(status)); another app may own it") }
        return status == noErr
    }
}
