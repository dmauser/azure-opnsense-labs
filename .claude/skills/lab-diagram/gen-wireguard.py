# Generates wireguard/diagram.drawio. Run from the repo root.
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from drawio_lib import *

d = Diagram('wireguard', 'WireGuard remote access', 1400, 850)
d.background('WireGuard remote access', 'OPNsense as a VPN server in Azure',
             'Level 200 lab · OPNsense WireGuard server, a private VM behind it, Linux clients in another VNet · resource groups lab-wg-nva and lab-wg-client')

# ---- client side --------------------------------------------------------
d.rg('lab-wg-client', 20, 96, 300, 576)
d.vnet('wg-client-vnet', '192.168.10.0/24', 34, 130, 272, 528)
d.subnet('main', '192.168.10.0/28', 50, 176, 240, 466, WORK)

ROW = 380
d.ubuntu(114, ROW, 'wgclient-vm1', '192.168.10.4<br>wg0 10.10.10.2')
d.icon('networking/NAT.svg', 214, ROW - 24, 48, 48, '<b>wg-client-natgw</b><br><font color="#5B6B7F">outbound<br>public IP</font>')

d.cloud('Internet', 352, ROW - 48)
d.text('<b>You</b><br><font color="#5B6B7F">browser · web UI :443<br>from your IP only<br>az CLI · Run Command</font>', 352, 540, 140, 70, 'center')

# ---- OPNsense side ------------------------------------------------------
d.rg('lab-wg-nva', 520, 96, 860, 576)
d.vnet('az-wg-vnet', '192.168.100.0/24', 536, 130, 828, 528)
d.subnet('untrusted · WAN', '192.168.100.64/28', 556, 176, 254, 466, WAN)
d.subnet('trusted · LAN', '192.168.100.80/28', 830, 176, 250, 466, LAN)
d.subnet('vm-subnet', '192.168.100.0/28', 1100, 176, 250, 466, WORK)

d.icon('networking/Public_IP_Addresses.svg', 576, ROW - 20, 50, 40, '<b>Public IP</b><br><font color="#5B6B7F">UDP 51820 open</font>')
d.icon('networking/Network_Interfaces.svg', 676, ROW - 21, 48, 42, '<b>WAN NIC · hn0</b><br><font color="#5B6B7F">192.168.100.68</font>')
d.opnsense(820, ROW, ['OPNsense 26.7', 'az-wg-opnnva', 'wg0 10.10.10.1/24', 'Standard_DS1_v2'], w=150, h=140)
d.icon('networking/Network_Interfaces.svg', 950, ROW - 21, 48, 42, '<b>LAN NIC · hn1</b><br><font color="#5B6B7F">192.168.100.84<br>gateway .81 = LAN_GW</font>')
d.ubuntu(1232, ROW, 'az-wg-vm1', '192.168.100.4<br>no public IP')

# Physical attachments
d.wire([(142, ROW), (214, ROW)]); d.wire([(262, ROW), (356, ROW)]); d.wire([(488, ROW), (576, ROW)])
d.wire([(626, ROW), (676, ROW)]); d.wire([(724, ROW), (745, ROW)]); d.wire([(895, ROW), (950, ROW)])

# Client -> VM inside the tunnel (green, solid), above the row
OUT = 290
d.path([(114, ROW - 28), (114, OUT), (1232, OUT), (1232, ROW - 28)], GREEN)
d.badge('1', 420, OUT, GREEN); d.badge('2', 820, OUT, GREEN); d.badge('3', 1010, OUT, GREEN)
d.text(f'<font color="{GREEN}"><b>Client → az-wg-vm1 (in the tunnel)</b></font>', 1100, OUT - 26, 240, 20)

# Reply (orange, dashed), below the row
IN = 486
d.path([(1260, ROW), (1300, ROW), (1300, IN), (66, IN), (66, ROW), (86, ROW)], ORANGE, dashed=True)
d.badge('A', 1150, IN, ORANGE); d.badge('B', 820, IN, ORANGE); d.badge('C', 420, IN, ORANGE)
d.text(f'<font color="{ORANGE}"><b>Reply</b></font>', 1110, IN + 6, 80, 20)

# Bottom row: NSG and route table
BOT = 548
d.icon('networking/Network_Security_Groups.svg', 804, BOT, 32, 40, '<b>az-wg-nva-nsg</b><br><font color="#5B6B7F">WAN and LAN subnets</font>')
d.icon('networking/Route_Tables.svg', 1150, BOT, 40, 39, '<b>az-wg-UDR</b><br><font color="#5B6B7F">0.0.0.0/0 → 192.168.100.84</font>')

# Legend
d.legend(20, 692, 1360, 136, [
    (40, f'<font color="{GREEN}"><b>━━  Client to az-wg-vm1 · Step 3</b></font>', [
        ('1', GREEN, 'NSG and the WAN rule allow UDP 51820 to the OPNsense public IP <font color="#5B6B7F">(Step 1, 3d)</font>'),
        ('2', GREEN, 'WireGuard instance and peer decrypt it on wg0 · WireGuard rule passes it <font color="#5B6B7F">(3b–3e)</font>'),
        ('3', GREEN, 'Static routes send 192.168.0.0/16 out of the LAN NIC via LAN_GW <font color="#5B6B7F">(3a)</font>'),
    ]),
    (720, f'<font color="{ORANGE}"><b>╍╍  Reply</b></font>', [
        ('A', ORANGE, 'The UDR on vm-subnet sends the reply to the OPNsense LAN NIC <font color="#5B6B7F">(Step 1)</font>'),
        ('B', ORANGE, 'The reply matches the connection state, and AllowedIPs picks the peer <font color="#5B6B7F">(3d, 3e)</font>'),
        ('C', ORANGE, 'Encrypted back to the client endpoint, the NAT gateway public IP <font color="#5B6B7F">(Step 2)</font>'),
    ]),
])
d.save('wireguard/diagram.drawio')
