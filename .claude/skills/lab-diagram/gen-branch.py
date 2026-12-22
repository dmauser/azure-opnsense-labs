# Generates branch/diagram.drawio. Run from the repo root.
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from drawio_lib import *

d = Diagram('branch', 'OPNsense pair behind an ILB', 1400, 900)
d.background('OPNsense pair behind an internal load balancer', 'NVA high availability',
             'Level 300 lab · two OPNsense NVAs, an internal Standard Load Balancer with HA ports, a private test VM · resource group lab-opn-branch')

d.rg('lab-opn-branch', 20, 96, 1200, 624)
d.vnet('branch1-vnet', '192.168.100.0/24', 36, 130, 1168, 576)
d.subnet('main', '192.168.100.0/28', 56, 176, 250, 520, WORK)
d.subnet('trusted · LAN', '192.168.100.32/28', 326, 176, 420, 520, LAN)
d.subnet('untrusted · WAN', '192.168.100.16/28', 766, 176, 420, 520, WAN)

MID = 430; R1 = 310; R2 = 560
d.icon('networking/Route_Tables.svg', 96, 222, 40, 39, '<b>rt-branch1-to-nva</b><br><font color="#5B6B7F">0.0.0.0/0 → .40</font>')
d.icon('networking/Network_Security_Groups.svg', 214, 222, 32, 40, '<b>&lt;region&gt;-default-nsg</b><br><font color="#5B6B7F">all three subnets</font>')
d.ubuntu(150, MID, 'branch-vm1', '192.168.100.4<br>no public IP')
d.icon('networking/Load_Balancers.svg', 396, MID - 24, 48, 48, '<b>branch1-nvalb</b><br><font color="#5B6B7F">frontend 192.168.100.40<br>HA ports · probe TCP 443</font>')

for i, R in ((1, R1), (2, R2)):
    d.icon('networking/Network_Interfaces.svg', 600, R - 21, 48, 42, '<b>LAN NIC · hn1</b><br><font color="#5B6B7F">backend pool</font>')
    d.opnsense(756, R, ['OPNsense 26.7', f'branch1-nvalb{i}', 'Standard_DS1_v2'], h=124)
    d.icon('networking/Network_Interfaces.svg', 868, R - 21, 48, 42, '<b>WAN NIC · hn0</b>')
    d.icon('networking/Public_IP_Addresses.svg', 1000, R - 20, 50, 40, f'<b>Public IP</b><br><font color="#5B6B7F">nvalb{i}</font>')
    d.wire([(648, R), (681, R)]); d.wire([(831, R), (868, R)]); d.wire([(916, R), (1000, R)])

d.cloud('Internet', 1250, MID - 48)

# Outbound (green): VM -> ILB -> either firewall -> internet
d.path([(178, MID), (396, MID)], GREEN)
d.path([(444, MID), (534, MID), (534, R1), (600, R1)], GREEN)
d.path([(534, MID), (534, R2), (600, R2)], GREEN)
d.path([(1050, R1), (1180, R1), (1180, MID), (1254, MID)], GREEN)
d.path([(1050, R2), (1180, R2), (1180, MID)], GREEN)
d.badge('1', 270, MID, GREEN); d.badge('2', 534, MID, GREEN); d.badge('3', 1180, MID, GREEN)

# Reply (orange, dashed): back to the firewall that NATed it, then straight to the VM
LANE = 668
d.path([(1320, MID + 44), (1320, LANE), (70, LANE), (70, MID), (122, MID)], ORANGE, dashed=True)
d.badge('A', 1100, LANE, ORANGE); d.badge('B', 600, LANE, ORANGE)
d.text(f'<font color="{ORANGE}"><b>Reply (skips the load balancer)</b></font>', 330, LANE - 24, 240, 20)

d.legend(20, 740, 1360, 136, [
    (40, f'<font color="{GREEN}"><b>━━  Outbound · Steps 1–2</b></font>', [
        ('1', GREEN, 'The UDR sends 0.0.0.0/0 to the load balancer frontend <font color="#5B6B7F">(Step 1)</font>'),
        ('2', GREEN, 'HA ports hash each flow to a healthy firewall (probe TCP 443) <font color="#5B6B7F">(Step 1)</font>'),
        ('3', GREEN, 'LAN rule passes main · source NAT to that firewall\'s own public IP <font color="#5B6B7F">(2b, 2c)</font>'),
    ]),
    (720, f'<font color="{ORANGE}"><b>╍╍  Reply</b></font>', [
        ('A', ORANGE, 'The reply comes back to the public IP that NATed it: the same firewall <font color="#5B6B7F">(2c)</font>'),
        ('B', ORANGE, 'Static route to main via LAN_GW delivers it straight to the VM <font color="#5B6B7F">(2a)</font>'),
    ]),
])
d.save('branch/diagram.drawio')
