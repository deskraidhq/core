import AppKit
import Foundation

public enum KeyLabel {
    public nonisolated static func name(for event: NSEvent) -> String? {
        if event.type == .flagsChanged {
            let modifier: (String, NSEvent.ModifierFlags)
            switch event.keyCode {
            // Caps Lock toggles its flag on each press, including when switching off.
            case 57: return "Caps Lock"
            case 63: return event.modifierFlags.contains(.function) ? "Fn" : nil
            case 59, 62: modifier = ("Control", .control)
            case 58, 61: modifier = ("Option", .option)
            case 55, 54: modifier = ("Command", .command)
            case 56, 60: modifier = ("Shift", .shift)
            default: return nil
            }
            let sides: (UInt, UInt)
            switch modifier.0 {
            case "Control": sides = (0x1, 0x2000)
            case "Option": sides = (0x20, 0x40)
            case "Command": sides = (0x8, 0x10)
            default: sides = (0x2, 0x4)
            }
            let flags = event.modifierFlags.rawValue
            if flags & (sides.0 | sides.1) != 0 {
                let right = [62, 61, 54, 60].contains(event.keyCode)
                return flags & (right ? sides.1 : sides.0) != 0 ? modifier.0 : nil
            }
            return event.modifierFlags.contains(modifier.1) ? modifier.0 : nil
        }
        guard event.type == .keyDown else { return nil }
        switch event.keyCode {
        case 36, 76: return "Return"
        case 49: return "Space"
        case 48: return "Tab"
        case 51: return "Delete"
        case 53: return "Esc"
        case 117: return "Del →"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 115: return "Home"
        case 119: return "End"
        case 116: return "Page ↑"
        case 121: return "Page ↓"
        default: break
        }
        guard let characters = event.charactersIgnoringModifiers else { return nil }
        // Nearly every stroke is one ASCII character: skip grapheme counting,
        // character sets and Unicode normalisation for it.
        let scalars = characters.unicodeScalars
        if let scalar = scalars.first, scalar.isASCII, scalars.index(after: scalars.startIndex) == scalars.endIndex {
            guard (0x20...0x7E).contains(scalar.value) else { return nil }
            return (0x61...0x7A).contains(scalar.value)
                ? String(UnicodeScalar(UInt8(scalar.value - 0x20))) : String(scalar)
        }
        guard characters.count == 1 else { return nil }
        if let value = characters.unicodeScalars.first?.value, (0xF704...0xF726).contains(value) {
            return "F\(value - 0xF704 + 1)"
        }
        guard characters.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .privateUse
        }) else { return nil }
        return characters.precomposedStringWithCanonicalMapping.uppercased()
    }
}
