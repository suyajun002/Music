#!/usr/bin/env python3
"""Generate the dreamy Music icon family.

Source of truth for:
  - design/icons/source/*.svg   (1024, static)
  - design/icons/*-1024.png     (1024, static)
  - design/icons/*-60.png       (60, home-screen check)
  - mocks/dreamy-icon-motion.html (animated concept, 4 cards + 60px row)

Geometry is authored on a 512 grid and exported at 1024.

Two renderer pitfalls this file already avoids:
  * rsvg-convert produces magenta fringes when a blur filter is put on a
    group that also carries opacity. Blur individual elements instead.
  * A CSS animation class must not sit on an element that also has a static
    transform attribute: the animation transform replaces it. Nest the
    animated group inside the positioned group.
"""
from __future__ import annotations

import base64
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent
ICON_DIR = ROOT / "icons"
SRC_DIR = ICON_DIR / "source"
MOCK = ROOT.parent / "mocks" / "dreamy-icon-motion.html"

W = 512


def defs(p: str) -> str:
    return f"""
<defs>
  <radialGradient id="{p}bg" cx="50%" cy="28%" r="82%">
    <stop offset="0" stop-color="#E6D7FF"/>
    <stop offset=".24" stop-color="#C2A5F5"/>
    <stop offset=".52" stop-color="#9776DF"/>
    <stop offset=".78" stop-color="#7758CA"/>
    <stop offset="1" stop-color="#563CA4"/>
  </radialGradient>
  <linearGradient id="{p}irid" gradientUnits="userSpaceOnUse" x1="70" y1="48" x2="452" y2="466">
    <stop offset="0" stop-color="#FFD9F4"/>
    <stop offset=".26" stop-color="#CDB9FF"/>
    <stop offset=".5" stop-color="#9FE6FF"/>
    <stop offset=".72" stop-color="#EFD4FF"/>
    <stop offset="1" stop-color="#FFBFDF"/>
  </linearGradient>
  <linearGradient id="{p}note" gradientUnits="userSpaceOnUse" x1="-104" y1="-58" x2="78" y2="136">
    <stop offset="0" stop-color="#FFFFFF"/>
    <stop offset=".1" stop-color="#F2E4FF"/>
    <stop offset=".3" stop-color="#C9E9FF"/>
    <stop offset=".5" stop-color="#D8C2FF"/>
    <stop offset=".72" stop-color="#FFC9E6"/>
    <stop offset="1" stop-color="#9E6FD8"/>
  </linearGradient>
  <linearGradient id="{p}cupOuter" x1="18%" y1="0%" x2="82%" y2="100%">
    <stop offset="0" stop-color="#CDB8FF"/>
    <stop offset=".34" stop-color="#9C7FE6"/>
    <stop offset=".72" stop-color="#6E52C4"/>
    <stop offset="1" stop-color="#55399F"/>
  </linearGradient>
  <linearGradient id="{p}cupIn" x1="22%" y1="0%" x2="78%" y2="100%">
    <stop offset="0" stop-color="#EDE0FF"/>
    <stop offset=".28" stop-color="#D3BCFF"/>
    <stop offset=".6" stop-color="#AA8BEC"/>
    <stop offset=".84" stop-color="#805FD2"/>
    <stop offset="1" stop-color="#6749B8"/>
  </linearGradient>
  <radialGradient id="{p}disc" cx="38%" cy="28%" r="82%">
    <stop offset="0" stop-color="#A78DEB"/>
    <stop offset=".42" stop-color="#7E60D2"/>
    <stop offset=".78" stop-color="#573CAB"/>
    <stop offset="1" stop-color="#3F2A86"/>
  </radialGradient>
  <linearGradient id="{p}sheen" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity=".55"/>
    <stop offset=".38" stop-color="#FFFFFF" stop-opacity=".05"/>
    <stop offset=".72" stop-color="#FFFFFF" stop-opacity=".18"/>
    <stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>
  </linearGradient>
  <linearGradient id="{p}cloud" gradientUnits="userSpaceOnUse" x1="0" y1="428" x2="0" y2="516">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity=".96"/>
    <stop offset=".34" stop-color="#F6EFFF" stop-opacity=".78"/>
    <stop offset="1" stop-color="#D3BDFF" stop-opacity=".30"/>
  </linearGradient>
  <radialGradient id="{p}aurPink" cx="50%" cy="50%" r="50%">
    <stop offset="0" stop-color="#FFB4EE" stop-opacity=".34"/>
    <stop offset=".52" stop-color="#FFB4EE" stop-opacity=".13"/>
    <stop offset="1" stop-color="#FFB4EE" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="{p}aurCyan" cx="50%" cy="50%" r="50%">
    <stop offset="0" stop-color="#8FE4FF" stop-opacity=".28"/>
    <stop offset=".55" stop-color="#8FE4FF" stop-opacity=".10"/>
    <stop offset="1" stop-color="#8FE4FF" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="{p}aurLav" cx="50%" cy="50%" r="50%">
    <stop offset="0" stop-color="#E2CCFF" stop-opacity=".32"/>
    <stop offset=".58" stop-color="#E2CCFF" stop-opacity=".12"/>
    <stop offset="1" stop-color="#E2CCFF" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="{p}halo" cx="50%" cy="50%" r="50%">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity=".16"/>
    <stop offset=".5" stop-color="#FFFFFF" stop-opacity=".05"/>
    <stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="{p}cloudRim" x1="0" y1="0" x2="1" y2="0">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity="0"/>
    <stop offset=".16" stop-color="#FFFFFF" stop-opacity=".68"/>
    <stop offset=".84" stop-color="#FFFFFF" stop-opacity=".68"/>
    <stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>
  </linearGradient>
  <radialGradient id="{p}rayG" gradientUnits="userSpaceOnUse" cx="256" cy="246" r="232">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity=".40"/>
    <stop offset=".32" stop-color="#FFFFFF" stop-opacity=".20"/>
    <stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="{p}vig" cx="50%" cy="40%" r="76%">
    <stop offset=".58" stop-color="#3D2488" stop-opacity="0"/>
    <stop offset="1" stop-color="#37207E" stop-opacity=".34"/>
  </radialGradient>
  <radialGradient id="{p}moon" cx="38%" cy="30%" r="78%">
    <stop offset="0" stop-color="#FFFDF4"/>
    <stop offset=".52" stop-color="#FFEBC2"/>
    <stop offset="1" stop-color="#EFC69F"/>
  </radialGradient>
  <filter id="{p}soft" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="9"/></filter>
  <filter id="{p}b1" x="-40%" y="-40%" width="180%" height="180%"><feGaussianBlur stdDeviation="1.4"/></filter>
  <filter id="{p}b3" x="-40%" y="-40%" width="180%" height="180%"><feGaussianBlur stdDeviation="3.2"/></filter>
  <filter id="{p}b6" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="6"/></filter>
  <filter id="{p}b12" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="12"/></filter>
  <filter id="{p}b20" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="20"/></filter>
  <mask id="{p}moonMask" maskUnits="userSpaceOnUse" x="40" y="50" width="100" height="100">
    <rect x="40" y="50" width="100" height="100" fill="#000"/>
    <circle cx="88" cy="98" r="31" fill="#fff"/>
    <circle cx="103" cy="87" r="27" fill="#000"/>
  </mask>
</defs>"""


def star(x: float, y: float, r: float, cls: str = "twinkle", op: float = 1.0) -> str:
    k1, k2 = r * 0.13, r * 0.34
    return (
        f'<path class="{cls}" opacity="{op}" fill="#fff" d="'
        f"M{x} {y-r} C{x+k1} {y-k2} {x+k2} {y-k1} {x+r} {y} "
        f"C{x+k2} {y+k1} {x+k1} {y+k2} {x} {y+r} "
        f"C{x-k1} {y+k2} {x-k2} {y+k1} {x-r} {y} "
        f"C{x-k2} {y-k1} {x-k1} {y-k2} {x} {y-r} Z\"/>"
    )


def sparkle_group(p: str, spec: list[tuple[float, float, float, str, float]]) -> str:
    out = ['<g>']
    for x, y, r, cls, op in spec:
        out.append(f'<circle cx="{x}" cy="{y}" r="{r*1.7:.1f}" fill="#fff" opacity="{op*0.12:.2f}" filter="url(#{p}b6)"/>')
        out.append(star(x, y, r, cls, op))
    out.append('</g>')
    return "\n".join(out)


def aurora(p: str) -> str:
    return f"""
<ellipse class="aurora" cx="96" cy="112" rx="262" ry="208" fill="url(#{p}aurPink)"/>
<ellipse class="aurora aurora2" cx="442" cy="158" rx="246" ry="212" fill="url(#{p}aurCyan)"/>
<ellipse class="aurora aurora3" cx="258" cy="348" rx="308" ry="238" fill="url(#{p}aurLav)"/>
<ellipse cx="256" cy="128" rx="272" ry="198" fill="url(#{p}halo)"/>"""


def cloud_back(p: str) -> str:
    return f"""
<g class="cloudBack" fill="#FFFFFF">
  <ellipse cx="54" cy="474" rx="132" ry="54" fill-opacity=".30" filter="url(#{p}b12)"/>
  <ellipse cx="232" cy="490" rx="182" ry="60" fill-opacity=".30" filter="url(#{p}b12)"/>
  <ellipse cx="458" cy="470" rx="142" ry="54" fill-opacity=".30" filter="url(#{p}b12)"/>
</g>"""


def cloud_front(p: str) -> str:
    top = ("M-30 512 L-30 492 "
           "C -6 476 14 470 38 476 "
           "C 42 444 72 428 98 444 "
           "C 112 414 150 410 168 438 "
           "C 186 410 226 410 242 440 "
           "C 262 414 300 416 316 444 "
           "C 338 420 374 428 384 454 "
           "C 408 438 436 448 446 470 "
           "C 474 464 502 478 542 496 L542 512 Z")
    rim = ("M-18 492 C -2 480 14 476 32 480 "
           "C 38 450 66 436 92 450 "
           "C 108 422 144 418 162 444 "
           "C 182 418 220 418 236 446 "
           "C 256 420 294 422 310 450 "
           "C 332 428 366 436 376 460 "
           "C 402 446 430 456 440 476 "
           "C 470 472 498 486 528 498")
    return f"""
<g class="cloudFront">
  <ellipse cx="256" cy="478" rx="250" ry="44" fill="#FFFFFF" opacity=".12" filter="url(#{p}b20)"/>
  <path d="{top}" fill="url(#{p}cloud)" filter="url(#{p}b1)"/>
  <path d="{rim}" fill="none" stroke="url(#{p}cloudRim)" stroke-width="2.6" stroke-linecap="round" filter="url(#{p}b1)"/>
  <path d="{rim}" fill="none" stroke="#5F42B4" stroke-opacity=".12" stroke-width="8" stroke-linecap="round" transform="translate(0,9)" filter="url(#{p}b6)"/>
</g>"""


def contact_shadow(p: str) -> str:
    return (f'<ellipse cx="256" cy="414" rx="176" ry="30" fill="#432A93" opacity=".30" '
            f'filter="url(#{p}b12)"/>')


def cup(p: str, cx: float, cy: float = 338.0, tilt: float = 0.0) -> str:
    x, y, w, h = cx - 42, cy - 62, 84, 124
    return f"""
<g transform="rotate({tilt} {cx} {cy})">
  <rect x="{x+3}" y="{y+10}" width="{w}" height="{h}" rx="40" fill="#3F2789" opacity=".38" filter="url(#{p}b6)"/>
  <rect x="{x}" y="{y}" width="{w}" height="{h}" rx="40" fill="url(#{p}cupOuter)"/>
  <rect x="{x+4.5}" y="{y+4.5}" width="{w-9}" height="{h-9}" rx="35.5" fill="url(#{p}cupIn)"/>
  <rect x="{x+4.5}" y="{y+4.5}" width="{w-9}" height="{h-9}" rx="35.5" fill="none" stroke="#FFFFFF" stroke-opacity=".55" stroke-width="1.6"/>
  <rect x="{x+14}" y="{y+22}" width="9" height="46" rx="4.5" fill="#FFFFFF" opacity=".20" filter="url(#{p}b3)"/>
  <ellipse cx="{cx}" cy="{y+h-13}" rx="25" ry="8" fill="#4A2F9C" opacity=".30" filter="url(#{p}b3)"/>
  <rect x="{x+10}" y="{y+10}" width="{w-20}" height="{h-20}" rx="30" fill="none" stroke="#4F349E" stroke-opacity=".20" stroke-width="2.5"/>
  <rect x="{x+12}" y="{y+12}" width="{w-24}" height="{h-24}" rx="28" fill="none" stroke="#FFFFFF" stroke-opacity=".20" stroke-width="1"/>
</g>"""


def headphones(p: str) -> str:
    band = "M112 302 A144 144 0 0 1 400 302"
    return f"""
<path d="{band}" fill="none" stroke="#6A4CC0" stroke-opacity=".42" stroke-width="38" stroke-linecap="round" filter="url(#{p}b12)"/>
<path d="{band}" fill="none" stroke="#6A4CC0" stroke-width="30" stroke-linecap="round"/>
<path d="{band}" fill="none" stroke="url(#{p}irid)" stroke-width="22" stroke-linecap="round"/>
<path d="M118 296 A138 138 0 0 1 394 296" fill="none" stroke="#FFFFFF" stroke-opacity=".62" stroke-width="4" stroke-linecap="round" filter="url(#{p}b1)"/>
<path d="M124 318 A132 132 0 0 1 388 318" fill="none" stroke="#5B3FAE" stroke-opacity=".28" stroke-width="4" stroke-linecap="round" filter="url(#{p}b1)"/>
{cup(p, 128, tilt=-4)}
{cup(p, 384, tilt=4)}"""


def note(p: str, x: float, y: float, s: float, anim: str = "float") -> str:
    body = """
<rect x="-58" y="-34" width="16" height="138" rx="8"/>
<rect x="48" y="-40" width="16" height="144" rx="8"/>
<path d="M-58 -38 C -20 -41 14 -43 64 -46 L64 -33 C 14 -32 -20 -30 -58 -26 Z"/>
<path d="M-58 -18 C -20 -21 14 -23 64 -26 L64 -16 C 14 -15 -20 -13 -58 -10 Z"/>
<ellipse cx="-67" cy="108" rx="27" ry="18.5" transform="rotate(-18 -67 108)"/>
<ellipse cx="48" cy="108" rx="27" ry="18.5" transform="rotate(-18 48 108)"/>"""
    shadow_body = (
        body.replace("<rect ", f'<rect filter="url(#{p}soft)" ')
        .replace("<path ", f'<path filter="url(#{p}soft)" ')
        .replace("<ellipse ", f'<ellipse filter="url(#{p}soft)" ')
    )
    return f"""
<g transform="translate({x} {y}) scale({s})">
  <g class="{anim}">
   <g class="sway">
    <g transform="translate(0,13)" fill="#3F2789" opacity=".34">{shadow_body}</g>
    <g fill="url(#{p}note)" stroke="#FFFFFF" stroke-opacity=".9" stroke-width="2.4">{body}</g>
    <path d="M-50 -30 C -16 -34 16 -36 56 -38" fill="none" stroke="#FFFFFF" stroke-opacity=".55" stroke-width="2" stroke-linecap="round"/>
    <ellipse cx="-73" cy="103" rx="11" ry="6.5" fill="#FFFFFF" opacity=".5" transform="rotate(-18 -73 103)"/>
    <ellipse cx="42" cy="103" rx="11" ry="6.5" fill="#FFFFFF" opacity=".5" transform="rotate(-18 42 103)"/>
   </g>
  </g>
</g>"""


def pulse_arcs(p: str) -> str:
    arcs = []
    for i, (r, op, sw) in enumerate([(70, .55, 5.0), (92, .36, 4.4), (114, .22, 3.8)]):
        x = 128 - (r * 0.5)
        y1 = 338 - (r * 0.866)
        y2 = 338 + (r * 0.866)
        arcs.append(
            f'<path class="pulse p{i}" d="M{x:.1f} {y1:.1f} A {r} {r} 0 0 0 {x:.1f} {y2:.1f}" '
            f'fill="none" stroke="url(#{p}irid)" stroke-opacity="{op}" stroke-width="{sw}" stroke-linecap="round"/>'
        )
        x2 = 512 - x
        arcs.append(
            f'<path class="pulse p{i}" d="M{x2:.1f} {y1:.1f} A {r} {r} 0 0 1 {x2:.1f} {y2:.1f}" '
            f'fill="none" stroke="url(#{p}irid)" stroke-opacity="{op}" stroke-width="{sw}" stroke-linecap="round"/>'
        )
    return "\n".join(arcs)


def record(p: str) -> str:
    return f"""
<ellipse cx="252" cy="382" rx="164" ry="36" fill="#3B2184" opacity=".34" filter="url(#{p}b12)"/>
<g transform="translate(256 322) rotate(-14)">
  <g transform="scale(1 .69)">
    <circle r="166" fill="url(#{p}disc)"/>
    <circle r="166" fill="none" stroke="#2E1B68" stroke-opacity=".55" stroke-width="2.5"/>
    <circle r="162" fill="url(#{p}sheen)" opacity=".38"/>
    <g fill="none" stroke="#FFFFFF">
      <circle r="145" stroke-opacity=".15" stroke-width="1.6"/>
      <circle r="126" stroke-opacity=".13" stroke-width="1.6"/>
      <circle r="106" stroke-opacity=".11" stroke-width="1.6"/>
      <circle r="86" stroke-opacity=".09" stroke-width="1.6"/>
    </g>
    <circle r="162" fill="none" stroke="url(#{p}irid)" stroke-opacity=".85" stroke-width="5"/>
    <g class="dash" fill="none" stroke-linecap="round">
      <circle r="153" stroke="url(#{p}irid)" stroke-opacity=".75" stroke-width="4" stroke-dasharray="210 783"/>
      <circle r="134" stroke="#FFFFFF" stroke-opacity=".40" stroke-width="2" stroke-dasharray="80 787"/>
    </g>
    <circle r="47" fill="url(#{p}irid)" opacity=".92"/>
    <circle r="47" fill="none" stroke="#FFFFFF" stroke-opacity=".62" stroke-width="1.6"/>
    <circle r="8" fill="#36207A"/>
    <ellipse cx="-64" cy="-92" rx="62" ry="24" fill="#FFFFFF" opacity=".14" filter="url(#{p}b12)" transform="rotate(-28 -64 -92)"/>
  </g>
</g>"""


def rays(p: str) -> str:
    stroke = f"url(#{p}rayG)"
    return f"""
<g class="ray" fill="none" stroke="{stroke}" stroke-linecap="round">
  <path d="M256 246V62" stroke-width="11"/>
  <path d="M256 246L370 102" stroke-width="8"/>
  <path d="M256 246L142 102" stroke-width="8"/>
  <path d="M256 246L424 170" stroke-width="6"/>
  <path d="M256 246L88 170" stroke-width="6"/>
  <path d="M256 246L442 266" stroke-width="5"/>
  <path d="M256 246L70 266" stroke-width="5"/>
</g>
<circle cx="256" cy="246" r="64" fill="#FFFFFF" opacity=".22" filter="url(#{p}b20)"/>
<circle cx="256" cy="246" r="7" fill="#FFFFFF" opacity=".62"/>"""


def moon(p: str) -> str:
    return f"""
<g class="floatSlow">
  <circle cx="88" cy="98" r="48" fill="#FFF2C4" opacity=".30" filter="url(#{p}b12)"/>
  <circle cx="88" cy="98" r="31" fill="url(#{p}moon)" mask="url(#{p}moonMask)"/>
</g>"""


def concept_breathe(p: str) -> str:
    return f"""
{aurora(p)}
{cloud_back(p)}
{contact_shadow(p)}
<g class="breathe">{headphones(p)}</g>
{note(p, 256, 318, .74)}
{cloud_front(p)}
{sparkle_group(p, [(78, 96, 16, "twinkle", .95), (424, 88, 13, "twinkle2", .85), (356, 148, 8, "pop", .70), (150, 170, 6, "twinkle", .55)])}
<rect width="512" height="512" fill="url(#{p}vig)"/>"""


def concept_pulse(p: str) -> str:
    return f"""
{aurora(p)}
{cloud_back(p)}
{pulse_arcs(p)}
{contact_shadow(p)}
<g class="breathe"><g transform="rotate(-5 256 330)">{headphones(p)}</g></g>
{note(p, 250, 326, .68)}
{cloud_front(p)}
{sparkle_group(p, [(92, 112, 14, "twinkle2", .9), (420, 104, 17, "twinkle", .95), (394, 196, 7, "pop", .6), (130, 212, 6, "twinkle2", .5)])}
<rect width="512" height="512" fill="url(#{p}vig)"/>"""


def concept_vinyl(p: str) -> str:
    return f"""
{aurora(p)}
{cloud_back(p)}
{record(p)}
{note(p, 256, 192, .68)}
<g fill="none" stroke="#FFFFFF" stroke-opacity=".20" stroke-width="2" stroke-dasharray="2 12">
  <ellipse cx="256" cy="330" rx="222" ry="150"/>
</g>
{cloud_front(p)}
{sparkle_group(p, [(96, 118, 15, "twinkle", .9), (414, 96, 12, "twinkle2", .8), (358, 168, 7, "pop", .6), (146, 286, 6, "twinkle2", .5)])}
<rect width="512" height="512" fill="url(#{p}vig)"/>"""


def concept_bloom(p: str) -> str:
    return f"""
{aurora(p)}
{rays(p)}
{cloud_back(p)}
{moon(p)}
<circle cx="256" cy="268" r="132" fill="none" stroke="#FFFFFF" stroke-opacity=".24" stroke-width="2" stroke-dasharray="3 13"/>
{note(p, 256, 280, .90, "breathe")}
{cloud_front(p)}
{sparkle_group(p, [(150, 138, 14, "twinkle2", .9), (392, 122, 18, "twinkle", .95), (424, 262, 8, "pop", .65), (186, 350, 7, "twinkle", .55)])}
<rect width="512" height="512" fill="url(#{p}vig)"/>"""


CONCEPTS = [
    ("61-dreamy-breathe", "a", "01 呼吸蓄能", "Idle &amp; Breath", concept_breathe),
    ("62-dreamy-pulse", "b", "02 音律律动", "Rhythmic Pulse", concept_pulse),
    ("63-dreamy-vinyl", "c", "03 旋律流转", "Swirling Harmony", concept_vinyl),
    ("64-dreamy-bloom", "d", "04 梦幻绽放", "Sparkle &amp; Loop", concept_bloom),
]


def build_svg(prefix: str, body: str, width: int = 1024, style: str = "") -> str:
    style_tag = f"<style>{style}</style>" if style else ""
    return (
        f'<svg width="{width}" height="{width}" viewBox="0 0 512 512" '
        f'xmlns="http://www.w3.org/2000/svg">'
        f'{style_tag}{defs(prefix)}<rect width="512" height="512" fill="url(#{prefix}bg)"/>{body}</svg>'
    )


MOTION_CSS = """
  .breathe,.float,.floatSlow,.sway,.aurora,.cloudBack,.cloudFront,.twinkle,.twinkle2,.pop,.ray,.pulse,.bar{transform-box:fill-box;transform-origin:center}
  .breathe{animation:breathe 5.2s ease-in-out infinite}
  .float{animation:float 4.8s ease-in-out infinite}
  .floatSlow{animation:float 7.6s ease-in-out infinite}
  .sway{animation:sway 6.4s ease-in-out infinite}
  .aurora{animation:aurora 18s ease-in-out infinite}
  .cloudBack{animation:drift 14s ease-in-out infinite}
  .cloudFront{animation:drift 9s ease-in-out infinite reverse}
  .twinkle{animation:twinkle 3.1s ease-in-out infinite}
  .twinkle2{animation:twinkle 4.2s ease-in-out .7s infinite}
  .pop{animation:pop 2.6s ease-in-out infinite}
  .ray{animation:spin 46s linear infinite}
  .dash{animation:dash 11s linear infinite}
  .pulse{animation:pulse 3.2s ease-out infinite}
  .pulse.p1{animation-delay:.45s}
  .pulse.p2{animation-delay:.9s}
  .bar{animation:bar 1.2s ease-in-out infinite}
  .bar:nth-child(2){animation-delay:.12s}
  .bar:nth-child(3){animation-delay:.24s}
  .bar:nth-child(4){animation-delay:.36s}
  @keyframes breathe{0%,100%{transform:scale(1)}50%{transform:scale(1.035)}}
  @keyframes float{0%,100%{transform:translateY(0)}50%{transform:translateY(-11px)}}
  @keyframes sway{0%,100%{transform:rotate(-2.2deg)}50%{transform:rotate(2.2deg)}}
  @keyframes drift{0%,100%{transform:translateX(0)}50%{transform:translateX(14px)}}
  @keyframes aurora{0%,100%{transform:translate(0,0) scale(1)}50%{transform:translate(18px,-12px) scale(1.05)}}
  @keyframes spin{to{transform:rotate(360deg)}}
  @keyframes dash{to{stroke-dashoffset:-1000}}
  @keyframes twinkle{0%,100%{opacity:.35;transform:scale(.84)}50%{opacity:1;transform:scale(1.14)}}
  @keyframes pop{0%,100%{opacity:.4;transform:scale(.72)}45%{opacity:1;transform:scale(1.18)}}
  @keyframes pulse{0%{opacity:.12;transform:scale(.9)}38%{opacity:.8}100%{opacity:0;transform:scale(1.1)}}
  @keyframes bar{0%,100%{transform:scaleY(.5)}50%{transform:scaleY(1.18)}}
  @media (prefers-reduced-motion: reduce){svg *{animation:none !important}}
"""


def html_page(icons: list[tuple[str, str, str, str]], mini_b64: dict[str, str]) -> str:
    cards = []
    for slug, cap, sub, svg in icons:
        cards.append(f"""
<div class="card">
  <div class="icon">{svg}</div>
  <div class="cap">{cap}<span>{sub}</span></div>
  <div class="minirow">
    <img class="mini" width="60" height="60" alt="{cap} 60px" src="data:image/png;base64,{mini_b64[slug]}">
    <span class="minilabel">60px<br>桌面尺寸</span>
  </div>
</div>""")
    return f"""<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<title>梦幻音乐图标 · 动效</title>
<style>
  :root{{--ink:#352566;--muted:#6D5C9E}}
  *{{box-sizing:border-box}}
  body{{margin:0;padding:54px 48px 72px;color:var(--ink);
       background:radial-gradient(1200px 720px at 50% -12%,#F4EDFF 0%,#E6DDF9 46%,#D8CDF3 100%);
       font:15px/1.55 -apple-system,"PingFang SC",sans-serif}}
  h1{{font-size:27px;margin:0 0 8px;letter-spacing:.01em}}
  p.sub{{margin:0 0 36px;color:var(--muted);font-size:13.5px;max-width:980px}}
  .row{{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:32px;max-width:1250px}}
  .card{{text-align:center}}
  .icon{{width:100%;aspect-ratio:1;border-radius:22.5%;overflow:hidden;
         box-shadow:0 28px 56px -22px rgba(66,38,150,.5),0 1px 0 rgba(255,255,255,.65) inset}}
  .icon svg{{display:block;width:100%;height:100%}}
  .cap{{margin-top:15px;font-weight:600;font-size:15px}}
  .cap span{{display:block;font-weight:400;font-size:11.5px;color:#7C6BA9;margin-top:2px;letter-spacing:.03em}}
  .minirow{{margin-top:12px;display:flex;align-items:center;justify-content:center;gap:9px}}
  .mini{{width:60px;height:60px;border-radius:13.5px;display:block;box-shadow:0 6px 14px -6px rgba(60,34,140,.55)}}
  .minilabel{{font-size:10px;line-height:1.3;color:#8B7BB4;text-align:left;letter-spacing:.02em}}
  .note{{margin:38px 0 0;font-size:12px;color:#7A6AA4;max-width:900px}}
{MOTION_CSS}
</style>
<h1>梦幻音乐图标 · 动效</h1>
<p class="sub">同一套 SVG 几何：背景霞光 / 云层 / 主体 / 音符 / 前景星点分别独立运动，形成视差层级。每个图标下方附 60px 桌面尺寸对照。</p>
<div class="row">{''.join(cards)}</div>
<p class="note">iOS 桌面图标本身是静态的；这套动效用于图标概念演示，也可直接复用到启动页、播放页或灵动岛。静态 1024 导出与下方 60px 图使用同一份几何。</p>
</html>"""


def render(svg_path: Path, png_path: Path, size: int) -> None:
    subprocess.run(
        ["rsvg-convert", "-w", str(size), "-h", str(size), "-o", str(png_path), str(svg_path)],
        check=True,
    )


def main() -> None:
    SRC_DIR.mkdir(parents=True, exist_ok=True)
    html_icons = []
    mini_b64 = {}

    for slug, prefix, cap, sub, fn in CONCEPTS:
        body = fn(prefix)
        static_svg = build_svg(prefix, body)
        src = SRC_DIR / f"{slug}.svg"
        src.write_text(static_svg, encoding="utf-8")

        png1024 = ICON_DIR / f"{slug}-1024.png"
        png60 = ICON_DIR / f"{slug}-60.png"
        render(src, png1024, 1024)
        render(src, png60, 60)

        mini_b64[slug] = base64.b64encode(png60.read_bytes()).decode()
        html_icons.append((slug, cap, sub, build_svg(prefix, body, width=512, style=MOTION_CSS)))

    MOCK.write_text(html_page(html_icons, mini_b64), encoding="utf-8")
    print(f"wrote {len(CONCEPTS)} icons -> {SRC_DIR}")
    print(f"wrote {MOCK}")


if __name__ == "__main__":
    main()
