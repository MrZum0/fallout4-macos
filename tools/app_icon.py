#!/usr/bin/env python3
"""Compiles a 1024x1024 PNG asset into a macOS .icns icon bundle.
Uses sips to generate crisp standard sizes and packs native Apple PNG ICNS chunks
(falling back cleanly from iconutil so it works across macOS 14-27 and sandboxed builds)."""
from __future__ import annotations
import argparse
import struct
import subprocess
import tempfile
from pathlib import Path

# Standard Apple ICNS PNG chunk OSTypes (macOS 10.7+ through macOS 27+)
ICNS_SPECS = [
    (16, b'icp4', 'icon_16x16.png'),
    (32, b'icp5', 'icon_32x32.png'),
    (32, b'ic11', 'icon_16x16@2x.png'),
    (64, b'icp6', 'icon_32x32@2x.png'),
    (128, b'ic07', 'icon_128x128.png'),
    (256, b'ic08', 'icon_256x256.png'),
    (256, b'ic13', 'icon_128x128@2x.png'),
    (512, b'ic09', 'icon_512x512.png'),
    (512, b'ic14', 'icon_256x256@2x.png'),
    (1024, b'ic10', 'icon_512x512@2x.png'),
]


def _pack_icns(chunks: list[tuple[bytes, bytes]]) -> bytes:
    body = bytearray()
    for ostype, png_bytes in chunks:
        body.extend(ostype)
        body.extend(struct.pack('>I', 8 + len(png_bytes)))
        body.extend(png_bytes)
    return b'icns' + struct.pack('>I', 8 + len(body)) + bytes(body)


def compile_icon(src_png: Path, out_icns: Path) -> Path:
    if not src_png.is_file():
        raise FileNotFoundError(f'Missing icon source PNG: {src_png}')
    out_icns.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='macfo4_icon_') as td:
        iconset = Path(td) / 'AppIcon.iconset'
        iconset.mkdir()
        by_px: dict[int, bytes] = {}
        chunks: list[tuple[bytes, bytes]] = []
        for px, ostype, fname in ICNS_SPECS:
            dst = iconset / fname
            if px in by_px:
                dst.write_bytes(by_px[px])
            else:
                subprocess.run(
                    ['sips', '-s', 'format', 'png', '--resampleHeightWidth', str(px), str(px),
                     str(src_png), '--out', str(dst)],
                    check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                )
                by_px[px] = dst.read_bytes()
            chunks.append((ostype, by_px[px]))

        res = subprocess.run(
            ['iconutil', '-c', 'icns', str(iconset), '-o', str(out_icns)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        if res.returncode != 0 or not out_icns.is_file() or out_icns.stat().st_size < 1024:
            out_icns.write_bytes(_pack_icns(chunks))
    return out_icns


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('src_png', type=Path)
    ap.add_argument('out_icns', type=Path)
    args = ap.parse_args()
    compile_icon(args.src_png, args.out_icns)
    print(f'Compiled icon: {args.out_icns}')


if __name__ == '__main__':
    main()
