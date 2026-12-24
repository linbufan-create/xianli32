"""Original vector illustration. All coordinates are in the local package plane."""


def chip():
    parts = ['''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 550">
<title>Illustration of a Xianli-32 processor package and routed signals</title>
<defs>
<linearGradient id="edge" x2="1" y2="0">
<stop stop-color="#236bca"/><stop offset=".48" stop-color="#142a50"/>
<stop offset=".5" stop-color="#3388bc"/><stop offset="1" stop-color="#064275"/></linearGradient>
<linearGradient id="face" x2=".9" y2=".9">
<stop stop-color="#275188"/><stop offset=".46" stop-color="#102844"/>
<stop offset="1" stop-color="#08172c"/></linearGradient>
<linearGradient id="metal"><stop stop-color="#5c89b7"/><stop offset=".56" stop-color="#c2edff"/>
<stop offset="1" stop-color="#337bbc"/></linearGradient>
<radialGradient id="fade"><stop offset=".52" stop-color="white"/><stop offset="1"/></radialGradient>
<mask id="cut"><ellipse cx="340" cy="275" rx="339" ry="272" fill="url(#fade)"/></mask>
<filter id="glow" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="5"/></filter>
<pattern id="grid" width="24" height="24" patternUnits="userSpaceOnUse">
<path d="M0 24V0H24" stroke="#286992" stroke-width=".8" fill="none"/>
<circle r="1.6" fill="#518caa"/></pattern>
</defs>
<g mask="url(#cut)">
<g transform="translate(340 303) scale(1 .62) rotate(36)">
<rect x="-560" y="-560" width="1120" height="1120" fill="url(#grid)"/>''']
    add = parts.append
    for side in range(4):
        add(f'<g transform="rotate({side * 90})">')
        for n in range(-10, 11):
            x = n * 14
            y = 180 + (abs(n) * 23 + side * 13) % 65
            dx = (50 + abs(n) * 5) * (1 if n >= 0 else -1)
            tail = 90 + (n * 41 + side * 89) % 135
            path = f'M{x} 139V{y}l{dx} {abs(dx)}v{tail}'
            lit = (n + side) % 5 == 0
            tone = '#43eaff' if lit else ('#317de4' if n % 3 == 0 else '#1d5587')
            if lit:
                add(f'<path d="{path}" fill="none" stroke="#009fff" stroke-width="9" filter="url(#glow)"/>')
            add(f'<path d="{path}" fill="none" stroke="{tone}" stroke-width="1.8"/>')
            add(f'<circle cx="{x}" cy="{y}" r="{3 if lit else 2}" fill="{tone}"/>')
            add(f'<circle cx="{x+dx}" cy="{y+abs(dx)+tail}" r="4" stroke="{tone}" fill="#09162c"/>')
        add('</g>')
    add('</g></g>')

    def layer(y, radius, fill, stroke, width=1):
        add(f'<g transform="translate(340 {y}) scale(1 .62) rotate(36)">')
        add(f'<rect x="{-radius}" y="{-radius}" width="{2*radius}" height="{2*radius}" rx="12" fill="{fill}" stroke="{stroke}" stroke-width="{width}"/>')
        add('</g>')

    for y in range(307, 292, -3):
        layer(y, 158, 'url(#edge)', '#205699')
    layer(291, 158, '#071e37', '#6ddffb', 2)
    for side in range(4):
        add(f'<g transform="translate(340 287) scale(1 .62) rotate({36+90*side})">')
        for x in range(-140, 141, 10):
            add(f'<rect x="{x-3}" y="130" width="6" height="37" rx="2" fill="url(#metal)"/>')
        add('</g>')
    for y in range(282, 241, -2):
        layer(y, 141, 'url(#edge)', '#122e54')
    for y in (277, 248):
        layer(y, 142, 'none', '#3ddfff', 3)
    layer(239, 142, 'url(#face)', '#93e5ff', 2)
    layer(239, 132, 'none', '#5399cf')
    layer(239, 116, 'none', '#255c8c')
    add('''<g transform="translate(340 239) scale(1 .62) rotate(36)" fill="#b8eaff" font-family="monospace">
<circle cx="-120" cy="-120" r="5" fill="#48f4ff"/>
<path d="M-30-74 14-19H31L-13-74Z" fill="#edfaff"/>
<path d="M13-74H30L9-48 1-59ZM-11-43-3-32-14-19H-31Z" fill="#3de9ff"/>
<text text-anchor="middle" y="31" fill="#eefaff" font-family="Arial,sans-serif" font-size="40" font-weight="700" letter-spacing="1">XIANLI-32</text>
<text text-anchor="middle" y="62" font-size="12" letter-spacing="4">FPGA CORE</text>
<path d="M-85 90H85" stroke="#5486ac"/>''')
    for i in range(44):
        add(f'<rect x="{-84+i*4}" y="98" width="{1+i%3}" height="10" opacity=".55"/>')
    add('</g></svg>')
    return ''.join(parts)
