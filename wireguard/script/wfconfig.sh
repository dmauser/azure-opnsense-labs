#!/usr/bin/env bash
set -euo pipefail

# WireGuard client setup: installs WireGuard, saves the pasted peer config
# as /etc/wireguard/wg0.conf, and brings the tunnel up at boot.
OUTPUT_FILE="/etc/wireguard/wg0.conf"

# Install WireGuard
echo "[+] Installing WireGuard..."
sudo apt-get update
sudo apt-get install -y wireguard resolvconf net-tools
clear 2>/dev/null || true

echo "Paste your WireGuard configuration below."
echo "End your input with a line containing only: EOF"
echo

# Read multiline input
CONFIG_CONTENT=""
while IFS= read -r line; do
    if [[ "$line" == "EOF" ]]; then
        break
    fi
    CONFIG_CONTENT+="$line"$'\n'
done

if ! grep -q '^\[Interface\]' <<<"$CONFIG_CONTENT" || ! grep -q '^\[Peer\]' <<<"$CONFIG_CONTENT"; then
    echo "Error: the configuration needs an [Interface] and a [Peer] section." >&2
    exit 1
fi

# Create the file with 600 permissions before writing the private key into it
sudo install -m 600 -o root -g root /dev/null "$OUTPUT_FILE"
printf '%s' "$CONFIG_CONTENT" | sudo tee "$OUTPUT_FILE" > /dev/null
echo "✅ WireGuard config saved to $OUTPUT_FILE"

# Bring up the interface (restart it if it's already up)
echo "[+] Starting WireGuard interface..."
if ip link show wg0 &>/dev/null; then
    sudo wg-quick down wg0
fi
sudo wg-quick up wg0

# Enable at boot
echo "[+] Enabling wg0 to start on boot..."
sudo systemctl enable "wg-quick@wg0"

echo "✅ WireGuard client setup complete!"
sudo wg show wg0
