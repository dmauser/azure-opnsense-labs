# Generates hs-vpn-aa/diagram.drawio. Run from the repo root.
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from drawio_lib import *

d = Diagram('hsvpnaa', 'Active/Active VPN Gateway with BGP', 1400, 920)
d.background('Active/Active VPN Gateway + BGP', 'hub and spoke to an OPNsense branch',
             'Level 300 lab · two IPsec tunnels (VTI) to an active/active VPN gateway, eBGP over APIPA, gateway transit to the spokes · resource group lab-vng-opn')

d.rg('lab-vng-opn', 20, 96, 1365, 640)
ROW = 480

# ---- spokes -------------------------------------------------------------
for name, cidr, sub, y, vm, ip in (('az-spk1', '10.0.1.0/24', '10.0.1.0/27', 130, 'az-spk1-lxvm', '10.0.1.4'),
                                   ('az-spk2', '10.0.2.0/24', '10.0.2.0/27', 400, 'az-spk2-lxvm', '10.0.2.4')):
    d.vnet(name, cidr, 36, y, 214, 250)
    d.subnet('subnet1', sub, 48, y + 46, 190, 194, WORK)
    d.ubuntu(143, y + 150, vm, ip)
    d.wire([(250, y + 150), (270, y + 150)])   # peering to the hub

# ---- hub ----------------------------------------------------------------
d.vnet('az-hub', '10.0.0.0/24', 270, 130, 290, 520)
d.subnet('subnet1', '10.0.0.0/27', 290, 176, 250, 150, WORK)
d.icon('networking/Bastions.svg', 318, 232, 40, 40, '<b>az-hub-bastion</b><br><font color="#5B6B7F">own subnet</font>')
d.ubuntu(472, 258, 'az-hub-lxvm', '10.0.0.4')
d.subnet('GatewaySubnet', '10.0.0.32/27', 290, 346, 250, 290, '#5A4E8C')
d.icon('networking/Virtual_Network_Gateways.svg', 392, ROW - 24, 48, 48,
       '<b>az-hub-vpngw</b><br><font color="#5B6B7F">VpnGw1AZ · active/active<br>AS 65515<br>169.254.21.1 · 169.254.21.2</font>')

# ---- Azure's view of the branch, and the tunnels -------------------------
d.icon('networking/Local_Network_Gateways.svg', 646, 196, 40, 40, '<b>branch1-lgw</b><br><font color="#5B6B7F">AS 65100 · peer 169.254.0.1</font>')
d.icon('networking/Connections.svg', 646, 306, 40, 40, '<b>azure-to-branch1-conn</b><br><font color="#5B6B7F">IPsec + BGP</font>')
d.text('<b>Internet</b><br><font color="#5B6B7F">IKEv2 · UDP 500/4500</font>', 590, 420, 160, 40, 'center')
d.e(f'endArrow=none;html=1;strokeColor={PURPLE};strokeWidth=3;', [(440, ROW - 10), (812, ROW - 10)])
d.e(f'endArrow=none;html=1;strokeColor={PURPLE};strokeWidth=3;', [(440, ROW + 10), (812, ROW + 10)])
d.text(f'<font color="{PURPLE}"><b>ipsec1</b> · instance 0<br><b>ipsec2</b> · instance 1</font>', 600, ROW + 18, 140, 36, 'center')

# ---- branch -------------------------------------------------------------
d.vnet('branch1-vnet', '192.168.100.0/24', 780, 130, 590, 520)
d.subnet('untrusted · WAN', '.64/28', 796, 176, 184, 460, WAN)
d.subnet('trusted · LAN', '.80/28', 996, 176, 174, 460, LAN)
d.subnet('vm-subnet', '.0/28', 1186, 176, 170, 460, WORK)
d.icon('networking/Network_Security_Groups.svg', 872, 226, 32, 40, '<b>branch1-nva-nsg</b><br><font color="#5B6B7F">HTTPS from you · IKE</font>')
d.icon('networking/Route_Tables.svg', 1251, 226, 40, 39, '<b>branch1-UDR</b><br><font color="#5B6B7F">0.0.0.0/0 → LAN</font>')
d.icon('networking/Public_IP_Addresses.svg', 812, ROW - 20, 50, 40, '<b>Public IP</b><br><font color="#5B6B7F">WAN · hn0</font>')
d.opnsense(980, ROW, ['OPNsense 26.7', 'branch1-opnnva', 'AS 65100 · lo1 169.254.0.1', 'ipsec1 .21.0 · ipsec2 .21.3'], w=170, h=150)
d.icon('networking/Network_Interfaces.svg', 1100, ROW - 21, 48, 42, '<b>LAN NIC</b><br><font color="#5B6B7F">hn1</font>')
d.ubuntu(1290, ROW, 'branch1-vm1', '192.168.100.4')
d.wire([(862, ROW), (895, ROW)]); d.wire([(1065, ROW), (1100, ROW)])

# Spoke -> branch (green)
d.path([(171, 280), (258, 280), (258, ROW), (392, ROW)], GREEN)
d.path([(1148, ROW), (1262, ROW)], GREEN)
d.badge('1', 258, 380, GREEN); d.badge('2', 520, ROW - 10, GREEN); d.badge('3', 1210, ROW, GREEN)

# Branch -> spoke (orange, dashed)
LANE = 700
d.path([(1318, ROW), (1364, ROW), (1364, LANE), (28, LANE), (28, 280), (115, 280)], ORANGE, dashed=True)
d.badge('A', 1250, LANE, ORANGE); d.badge('B', 760, ROW + 10, ORANGE); d.badge('C', 400, LANE, ORANGE)

d.legend(20, 756, 1360, 140, [
    (40, f'<font color="{GREEN}"><b>━━  Spoke to branch</b></font>', [
        ('1', GREEN, 'Gateway transit: the spoke learns 192.168.100.0/24 from the hub gateway <font color="#5B6B7F">(Steps 1, 3)</font>'),
        ('2', GREEN, 'BGP picks a tunnel; both gateway instances carry traffic <font color="#5B6B7F">(Step 4)</font>'),
        ('3', GREEN, 'OPNsense forwards from ipsec1/ipsec2 out of the LAN NIC <font color="#5B6B7F">(Step 4)</font>'),
    ]),
    (720, f'<font color="{ORANGE}"><b>╍╍  Branch to spoke</b></font>   <font color="{PURPLE}"><b>━  IPsec tunnels</b></font>', [
        ('A', ORANGE, 'branch1-UDR sends vm-subnet to the OPNsense LAN NIC <font color="#5B6B7F">(Step 2)</font>'),
        ('B', ORANGE, 'BGP learns 10.0.x.0/24 over ipsec1 and ipsec2; the kernel uses one at a time <font color="#5B6B7F">(Step 4)</font>'),
        ('C', ORANGE, 'The hub gateway delivers to the spoke over the peering <font color="#5B6B7F">(Step 1)</font>'),
    ]),
])
d.save('hs-vpn-aa/diagram.drawio')
