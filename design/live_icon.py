#!/usr/bin/env python3
"""Generate the compact Live Activity / Dynamic Island mark from concept 04."""
from pathlib import Path
import subprocess

from dreamy_icons import build_svg, note, rays, star

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "icons"


def with_rays(p: str) -> str:
    return f"""
{rays(p)}
{note(p, 256, 246, 1.6, "breathe")}
{star(118, 118, 22, "twinkle", .9)}
{star(404, 156, 15, "twinkle2", .8)}
<rect width="512" height="512" fill="url(#{p}vig)"/>"""


def with_halo(p: str) -> str:
    return f"""
<ellipse cx="256" cy="244" rx="226" ry="226" fill="url(#{p}halo)"/>
<ellipse cx="256" cy="300" rx="150" ry="70" fill="#C9A9FF" opacity=".22" filter="url(#{p}b20)"/>
{note(p, 256, 246, 1.6, "breathe")}
{star(112, 120, 24, "twinkle", .95)}
{star(408, 146, 16, "twinkle2", .85)}
{star(392, 392, 10, "pop", .6)}
<rect width="512" height="512" fill="url(#{p}vig)"/>"""


def render(svg: str, stem: str) -> None:
    src = OUT / f"{stem}.svg"
    src.write_text(svg, encoding="utf-8")
    for size in (1024, 180, 60):
        subprocess.run(
            ["rsvg-convert", "-w", str(size), "-h", str(size), "-o", str(OUT / f"{stem}-{size}.png"), str(src)],
            check=True,
        )


render(build_svg("l", with_rays("l")), "live-icon-04-rays")
render(build_svg("l", with_halo("l")), "live-icon-04-halo")
print("wrote live icon variants")


def with_backdrop(p: str) -> str:
    return f"""
<defs>
  <radialGradient id="{p}liveBack" cx="50%" cy="48%" r="55%">
    <stop offset="0" stop-color="#4C319E" stop-opacity=".92"/>
    <stop offset=".58" stop-color="#6A4BC0" stop-opacity=".55"/>
    <stop offset="1" stop-color="#6A4BC0" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="{p}liveGlow" cx="50%" cy="50%" r="50%">
    <stop offset="0" stop-color="#FFC7E8" stop-opacity=".40"/>
    <stop offset=".55" stop-color="#B9A2FF" stop-opacity=".14"/>
    <stop offset="1" stop-color="#B9A2FF" stop-opacity="0"/>
  </radialGradient>
</defs>
<ellipse cx="256" cy="252" rx="252" ry="252" fill="url(#{p}liveBack)"/>
<ellipse cx="256" cy="252" rx="168" ry="168" fill="url(#{p}liveGlow)"/>
<g fill="none" stroke="#FFFFFF" stroke-linecap="round" opacity=".20">
  <path d="M256 164V78" stroke-width="10"/>
  <path d="M330 194L390 142" stroke-width="8"/>
  <path d="M182 194L122 142" stroke-width="8"/>
  <path d="M342 298L410 330" stroke-width="7"/>
  <path d="M170 298L102 330" stroke-width="7"/>
</g>
{note(p, 256, 252, 1.58, "breathe")}
{star(112, 112, 24, "twinkle", .95)}
{star(404, 140, 16, "twinkle2", .85)}
{star(400, 386, 10, "pop", .6)}
<rect width="512" height="512" fill="url(#{p}vig)"/>"""


render(build_svg("m", with_backdrop("m")), "live-icon-04-backdrop")
print("wrote backdrop variant")
