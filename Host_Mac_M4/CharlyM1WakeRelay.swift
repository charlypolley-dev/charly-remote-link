import Foundation
import Network

// CharlyM1WakeRelay — Serveur Natif ARM64 pour Mac mini M1 (Port 8444)
// Envoie le Magic Packet Wake-on-LAN (UDP ports 7 & 9) au Mac mini M4 (Ethernet + Wi-Fi)

let m4LanIP = "192.168.1.61"
let m4TailscaleIP = "100.84.107.124"
let m4MacEth = "d0:11:e5:ce:b7:d4"
let m4MacWifi = "d0:11:e5:ce:98:48"
let port: UInt16 = 8444

func sendMagicPacket(mac: String) {
    let clean = mac.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
    guard clean.count == 12 else { return }
    var macBytes = [UInt8]()
    var idx = clean.startIndex
    while idx < clean.endIndex {
        let next = clean.index(idx, offsetBy: 2)
        if let b = UInt8(clean[idx..<next], radix: 16) {
            macBytes.append(b)
        }
        idx = next
    }
    guard macBytes.count == 6 else { return }

    var packet = [UInt8](repeating: 0xFF, count: 6)
    for _ in 0..<16 {
        packet.append(contentsOf: macBytes)
    }

    let targets = ["255.255.255.255", "192.168.1.255", m4LanIP, m4TailscaleIP]
    let ports: [UInt16] = [9, 7]

    for ip in targets {
        for p in ports {
            let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            if fd >= 0 {
                var yes: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = p.bigEndian
                inet_pton(AF_INET, ip, &addr.sin_addr)
                packet.withUnsafeBytes { rawBuf in
                    withUnsafePointer(to: &addr) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            _ = sendto(fd, rawBuf.baseAddress, packet.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                close(fd)
            }
        }
    }
}

func startServer() {
    let serverFD = socket(AF_INET, SOCK_STREAM, 0)
    guard serverFD >= 0 else { exit(1) }
    var yes: Int32 = 1
    setsockopt(serverFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr.s_addr = INADDR_ANY.bigEndian

    let bindRes = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
            bind(serverFD, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard bindRes >= 0 else { exit(1) }
    listen(serverFD, 16)
    print("⚡ CharlyM1WakeRelay Native Server listening on 0.0.0.0:\(port)")

    while true {
        var clientAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                accept(serverFD, sa, &len)
            }
        }
        if clientFD < 0 { continue }

        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(clientFD, &buf, buf.count - 1)
        let req = n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : ""

        var body = "{\"status\":\"online\",\"role\":\"CharlyBase M1 Native 24/7 Wake-on-LAN Relay\",\"target_m4\":\"192.168.1.61\"}"
        if req.contains("/api/wake") {
            sendMagicPacket(mac: m4MacEth)
            sendMagicPacket(mac: m4MacWifi)
            body = "{\"status\":\"waking\",\"message\":\"Magic Packet Wake-on-LAN envoyé depuis le serveur M1 vers le Mac mini M4 !\"}"
        }

        let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: *\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        _ = resp.withCString { cstr in
            write(clientFD, cstr, strlen(cstr))
        }
        close(clientFD)
    }
}

startServer()
