#!/usr/bin/env python3
"""Fallout 4 Base Game + Optional DLC detector, Next-Gen BA2 v7/v8 -> v1 compatibility helper,
SteamCMD depot builder, and Plugins.txt / DLCList.txt / MacFO4_DLCConfig.json generator.

Works seamlessly with:
  - Base Game Only (`Fallout4.esm`, zero DLCs)
  - Any custom subset of official DLCs (1–6 DLCs)
  - All 6 Official DLCs + optional High Resolution Texture Pack + Next-Gen Creation Club plugins
"""
from __future__ import annotations
import argparse
import json
import shutil
import struct
from pathlib import Path

OFFICIAL_DLCS = [
    {'slug': 'base', 'filename': 'Fallout4.esm', 'name': 'Fallout 4 (Base Game)', 'appid': 377160, 'depot': 377161},
    {'slug': 'automatron', 'filename': 'DLCRobot.esm', 'name': 'Automatron', 'appid': 435870, 'depot': 435870},
    {'slug': 'wasteland_workshop', 'filename': 'DLCworkshop01.esm', 'name': 'Wasteland Workshop', 'appid': 435880, 'depot': 435880},
    {'slug': 'far_harbor', 'filename': 'DLCCoast.esm', 'name': 'Far Harbor', 'appid': 435881, 'depot': 435881},
    {'slug': 'contraptions', 'filename': 'DLCworkshop02.esm', 'name': 'Contraptions Workshop', 'appid': 480630, 'depot': 480630},
    {'slug': 'vault_tec', 'filename': 'DLCworkshop03.esm', 'name': 'Vault-Tec Workshop', 'appid': 480631, 'depot': 480631},
    {'slug': 'nuka_world', 'filename': 'DLCNukaWorld.esm', 'name': 'Nuka-World', 'appid': 490650, 'depot': 490650},
    {'slug': 'high_res', 'filename': 'DLCUltraHighResolution.esm', 'name': 'High Resolution Texture Pack', 'appid': 540810, 'depot': 540810},
]

SLUG_ALIASES = {
    'automatron': 'DLCRobot.esm',
    'robot': 'DLCRobot.esm',
    'dlcrobot.esm': 'DLCRobot.esm',
    'wasteland': 'DLCworkshop01.esm',
    'wasteland_workshop': 'DLCworkshop01.esm',
    'workshop01': 'DLCworkshop01.esm',
    'dlcworkshop01.esm': 'DLCworkshop01.esm',
    'far_harbor': 'DLCCoast.esm',
    'farharbor': 'DLCCoast.esm',
    'coast': 'DLCCoast.esm',
    'dlccoast.esm': 'DLCCoast.esm',
    'contraptions': 'DLCworkshop02.esm',
    'contraptions_workshop': 'DLCworkshop02.esm',
    'workshop02': 'DLCworkshop02.esm',
    'dlcworkshop02.esm': 'DLCworkshop02.esm',
    'vault_tec': 'DLCworkshop03.esm',
    'vaulttec': 'DLCworkshop03.esm',
    'workshop03': 'DLCworkshop03.esm',
    'dlcworkshop03.esm': 'DLCworkshop03.esm',
    'nuka_world': 'DLCNukaWorld.esm',
    'nukaworld': 'DLCNukaWorld.esm',
    'dlcnukaworld.esm': 'DLCNukaWorld.esm',
    'high_res': 'DLCUltraHighResolution.esm',
    'highres': 'DLCUltraHighResolution.esm',
    'ultrahighres': 'DLCUltraHighResolution.esm',
    'dlcultrahighresolution.esm': 'DLCUltraHighResolution.esm',
}

# Steam 1.10.163 depot manifest metadata for users downloading from Steam via steamcmd / DepotDownloader
STEAM_1_10_163_BASE_DEPOTS = [
    {'key': 'base_content_a', 'appid': 377160, 'depot': 377161, 'manifest': '7497069378349273908'},
    {'key': 'base_exe_1_10_163', 'appid': 377160, 'depot': 377162, 'manifest': '5847529232406005096'},
    {'key': 'base_content_b', 'appid': 377160, 'depot': 377163, 'manifest': '5819088023757897745'},
    {'key': 'base_en', 'appid': 377160, 'depot': 377164, 'manifest': '2178106366609958945'},
]

# Each DLC includes its core content depot plus its English voice/string depot (when separate)
STEAM_1_10_163_DLC_DEPOTS = {
    'DLCRobot.esm': [
        {'appid': 377160, 'depot': 435870, 'manifest': '1691678129192680960'},
        {'appid': 377160, 'depot': 435871, 'manifest': '5106118861901111234'},
    ],
    'DLCworkshop01.esm': [
        {'appid': 377160, 'depot': 435880, 'manifest': '1255562923187931216'},
    ],
    'DLCCoast.esm': [
        {'appid': 377160, 'depot': 435881, 'manifest': '1207717296920736193'},
        {'appid': 377160, 'depot': 435882, 'manifest': '8482181819175811242'},
    ],
    'DLCworkshop02.esm': [
        {'appid': 377160, 'depot': 480630, 'manifest': '5527412439359349504'},
    ],
    'DLCworkshop03.esm': [
        {'appid': 377160, 'depot': 480631, 'manifest': '6588493486198824788'},
        {'appid': 377160, 'depot': 393885, 'manifest': '5000262035721758737'},
    ],
    'DLCNukaWorld.esm': [
        {'appid': 377160, 'depot': 490650, 'manifest': '4873048792354485093'},
        {'appid': 377160, 'depot': 393895, 'manifest': '7677765994120765493'},
    ],
}


def parse_dlc_selection(spec: str | None) -> set[str] | None:
    """Parses --dlcs spec:
    - None / 'all' / 'auto' -> None (enable all present official DLCs)
    - 'none' / 'base' / ''  -> empty set() (Base Game Only — zero DLCs!)
    - comma-separated slugs or .esm names -> lowercase filename set
    """
    if spec is None:
        return None
    cleaned = spec.strip().lower()
    if cleaned in ('all', 'auto'):
        return None
    if cleaned in ('none', 'base', 'base-only', ''):
        return set()
    chosen: set[str] = set()
    for raw in cleaned.split(','):
        tok = raw.strip()
        if not tok:
            continue
        mapped = SLUG_ALIASES.get(tok, tok)
        chosen.add(mapped.lower())
    return chosen


def build_steamcmd_depot_args(spec: str | None) -> list[str]:
    """Returns SteamCMD +download_depot arguments for Base Game + selected optional DLCs."""
    args: list[str] = []
    for d in STEAM_1_10_163_BASE_DEPOTS:
        args.extend(['+download_depot', str(d['appid']), str(d['depot']), d['manifest']])
    selected = parse_dlc_selection(spec)
    for fname, depots in STEAM_1_10_163_DLC_DEPOTS.items():
        if selected is None or fname.lower() in selected:
            for d in depots:
                args.extend(['+download_depot', str(d['appid']), str(d['depot']), d['manifest']])
    return args


def build_steamcmd_plan(spec: str | None) -> dict:
    """Returns structured Base Game + optional DLC depot lists for resilient staged SteamCMD download."""
    selected = parse_dlc_selection(spec)
    dlc_name_map = {d['filename']: d['name'] for d in OFFICIAL_DLCS}
    dlc_groups = []
    for fname, depots in STEAM_1_10_163_DLC_DEPOTS.items():
        if selected is None or fname.lower() in selected:
            dlc_groups.append({
                'filename': fname,
                'name': dlc_name_map.get(fname, fname),
                'depots': depots,
            })
    return {
        'base': STEAM_1_10_163_BASE_DEPOTS,
        'dlcs': dlc_groups,
    }


def inspect_ba2_version(path: Path) -> tuple[int, str] | None:
    try:
        with path.open('rb') as f:
            hdr = f.read(12)
        if len(hdr) < 12 or hdr[:4] != b'BTDX':
            return None
        ver = struct.unpack_from('<I', hdr, 4)[0]
        kind = hdr[8:12].decode('ascii', errors='replace')
        return (ver, kind)
    except OSError:
        return None


def parse_tes4_masters(path: Path) -> list[str]:
    """Reads TES4 MAST subrecords from a Bethesda .esm/.esp/.esl plugin."""
    try:
        with path.open('rb') as f:
            hdr = f.read(24)
            if len(hdr) < 24 or hdr[:4] != b'TES4':
                return []
            sz = struct.unpack_from('<I', hdr, 4)[0]
            body = f.read(min(sz, 256 * 1024))
    except OSError:
        return []
    masters: list[str] = []
    off = 0
    while off + 6 <= len(body):
        tag = body[off:off + 4]
        slen = struct.unpack_from('<H', body, off + 4)[0]
        off += 6
        if off + slen > len(body):
            break
        if tag == b'MAST':
            raw = body[off:off + slen].split(b'\x00', 1)[0]
            if raw:
                masters.append(raw.decode('utf-8', errors='replace'))
        off += slen
    return masters


def transcode_ba2_v7_to_v1(src: Path, dst: Path) -> bool:
    info = inspect_ba2_version(src)
    if not info or info[0] not in (7, 8):
        return False
    dst.parent.mkdir(parents=True, exist_ok=True)
    with src.open('rb') as fin, dst.open('wb') as fout:
        hdr = bytearray(fin.read(24))
        struct.pack_into('<I', hdr, 4, 1)
        fout.write(hdr)
        shutil.copyfileobj(fin, fout, length=4 * 1024 * 1024)
    return True


def scan_game_data(game_root: Path) -> dict:
    data_dir = game_root / 'Data' if (game_root / 'Data').is_dir() else game_root
    existing = {p.name.lower(): p for p in data_dir.iterdir() if p.is_file()} if data_dir.is_dir() else {}

    dlcs = []
    for spec in OFFICIAL_DLCS:
        found = existing.get(spec['filename'].lower())
        dlcs.append({
            **spec,
            'present': found is not None,
            'path': str(found) if found else None,
        })

    cc_plugins = sorted(
        p.name for p in data_dir.iterdir()
        if p.is_file() and p.name.lower().startswith('cc') and p.name.lower().endswith(('.esl', '.esm', '.esp'))
    ) if data_dir.is_dir() else []

    ba2_v1 = 0
    ba2_nextgen = []
    for p in sorted(data_dir.glob('*.ba2')) if data_dir.is_dir() else []:
        info = inspect_ba2_version(p)
        if not info:
            continue
        if info[0] == 1:
            ba2_v1 += 1
        elif info[0] in (7, 8):
            ba2_nextgen.append({'file': p.name, 'version': info[0], 'kind': info[1]})

    dlc_cnt = sum(1 for d in dlcs[1:7] if d['present'])
    base_present = bool(dlcs[0]['present'])
    mode_summary = (
        'Base Game Only (0/6 DLCs)' if dlc_cnt == 0
        else (f'Base + All 6 DLCs' if dlc_cnt == 6 else f'Base + {dlc_cnt}/6 DLCs')
    )

    return {
        'game_root': str(game_root),
        'data_dir': str(data_dir),
        'base_present': base_present,
        'dlcs': dlcs,
        'official_dlc_count': dlc_cnt,
        'high_res_present': bool(dlcs[7]['present']),
        'cc_plugins': cc_plugins,
        'mode_summary': mode_summary,
        'ba2_v1_count': ba2_v1,
        'ba2_nextgen': ba2_nextgen,
    }


def write_load_order(
    game_root: Path,
    user_docs: Path,
    selected_dlcs: set[str] | None = None,
    include_cc: bool = True,
) -> dict:
    report = scan_game_data(game_root)
    data_dir = Path(report['data_dir'])
    user_docs.mkdir(parents=True, exist_ok=True)

    active_lower: set[str] = set()
    if report['base_present']:
        active_lower.add('fallout4.esm')

    plugins_lines = ['# Generated by MacFO4 DLC Manager']
    dlc_lines: list[str] = []
    disabled_appids: list[int] = []
    enabled_dlc_count = 0

    for d in report['dlcs'][1:]:
        fname = d['filename']
        allowed = (selected_dlcs is None) or (fname.lower() in selected_dlcs)
        if d['present'] and allowed:
            plugins_lines.append('*' + fname)
            dlc_lines.append(fname)
            active_lower.add(fname.lower())
            if d['appid'] != 540810:
                enabled_dlc_count += 1
        elif not allowed:
            disabled_appids.append(int(d['appid']))

    skipped_plugins: list[dict] = []
    if include_cc:
        for cc in report['cc_plugins']:
            cc_path = data_dir / cc
            masters = parse_tes4_masters(cc_path)
            missing = [m for m in masters if m.lower() not in active_lower]
            if missing:
                skipped_plugins.append({'plugin': cc, 'missing_masters': missing})
                continue
            plugins_lines.append('*' + cc)
            active_lower.add(cc.lower())

    (user_docs / 'Plugins.txt').write_text('\n'.join(plugins_lines) + '\n', encoding='utf-8')
    (user_docs / 'DLCList.txt').write_text(
        ('\n'.join(dlc_lines) + '\n') if dlc_lines else '',
        encoding='utf-8',
    )

    cfg_obj = {
        'base_only': selected_dlcs is not None and len(selected_dlcs) == 0,
        'enabled_dlcs': dlc_lines,
        'disabled_appids': disabled_appids,
        'include_creation_club': include_cc,
    }
    (user_docs / 'MacFO4_DLCConfig.json').write_text(json.dumps(cfg_obj, indent=2) + '\n', encoding='utf-8')

    report['enabled_dlc_count'] = enabled_dlc_count
    report['base_only'] = cfg_obj['base_only']
    report['skipped_plugins'] = skipped_plugins
    return report


def main():
    ap = argparse.ArgumentParser(description='Scan Fallout 4 Base Game, optional DLCs, and Next-Gen BA2 archives')
    ap.add_argument('game_root', type=Path, nargs='?', default=None)
    ap.add_argument('--write-docs', type=Path, default=None)
    ap.add_argument('--dlcs', default=None, help='none|all|comma-separated DLC slugs or .esm names')
    ap.add_argument('--no-creation-club', action='store_true')
    ap.add_argument('--transcode-nextgen-dir', type=Path, default=None)
    ap.add_argument('--steamcmd-depots', default=None, help='Print SteamCMD +download_depot args for given DLC spec')
    ap.add_argument('--steamcmd-plan', default=None, help='Print JSON SteamCMD Base + DLC depot download plan')
    args = ap.parse_args()

    if args.steamcmd_depots is not None:
        print(' '.join(build_steamcmd_depot_args(args.steamcmd_depots)))
        return

    if args.steamcmd_plan is not None:
        print(json.dumps(build_steamcmd_plan(args.steamcmd_plan), indent=2))
        return

    if args.game_root is None:
        ap.error('game_root is required unless --steamcmd-depots or --steamcmd-plan is specified')

    sel = parse_dlc_selection(args.dlcs)
    if args.write_docs:
        rep = write_load_order(args.game_root, args.write_docs, selected_dlcs=sel, include_cc=not args.no_creation_club)
    else:
        rep = scan_game_data(args.game_root)

    if args.transcode_nextgen_dir and rep['ba2_nextgen']:
        data_dir = Path(rep['data_dir'])
        converted = 0
        for item in rep['ba2_nextgen']:
            if transcode_ba2_v7_to_v1(data_dir / item['file'], args.transcode_nextgen_dir / item['file']):
                converted += 1
        rep['transcoded_ba2_count'] = converted
    print(json.dumps(rep, indent=2))


if __name__ == '__main__':
    main()
