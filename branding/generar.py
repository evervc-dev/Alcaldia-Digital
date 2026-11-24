#!/usr/bin/env python3
"""Logo propio de «Alcaldía Digital» (proyecto académico): corona de 14 estrellas, edificio municipal y ramas de circuito. No usa el escudo nacional."""
from math import cos, sin, pi
AZ, CE = "#111E60", "#2F6FDE"
def estrella(cx, cy, r, c):
    p = [(cx + (r if i % 2 == 0 else r * .42) * sin(i * pi / 5), cy - (r if i % 2 == 0 else r * .42) * cos(i * pi / 5)) for i in range(10)]
    return f'<polygon fill="{c}" points="' + " ".join(f"{x:.1f},{y:.1f}" for x, y in p) + '"/>'
def emblema(A=AZ, C=CE, F="#fff"):
    o = [estrella(200 + 168 * sin(2 * pi * i / 14), 200 - 168 * cos(2 * pi * i / 14), 15, A) for i in range(14)]
    # edificio: frontón, friso, columnas y gradas
    o.append(f'<path fill="{A}" d="M200 98 L286 152 H114 Z"/><circle cx="200" cy="133" r="11" fill="{F}"/><circle cx="200" cy="133" r="5" fill="{C}"/>')
    o.append(f'<rect x="120" y="158" width="160" height="12" fill="{A}"/>')
    for x in (130, 166, 202, 238): o.append(f'<rect x="{x}" y="176" width="32" height="5" fill="{A}"/><rect x="{x+6}" y="181" width="20" height="52" fill="{A}"/><rect x="{x}" y="233" width="32" height="5" fill="{A}"/>')
    o.append(f'<rect x="116" y="244" width="168" height="9" fill="{A}"/><rect x="104" y="257" width="192" height="9" fill="{A}"/>')
    # ramas de circuito (en lugar de laurel)
    for s in (1, -1):
        X = lambda x: 200 + s * x
        o.append(f'<g fill="none" stroke="{C}" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"><path d="M{X(8)} 304 C{X(60)} 304 {X(116)} 284 {X(122)} 226 V178"/><path d="M{X(44)} 299 V280"/><path d="M{X(82)} 285 L{X(90)} 302"/><path d="M{X(110)} 256 L{X(128)} 262"/><path d="M{X(121)} 214 L{X(138)} 208"/></g>')
        for x, y in ((122, 174), (44, 278), (91, 305), (131, 263), (141, 207)): o.append(f'<circle cx="{X(x)}" cy="{y}" r="7" fill="{F}" stroke="{C}" stroke-width="5"/>')
    o.append(f'<circle cx="200" cy="304" r="9" fill="{A}"/>')
    return "".join(o)
def svg(w, h, b): return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" role="img" aria-label="Alcaldía Digital">{b}</svg>\n'
open("emblema.svg", "w").write(svg(400, 400, emblema()))
open("emblema-claro.svg", "w").write(svg(400, 400, emblema("#FFFFFF", "#9DC1FF", "#111E60")))
T = f'<g font-family="Trajan Pro, Cinzel, Liberation Serif, Georgia, serif" fill="{AZ}" text-anchor="middle"><text x="300" y="470" font-size="62" letter-spacing="3">ALCALDÍA</text><text x="300" y="536" font-size="62" letter-spacing="3">DIGITAL</text></g>'
open("logo.svg", "w").write(svg(600, 570, f'<g transform="translate(100,10)">{emblema()}</g>' + T))
