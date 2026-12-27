#!/usr/bin/env python3
"""MacFO4 Mod Manager — Mod Organizer 2 (MO2) profile importer, FOMOD ModuleConfig.xml
inspector, and Base-Game / Partial-DLC missing-master dependency validator."""
from __future__ import annotations
import argparse
import json
import xml.etree.ElementTree as ET
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import dlc_manager


def parse_mo2_profile(profile_dir: Path) -> dict:
    """Parses Mod Organizer 2's `modlist.txt`, `plugins.txt`, and `loadorder.txt`."""
    enabled_mods: list[str] = []
    disabled_mods: list[str] = []
    modlist = profile_dir / 'modlist.txt'
    if modlist.is_file():
        # MO2 stores highest-priority mod at the top; reverse for overlay order
        for raw in modlist.read_text(encoding='utf-8', errors='replace').splitlines():
            line = raw.strip()
            if not line or line.startswith('#'):
                continue
            if line.startswith('+'):
                enabled_mods.append(line[1:].strip())
            elif line.startswith('-'):
                disabled_mods.append(line[1:].strip())
        enabled_mods.reverse()

    enabled_plugins: list[str] = []
    plugins_txt = profile_dir / 'plugins.txt'
    if plugins_txt.is_file():
        for raw in plugins_txt.read_text(encoding='utf-8', errors='replace').splitlines():
            line = raw.strip()
            if not line or line.startswith('#'):
                continue
            if line.startswith('*'):
                enabled_plugins.append(line[1:].strip())

    load_order: list[str] = []
    lo_txt = profile_dir / 'loadorder.txt'
    if lo_txt.is_file():
        for raw in lo_txt.read_text(encoding='utf-8', errors='replace').splitlines():
            line = raw.strip()
            if line and not line.startswith('#'):
                load_order.append(line)

    return {
        'profile_dir': str(profile_dir),
        'enabled_mods': enabled_mods,
        'disabled_mods': disabled_mods,
        'enabled_plugins': enabled_plugins,
        'load_order': load_order,
    }


def inspect_fomod(mod_root: Path) -> dict:
    """Parses a FOMOD installer (`fomod/ModuleConfig.xml`) for guided MacFO4 mod installation."""
    cfg_path = None
    for cand in (mod_root / 'fomod' / 'ModuleConfig.xml', mod_root / 'FOMOD' / 'ModuleConfig.xml', mod_root / 'ModuleConfig.xml'):
        if cand.is_file():
            cfg_path = cand
            break
    if cfg_path is None:
        return {'valid': False, 'error': f'ModuleConfig.xml not found under {mod_root}'}

    raw = cfg_path.read_bytes()
    # Handle UTF-16 BOM common in Windows FOMOD XMLs
    if raw.startswith((b'\xff\xfe', b'\xfe\xff')):
        text = raw.decode('utf-16', errors='replace')
    else:
        text = raw.decode('utf-8-sig', errors='replace')
    root = ET.fromstring(text)

    module_name = ''
    mn = root.find('moduleName')
    if mn is not None and mn.text:
        module_name = mn.text.strip()

    steps = []
    for step in root.findall('.//installStep'):
        groups = []
        for grp in step.findall('.//group'):
            plugins = []
            for pl in grp.findall('.//plugin'):
                files = []
                for f in pl.findall('.//files/file') + pl.findall('.//files/folder'):
                    files.append({
                        'kind': f.tag,
                        'source': f.attrib.get('source', ''),
                        'destination': f.attrib.get('destination', ''),
                    })
                plugins.append({
                    'name': pl.attrib.get('name', ''),
                    'files': files,
                })
            groups.append({
                'name': grp.attrib.get('name', ''),
                'type': grp.attrib.get('type', 'SelectAny'),
                'options': plugins,
            })
        steps.append({'name': step.attrib.get('name', ''), 'groups': groups})

    required_files = [
        {'kind': f.tag, 'source': f.attrib.get('source', ''), 'destination': f.attrib.get('destination', '')}
        for f in root.findall('./requiredInstallFiles/*')
    ]

    return {
        'valid': True,
        'config_path': str(cfg_path),
        'module_name': module_name or mod_root.name,
        'required_files': required_files,
        'steps': steps,
    }


def apply_mo2_profile(profile_dir: Path, game_root: Path, user_docs: Path, dlc_spec: str | None = None) -> dict:
    """Imports an MO2 profile into MacFO4's `Plugins.txt` / `DLCList.txt`, automatically
    filtering out any plugins whose required DLC master is absent or disabled."""
    mo2 = parse_mo2_profile(profile_dir)
    scan = dlc_manager.scan_game_data(game_root)
    data_dir = Path(scan['data_dir'])
    sel_dlcs = dlc_manager.parse_dlc_selection(dlc_spec)

    existing_ci = {p.name.lower(): p for p in data_dir.iterdir() if p.is_file()} if data_dir.is_dir() else {}
    official_lower = {d['filename'].lower(): d for d in dlc_manager.OFFICIAL_DLCS[1:]}

    active_lower: set[str] = set()
    if scan['base_present']:
        active_lower.add('fallout4.esm')

    enabled_out: list[str] = []
    dlc_out: list[str] = []
    skipped: list[dict] = []

    ordered_candidates = mo2['enabled_plugins'] or [d['filename'] for d in scan['dlcs'][1:] if d['present']]
    for name in ordered_candidates:
        low = name.lower()
        if low == 'fallout4.esm':
            continue
        if low in official_lower and sel_dlcs is not None and low not in sel_dlcs:
            skipped.append({'plugin': name, 'reason': 'disabled by DLC selection'})
            continue
        p = existing_ci.get(low)
        if not p:
            skipped.append({'plugin': name, 'reason': 'plugin file not found in Data/'})
            continue
        masters = dlc_manager.parse_tes4_masters(p)
        missing = [m for m in masters if m.lower() not in active_lower]
        if missing:
            skipped.append({'plugin': p.name, 'reason': f"missing master(s): {', '.join(missing)}"})
            continue
        enabled_out.append(p.name)
        active_lower.add(low)
        if low in official_lower:
            dlc_out.append(p.name)

    user_docs.mkdir(parents=True, exist_ok=True)
    plugins_lines = ['# Imported from MO2 profile by MacFO4 Mod Manager'] + ['*' + n for n in enabled_out]
    (user_docs / 'Plugins.txt').write_text('\n'.join(plugins_lines) + '\n', encoding='utf-8')
    (user_docs / 'DLCList.txt').write_text(('\n'.join(dlc_out) + '\n') if dlc_out else '', encoding='utf-8')

    return {
        'imported_plugins': enabled_out,
        'enabled_dlcs': dlc_out,
        'skipped': skipped,
        'mo2_enabled_mods': len(mo2['enabled_mods']),
    }


def main():
    ap = argparse.ArgumentParser(description='MacFO4 MO2 & FOMOD Mod Manager')
    sub = ap.add_subparsers(dest='cmd', required=True)

    p_mo2 = sub.add_parser('mo2-import', help='Import an MO2 profile into MacFO4 load order')
    p_mo2.add_argument('profile_dir', type=Path)
    p_mo2.add_argument('--game-root', type=Path, required=True)
    p_mo2.add_argument('--user-docs', type=Path, required=True)
    p_mo2.add_argument('--dlcs', default='all', help='all|none|comma-separated DLC slugs')

    p_fomod = sub.add_parser('fomod-inspect', help='Inspect a FOMOD ModuleConfig.xml installer')
    p_fomod.add_argument('mod_root', type=Path)

    args = ap.parse_args()
    if args.cmd == 'mo2-import':
        print(json.dumps(apply_mo2_profile(args.profile_dir, args.game_root, args.user_docs, args.dlcs), indent=2))
    elif args.cmd == 'fomod-inspect':
        print(json.dumps(inspect_fomod(args.mod_root), indent=2))


if __name__ == '__main__':
    main()
