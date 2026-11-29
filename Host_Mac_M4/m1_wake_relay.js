const http = require('http');
const dgram = require('dgram');
const fs = require('fs');
const path = require('path');
const { exec } = require('child_process');

const PORT = process.env.CHARLY_REMOTE_PORT || 8444;
const PIN = process.env.CHARLY_REMOTE_PIN || '2026';

// Coordonnées matérielles de ton Mac mini M4
const M4_LAN_IP = '192.168.1.61';
const M4_TAILSCALE_IP = '100.84.107.124';
const M4_MAC_ETH = 'd0:11:e5:ce:b7:d4';
const M4_MAC_WIFI = 'd0:11:e5:ce:98:48';

function sendMagicPacket(mac) {
  const clean = mac.replace(/[:-]/g, '');
  if (clean.length !== 12) return;
  const buf = Buffer.alloc(102, 0xff);
  const macBuf = Buffer.from(clean, 'hex');
  for (let i = 1; i <= 16; i++) {
    macBuf.copy(buf, i * 6);
  }
  const client = dgram.createSocket('udp4');
  client.bind(() => {
    client.setBroadcast(true);
    const targets = ['255.255.255.255', '192.168.1.255', M4_LAN_IP, M4_TAILSCALE_IP];
    const ports = [9, 7];
    targets.forEach((ip) => {
      ports.forEach((p) => {
        client.send(buf, 0, buf.length, p, ip, () => {});
      });
    });
    setTimeout(() => {
      try { client.close(); } catch (e) {}
    }, 600);
  });
}

function wakeM4() {
  sendMagicPacket(M4_MAC_ETH);
  sendMagicPacket(M4_MAC_WIFI);
  exec(`ssh -o ConnectTimeout=2 -o BatchMode=yes charlypolley@${M4_LAN_IP} "caffeinate -u -t 15"`, () => {});
  exec(`ssh -o ConnectTimeout=2 -o BatchMode=yes charlypolley@${M4_TAILSCALE_IP} "caffeinate -u -t 15"`, () => {});
}

const server = http.createServer((req, res) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Charly-Pin');

  if (req.method === 'OPTIONS') {
    res.writeHead(200);
    return res.end();
  }

  const urlObj = new URL(req.url, `http://localhost:${PORT}`);

  if (urlObj.pathname === '/' || urlObj.pathname === '/app') {
    const htmlPath = path.join(__dirname, '..', 'Client_Windows_Lycee', 'CharlyRemoteLink_App.html');
    if (fs.existsSync(htmlPath)) {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      return res.end(fs.readFileSync(htmlPath));
    }
  }

  if (urlObj.pathname === '/api/status') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    return res.end(JSON.stringify({
      status: 'online',
      role: 'CharlyBase M1 24/7 Wake-on-LAN Relay',
      target_m4_lan: M4_LAN_IP,
      target_m4_tailscale: M4_TAILSCALE_IP,
      m4_mac_eth: M4_MAC_ETH,
      m4_mac_wifi: M4_MAC_WIFI
    }));
  }

  if (urlObj.pathname === '/api/wake') {
    wakeM4();
    res.writeHead(200, { 'Content-Type': 'application/json' });
    return res.end(JSON.stringify({
      status: 'waking',
      message: 'Magic Packet Wake-on-LAN envoyé depuis le serveur M1 vers le Mac mini M4 !'
    }));
  }

  res.writeHead(404, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify({ error: 'Not found' }));
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`⚡ CharlyRemoteLink M1 Wake-on-LAN Relay listening on 0.0.0.0:${PORT}`);
});
