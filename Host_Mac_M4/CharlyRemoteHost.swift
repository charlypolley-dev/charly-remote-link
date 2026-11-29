import Cocoa
import CoreGraphics
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import ApplicationServices

// =========================================================================
// ⚡ charly_dev — CharlyRemoteHost.app (Native Apple Silicon M4 Host)
// 100% Native Swift: ScreenCaptureKit (15-30 FPS hardware) + CGEvent Input
// + Embedded Multi-threaded HTTP/1.1 Server on Port 8443
// =========================================================================

let LISTEN_PORT: UInt16 = 8443
let ACCESS_PIN = "2026"
let UI_HTML_PATH = "/Users/charlypolley/Desktop/perso/devperso/En cours /CharlyRemoteLink/Client_Windows_Lycee/CharlyRemoteLink_App.html"
let M4_MAC_ETH = "d0:11:e5:ce:b7:d4"
let M4_MAC_WIFI = "d0:11:e5:ce:98:48"

final class FrameBuffer {
    static let shared = FrameBuffer()
    private let lock = NSLock()
    private var latestJPEG: Data = Data()
    private var screenWidth: Int = 1920
    private var screenHeight: Int = 1080
    private var isCapturing = false

    func update(jpeg: Data, width: Int, height: Int) {
        lock.lock()
        self.latestJPEG = jpeg
        self.screenWidth = width
        self.screenHeight = height
        lock.unlock()
    }

    func getJPEG() -> Data {
        lock.lock()
        let d = latestJPEG
        lock.unlock()
        return d
    }

    func getDimensions() -> (Int, Int) {
        lock.lock()
        let res = (screenWidth, screenHeight)
        lock.unlock()
        return res
    }
}

// MARK: - ScreenCaptureKit Hardware Stream (macOS 14/15/26/27 Apple Silicon)
class NativeScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate {
    static let shared = NativeScreenStreamer()
    private var stream: SCStream?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let videoQueue = DispatchQueue(label: "dev.charly.screencapture", qos: .userInteractive)
    private var lastEncodeTime: CFAbsoluteTime = 0
    var permissionGranted = false

    func start() {
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first else { return }

                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                // Résolution fluide 1600x900 ou 1920x1080 selon le ratio de l'écran M4
                let ratio = Double(display.width) / max(1.0, Double(display.height))
                let targetW = min(display.width, 1600)
                let targetH = Int(Double(targetW) / ratio)
                config.width = targetW
                config.height = targetH
                config.minimumFrameInterval = CMTime(value: 1, timescale: 20) // 20 FPS fluides
                config.showsCursor = true
                config.queueDepth = 3
                config.pixelFormat = kCVPixelFormatType_32BGRA

                let scStream = SCStream(filter: filter, configuration: config, delegate: self)
                try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
                try await scStream.startCapture()
                self.stream = scStream
                self.permissionGranted = true
                print("✅ ScreenCaptureKit démarré sur l'écran M4 (\(targetW)x\(targetH) @ 20 FPS)")
            } catch {
                self.permissionGranted = false
                print("⚠️ ScreenCaptureKit en attente d'autorisation : \(error.localizedDescription)")
                // Réessayer toutes les 3 secondes dès que l'utilisateur coche la case dans Réglages Système
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                    self.start()
                }
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        let now = CFAbsoluteTimeGetCurrent()
        // Limiter l'encodage JPEG à ~15 FPS pour garder un CPU < 3% sur le M4
        if now - lastEncodeTime < 0.065 { return }
        lastEncodeTime = now

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        if let jpegData = ciContext.jpegRepresentation(
            of: ciImage,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.62]
        ) {
            let w = CVPixelBufferGetWidth(pixelBuffer)
            let h = CVPixelBufferGetHeight(pixelBuffer)
            FrameBuffer.shared.update(jpeg: jpegData, width: w, height: h)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("Stream stopped: \(error.localizedDescription). Restarting...")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            self.start()
        }
    }
}

// MARK: - CoreGraphics Native Input Controller
enum InputEngine {
    static func wakeDisplay() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        task.arguments = ["-u", "-t", "10"]
        try? task.run()
    }

    static func sleepDisplay() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["displaysleepnow"]
        try? task.run()
    }

    static func point(normX: Double, normY: Double) -> CGPoint {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let x = bounds.origin.x + CGFloat(max(0.0, min(1.0, normX))) * bounds.width
        let y = bounds.origin.y + CGFloat(max(0.0, min(1.0, normY))) * bounds.height
        return CGPoint(x: x, y: y)
    }

    static func move(x: Double, y: Double) {
        let pt = point(normX: x, normY: y)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func mouseDown(x: Double, y: Double, button: String, clickCount: Int) {
        let pt = point(normX: x, normY: y)
        let isRight = (button == "right")
        let type: CGEventType = isRight ? .rightMouseDown : .leftMouseDown
        let btn: CGMouseButton = isRight ? .right : .left
        if let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pt, mouseButton: btn) {
            ev.setIntegerValueField(.mouseEventClickState, value: Int64(max(1, clickCount)))
            ev.post(tap: .cghidEventTap)
        }
    }

    static func mouseUp(x: Double, y: Double, button: String, clickCount: Int) {
        let pt = point(normX: x, normY: y)
        let isRight = (button == "right")
        let type: CGEventType = isRight ? .rightMouseUp : .leftMouseUp
        let btn: CGMouseButton = isRight ? .right : .left
        if let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pt, mouseButton: btn) {
            ev.setIntegerValueField(.mouseEventClickState, value: Int64(max(1, clickCount)))
            ev.post(tap: .cghidEventTap)
        }
    }

    static func mouseDrag(x: Double, y: Double) {
        let pt = point(normX: x, normY: y)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func click(x: Double, y: Double, button: String, doubleClick: Bool) {
        let pt = point(normX: x, normY: y)
        let isRight = (button == "right")
        let downType: CGEventType = isRight ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = isRight ? .rightMouseUp : .leftMouseUp
        let btn: CGMouseButton = isRight ? .right : .left

        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
        let count = doubleClick ? 2 : 1
        for i in 1...count {
            if let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: pt, mouseButton: btn),
               let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: pt, mouseButton: btn) {
                down.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                up.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                down.post(tap: .cghidEventTap)
                usleep(10000)
                up.post(tap: .cghidEventTap)
                if doubleClick && i == 1 { usleep(20000) }
            }
        }
    }

    static func drag(x1: Double, y1: Double, x2: Double, y2: Double) {
        let p1 = point(normX: x1, normY: y1)
        let p2 = point(normX: x2, normY: y2)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p1, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(12000)
        for s in 1...8 {
            let t = CGFloat(s) / 8.0
            let cur = CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: cur, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(6000)
        }
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p2, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func scroll(dx: Int32, dy: Int32) {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    static func keyCode(_ name: String) -> CGKeyCode? {
        // Mapping complet touches AZERTY / QWERTY + spéciales macOS
        let map: [String: CGKeyCode] = [
            "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
            "forwarddelete": 117, "escape": 53, "esc": 53,
            "left": 123, "arrowleft": 123, "right": 124, "arrowright": 124,
            "down": 125, "arrowdown": 125, "up": 126, "arrowup": 126,
            "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
            "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
            "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
            "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111
        ]
        return map[name.lowercased()]
    }

    static func sendKey(name: String, mods: String) {
        guard let code = keyCode(name) else { return }
        var flags: CGEventFlags = []
        let m = mods.lowercased()
        if m.contains("cmd") { flags.insert(.maskCommand) }
        if m.contains("shift") { flags.insert(.maskShift) }
        if m.contains("alt") { flags.insert(.maskAlternate) }
        if m.contains("ctrl") { flags.insert(.maskControl) }

        if let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
           let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
            down.flags = flags
            up.flags = flags
            down.post(tap: .cghidEventTap)
            usleep(10000)
            up.post(tap: .cghidEventTap)
        }
    }

    static func typeText(_ text: String) {
        for scalar in text.utf16 {
            var ch = scalar
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
                up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
                down.post(tap: .cghidEventTap)
                usleep(4000)
                up.post(tap: .cghidEventTap)
            }
        }
    }
}

// MARK: - Embedded Native Multi-threaded HTTP/1.1 Server
final class EmbeddedHTTPServer {
    static let shared = EmbeddedHTTPServer()
    private let queue = DispatchQueue(label: "dev.charly.http", attributes: .concurrent)

    func start() {
        DispatchQueue.global(qos: .userInteractive).async {
            let serverFD = socket(AF_INET, SOCK_STREAM, 0)
            guard serverFD >= 0 else { return }
            var yes: Int32 = 1
            setsockopt(serverFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = LISTEN_PORT.bigEndian
            addr.sin_addr.s_addr = INADDR_ANY.bigEndian

            let bound = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    bind(serverFD, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound >= 0 else {
                print("❌ Port \(LISTEN_PORT) déjà occupé")
                return
            }
            listen(serverFD, 64)
            print("⚡ CharlyRemoteHost Native HTTP Server listening on 0.0.0.0:\(LISTEN_PORT)")

            while true {
                var clientAddr = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        accept(serverFD, sa, &len)
                    }
                }
                if clientFD < 0 { continue }
                self.queue.async {
                    self.handleClient(clientFD)
                }
            }
        }
    }

    private func writeAll(_ fd: Int32, data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var total = 0
            while total < data.count {
                let sent = write(fd, base.advanced(by: total), data.count - total)
                if sent <= 0 { break }
                total += sent
            }
        }
    }

    private func sendResponse(_ fd: Int32, status: String = "200 OK", contentType: String = "application/json", body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, X-Charly-Pin\r\nCache-Control: no-store, no-cache, must-revalidate\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var full = Data(header.utf8)
        full.append(body)
        writeAll(fd, data: full)
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        var buf = [UInt8](repeating: 0, count: 16384)
        let n = read(fd, &buf, buf.count)
        guard n > 0 else { return }

        let rawStr = String(decoding: buf[0..<n], as: UTF8.self)
        let lines = rawStr.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else { return }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let fullTarget = String(parts[1])
        let pathOnly = fullTarget.components(separatedBy: "?").first ?? "/"

        if method == "OPTIONS" {
            sendResponse(fd, body: Data())
            return
        }

        // Body JSON extraction for POST
        var jsonBody: [String: Any] = [:]
        if let range = rawStr.range(of: "\r\n\r\n") {
            let bodyStr = String(rawStr[range.upperBound...])
            if let data = bodyStr.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                jsonBody = parsed
            }
        }

        if method == "GET" {
            if pathOnly == "/" || pathOnly == "/index.html" || pathOnly == "/app" {
                if let html = try? Data(contentsOf: URL(fileURLWithPath: UI_HTML_PATH)) {
                    sendResponse(fd, contentType: "text/html; charset=utf-8", body: html)
                } else {
                    sendResponse(fd, status: "404 Not Found", contentType: "text/plain", body: Data("UI introuvable".utf8))
                }
                return
            }

            if pathOnly == "/api/status" {
                let dims = FrameBuffer.shared.getDimensions()
                let hasFrame = !FrameBuffer.shared.getJPEG().isEmpty
                let json = "{\"status\":\"online\",\"host\":\"Mac mini M4\",\"chip\":\"Apple M4\",\"screen_ready\":\(hasFrame),\"width\":\(dims.0),\"height\":\(dims.1)}"
                sendResponse(fd, body: Data(json.utf8))
                return
            }

            if pathOnly == "/api/frame.jpg" {
                let jpg = FrameBuffer.shared.getJPEG()
                if jpg.isEmpty {
                    sendResponse(fd, status: "503 Service Unavailable", contentType: "application/json", body: Data("{\"error\":\"waiting_screen_permission\"}".utf8))
                } else {
                    sendResponse(fd, contentType: "image/jpeg", body: jpg)
                }
                return
            }

            if pathOnly == "/api/stream.mjpg" {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\nAccess-Control-Allow-Origin: *\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                writeAll(fd, data: Data(header.utf8))
                var running = true
                while running {
                    let jpg = FrameBuffer.shared.getJPEG()
                    if !jpg.isEmpty {
                        let partHeader = "--frame\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpg.count)\r\n\r\n"
                        var chunk = Data(partHeader.utf8)
                        chunk.append(jpg)
                        chunk.append(Data("\r\n".utf8))
                        let sent = chunk.withUnsafeBytes { raw -> Int in
                            guard let base = raw.baseAddress else { return -1 }
                            return write(fd, base, chunk.count)
                        }
                        if sent <= 0 { running = false; break }
                    }
                    usleep(66000) // ~15 FPS continu
                }
                return
            }
        }

        if method == "POST" {
            if pathOnly == "/api/wake" {
                InputEngine.wakeDisplay()
                sendResponse(fd, body: Data("{\"status\":\"waking\"}".utf8))
                return
            }
            if pathOnly == "/api/sleep" {
                InputEngine.sleepDisplay()
                sendResponse(fd, body: Data("{\"status\":\"sleeping\"}".utf8))
                return
            }
            if pathOnly == "/api/clipboard" {
                if let text = jsonBody["text"] as? String {
                    DispatchQueue.main.async {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(text, forType: .string)
                    }
                }
                sendResponse(fd, body: Data("{\"ok\":true}".utf8))
                return
            }
            if pathOnly == "/api/input" {
                let action = jsonBody["action"] as? String ?? ""
                switch action {
                case "move":
                    let x = jsonBody["x"] as? Double ?? 0.5
                    let y = jsonBody["y"] as? Double ?? 0.5
                    InputEngine.move(x: x, y: y)
                case "mousedown":
                    let x = jsonBody["x"] as? Double ?? 0.5
                    let y = jsonBody["y"] as? Double ?? 0.5
                    let btn = jsonBody["button"] as? String ?? "left"
                    let clicks = jsonBody["clicks"] as? Int ?? 1
                    InputEngine.mouseDown(x: x, y: y, button: btn, clickCount: clicks)
                case "mouseup":
                    let x = jsonBody["x"] as? Double ?? 0.5
                    let y = jsonBody["y"] as? Double ?? 0.5
                    let btn = jsonBody["button"] as? String ?? "left"
                    let clicks = jsonBody["clicks"] as? Int ?? 1
                    InputEngine.mouseUp(x: x, y: y, button: btn, clickCount: clicks)
                case "mousedrag":
                    let x = jsonBody["x"] as? Double ?? 0.5
                    let y = jsonBody["y"] as? Double ?? 0.5
                    InputEngine.mouseDrag(x: x, y: y)
                case "click":
                    let x = jsonBody["x"] as? Double ?? 0.5
                    let y = jsonBody["y"] as? Double ?? 0.5
                    let btn = jsonBody["button"] as? String ?? "left"
                    let dbl = jsonBody["double"] as? Bool ?? false
                    InputEngine.click(x: x, y: y, button: btn, doubleClick: dbl)
                case "drag":
                    let x1 = jsonBody["x1"] as? Double ?? 0.5
                    let y1 = jsonBody["y1"] as? Double ?? 0.5
                    let x2 = jsonBody["x2"] as? Double ?? 0.5
                    let y2 = jsonBody["y2"] as? Double ?? 0.5
                    InputEngine.drag(x1: x1, y1: y1, x2: x2, y2: y2)
                case "scroll":
                    let dx = Int32(jsonBody["dx"] as? Int ?? 0)
                    let dy = Int32(jsonBody["dy"] as? Int ?? 0)
                    InputEngine.scroll(dx: dx, dy: dy)
                case "key":
                    let k = jsonBody["key"] as? String ?? ""
                    let mods = jsonBody["mods"] as? String ?? ""
                    InputEngine.sendKey(name: k, mods: mods)
                case "text":
                    if let txt = jsonBody["text"] as? String {
                        InputEngine.typeText(txt)
                    }
                default:
                    break
                }
                sendResponse(fd, body: Data("{\"ok\":true}".utf8))
                return
            }
        }

        sendResponse(fd, status: "404 Not Found", body: Data("{\"error\":\"not_found\"}".utf8))
    }
}

// MARK: - Native Menu Bar App Delegate
class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Demander la permission ScreenCapture & Accessibility nativement via macOS
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
        let axOpts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(axOpts)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "⚡ M4 Remote"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "charly_dev • Mac mini M4 Host (Port 8443)", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Autoriser Enregistrement de l'écran...", action: #selector(openScreenPrefs), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Quitter CharlyRemoteHost", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu

        EmbeddedHTTPServer.shared.start()
        NativeScreenStreamer.shared.start()
    }

    @objc func openScreenPrefs() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
