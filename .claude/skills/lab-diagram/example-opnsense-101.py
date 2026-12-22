# Generates opnsense-101/diagram.drawio. Copy it, change the shapes, and run it from the repo root.
from xml.sax.saxutils import escape
import base64
LOGOS='.claude/skills/lab-diagram/logos/'
def logo(name):
    # draw.io embeds images as data:image/svg+xml,<base64> (no ";base64": ";" separates style keys)
    return 'data:image/svg+xml,'+base64.b64encode(open(LOGOS+name,'rb').read()).decode()
cells=[]; n=[0]
FONT='fontFamily=Segoe UI;'
def nid(): n[0]+=1; return f"c{n[0]}"
def v(value, style, x, y, w, h, cid=None):
    cid=cid or nid()
    cells.append(f'<mxCell id="{cid}" value="{escape(value, {chr(34):"&quot;"})}" style="{FONT}{style}" vertex="1" parent="1"><mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry"/></mxCell>')
    return cid
def e(style, pts, src=None, tgt=None, value=""):
    cid=nid(); (sx,sy)=pts[0]; (tx,ty)=pts[-1]
    mids=''.join(f'<mxPoint x="{x}" y="{y}"/>' for x,y in pts[1:-1])
    arr=f'<Array as="points">{mids}</Array>' if mids else ''
    cells.append(f'<mxCell id="{cid}" value="{escape(value)}" style="{FONT}{style}" edge="1" parent="1"><mxGeometry relative="1" as="geometry"><mxPoint x="{sx}" y="{sy}" as="sourcePoint"/><mxPoint x="{tx}" y="{ty}" as="targetPoint"/>{arr}</mxGeometry></mxCell>')
def icon(img, x, y, w, h, label="", pos="bottom"):
    lp={'bottom':'labelPosition=center;verticalLabelPosition=bottom;verticalAlign=top;align=center;',
        'top':'labelPosition=center;verticalLabelPosition=top;verticalAlign=bottom;align=center;',
        'right':'labelPosition=right;verticalLabelPosition=middle;verticalAlign=middle;align=left;spacingLeft=6;'}[pos]
    return v(label, f'image;aspect=fixed;html=1;points=[];image=img/lib/azure2/{img};{lp}fontSize=11;fontColor=#1B2A41;spacingTop=2;', x, y, w, h)
def lbl(name, detail): return f'<b>{name}</b><br><font color="#5B6B7F">{detail}</font>'
def badge(txt, x, y, color):
    v(txt, f'ellipse;html=1;fillColor={color};strokeColor=#FFFFFF;strokeWidth=2;fontColor=#FFFFFF;fontStyle=1;fontSize=12;shadow=1;', x-12, y-12, 24, 24)

NAVY='#0B2545'; GREEN='#1E8E3E'; ORANGE='#E8710A'
# Background + title bar
v('', 'rounded=0;fillColor=#F6F8FB;strokeColor=none;', 0, 0, 1400, 880)
v('', f'rounded=0;fillColor={NAVY};strokeColor=none;', 0, 0, 1400, 74)
v('<font style="font-size:22px" color="#FFFFFF"><b>OPNsense 101</b></font><font style="font-size:22px" color="#9FB3C8">&nbsp;&nbsp;·&nbsp;&nbsp;your first firewall in Azure</font><br><font style="font-size:12px" color="#9FB3C8">Level 100 lab · one OPNsense NVA, one private workload VM · resource group lab-opn101</font>',
  'text;html=1;align=left;verticalAlign=middle;spacingLeft=4;', 28, 8, 1000, 58)

# Internet + you
v('<b>Internet</b>', 'ellipse;shape=cloud;html=1;fillColor=#FFFFFF;strokeColor=#9AA7B8;strokeWidth=1.5;fontSize=14;fontColor=#1B2A41;shadow=1;', 28, 352, 140, 96)
v('<b>You</b><br><font color="#5B6B7F">browser · web UI :443<br>test client · :8080<br>az CLI · Run Command</font>', 'text;html=1;align=center;verticalAlign=top;fontSize=11;fontColor=#1B2A41;', 28, 456, 140, 66)

# Resource group and VNet
v('', 'rounded=1;arcSize=1;html=1;fillColor=none;strokeColor=#9AA7B8;dashed=1;dashPattern=6 4;strokeWidth=1.5;', 196, 96, 1180, 608)
icon('general/Resource_Groups.svg', 210, 106, 22, 22, '<b>lab-opn101</b>', 'right')
v('', 'rounded=1;arcSize=1;html=1;fillColor=#EAF2FB;strokeColor=#0078D4;strokeWidth=1.5;', 220, 140, 1140, 548)
icon('networking/Virtual_Networks.svg', 236, 152, 30, 18, '<b>opn101-vnet</b>&nbsp;&nbsp;<font color="#5B6B7F">192.168.100.0/24</font>', 'right')

# Subnet cards (swimlanes with colored headers)
def subnet(title, cidr, x, w, color):
    v(f'<font color="#FFFFFF"><b>{title}</b>&nbsp;&nbsp;{cidr}</font>', f'swimlane;html=1;rounded=1;arcSize=3;startSize=30;fillColor={color};swimlaneFillColor=#FFFFFF;strokeColor={color};fontSize=12;align=left;spacingLeft=10;shadow=1;', x, 188, w, 486)
subnet('untrusted · WAN', '192.168.100.64/28', 244, 330, '#B5452B')
subnet('trusted · LAN', '192.168.100.80/28', 596, 330, '#2E7D4F')
subnet('workload', '192.168.100.0/28', 948, 392, '#2B5C8A')

ROW=410
# Row: public IP → WAN NIC → OPNsense → LAN NIC ... VM
pip=icon('networking/Public_IP_Addresses.svg', 284, ROW-20, 50, 40, lbl('Public IP','opn101-opnnva-PublicIP'))
wan=icon('networking/Network_Interfaces.svg', 416, ROW-21, 48, 42, lbl('WAN NIC · hn0','192.168.100.68'))
# OPNsense card straddling WAN and LAN
v('', 'rounded=1;arcSize=8;html=1;fillColor=#10233F;strokeColor=#10233F;shadow=1;', 514, ROW-66, 150, 132)
v('', 'image;aspect=fixed;html=1;image='+logo('opnsense-icon.svg')+';', 571, ROW-58, 36, 36)
icon('compute/Virtual_Machine.svg', 638, ROW-62, 20, 19)
v('<font color="#FFFFFF"><b>OPNsense 26.7</b></font><br><font color="#9FB3C8">opn101-opnnva<br>Standard_DS1_v2</font>', 'text;html=1;align=center;verticalAlign=top;fontSize=11;', 514, ROW-14, 150, 56)
lan=icon('networking/Network_Interfaces.svg', 714, ROW-21, 48, 42, lbl('LAN NIC · hn1','192.168.100.84<br>gateway .81 = LAN_GW'))
v(lbl('opn101-vm1','192.168.100.4 · no public IP<br>Ubuntu · nginx :80'), 'rounded=1;arcSize=18;html=1;fillColor=#E95420;strokeColor=none;shadow=1;labelPosition=center;verticalLabelPosition=bottom;verticalAlign=top;align=center;fontSize=11;fontColor=#1B2A41;spacingTop=2;', 1112, ROW-28, 56, 56)
v('', 'image;aspect=fixed;html=1;image='+logo('ubuntu-cof-white.svg')+';', 1124, ROW-17, 32, 31)
icon('compute/Virtual_Machine.svg', 1158, ROW+16, 20, 19)

# Physical attachments (thin gray)
G='endArrow=none;html=1;strokeColor=#9AA7B8;strokeWidth=2;'
e(G, [(334,ROW),(416,ROW)]); e(G, [(464,ROW),(514,ROW)]); e(G, [(664,ROW),(714,ROW)])

# Outbound lane (green, solid) above the row, right to left
OUT=318
e(f'html=1;strokeColor={GREEN};strokeWidth=3;endArrow=block;endFill=1;endSize=8;', [(1140,ROW-30),(1140,OUT),(150,OUT),(150,ROW-50)])
badge('1', 890, OUT, GREEN); badge('2', 589, OUT, GREEN); badge('3', 380, OUT, GREEN)
v('<font color="#1E8E3E"><b>Outbound</b></font>', 'text;html=1;align=left;fontSize=11;', 960, OUT-24, 120, 20)

# Inbound lane (orange, dashed) below the row, left to right, into the VM
IN=520
e(f'html=1;strokeColor={ORANGE};strokeWidth=3;dashed=1;dashPattern=8 5;endArrow=block;endFill=1;endSize=8;', [(166,418),(182,418),(182,IN),(1260,IN),(1260,ROW),(1172,ROW)])
badge('A', 380, IN, ORANGE); badge('B', 589, IN, ORANGE); badge('C', 890, IN, ORANGE)
v('<font color="#E8710A"><b>Inbound :8080</b></font>', 'text;html=1;align=left;fontSize=11;', 960, IN+6, 120, 20)

# Bottom row: NSGs and route table
BOT=580
icon('networking/Network_Security_Groups.svg', 573, BOT, 32, 40, lbl('opn101-nva-nsg','on the WAN and LAN subnets'))
icon('networking/Route_Tables.svg', 1000, BOT, 40, 39, lbl('opn101-workload-rt','0.0.0.0/0 → 192.168.100.84'))
icon('networking/Network_Security_Groups.svg', 1205, BOT, 32, 40, lbl('opn101-workload-nsg','default rules + your rules'))

# Legend card
v('', 'rounded=1;arcSize=6;html=1;fillColor=#FFFFFF;strokeColor=#D5DEE8;shadow=1;', 196, 724, 1180, 136)
def step(b, color, text, x, y):
    badge(b, x+12, y+12, color)
    v(text, 'text;html=1;align=left;verticalAlign=middle;fontSize=12;fontColor=#1B2A41;', x+30, y, 520, 24)
v(f'<font color="{GREEN}"><b>━━  Outbound · Step 2</b></font>', 'text;html=1;align=left;fontSize=13;', 216, 732, 400, 22)
step('1', GREEN, 'UDR sends 0.0.0.0/0 to the OPNsense LAN NIC <font color="#5B6B7F">(2b)</font>', 216, 758)
step('2', GREEN, 'LAN rule passes the workload subnet <font color="#5B6B7F">(2c)</font>', 216, 786)
step('3', GREEN, 'Source NAT to the WAN address · static route back via LAN_GW <font color="#5B6B7F">(2d, 2e)</font>', 216, 814)
v(f'<font color="{ORANGE}"><b>╍╍  Inbound · Step 4</b></font>', 'text;html=1;align=left;fontSize=13;', 800, 732, 400, 22)
step('A', ORANGE, 'NSG allows TCP 8080 from your IP only <font color="#5B6B7F">(4c)</font>', 800, 758)
step('B', ORANGE, 'Destination NAT: WAN :8080 → 192.168.100.4:80 <font color="#5B6B7F">(4b)</font>', 800, 786)
step('C', ORANGE, 'Workload NSG allows TCP 80 · reply returns via the UDR <font color="#5B6B7F">(4c)</font>', 800, 814)

xml=('<mxfile host="drawio"><diagram id="opn101" name="OPNsense 101"><mxGraphModel dx="1400" dy="880" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="1" pageScale="1" pageWidth="1400" pageHeight="880" math="0" shadow="0"><root><mxCell id="0"/><mxCell id="1" parent="0"/>\n'
     +'\n'.join(cells)+'\n</root></mxGraphModel></diagram></mxfile>\n')
open('opnsense-101/diagram.drawio','w',encoding='utf-8',newline='\n').write(xml)
print(len(cells),'cells')
