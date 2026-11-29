#!/usr/bin/env bash
clear
echo "====================================================================="
echo "  ⚡ charly_dev — DÉMARRAGE CHARLY REMOTE LINK SUR MAC MINI M4"
echo "====================================================================="
echo ""

DIR="$(cd "$(dirname "$0")" && pwd)"
SERVER_PY="$DIR/Host_Mac_M4/charly_remote_server.py"
BRIDGE_SWIFT="$DIR/Host_Mac_M4/CharlyInputBridge.swift"
BRIDGE_BIN="$DIR/Host_Mac_M4/CharlyInputBridge"

# 1. Activer le réveil réseau (Wake-on-LAN / womp) sur le M4
sudo -n pmset -a womp 1 2>/dev/null || true

# 2. Compiler le pont CoreGraphics Swift s'il n'est pas encore compilé
if [ ! -x "$BRIDGE_BIN" ]; then
    echo "🔨 Compilation du moteur natif CoreGraphics (CharlyInputBridge)..."
    swiftc -O "$BRIDGE_SWIFT" -o "$BRIDGE_BIN"
fi

# 3. Arrêter une éventuelle instance précédente sur le port 8443
pkill -f "charly_remote_server.py" 2>/dev/null || true
sleep 1

# 4. Lancer le serveur hôte M4 en arrière-plan (Port 8443)
echo "🚀 Démarrage du serveur hôte Mac mini M4 (Port 8443 • Code PIN : 2026)..."
export CHARLY_REMOTE_PORT=8443
export CHARLY_REMOTE_PIN=2026
python3 "$SERVER_PY" &
SERVER_PID=$!
sleep 2

echo ""
echo "✅ Serveur CharlyRemoteLink M4 actif !"
echo "   • Réseau Maison (LAN) : http://192.168.1.61:8443"
echo "   • Réseau Tailscale    : http://100.84.107.124:8443"
echo ""

# 5. Si cloudflared est présent (ou installable via brew), ouvrir un tunnel HTTPS Zero-Trust pour le lycée
if command -v cloudflared &>/dev/null || [ -x "/opt/homebrew/bin/cloudflared" ]; then
    CF_BIN=$(command -v cloudflared || echo "/opt/homebrew/bin/cloudflared")
    echo "🌐 Ouverture du Tunnel HTTPS Cloudflare (traverse le Wi-Fi du lycée & la 4G sans droits Admin) :"
    "$CF_BIN" tunnel --url http://localhost:8443
else
    echo "💡 Astuce : Pour accéder au M4 depuis le Wi-Fi filtré du lycée sans VPN sur le PC Windows,"
    echo "   installe cloudflared ('brew install cloudflared') ou utilise le partage 4G/5G + Tailscale."
    echo ""
    echo "Appuie sur Ctrl+C pour arrêter le serveur."
    wait $SERVER_PID
fi
