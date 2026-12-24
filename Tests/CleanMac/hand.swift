import AppKit
import ApplicationServices

// Uses a running app from the outside, by the names VoiceOver reads:
//
//   hand <bundle identifier> click <name>        a real click in the middle of the control, with the pointer
//   hand <bundle identifier> press <name>        the same as VoiceOver does it
//   hand <bundle identifier> icon                a click on its icon in the menu bar
//   hand <bundle identifier> set <name> <value>  moves a slider
//   hand <bundle identifier> has <text>          is this anywhere to be read?
//   hand <bundle identifier> letgo               are Command, Control, Option and Shift up?
//   hand <bundle identifier> tree                everything there is
//
// A name may be only the beginning of a name, with a star at its end.

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2, let app = NSRunningApplication.runningApplications(withBundleIdentifier: arguments[0]).first else {
    print("hand <bundle identifier of a running app> click, press, icon, set, has or tree")
    exit(2)
}
let (action, wanted) = (arguments[1], arguments.count > 2 ? arguments[2] : "")

func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
}

struct Part {
    let element: AXUIElement
    let depth: Int
    let role: String
    /// What it is called, and what is in it. A search field with "Tone" in it is not called Tone.
    let names: [String]
    let contents: String
    var texts: [String] { names + (contents.isEmpty ? [] : [contents]) }

    init(_ element: AXUIElement, depth: Int) {
        self.element = element
        self.depth = depth
        role = value(element, kAXRoleAttribute) as? String ?? "?"
        names = [kAXDescriptionAttribute, kAXTitleAttribute, kAXPlaceholderValueAttribute].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty }
        contents = value(element, kAXValueAttribute).map { "\($0)" } ?? ""
    }

    func isCalled(_ name: String) -> Bool { names.contains { name.hasSuffix("*") ? $0.hasPrefix(name.dropLast()) : $0 == name } }

    var frame: CGRect {
        var (origin, size) = (CGPoint.zero, CGSize.zero)
        if let raw = value(element, kAXPositionAttribute) { AXValueGetValue(raw as! AXValue, .cgPoint, &origin) }
        if let raw = value(element, kAXSizeAttribute) { AXValueGetValue(raw as! AXValue, .cgSize, &size) }
        return CGRect(origin: origin, size: size)
    }
}

/// All windows, and the icon in the menu bar.
func parts() -> [Part] {
    var found: [Part] = []
    func visit(_ element: AXUIElement, _ depth: Int) {
        found.append(Part(element, depth: depth))
        if depth < 24 { for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, depth + 1) } }
    }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    for window in value(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] { visit(window, 0) }
    if let bar = value(root, "AXExtrasMenuBar") { visit(bar as! AXUIElement, 0) }
    return found
}

func click(at point: CGPoint) {
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.08)
    }
}

func tell(_ all: [Part]) { for part in all { print(String(repeating: "  ", count: part.depth) + part.role, part.texts.joined(separator: " | ")) } }

if action == "letgo" {
    let held = CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
    exit(held.isEmpty ? 0 : 1)
}

let clickable = [kAXButtonRole, kAXMenuBarItemRole, kAXMenuItemRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXSliderRole, kAXTextFieldRole]
var all: [Part] = []
// SwiftUI names its elements only after somebody has asked for them, so the first answer may be empty.
for _ in 0..<6 {
    all = parts()
    switch action {
    case "tree" where all.count > 4:
        tell(all)
        exit(0)
    case "has" where all.contains { $0.texts.contains { $0.contains(wanted) } }:
        exit(0)
    case "icon":
        guard let part = all.first(where: { $0.role == kAXMenuBarItemRole }) else { break }
        click(at: CGPoint(x: part.frame.midX, y: part.frame.midY))
        exit(0)
    case "click", "press", "set":
        guard let part = all.first(where: { clickable.contains($0.role) && $0.isCalled(wanted) }) else { break }
        switch action {
        case "click": click(at: CGPoint(x: part.frame.midX, y: part.frame.midY))
        case "press": AXUIElementPerformAction(part.element, kAXPressAction as CFString)
        default: AXUIElementSetAttributeValue(part.element, kAXValueAttribute as CFString, NSNumber(value: Double(arguments[3]) ?? 0))
        }
        exit(0)
    default: break
    }
    Thread.sleep(forTimeInterval: 0.7)
}
print("Not found: \(wanted). There is:")
tell(all)
exit(1)
