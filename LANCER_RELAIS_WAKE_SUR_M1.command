#!/usr/bin/env bash
clear
echo "====================================================================="
echo "  ☀️ charly_dev — RELAIS WAKE-ON-LAN 24/7 (À LANCER SUR MAC MINI M1)"
echo "====================================================================="
echo "Ce script tourne sur ton Mac mini M1 (qui reste allumé 24h/24) et"
echo "permet de RÉVEILLER ton Mac mini M4 à distance quand il est en veille !"
echo ""

DIR="$(cd "$(dirname "$0")" && pwd)"
SERVER_PY="$DIR/Host_Mac_M4/charly_remote_server.py"

export CHARLY_REMOTE_PORT=8444
export CHARLY_REMOTE_PIN=2026

echo "⚡ Relais Wake-on-LAN M1 actif sur le port 8444 (Cible M4 : 192.168.1.61 / d0:11:e5:ce:b7:d4)"
python3 "$SERVER_PY"
