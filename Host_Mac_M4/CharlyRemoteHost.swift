import Cocoa
import CoreGraphics
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import ApplicationServices

// =========================================================================
// ⚡ charly_dev — CharlyRemoteHost v3.0 (MacBook-Grade Streaming Engine)
// - Hardware ScreenCaptureKit 30 FPS push pipeline (event-driven, zero polling)
// - Exact native aspect ratio (zero stretching) via CVPixelBuffer natural dimensions
// - Adaptive JPEG quality (0.50 -> 0.85) configurable live from client
// - Full CoreGraphics CGEvent real-time mouse, smooth trackpad scroll & macOS keyboard
// =========================================================================

let LISTEN_PORT: UInt16 = 8443
let UI_HTML_PATH = "/Users/charlypolley/Desktop/perso/devperso/En cours /CharlyRemoteLink/Client_Windows_Lycee/CharlyRemoteLink_App.html"

final class FrameHub: @unchecked Sendable {
    static let shared = FrameHub()
    private let cond = NSCondition()
    private var latestJPEG: Data = Data()
    private var frameSeq: UInt64 = 0
    private var width: Int = 1920
    private var height: Int = 1080
    private var quality: Double = 0.65

    func setQuality(_ q: Double) {
        cond.lock()
        quality = max(0.30, min(0.90, q))
        cond.unlock()
    }

    func getQuality() -> Double {
        cond.lock()
        let q = quality
        cond.unlock()
        return q
    }

    func publish(jpeg: Data, width: Int, height: Int) {
        cond.lock()
        self.latestJPEG = jpeg
        self.width = width
        self.height = height
        self.frameSeq &+= 1
        cond.broadcast()
        cond.unlock()
    }

    func getLatest() -> (Data, UInt64, Int, Int) {
        cond.lock()
        let res = (latestJPEG, frameSeq, width, height)
        cond.unlock()
        return res
    }

    func waitForNextFrame(after seq: UInt64, timeoutSec: Double = 0.5) -> (Data, UInt64) {
        cond.lock()
        if frameSeq == seq {
            cond.wait(until: Date().addingTimeInterval(timeoutSec))
        }
        let d = latestJPEG
        let s = frameSeq
        cond.unlock()
        return (d, s)
    }
}

// MARK: - ScreenCaptureKit 30 FPS Hardware Stream (Zero Stretch Native Aspect Ratio)
final class NativeScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let shared = NativeScreenStreamer()
    private var stream: SCStream?
    private let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])
    private let videoQueue = DispatchQueue(label: "dev.charly.screencapture.v3", qos: .userInteractive)
    private var lastEncodeTime: CFAbsoluteTime = 0
    private var isRestarting = false

    func start() {
        // Ne JAMAIS appeler SCShareableContent si l'accès n'est pas déjà accordé -> ZERO popup en boucle !
        guard CGPreflightScreenCaptureAccess() else {
            print("ℹ️ Enregistrement d'écran pas encore actif (aucune relance auto pour éviter les popups).")
            return
        }
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let mainID = CGMainDisplayID()
                // Toujours choisir l'écran principal paysage (ou le plus large) pour ne jamais capturer l'écran vertical
                guard let display = content.displays.first(where: { $0.displayID == mainID })
                    ?? content.displays.max(by: { $0.width < $1.width }) else { return }

                // Lire le ratio EXACT de l'écran physique du Mac mini M4 pour ZÉRO étirement
                let displayID = display.displayID
                let nativeW = Double(display.width)
                let nativeH = Double(display.height)
                let exactAspect = nativeW / max(1.0, nativeH)

                // On conserve la netteté Retina (jusqu'à 1920px de large, hauteur calculée au pixel exact)
                let targetW = min(Int(nativeW), 1920)
                let targetH = Int((Double(targetW) / exactAspect).rounded())
                // Arrondir à un multiple pair pour l'accélération matérielle Apple Silicon
                let evenW = (targetW / 2) * 2
                let evenH = (targetH / 2) * 2

                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.width = evenW
                config.height = evenH
                config.scalesToFit = true
                config.preservesAspectRatio = true
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30) // 30 FPS ultra-fluides
                config.showsCursor = true // Vrai curseur macOS natif intégré dans le flux !
                config.queueDepth = 4
                config.pixelFormat = kCVPixelFormatType_32BGRA

                let scStream = SCStream(filter: filter, configuration: config, delegate: self)
                try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
                try await scStream.startCapture()
                self.stream = scStream
                self.isRestarting = false
                print("✅ ScreenCaptureKit v3.0 actif : \(evenW)x\(evenH) (Ratio exact \(String(format: "%.3f", exactAspect)), DisplayID \(displayID)) @ 30 FPS")
            } catch {
                print("⚠️ Erreur ScreenCaptureKit : \(error.localizedDescription)")
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        let now = CFAbsoluteTimeGetCurrent()
        // Cadence max ~30 FPS (32 ms)
        if now - lastEncodeTime < 0.032 { return }
        lastEncodeTime = now

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let q = FrameHub.shared.getQuality()
        if let jpegData = ciContext.jpegRepresentation(
            of: ciImage,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: q]
        ) {
            let w = CVPixelBufferGetWidth(pixelBuffer)
            let h = CVPixelBufferGetHeight(pixelBuffer)
            FrameHub.shared.publish(jpeg: jpegData, width: w, height: h)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        if !isRestarting {
            isRestarting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                NativeScreenStreamer.shared.start()
            }
        }
    }
}

// MARK: - CoreGraphics Real-Time Input Engine
enum InputEngine {
    static func wakeDisplay() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        task.arguments = ["-u", "-t", "15"]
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
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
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

    static func mouseDrag(x: Double, y: Double, button: String) {
        let pt = point(normX: x, normY: y)
        let isRight = (button == "right")
        let type: CGEventType = isRight ? .rightMouseDragged : .leftMouseDragged
        let btn: CGMouseButton = isRight ? .right : .left
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pt, mouseButton: btn)?.post(tap: .cghidEventTap)
    }

    static func scroll(dx: Int32, dy: Int32) {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    static func keyCode(_ name: String) -> CGKeyCode? {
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
            usleep(8000)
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
                usleep(3000)
                up.post(tap: .cghidEventTap)
            }
        }
    }
}

// MARK: - Low-Latency Embedded HTTP/1.1 + Push MJPEG Server
final class EmbeddedHTTPServer: @unchecked Sendable {
    static let shared = EmbeddedHTTPServer()
    private let queue = DispatchQueue(label: "dev.charly.http.v3", attributes: .concurrent)

    func start() {
        DispatchQueue.global(qos: .userInteractive).async {
            signal(SIGPIPE, SIG_IGN) // Ne jamais crasher quand un flux MJPEG se ferme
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
            guard bound >= 0 else { return }
            listen(serverFD, 128)
            print("⚡ CharlyRemoteHost v3.0 HTTP/MJPEG Server listening on 0.0.0.0:\(LISTEN_PORT)")

            while true {
                var clientAddr = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        accept(serverFD, sa, &len)
                    }
                }
                if clientFD < 0 { continue }
                // TCP_NODELAY pour éliminer toute latence sur la souris et les frames
                var nodelay: Int32 = 1
                setsockopt(clientFD, IPPROTO_TCP, TCP_NODELAY, &nodelay, socklen_t(MemoryLayout<Int32>.size))
                self.queue.async {
                    self.handleClient(clientFD)
                }
            }
        }
    }

    @discardableResult
    private func writeAll(_ fd: Int32, data: Data) -> Bool {
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var total = 0
            while total < data.count {
                let sent = write(fd, base.advanced(by: total), data.count - total)
                if sent <= 0 { return false }
                total += sent
            }
            return true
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
                let (jpg, _, w, h) = FrameHub.shared.getLatest()
                let hasFrame = !jpg.isEmpty
                let json = "{\"status\":\"online\",\"version\":\"3.0\",\"host\":\"Mac mini M4\",\"screen_ready\":\(hasFrame),\"width\":\(w),\"height\":\(h),\"quality\":\(FrameHub.shared.getQuality())}"
                sendResponse(fd, body: Data(json.utf8))
                return
            }

            if pathOnly == "/api/frame.jpg" {
                let (jpg, _, _, _) = FrameHub.shared.getLatest()
                if jpg.isEmpty {
                    sendResponse(fd, status: "503 Service Unavailable", body: Data("{\"error\":\"waiting_frame\"}".utf8))
                } else {
                    sendResponse(fd, contentType: "image/jpeg", body: jpg)
                }
                return
            }

            // FLUX CONTINU MJPEG 30 FPS ZERO-POLLING (Style MacBook Natif)
            if pathOnly == "/api/stream.mjpg" {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=charlyframe\r\nAccess-Control-Allow-Origin: *\r\nCache-Control: no-store, no-cache\r\nX-Accel-Buffering: no\r\nConnection: close\r\n\r\n"
                guard writeAll(fd, data: Data(header.utf8)) else { return }

                var lastSeq: UInt64 = 0
                // Envoyer immédiatement le dernier frame connu sans attendre
                let (initJpg, initSeq, _, _) = FrameHub.shared.getLatest()
                if !initJpg.isEmpty {
                    var chunk = Data("--charlyframe\r\nContent-Type: image/jpeg\r\nContent-Length: \(initJpg.count)\r\n\r\n".utf8)
                    chunk.append(initJpg)
                    chunk.append(Data("\r\n".utf8))
                    if !writeAll(fd, data: chunk) { return }
                    lastSeq = initSeq
                }

                // Boucle événementielle : dès que le GPU M4 produit une nouvelle image, on l'envoie instantanément
                while true {
                    let (jpg, newSeq) = FrameHub.shared.waitForNextFrame(after: lastSeq, timeoutSec: 1.0)
                    if !jpg.isEmpty {
                        var chunk = Data("--charlyframe\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpg.count)\r\n\r\n".utf8)
                        chunk.append(jpg)
                        chunk.append(Data("\r\n".utf8))
                        if !writeAll(fd, data: chunk) { break }
                        lastSeq = newSeq
                    }
                }
                return
            }
        }

        if method == "POST" {
            if pathOnly == "/api/quality" {
                if let q = jsonBody["quality"] as? Double {
                    FrameHub.shared.setQuality(q)
                }
                sendResponse(fd, body: Data("{\"ok\":true}".utf8))
                return
            }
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
                    InputEngine.move(x: jsonBody["x"] as? Double ?? 0.5, y: jsonBody["y"] as? Double ?? 0.5)
                case "mousedown":
                    InputEngine.mouseDown(
                        x: jsonBody["x"] as? Double ?? 0.5,
                        y: jsonBody["y"] as? Double ?? 0.5,
                        button: jsonBody["button"] as? String ?? "left",
                        clickCount: jsonBody["clicks"] as? Int ?? 1
                    )
                case "mouseup":
                    InputEngine.mouseUp(
                        x: jsonBody["x"] as? Double ?? 0.5,
                        y: jsonBody["y"] as? Double ?? 0.5,
                        button: jsonBody["button"] as? String ?? "left",
                        clickCount: jsonBody["clicks"] as? Int ?? 1
                    )
                case "mousedrag":
                    InputEngine.mouseDrag(
                        x: jsonBody["x"] as? Double ?? 0.5,
                        y: jsonBody["y"] as? Double ?? 0.5,
                        button: jsonBody["button"] as? String ?? "left"
                    )
                case "scroll":
                    InputEngine.scroll(dx: Int32(jsonBody["dx"] as? Int ?? 0), dy: Int32(jsonBody["dy"] as? Int ?? 0))
                case "key":
                    InputEngine.sendKey(name: jsonBody["key"] as? String ?? "", mods: jsonBody["mods"] as? String ?? "")
                case "text":
                    if let txt = jsonBody["text"] as? String { InputEngine.typeText(txt) }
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

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Ne JAMAIS spammer CGRequestScreenCaptureAccess() !

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "⚡ M4 Live"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "charly_dev • Mac mini M4 Host v3.1 (Écran Principal)", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Relancer la capture écran", action: #selector(restartCapture), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Quitter CharlyRemoteHost", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu

        EmbeddedHTTPServer.shared.start()
        NativeScreenStreamer.shared.start()
    }

    @objc func restartCapture() { NativeScreenStreamer.shared.start() }

    @objc func quitApp() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
