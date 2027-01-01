#!/usr/bin/env python3
"""Builds the standalone native Apple Silicon `Fallout 4.app` bundle.

Pipeline:
  1. Builds Rust acceleration core (`rust/f4_rust_core` -> `libf4_rust_core.a`).
  2. Optionally compiles `momusdigital/f4_decomp` C++ units via `f4_compile.py`
     and generates the native ARM64 dispatch table via `f4_link_table.py`.
  3. Compiles native `runtime/` + `macos/` C & Objective-C sources for `arm64-apple-macos14.0`.
  4. Links `Fallout4` and `Fallout4SteamLauncher` (Valve Steam Overlay + IPC wrapper).
  5. Compiles `AppIcon.icns`, writes `Info.plist` & `steam_appid.txt` (`377160`),
     optionally bundles GameData / `libsteam_api.dylib`, and ad-hoc signs `Fallout 4.app`.
"""
from __future__ import annotations
import argparse
import os
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from app_icon import compile_icon
from f4_link_table import generate_link_table

REPO_ROOT = Path(__file__).resolve().parents[1]
RUST_DIR = REPO_ROOT / 'rust' / 'f4_rust_core'
RUNTIME_SRC = REPO_ROOT / 'runtime' / 'src'
RUNTIME_INC = REPO_ROOT / 'runtime' / 'include'
MACOS_SRC = REPO_ROOT / 'macos'


def run(cmd: list[str], cwd: Path | None = None):
    print('+', ' '.join(cmd), flush=True)
    subprocess.run(cmd, cwd=cwd, check=True)


def build_rust_core() -> Path:
    run(['cargo', 'build', '--release', '--manifest-path', str(RUST_DIR / 'Cargo.toml')])
    lib = RUST_DIR / 'target' / 'release' / 'libf4_rust_core.a'
    if not lib.is_file():
        raise SystemExit(f'Missing built Rust library: {lib}')
    return lib


def archive_objects_chunked(objects: list[str], archive_path: Path, chunk_size: int = 400) -> Path:
    """Packs arbitrarily many Mach-O .o files (up to all 27,045 f4_decomp units) into one
    static library via chunked `ar rcs` + `ranlib` so we never exceed macOS ARG_MAX."""
    archive_path.unlink(missing_ok=True)
    for i in range(0, len(objects), chunk_size):
        chunk = objects[i:i + chunk_size]
        subprocess.run(['ar', 'rcs', str(archive_path), *chunk], check=True)
    subprocess.run(['ranlib', str(archive_path)], check=True)
    print(f'==> Archived {len(objects)} f4_decomp ARM64 objects -> {archive_path.name}', flush=True)
    return archive_path


def build_app(
    out_dir: Path,
    decomp_dir: Path | None = None,
    decomp_only: str | None = None,
    decomp_every: int = 1,
    decomp_limit: int = 0,
    decomp_boot_closure: int = 0,
    decomp_cache_dir: Path | None = None,
    game_data: Path | None = None,
    steam_api_dylib: Path | None = None,
    with_steam: bool = True,
    deploy_target: str = '14.0',
    jobs: int = 8,
) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    obj_dir = out_dir / 'obj'
    obj_dir.mkdir(parents=True, exist_ok=True)

    rust_lib = build_rust_core()

    sdk = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
    clang = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--find', 'clang'], text=True).strip()

    extra_objs: list[str] = []
    decomp_archive: Path | None = None
    manifest_path = out_dir / 'decomp_manifest.json'
    table_c = out_dir / 'f4_func_table.c'

    if decomp_dir and (decomp_dir / 'build' / 'units').is_dir():
        cache_dir = decomp_cache_dir or (out_dir / 'decomp_cache')
        compile_cmd = [
            sys.executable, str(REPO_ROOT / 'tools' / 'f4_compile.py'),
            '--decomp', str(decomp_dir),
            '--cache-dir', str(cache_dir),
            '--manifest-out', str(manifest_path),
            '--every', str(decomp_every),
            '--jobs', str(jobs),
            '--deploy-target', deploy_target,
        ]
        if decomp_boot_closure > 0:
            compile_cmd.extend(['--boot-closure', str(decomp_boot_closure)])
        if decomp_only:
            compile_cmd.extend(['--only', decomp_only])
        if decomp_limit > 0:
            compile_cmd.extend(['--limit', str(decomp_limit)])
        run(compile_cmd)
        import json
        manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
        generate_link_table(manifest, table_c)
        extra_objs.extend(manifest.get('objects', []))
        if extra_objs:
            decomp_archive = archive_objects_chunked(extra_objs, out_dir / 'libf4_decomp_arm64.a')
    else:
        generate_link_table({}, table_c)

    c_sources = [
        RUNTIME_SRC / 'f4_pe_loader.c',
        RUNTIME_SRC / 'f4_eh_unwind.c',
        RUNTIME_SRC / 'f4_f4se.c',
        RUNTIME_SRC / 'f4_frame_pacing.c',
        RUNTIME_SRC / 'f4_win32_kernel.c',
        RUNTIME_SRC / 'f4_win32_fs.c',
        RUNTIME_SRC / 'f4_win32_user.c',
        RUNTIME_SRC / 'f4_crt_shims.c',
        RUNTIME_SRC / 'f4_steam.c',
        RUNTIME_SRC / 'f4_xaudio2.c',
        RUNTIME_SRC / 'f4_gfsdk_nvapi.c',
        table_c,
    ]
    objc_sources = [
        RUNTIME_SRC / 'f4_bink2.m',
        RUNTIME_SRC / 'f4_d3d11_metal.m',
        RUNTIME_SRC / 'f4_input.m',
        MACOS_SRC / 'F4GameView.m',
        MACOS_SRC / 'F4ModManager.m',
        MACOS_SRC / 'F4Options.m',
        MACOS_SRC / 'F4App.m',
    ]

    common_flags = [
        '-target', f'arm64-apple-macos{deploy_target}',
        '-isysroot', sdk,
        '-O2',
        '-Wall', '-Wextra', '-Wno-deprecated-declarations',
        '-I', str(REPO_ROOT / 'include'),
        '-I', str(RUNTIME_INC),
        '-I', str(MACOS_SRC),
    ]

    compiled_objs: list[str] = []
    for src in c_sources:
        obj = obj_dir / (src.stem + '.o')
        run([clang, *common_flags, '-std=c11', '-c', str(src), '-o', str(obj)])
        compiled_objs.append(str(obj))

    for src in objc_sources:
        obj = obj_dir / (src.stem + '.o')
        run([clang, *common_flags, '-fobjc-arc', '-c', str(src), '-o', str(obj)])
        compiled_objs.append(str(obj))

    app_bundle = out_dir / 'Fallout 4.app'
    if app_bundle.exists():
        shutil.rmtree(app_bundle)
    contents = app_bundle / 'Contents'
    macos_dir = contents / 'MacOS'
    res_dir = contents / 'Resources'
    fw_dir = contents / 'Frameworks'
    for d in (macos_dir, res_dir, fw_dir):
        d.mkdir(parents=True, exist_ok=True)

    main_bin = macos_dir / 'Fallout4'
    link_cmd = [
        clang,
        '-target', f'arm64-apple-macos{deploy_target}',
        '-isysroot', sdk,
        '-Wl,-rpath,@executable_path/../Frameworks',
        *compiled_objs,
    ]
    if decomp_archive is not None:
        link_cmd.append(f'-Wl,-force_load,{decomp_archive}')
    link_cmd.extend([
        str(rust_lib),
        '-lz',
        '-lpthread',
        '-framework', 'AppKit',
        '-framework', 'Foundation',
        '-framework', 'Metal',
        '-framework', 'QuartzCore',
        '-framework', 'GameController',
        '-framework', 'AudioToolbox',
        '-framework', 'AVFoundation',
        '-framework', 'CoreMedia',
        '-framework', 'CoreVideo',
        '-o', str(main_bin),
    ])
    run(link_cmd)

    launcher_bin = macos_dir / 'Fallout4SteamLauncher'
    run([
        clang,
        '-target', f'arm64-apple-macos{deploy_target}',
        '-isysroot', sdk,
        '-O2', '-Wall', '-Wextra',
        str(MACOS_SRC / 'F4SteamLauncher.c'),
        '-o', str(launcher_bin),
    ])

    (macos_dir / 'steam_appid.txt').write_text('377160\n', encoding='utf-8')

    if steam_api_dylib and steam_api_dylib.is_file():
        shutil.copy2(steam_api_dylib, fw_dir / 'libsteam_api.dylib')

    if game_data and game_data.is_dir():
        dst_gd = res_dir / 'GameData'
        if dst_gd.exists():
            shutil.rmtree(dst_gd)
        os.symlink(str(game_data.resolve()), str(dst_gd))

    compile_icon(MACOS_SRC / 'Assets' / 'AppIcon-Fallout4.png', res_dir / 'AppIcon.icns')

    bundle_exec = 'Fallout4SteamLauncher' if with_steam else 'Fallout4'
    plist = {
        'CFBundleDevelopmentRegion': 'en',
        'CFBundleDisplayName': 'Fallout 4',
        'CFBundleExecutable': bundle_exec,
        'CFBundleIconFile': 'AppIcon',
        'CFBundleIdentifier': 'dev.macfo4.fallout4',
        'CFBundleInfoDictionaryVersion': '6.0',
        'CFBundleName': 'Fallout 4',
        'CFBundlePackageType': 'APPL',
        'CFBundleShortVersionString': '0.5.0',
        'CFBundleVersion': '5',
        'LSApplicationCategoryType': 'public.app-category.games',
        'LSMinimumSystemVersion': deploy_target,
        'NSHighResolutionCapable': True,
        'LSSupportsGameMode': True,
    }
    with (contents / 'Info.plist').open('wb') as f:
        plistlib.dump(plist, f)
    (contents / 'PkgInfo').write_text('APPL????', encoding='ascii')

    subprocess.run(['xattr', '-cr', str(app_bundle)], check=False)
    run(['codesign', '--force', '--deep', '--sign', '-', str(app_bundle)])
    print(f'==> Built native Apple Silicon app: {app_bundle}')
    return app_bundle


def main():
    ap = argparse.ArgumentParser(description='Build native Apple Silicon Fallout 4.app')
    ap.add_argument('--out-dir', type=Path, default=REPO_ROOT / 'build')
    ap.add_argument('--decomp', type=Path, default=None, help='Path to momusdigital/f4_decomp')
    ap.add_argument('--decomp-only', default=None)
    ap.add_argument('--decomp-every', type=int, default=1)
    ap.add_argument('--decomp-limit', type=int, default=0)
    ap.add_argument('--decomp-boot-closure', type=int, default=0,
                    help='Compile BFS call-graph closure of up to N units rooted at __tmainCRTStartup/WinMain/InitGame/InitWindows')
    ap.add_argument('--decomp-cache-dir', type=Path, default=None,
                    help='Persistent object cache directory for incremental f4_decomp builds')
    ap.add_argument('--game-data', type=Path, default=None, help='Path to user Fallout 4 game directory')
    ap.add_argument('--steam-api-dylib', type=Path, default=None)
    ap.add_argument('--no-steam', action='store_true')
    ap.add_argument('--deploy-target', default='14.0')
    ap.add_argument('--jobs', type=int, default=max(1, os.cpu_count() or 8))
    args = ap.parse_args()

    build_app(
        out_dir=args.out_dir,
        decomp_dir=args.decomp,
        decomp_only=args.decomp_only,
        decomp_every=args.decomp_every,
        decomp_limit=args.decomp_limit,
        decomp_boot_closure=args.decomp_boot_closure,
        decomp_cache_dir=args.decomp_cache_dir,
        game_data=args.game_data,
        steam_api_dylib=args.steam_api_dylib,
        with_steam=not args.no_steam,
        deploy_target=args.deploy_target,
        jobs=args.jobs,
    )


if __name__ == '__main__':
    main()
