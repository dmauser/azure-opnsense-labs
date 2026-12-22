# Shared helpers for the lab diagram generators (gen-*.py). Run the generators from the repo root:
#   python .claude/skills/lab-diagram/gen-wireguard.py
# example-opnsense-101.py has the same helpers inline; these add the house-style building blocks.
from xml.sax.saxutils import escape
import base64

LOGOS = '.claude/skills/lab-diagram/logos/'
FONT = 'fontFamily=Segoe UI;'
NAVY = '#0B2545'; GREEN = '#1E8E3E'; ORANGE = '#E8710A'; BLUE = '#1A73E8'; PURPLE = '#7B3FA0'
WAN = '#B5452B'; LAN = '#2E7D4F'; WORK = '#2B5C8A'; GRAY = '#5B6B7F'


def logo(name):
    # draw.io embeds images as data:image/svg+xml,<base64> (no ";base64": ";" separates style keys)
    return 'data:image/svg+xml,' + base64.b64encode(open(LOGOS + name, 'rb').read()).decode()


class Diagram:
    def __init__(self, did, name, width, height):
        self.did, self.name, self.w, self.h = did, name, width, height
        self.cells = []; self.n = 0

    def nid(self):
        self.n += 1; return f'c{self.n}'

    def v(self, value, style, x, y, w, h):
        cid = self.nid()
        self.cells.append(f'<mxCell id="{cid}" value="{escape(value, {chr(34): "&quot;"})}" style="{FONT}{style}" vertex="1" parent="1"><mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry"/></mxCell>')
        return cid

    def e(self, style, pts):
        cid = self.nid(); (sx, sy) = pts[0]; (tx, ty) = pts[-1]
        mids = ''.join(f'<mxPoint x="{x}" y="{y}"/>' for x, y in pts[1:-1])
        arr = f'<Array as="points">{mids}</Array>' if mids else ''
        self.cells.append(f'<mxCell id="{cid}" value="" style="{FONT}{style}" edge="1" parent="1"><mxGeometry relative="1" as="geometry"><mxPoint x="{sx}" y="{sy}" as="sourcePoint"/><mxPoint x="{tx}" y="{ty}" as="targetPoint"/>{arr}</mxGeometry></mxCell>')

    # ---- building blocks -------------------------------------------------
    def icon(self, img, x, y, w, h, label='', pos='bottom'):
        lp = {'bottom': 'labelPosition=center;verticalLabelPosition=bottom;verticalAlign=top;align=center;',
              'top': 'labelPosition=center;verticalLabelPosition=top;verticalAlign=bottom;align=center;',
              'right': 'labelPosition=right;verticalLabelPosition=middle;verticalAlign=middle;align=left;spacingLeft=6;',
              'left': 'labelPosition=left;verticalLabelPosition=middle;verticalAlign=middle;align=right;spacingRight=6;'}[pos]
        return self.v(label, f'image;aspect=fixed;html=1;points=[];image=img/lib/azure2/{img};{lp}fontSize=11;fontColor=#1B2A41;spacingTop=2;', x, y, w, h)

    def text(self, html, x, y, w, h, align='left', size=11):
        self.v(html, f'text;html=1;align={align};verticalAlign=top;fontSize={size};fontColor=#1B2A41;', x, y, w, h)

    def badge(self, txt, x, y, color):
        self.v(txt, f'ellipse;html=1;fillColor={color};strokeColor=#FFFFFF;strokeWidth=2;fontColor=#FFFFFF;fontStyle=1;fontSize=12;shadow=1;', x - 12, y - 12, 24, 24)

    def background(self, title, tagline, subtitle):
        self.v('', 'rounded=0;fillColor=#F6F8FB;strokeColor=none;', 0, 0, self.w, self.h)
        self.v('', f'rounded=0;fillColor={NAVY};strokeColor=none;', 0, 0, self.w, 74)
        self.v(f'<font style="font-size:22px" color="#FFFFFF"><b>{title}</b></font><font style="font-size:22px" color="#9FB3C8">&nbsp;&nbsp;·&nbsp;&nbsp;{tagline}</font><br><font style="font-size:12px" color="#9FB3C8">{subtitle}</font>',
               'text;html=1;align=left;verticalAlign=middle;spacingLeft=4;', 28, 8, self.w - 100, 58)

    def cloud(self, label, x, y, w=140, h=96):
        self.v(f'<b>{label}</b>', 'ellipse;shape=cloud;html=1;fillColor=#FFFFFF;strokeColor=#9AA7B8;strokeWidth=1.5;fontSize=14;fontColor=#1B2A41;shadow=1;', x, y, w, h)

    def rg(self, name, x, y, w, h):
        self.v('', 'rounded=1;arcSize=1;html=1;fillColor=none;strokeColor=#9AA7B8;dashed=1;dashPattern=6 4;strokeWidth=1.5;', x, y, w, h)
        self.icon('general/Resource_Groups.svg', x + 14, y + 10, 22, 22, f'<b>{name}</b>', 'right')

    def vnet(self, name, cidr, x, y, w, h):
        self.v('', 'rounded=1;arcSize=1;html=1;fillColor=#EAF2FB;strokeColor=#0078D4;strokeWidth=1.5;', x, y, w, h)
        self.icon('networking/Virtual_Networks.svg', x + 16, y + 12, 30, 18, f'<b>{name}</b>&nbsp;&nbsp;<font color="{GRAY}">{cidr}</font>', 'right')

    def subnet(self, title, cidr, x, y, w, h, color):
        self.v(f'<font color="#FFFFFF"><b>{title}</b>&nbsp;&nbsp;{cidr}</font>', f'swimlane;html=1;rounded=1;arcSize=3;startSize=30;fillColor={color};swimlaneFillColor=#FFFFFF;strokeColor={color};fontSize=12;align=left;spacingLeft=10;shadow=1;', x, y, w, h)

    def opnsense(self, cx, cy, lines, w=150, h=132):
        """Dark firewall card centred on (cx, cy): OPNsense logo, Azure VM badge, text lines."""
        x = cx - w // 2; y = cy - h // 2
        self.v('', 'rounded=1;arcSize=8;html=1;fillColor=#10233F;strokeColor=#10233F;shadow=1;', x, y, w, h)
        self.v('', 'image;aspect=fixed;html=1;image=' + logo('opnsense-icon.svg') + ';', cx - 18, y + 8, 36, 36)
        self.icon('compute/Virtual_Machine.svg', x + w - 26, y + 4, 20, 19)
        first, *rest = lines
        body = f'<font color="#FFFFFF"><b>{first}</b></font>' + (f'<br><font color="#9FB3C8">{"<br>".join(rest)}</font>' if rest else '')
        self.v(body, 'text;html=1;align=center;verticalAlign=top;fontSize=11;', x, y + 52, w, h - 54)

    def ubuntu(self, cx, cy, name, detail):
        """Orange Ubuntu tile centred on (cx, cy), label below, Azure VM corner badge."""
        self.v(f'<b>{name}</b><br><font color="{GRAY}">{detail}</font>', 'rounded=1;arcSize=18;html=1;fillColor=#E95420;strokeColor=none;shadow=1;labelPosition=center;verticalLabelPosition=bottom;verticalAlign=top;align=center;fontSize=11;fontColor=#1B2A41;spacingTop=2;', cx - 28, cy - 28, 56, 56)
        self.v('', 'image;aspect=fixed;html=1;image=' + logo('ubuntu-cof-white.svg') + ';', cx - 16, cy - 17, 32, 31)
        self.icon('compute/Virtual_Machine.svg', cx + 18, cy + 16, 20, 19)

    def wire(self, pts):
        self.e('endArrow=none;html=1;strokeColor=#9AA7B8;strokeWidth=2;', pts)

    def path(self, pts, color, dashed=False):
        d = 'dashed=1;dashPattern=8 5;' if dashed else ''
        self.e(f'html=1;strokeColor={color};strokeWidth=3;{d}endArrow=block;endFill=1;endSize=8;', pts)

    def legend(self, x, y, w, h, columns):
        """columns: list of (x, title_html, [(badge, color, text_html), ...])"""
        self.v('', 'rounded=1;arcSize=6;html=1;fillColor=#FFFFFF;strokeColor=#D5DEE8;shadow=1;', x, y, w, h)
        for cx, title, rows in columns:
            self.v(title, 'text;html=1;align=left;fontSize=13;', cx, y + 8, 520, 22)
            for i, (b, color, txt) in enumerate(rows):
                ry = y + 34 + i * 28
                self.badge(b, cx + 12, ry + 12, color)
                self.v(txt, 'text;html=1;align=left;verticalAlign=middle;fontSize=12;fontColor=#1B2A41;', cx + 30, ry, 540, 24)

    def save(self, path):
        xml = (f'<mxfile host="drawio"><diagram id="{self.did}" name="{self.name}"><mxGraphModel dx="{self.w}" dy="{self.h}" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="1" pageScale="1" pageWidth="{self.w}" pageHeight="{self.h}" math="0" shadow="0"><root><mxCell id="0"/><mxCell id="1" parent="0"/>\n'
               + '\n'.join(self.cells) + '\n</root></mxGraphModel></diagram></mxfile>\n')
        open(path, 'w', encoding='utf-8', newline='\n').write(xml)
        print(path, len(self.cells), 'cells')
