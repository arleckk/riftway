import Foundation

/// The kind of controller, for its button names and for what Riftway can do
/// with it (PRD-08).
public enum ControllerFamily: String, Codable, CaseIterable, Sendable {
    case playStation4, playStation5, xbox, switchPro, joyCon, generic

    /// From what GameController reports (`productCategory`, "DualShock 4",
    /// "DualSense", "Xbox One"…) or, for HID devices, the USB vendor and product.
    public init(productCategory: String? = nil, vendorID: Int? = nil, productID: Int? = nil) {
        let category = (productCategory ?? "").lowercased()
        if category.contains("dualsense") { self = .playStation5; return }
        if category.contains("dualshock") { self = .playStation4; return }
        if category.contains("xbox") { self = .xbox; return }
        if category.contains("joy-con") || category.contains("joycon") { self = .joyCon; return }
        if category.contains("switch") || category.contains("nintendo") { self = .switchPro; return }
        switch (vendorID, productID) {
        case (0x054c?, let product?) where [0x0ce6, 0x0df2].contains(product): self = .playStation5
        case (0x054c?, let product?) where [0x05c4, 0x09cc, 0x0ba0].contains(product): self = .playStation4
        case (0x045e?, _): self = .xbox
        case (0x057e?, let product?) where [0x2006, 0x2007].contains(product): self = .joyCon
        case (0x057e?, _): self = .switchPro
        default: self = .generic
        }
    }

    public var displayName: String {
        switch self {
        case .playStation4: "DualShock 4"
        case .playStation5: "DualSense"
        case .xbox: tr("Xbox Controller")
        case .switchPro: "Nintendo Switch Pro"
        case .joyCon: "Joy-Con"
        case .generic: tr("Generic controller")
        }
    }

    public var hasTouchpad: Bool { self == .playStation4 || self == .playStation5 }

    /// The button's name on this controller. Buttons are by position (Xbox
    /// names): on Nintendo controllers the bottom button is B and the right
    /// one A.
    public func label(_ button: ControllerButton) -> String {
        let ps = self == .playStation4 || self == .playStation5
        let nintendo = self == .switchPro || self == .joyCon
        switch button {
        case .a: return ps ? "✕" : nintendo ? "B" : "A"
        case .b: return ps ? "○" : nintendo ? "A" : "B"
        case .x: return ps ? "□" : nintendo ? "Y" : "X"
        case .y: return ps ? "△" : nintendo ? "X" : "Y"
        case .dpadUp: return tr("D-pad ↑")
        case .dpadDown: return tr("D-pad ↓")
        case .dpadLeft: return tr("D-pad ←")
        case .dpadRight: return tr("D-pad →")
        case .l1: return ps ? "L1" : nintendo ? "L" : "LB"
        case .r1: return ps ? "R1" : nintendo ? "R" : "RB"
        case .l2: return ps ? "L2" : nintendo ? "ZL" : "LT"
        case .r2: return ps ? "R2" : nintendo ? "ZR" : "RT"
        case .l3: return ps ? "L3" : tr("Left stick click")
        case .r3: return ps ? "R3" : tr("Right stick click")
        case .start: return self == .playStation4 ? "Options" : self == .playStation5 ? "Options" : nintendo ? "+" : tr("Menu")
        case .select: return self == .playStation4 ? "Share" : self == .playStation5 ? "Create" : nintendo ? "−" : tr("View")
        case .leftStickUp: return tr("Left stick ↑")
        case .leftStickDown: return tr("Left stick ↓")
        case .leftStickLeft: return tr("Left stick ←")
        case .leftStickRight: return tr("Left stick →")
        case .rightStickUp: return tr("Right stick ↑")
        case .rightStickDown: return tr("Right stick ↓")
        case .rightStickLeft: return tr("Right stick ←")
        case .rightStickRight: return tr("Right stick →")
        case .touchpadLeft: return tr("Left touchpad")
        case .touchpadRight: return tr("Right touchpad")
        }
    }

    /// Buttons this controller has, for the editor.
    public var buttons: [ControllerButton] {
        ControllerButton.allCases.filter { hasTouchpad || ($0 != .touchpadLeft && $0 != .touchpadRight) }
    }
}

extension KeyCodes {
    /// The canonical name of a Mac key code (`0x31` → `SPACE`), for a key the
    /// player presses to assign it.
    public static func name(for code: UInt16) -> String? {
        let aliases: Set<String> = ["ENTER", "ESC", "MINUS", "SHIFT", "CONTROL", "CTRL", "ALT", "GRAVE", "UP", "DOWN", "LEFT", "RIGHT"]
        return table.filter { $0.value == code && !aliases.contains($0.key) }.map(\.key).sorted().first
    }

    /// How a key name reads in the app.
    public static func displayName(_ name: String) -> String {
        switch name.uppercased() {
        case "SPACE": tr("Space")
        case "ESCAPE": "Esc"
        case "RETURN": "Enter"
        case "TAB": "Tab"
        case "BACKSPACE": tr("Delete")
        case "BACK_TICK": "`"
        case "DASH": "-"
        case "EQUALS": "="
        case "LEFT_BRACKET": "["
        case "RIGHT_BRACKET": "]"
        case "BACKSLASH": "\\"
        case "SEMICOLON": ";"
        case "SINGLE_QUOTE": "'"
        case "COMMA": ","
        case "PERIOD": "."
        case "FORWARD_SLASH": "/"
        case "LEFT_SHIFT": tr("Left Shift")
        case "RIGHT_SHIFT": tr("Right Shift")
        case "LEFT_CONTROL": tr("Left Ctrl")
        case "RIGHT_CONTROL": tr("Right Ctrl")
        case "LEFT_ALT": tr("Left Alt")
        case "RIGHT_ALT": tr("Right Alt")
        case "UP_ARROW": "↑"
        case "DOWN_ARROW": "↓"
        case "LEFT_ARROW": "←"
        case "RIGHT_ARROW": "→"
        case "PAGE_UP": tr("Page Up")
        case "PAGE_DOWN": tr("Page Down")
        case "CAPSLOCK": tr("Caps Lock")
        case let other where other.hasPrefix("KEYPAD_"): "Num " + displayName(String(other.dropFirst(7)))
        case let other: other.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
