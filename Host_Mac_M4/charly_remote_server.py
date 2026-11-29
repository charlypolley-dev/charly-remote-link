#!/usr/bin/env python3
"""
⚡ charly_dev — CharlyRemoteLink M4 Host Server & M1 Wake-on-LAN Relay
Permet de contrôler le Mac mini M4 à distance depuis le PC Windows de la région (Lycée) :
- Streaming bureau macOS haute fluidité (JPEG / MJPEG + adaptateur de qualité 4G/Wi-Fi Lycée)
- Injection temps réel Souris (Clic gauche/droit/double, Drag & Drop, Molette) & Clavier (Texte, Raccourcis macOS Cmd/Option/Spotlight)
- Réveil à distance (Wake-on-LAN Magic Packet vers d0:11:e5:ce:b7:d4 & d0:11:e5:ce:98:48 + caffeinate -u)
- Téléportation Presse-Papiers Windows <-> Mac mini M4 (pbcopy / pbpaste)
- Lanceur rapide d'applications macOS (Xcode, Antigravity IDE, Safari, Terminal, CharlyBase, Sentinel, ApexGamingHub)
"""

import os
import sys
import time
import json
import socket
import struct
import tempfile
import threading
import subprocess
from urllib.parse import urlparse, parse_qs
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

PORT = int(os.environ.get("CHARLY_REMOTE_PORT", "8443"))
ACCESS_PIN = os.environ.get("CHARLY_REMOTE_PIN", "2026")

# Infos matérielles de ton Mac mini M4 (détectées sur ta machine)
M4_HOSTNAME = "charly-m4.local"
M4_LAN_IP = "192.168.1.61"
M4_TAILSCALE_IP = "100.84.107.124"
M4_MAC_ETHERNET = "d0:11:e5:ce:b7:d4"
M4_MAC_WIFI = "d0:11:e5:ce:98:48"

# Infos de ton serveur Mac mini M1 (allumé 24h/24)
M1_LAN_IP = "192.168.1.39"
M1_TAILSCALE_IP = "100.116.123.2"

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
BRIDGE_BIN = os.path.join(BASE_DIR, "CharlyInputBridge")
UI_HTML_PATH = os.path.join(os.path.dirname(BASE_DIR), "Client_Windows_Lycee", "CharlyRemoteLink_App.html")

# Cache mémoire du dernier frame capturé pour éviter les accès disque concurrents
_frame_lock = threading.Lock()
_last_frame_bytes = b""
_last_frame_time = 0.0


def send_magic_packet(mac_address: str, broadcast_ip: str = "255.255.255.255"):
    """Envoie un paquet magique Wake-on-LAN UDP (ports 7 et 9) pour sortir le Mac mini M4 de veille."""
    clean_mac = mac_address.replace(":", "").replace("-", "").strip()
    if len(clean_mac) != 12:
        return False
    data = bytes.fromhex("FF" * 6 + clean_mac * 16)
    for bcast in [broadcast_ip, "192.168.1.255", M4_LAN_IP, M4_TAILSCALE_IP]:
        for port in [9, 7]:
            try:
                sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                sock.settimeout(0.5)
                sock.sendto(data, (bcast, port))
                sock.close()
            except Exception:
                pass
    return True


def wake_mac_m4():
    """Réveille à la fois la carte réseau du M4 (Wake-on-LAN) et l'écran macOS (caffeinate + CoreGraphics)."""
    send_magic_packet(M4_MAC_ETHERNET)
    send_magic_packet(M4_MAC_WIFI)
    # Réveil local de l'écran si ce serveur tourne sur le M4
    try:
        subprocess.Popen(["/usr/bin/caffeinate", "-u", "-t", "15"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass
    if os.path.exists(BRIDGE_BIN):
        try:
            subprocess.Popen([BRIDGE_BIN, "wake"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception:
            pass
    # Si ce script tourne en mode Relais sur le Mac mini M1, on réveille aussi le M4 via SSH
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.connect(("8.8.8.8", 80))
        my_ip = sock.getsockname()[0]
        sock.close()
        if my_ip != M4_LAN_IP:
            subprocess.Popen(
                ["ssh", "-o", "ConnectTimeout=2", "-o", "BatchMode=yes", f"charlypolley@{M4_LAN_IP}", "caffeinate -u -t 15"],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            )
    except Exception:
        pass
    return True


def capture_screen_jpeg() -> bytes:
    """Capture ultra-rapide de l'écran du Mac mini M4 en JPEG."""
    global _last_frame_bytes, _last_frame_time
    now = time.time()
    # Si un frame a été capturé il y a moins de 45 ms, on réutilise le buffer
    if now - _last_frame_time < 0.045 and _last_frame_bytes:
        return _last_frame_bytes

    with _frame_lock:
        now = time.time()
        if now - _last_frame_time < 0.045 and _last_frame_bytes:
            return _last_frame_bytes
        tmp_path = os.path.join(tempfile.gettempdir(), "charly_remote_frame.jpg")
        try:
            subprocess.run(
                ["/usr/sbin/screencapture", "-x", "-C", "-t", "jpg", tmp_path],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=1.5
            )
            if os.path.exists(tmp_path):
                with open(tmp_path, "rb") as f:
                    data = f.read()
                if data:
                    _last_frame_bytes = data
                    _last_frame_time = time.time()
        except Exception:
            pass
        return _last_frame_bytes


def get_system_telemetry():
    """Retourne les infos temps réel du Mac mini M4 (RAM, CPU, Batterie/Veille, IP)."""
    info = {
        "host": socket.gethostname(),
        "chip": "Apple M4 (10-Core • 16 Go RAM)",
        "lan_ip": M4_LAN_IP,
        "tailscale_ip": M4_TAILSCALE_IP,
        "mac_eth": M4_MAC_ETHERNET,
        "mac_wifi": M4_MAC_WIFI,
        "awake": True,
        "timestamp": int(time.time())
    }
    if os.path.exists(BRIDGE_BIN):
        try:
            out = subprocess.check_output([BRIDGE_BIN, "info"], timeout=1.0).decode().strip()
            dim = json.loads(out)
            info["width"] = dim.get("width", 1920)
            info["height"] = dim.get("height", 1080)
        except Exception:
            info["width"] = 1920
            info["height"] = 1080
    return info


class CharlyRemoteHandler(BaseHTTPRequestHandler):
    def _cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-Charly-Pin")
        self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")

    def _check_auth(self, query_params):
        pin = self.headers.get("X-Charly-Pin") or query_params.get("pin", [""])[0]
        return pin == ACCESS_PIN or ACCESS_PIN == ""

    def do_OPTIONS(self):
        self.send_response(200)
        self._cors()
        self.end_headers()

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query)

        # 1. Interface Web / Application cliente charly_dev
        if path in ["/", "/index.html", "/app"]:
            if os.path.exists(UI_HTML_PATH):
                with open(UI_HTML_PATH, "rb") as f:
                    html = f.read()
                self.send_response(200)
                self._cors()
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(html)
            else:
                self.send_response(404)
                self.end_headers()
                self.wfile.write(b"UI file not found")
            return

        # 2. Statut & télémétrie M4
        if path == "/api/status":
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(get_system_telemetry()).encode())
            return

        # 3. Capture d'écran instantanée JPEG
        if path == "/api/frame.jpg":
            if not self._check_auth(qs):
                self.send_response(401)
                self._cors()
                self.end_headers()
                return
            jpg = capture_screen_jpeg()
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(jpg)))
            self.end_headers()
            if jpg:
                self.wfile.write(jpg)
            return

        # 4. Flux MJPEG continu haute fluidité
        if path == "/api/stream.mjpg":
            if not self._check_auth(qs):
                self.send_response(401)
                self._cors()
                self.end_headers()
                return
            fps = float(qs.get("fps", ["15"])[0])
            interval = max(0.04, 1.0 / max(1.0, min(30.0, fps)))
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
            self.end_headers()
            try:
                while True:
                    jpg = capture_screen_jpeg()
                    if jpg:
                        self.wfile.write(b"--frame\r\n")
                        self.wfile.write(b"Content-Type: image/jpeg\r\n")
                        self.wfile.write(f"Content-Length: {len(jpg)}\r\n\r\n".encode())
                        self.wfile.write(jpg)
                        self.wfile.write(b"\r\n")
                    time.sleep(interval)
            except Exception:
                pass
            return

        # 5. Lecture du presse-papiers du Mac mini M4
        if path == "/api/clipboard":
            if not self._check_auth(qs):
                self.send_response(401)
                self._cors()
                self.end_headers()
                return
            try:
                clip = subprocess.check_output(["/usr/bin/pbpaste"], timeout=1.0).decode("utf-8", errors="replace")
            except Exception:
                clip = ""
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"clipboard": clip}).encode())
            return

        self.send_response(404)
        self._cors()
        self.end_headers()

    def do_POST(self):
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query)

        if not self._check_auth(qs):
            self.send_response(401)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"error": "Code PIN invalide"}).encode())
            return

        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length > 0 else b"{}"
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            body = {}

        # 1. Réveil à distance du Mac mini M4 (Wake-on-LAN + Display Wake)
        if path == "/api/wake":
            wake_mac_m4()
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({
                "status": "waking",
                "message": "Paquet magique Wake-on-LAN envoyé au Mac mini M4 (Ethernet + Wi-Fi) et réveil écran activé !"
            }).encode())
            return

        # 2. Mise en veille de l'écran du M4 quand tu as fini depuis le lycée
        if path == "/api/sleep":
            subprocess.Popen(["/usr/bin/pmset", "displaysleepnow"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"status": "sleeping"}).encode())
            return

        # 3. Événements Souris & Clavier temps réel via CharlyInputBridge
        if path == "/api/input":
            action = body.get("action", "")
            if os.path.exists(BRIDGE_BIN):
                if action == "move":
                    x = str(body.get("x", 0.5))
                    y = str(body.get("y", 0.5))
                    subprocess.run([BRIDGE_BIN, "move", x, y])
                elif action == "click":
                    x = str(body.get("x", 0.5))
                    y = str(body.get("y", 0.5))
                    btn = str(body.get("button", "left"))
                    dbl = "1" if body.get("double", False) else "0"
                    subprocess.run([BRIDGE_BIN, "click", x, y, btn, dbl])
                elif action == "drag":
                    x1, y1 = str(body.get("x1", 0.5)), str(body.get("y1", 0.5))
                    x2, y2 = str(body.get("x2", 0.5)), str(body.get("y2", 0.5))
                    subprocess.run([BRIDGE_BIN, "drag", x1, y1, x2, y2])
                elif action == "scroll":
                    dx = str(int(body.get("dx", 0)))
                    dy = str(int(body.get("dy", 0)))
                    subprocess.run([BRIDGE_BIN, "scroll", dx, dy])
                elif action == "key":
                    key_name = str(body.get("key", ""))
                    mods = str(body.get("mods", ""))
                    subprocess.run([BRIDGE_BIN, "key", key_name, mods])
                elif action == "text":
                    txt = str(body.get("text", ""))
                    if txt:
                        subprocess.run([BRIDGE_BIN, "text", txt])

            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"ok":true}')
            return

        # 4. Presse-papiers Windows -> Mac mini M4
        if path == "/api/clipboard":
            text = str(body.get("text", ""))
            p = subprocess.Popen(["/usr/bin/pbcopy"], stdin=subprocess.PIPE)
            p.communicate(input=text.encode("utf-8"))
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"ok":true}')
            return

        # 5. Lancement rapide d'une application sur le Mac mini M4
        if path == "/api/launch":
            app_name = str(body.get("app", ""))
            allowed_apps = {
                "antigravity": "Antigravity IDE",
                "xcode": "Xcode",
                "safari": "Safari",
                "terminal": "Terminal",
                "charlybase": "CharlyBase",
                "sentinel": "Sentinel",
                "apex": "ApexGamingHub",
                "finder": "Finder"
            }
            target = allowed_apps.get(app_name.lower(), app_name)
            if target:
                subprocess.Popen(["/usr/bin/open", "-a", target], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"launched": target}).encode())
            return

        self.send_response(404)
        self._cors()
        self.end_headers()

    def log_message(self, fmt, *args):
        # Silencieux sur les frames pour ne pas polluer le terminal
        if "/api/frame.jpg" in self.path or "/api/input" in self.path:
            return
        print(f"⚡ [CharlyRemoteLink] {self.command} {self.path}")


def main():
    print("===================================================================")
    print(" ⚡ charly_dev — CHARLY REMOTE LINK (MAC MINI M4 HOST & M1 RELAY)")
    print("===================================================================")
    print(f" • Port d'écoute         : {PORT}")
    print(f" • Code PIN de sécurité  : {ACCESS_PIN}")
    print(f" • IP Réseau Local M4    : http://{M4_LAN_IP}:{PORT}")
    print(f" • IP Tailscale M4       : http://{M4_TAILSCALE_IP}:{PORT}")
    print(f" • MAC Wake-on-LAN M4    : {M4_MAC_ETHERNET} (ETH) / {M4_MAC_WIFI} (Wi-Fi)")
    print("===================================================================")
    server = ThreadingHTTPServer(("0.0.0.0", PORT), CharlyRemoteHandler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n🛑 Arrêt de CharlyRemoteLink.")


if __name__ == "__main__":
    main()
