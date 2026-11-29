# ⚡ CharlyRemoteLink M4 — Client PC Windows Région $\rightarrow$ Mac mini M4
**Direction Artistique `charly_dev` • Zéro Droit Administrateur • Wake-on-LAN via Mac mini M1**

Cette application te permet d'utiliser le **PC Windows donné par la région au lycée** comme un véritable terminal déporté de ton **Mac mini M4** resté à la maison, et de **sortir ton M4 de veille à distance** grâce à ton Mac mini M1 (toujours allumé).

---

## 🏗️ Comment ça fonctionne (Architecture M1 + M4 + PC Lycée)

```
┌────────────────────────────┐         HTTPS / 4G / Tailscale         ┌───────────────────────────────────┐
│ 💻 PC Windows Région       │ ─────────────────────────────────────► │ 🍏 Mac mini M1 (Serveur 24h/24)   │
│ (Au Lycée • Zéro Admin)    │                                        │ IP: 192.168.1.39 / 100.116.123.2  │
│                            │                                        │ Envoie le Magic Packet WoL au M4  │
│ Lanceur :                  │                                        └─────────────────┬─────────────────┘
│ LANCER_CHARLY_REMOTE_M4    │                                                          │ Paquet Magique UDP
│ _WINDOWS.bat               │         Streaming Écran + Souris/Clavier                 ▼ (d0:11:e5:ce:b7:d4)
│ (Mode App Native Edge)     │ ◄────────────────────────────────────► ┌───────────────────────────────────┐
└────────────────────────────┘                                        │ 🚀 Mac mini M4 (Ton Mac Principal)│
                                                                      │ IP: 192.168.1.61 / 100.84.107.124 │
                                                                      │ Sort de veille + Caffeinate +     │
                                                                      │ CharlyInputBridge (CoreGraphics)  │
                                                                      └───────────────────────────────────┘
```

---

## 🚀 Installation en 3 étapes rapides

### Étape 1 — Sur ton Mac mini M4 (une seule fois à la maison)
1. Double-clique sur **[LANCER_SERVEUR_SUR_MAC_M4.command](file:///Users/charlypolley/Desktop/perso/devperso/En%20cours%20/CharlyRemoteLink/LANCER_SERVEUR_SUR_MAC_M4.command)**.
2. **Important (Première fois sur macOS)** : Quand tu cliques pour la première fois depuis le PC Windows, macOS te demandera d'autoriser **Terminal** (ou `CharlyInputBridge`) dans :
   - `Réglages Système` $\rightarrow$ `Confidentialité et sécurité` $\rightarrow$ **Enregistrement de l'écran**
   - `Réglages Système` $\rightarrow$ `Confidentialité et sécurité` $\rightarrow$ **Accessibilité** (pour que la souris et le clavier du PC Windows bougent le curseur du M4).

### Étape 2 — Sur ton Mac mini M1 (ton serveur allumé 24h/24)
* Copie le dossier `CharlyRemoteLink` sur le M1 et lance **[LANCER_RELAIS_WAKE_SUR_M1.command](file:///Users/charlypolley/Desktop/perso/devperso/En%20cours%20/CharlyRemoteLink/LANCER_RELAIS_WAKE_SUR_M1.command)** (port `8444`).
* Comme le M1 ne dort jamais, quand ton M4 est en veille profonde, tu cliques sur **`☀️ Réveiller M4 (Veille)`** dans l'app Windows : le M1 balance le paquet magique Wake-on-LAN sur la carte Ethernet (`d0:11:e5:ce:b7:d4`) et Wi-Fi (`d0:11:e5:ce:98:48`) du M4 + la commande `caffeinate -u`, et ton M4 s'allume instantanément !

### Étape 3 — Sur le PC Windows de la région (Au Lycée)
* Copie simplement le dossier **`Client_Windows_Lycee`** sur une clé USB (ou Google Drive / iCloud / GitHub).
* Sur le PC Windows de la région, double-clique sur **`LANCER_CHARLY_REMOTE_M4_WINDOWS.bat`** :
  - **Zéro droit Administrateur requis** : il utilise le moteur natif de Windows (`msedge --app`) pour ouvrir une fenêtre applicative noire aux couleurs de `charly_dev` sans barre d'adresse.
  - Entre ton code PIN (**`2026`** par défaut), clique sur **`☀️ Réveiller M4`** puis **`⚡ Connecter au M4`**.

---

## ⌨️ Fonctionnalités intégrées pour travailler comme sur un MacBook au lycée

* **Conversion automatique du clavier Windows $\rightarrow$ Mac** : Sur le PC Windows de la région, la touche **`Ctrl`** envoie automatiquement **`⌘ Cmd`** au Mac mini M4 (`Ctrl+C` $\rightarrow$ `⌘+C`, `Ctrl+V` $\rightarrow$ `⌘+V`, etc.).
* **Barre de raccourcis Mac en 1 clic** : Boutons dédiés pour **`⌘ Spotlight`**, **`⌘+Tab`**, **`Esc`**, et lancement direct de **Antigravity IDE, Xcode, CharlyBase, Sentinel, ApexGamingHub et Terminal**.
* **Adaptateur de débit 4G / Wi-Fi Lycée** : Menu déroulant en haut à droite pour basculer entre **Ultra Fluide**, **Équilibré (4G/5G iPhone)** et **Éco Data (Wi-Fi Lycée)**.
* **Bouton `🌙 Veille Écran`** : Permet d'éteindre l'écran de ton Mac mini M4 dans ta chambre quand tu as fini de travailler depuis le lycée.
