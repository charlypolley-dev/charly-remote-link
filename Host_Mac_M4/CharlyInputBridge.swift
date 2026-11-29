import Cocoa
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// CharlyInputBridge — Ultra-fast Native macOS CoreGraphics Bridge for CharlyRemoteLink
// Supports: Mouse Move, Click (Left/Right/Double), Drag, Scroll, Key Press, Shortcut, Screen Capture, Wake Display

func wakeDisplay() {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
    task.arguments = ["-u", "-t", "5"]
    try? task.run()
}

func mainDisplayBounds() -> CGRect {
    return CGDisplayBounds(CGMainDisplayID())
}

func moveMouse(normX: Double, normY: Double) {
    let bounds = mainDisplayBounds()
    let x = bounds.origin.x + CGFloat(max(0.0, min(1.0, normX))) * bounds.width
    let y = bounds.origin.y + CGFloat(max(0.0, min(1.0, normY))) * bounds.height
    let pt = CGPoint(x: x, y: y)
    if let moveEvent = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
        moveEvent.post(tap: .cghidEventTap)
    }
}

func clickMouse(normX: Double, normY: Double, button: String, doubleClick: Bool) {
    let bounds = mainDisplayBounds()
    let x = bounds.origin.x + CGFloat(max(0.0, min(1.0, normX))) * bounds.width
    let y = bounds.origin.y + CGFloat(max(0.0, min(1.0, normY))) * bounds.height
    let pt = CGPoint(x: x, y: y)

    let isRight = (button == "right")
    let downType: CGEventType = isRight ? .rightMouseDown : .leftMouseDown
    let upType: CGEventType = isRight ? .rightMouseUp : .leftMouseUp
    let mouseBtn: CGMouseButton = isRight ? .right : .left

    if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mousemanrenaCursorPosition: pt, mouseButton: .left) {
        move.post(tap: .cghidEventTap)
    }

    let clicks = doubleClick ? 2 : 1
    for i in 1...clicks {
        if let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: pt, mouseButton: mouseBtn),
           let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: pt, mouseButton: mouseBtn) {
            down.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            down.post(tap: .cghidEventTap)
            usleep(12000)
            up.post(tap: .cghidEventTap)
            if doubleClick && i == 1 {
                usleep(25000)
            }
        }
    }
}

func dragMouse(startX: Double, startY: Double, endX: Double, endY: Double) {
    let bounds = mainDisplayBounds()
    let p1 = CGPoint(
        x: bounds.origin.x + CGFloat(max(0.0, min(1.0, startX))) * bounds.width,
        y: bounds.origin.y + CGFloat(max(0.0, min(1.0, startY))) * bounds.height
    )
    let p2 = CGPoint(
        x: bounds.origin.x + CGFloat(max(0.0, min(1.0, endX))) * bounds.width,
        y: bounds.origin.y + CGFloat(max(0.0, min(1.0, endY))) * bounds.height
    )
    if let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p1, mouseButton: .left) {
        down.post(tap: .cghidEventTap)
        usleep(15000)
    }
    let steps = 8
    for s in 1...steps {
        let t = CGFloat(s) / CGFloat(steps)
        let cur = CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t)
        if let drag = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: cur, mouseButton: .left) {
            drag.post(tap: .cghidEventTap)
            usleep(8000)
        }
    }
    if let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p2, mouseButton: .left) {
        up.post(tap: .cghidEventTap)
    }
}

func scrollMouse(deltaX: Int32, deltaY: Int32) {
    if let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: deltaY, wheel2: deltaX, wheel3: 0) {
        scroll.post(tap: .cghidEventTap)
    }
}

func keyCodeForName(_ name: String) -> CGKeyCode? {
    let map: [String: CGKeyCode] = [
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
        "escape": 53, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126,
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31,
        "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97
    ]
    return map[name.lowercased()]
}

func sendKey(name: String, cmd: Bool, shift: Bool, alt: Bool, ctrl: Bool) {
    guard let code = keyCodeForName(name) else { return }
    var flags: CGEventFlags = []
    if cmd { flags.insert(.maskCommand) }
    if shift { flags.insert(.maskShift) }
    if alt { flags.insert(.maskAlternate) }
    if ctrl { flags.insert(.maskControl) }

    if let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
       let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(12000)
        up.post(tap: .cghidEventTap)
    }
}

func typeUnicodeText(_ text: String) {
    for scalar in text.utf16 {
        var char = scalar
        if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
           let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
            down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &char)
            up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &char)
            down.post(tap: .cghidEventTap)
            usleep(6000)
            up.post(tap: .cghidEventTap)
        }
    }
}

let args = CommandLine.arguments
if args.count < 2 {
    print("Usage: CharlyInputBridge <command> [args...]")
    exit(0)
}

let cmd = args[1]
switch cmd {
case "wake":
    wakeDisplay()
    print("OK:WAKE")
case "info":
    let b = mainDisplayBounds()
    print("{\"width\":\(Int(b.width)),\"height\":\(Int(b.height))}")
case "move":
    if args.count >= 4, let x = Double(args[2]), let y = Double(args[3]) {
        moveMouse(normX: x, normY: y)
    }
case "click":
    if args.count >= 4, let x = Double(args[2]), let y = Double(args[3]) {
        let btn = args.count >= 5 ? args[4] : "left"
        let dbl = args.count >= 6 ? (args[5] == "1" || args[5] == "true") : false
        clickMouse(normX: x, normY: y, button: btn, doubleClick: dbl)
    }
case "drag":
    if args.count >= 6,
       let x1 = Double(args[2]), let y1 = Double(args[3]),
       let x2 = Double(args[4]), let y2 = Double(args[5]) {
        dragMouse(startX: x1, startY: y1, endX: x2, endY: y2)
    }
case "scroll":
    if args.count >= 4, let dx = Int32(args[2]), let dy = Int32(args[3]) {
        scrollMouse(deltaX: dx, deltaY: dy)
    }
case "key":
    if args.count >= 3 {
        let keyName = args[2]
        let mods = args.count >= 4 ? args[3].lowercased() : ""
        sendKey(
            name: keyName,
            cmd: mods.contains("cmd"),
            shift: mods.contains("shift"),
            alt: mods.contains("alt"),
            ctrl: mods.contains("ctrl")
        )
    }
case "text":
    if args.count >= 3 {
        let txt = args[2...].joined(separator: " ")
        typeUnicodeText(txt)
    }
default:
    break
}
