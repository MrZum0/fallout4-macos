#!/usr/bin/env python3
"""Suppress noisy steamcmd/gogdl output and render live download progress (CLI + GUI).

Modeled after `pedroh77/MacBeth/tools/download_progress.py`, enhanced with real-time disk
telemetry for `steamcmd +download_depot` (which otherwise prints zero progress while
downloading multi-gigabyte depots):
- Runs `steamcmd` or `gogdl` inside a real POSIX PTY so prompts and updates stream live.
- Detects Steam password, Steam Guard / 2FA code, and Steam Mobile App confirmation prompts
  and emits `@@PROMPT <kind> <message>` for MacFO4 Installer's secure in-app PTY bar.
- Continuously polls active depot / target directories every 0.5s to measure actual bytes
  written on disk, rolling transfer speed (MB/s), ETA, and active filename — emitting smooth
  `@@DL_PROGRESS <pct> <phase>` and `@@DL_DETAIL <stats>` lines for the GUI and live TTY bars.
"""
from __future__ import annotations
import argparse
from collections import deque
import glob
import os
from pathlib import Path
import pty
import re
import select
import shutil
import signal
import subprocess
import sys
import termios
import time

ANSI_RE = re.compile(r'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07')

STEAM_UPDATE_RE = re.compile(
    r'Update state\s*\([^)]+\)\s*([^,]+),\s*progress:\s*([0-9]+(?:\.[0-9]+)?)\s*\((\d+)\s*/\s*(\d+)\)',
    re.IGNORECASE,
)
STEAM_DEPOT_START_SIZE_RE = re.compile(
    r'Downloading depot\s+(\d+)\s*\((?:(\d+)\s+files?,\s*)?([0-9]+(?:\.[0-9]+)?)\s*(B|KB|MB|GB)\)',
    re.IGNORECASE,
)
STEAM_DEPOT_START_RE = re.compile(r'Downloading depot\s+(\d+)\s*\(([^)]+)\)', re.IGNORECASE)
STEAM_DEPOT_DONE_RE = re.compile(r'Depot download complete\s*:\s*"([^"]+)"', re.IGNORECASE)
STEAM_DEPOT_FAIL_RE = re.compile(r'Depot download failed\s*:\s*(.+)', re.IGNORECASE)

GOG_PROGRESS_RE = re.compile(
    r'Progress:\s*([0-9]+(?:\.[0-9]+)?)(?:\s+(\d+)\s*/\s*(\d+))?',
    re.IGNORECASE,
)
GOG_BYTES_RE = re.compile(
    r'([0-9]+(?:\.[0-9]+)?\s*[KMG]i?B)\s*/\s*([0-9]+(?:\.[0-9]+)?\s*[KMG]i?B)',
    re.IGNORECASE,
)
GOG_SPEED_RE = re.compile(r'([0-9]+(?:\.[0-9]+)?\s*[KMG]i?B/s)', re.IGNORECASE)
PCT_FALLBACK_RE = re.compile(r'(?:^|\s|\()([0-9]{1,3}(?:\.[0-9]+)?)%')

STEAM_PHASE_LABELS = {
    'downloading': 'Downloading',
    'validating': 'Validating',
    'verifying update': 'Verifying',
    'preallocating': 'Preallocating',
    'reconfiguring': 'Preparing',
    'committing': 'Finalizing',
    'staging': 'Staging',
}

DEPOT_FRIENDLY_NAMES = {
    '377161': 'Base Content A',
    '377162': 'Fallout 4 Executable (1.10.163)',
    '377163': 'Base Content B',
    '377164': 'English Data & Voices',
    '435870': 'Automatron',
    '435871': 'Automatron (English)',
    '435880': 'Wasteland Workshop',
    '435881': 'Far Harbor',
    '435882': 'Far Harbor (English)',
    '480630': 'Contraptions Workshop',
    '480631': 'Vault-Tec Workshop',
    '393885': 'Vault-Tec Workshop (English)',
    '490650': 'Nuka-World',
    '393895': 'Nuka-World (English)',
    '540810': 'High Resolution Texture Pack',
}

UNIT_MULT = {
    'B': 1,
    'KB': 1024,
    'MB': 1024 * 1024,
    'GB': 1024 * 1024 * 1024,
}


def hsize(num_bytes: int | float) -> str:
    b = max(0.0, float(num_bytes or 0))
    for unit in ('B', 'KB', 'MB', 'GB'):
        if b < 1024.0 or unit == 'GB':
            return f'{int(b)} {unit}' if unit == 'B' else f'{b:.1f} {unit}'
        b /= 1024.0
    return f'{b:.1f} GB'


def hspeed(bps: float) -> str:
    if bps <= 0:
        return ''
    return f'{hsize(bps)}/s'


def heta(seconds: float) -> str:
    if seconds <= 0 or seconds > 86400 * 7:
        return ''
    s = int(round(seconds))
    h, rem = divmod(s, 3600)
    m, sec = divmod(rem, 60)
    if h > 0:
        return f'{h:d}:{m:02d}:{sec:02d}'
    return f'{m:02d}:{sec:02d}'


def parse_size_bytes(val_str: str, unit_str: str) -> int:
    try:
        return int(float(val_str) * UNIT_MULT.get(unit_str.upper(), 1))
    except ValueError:
        return 0


def discover_steam_content_roots(watch_dirs: list[str], cmd_exe: str, app_id: str) -> list[Path]:
    roots: list[Path] = []
    seen: set[str] = set()

    def add(p: Path):
        s = str(p)
        if s not in seen:
            seen.add(s)
            roots.append(p)

    for wd in watch_dirs:
        wp = Path(wd)
        add(wp)
        add(wp / 'steamapps' / 'content' / f'app_{app_id}')
        add(wp / 'steamapps' / 'downloading' / app_id)

    add(Path.home() / 'Library' / 'Application Support' / 'Steam' / 'steamapps' / 'content' / f'app_{app_id}')
    add(Path.home() / 'Library' / 'Application Support' / 'Steam' / 'steamapps' / 'downloading' / app_id)

    exe_path = shutil.which(cmd_exe) or cmd_exe
    try:
        real_exe = Path(exe_path).resolve()
        for anc in (real_exe.parent, real_exe.parent.parent):
            add(anc / 'steamapps' / 'content' / f'app_{app_id}')
            add(anc / 'MacOS' / 'steamapps' / 'content' / f'app_{app_id}')
            add(anc / 'steamapps' / 'downloading' / app_id)
            add(anc / 'MacOS' / 'steamapps' / 'downloading' / app_id)
    except OSError:
        pass

    for pat in (
        f'/opt/homebrew/Caskroom/steamcmd/*/MacOS/steamapps/content/app_{app_id}',
        f'/usr/local/Caskroom/steamcmd/*/MacOS/steamapps/content/app_{app_id}',
        f'/opt/homebrew/Caskroom/steamcmd/*/MacOS/steamapps/downloading/{app_id}',
        f'/usr/local/Caskroom/steamcmd/*/MacOS/steamapps/downloading/{app_id}',
    ):
        for g in glob.glob(pat):
            add(Path(g))

    return roots


def scan_dir_disk_bytes(root: Path, since_epoch: float) -> tuple[int, int, str, float]:
    """Return (allocated_bytes, file_count, newest_filename, newest_mtime) under root."""
    total_bytes = 0
    file_count = 0
    newest_name = ''
    newest_mtime = 0.0
    if not root.is_dir():
        return (0, 0, '', 0.0)
    stack = [root]
    while stack:
        cur = stack.pop()
        try:
            with os.scandir(cur) as it:
                for entry in it:
                    try:
                        if entry.is_dir(follow_symlinks=False):
                            stack.append(Path(entry.path))
                        elif entry.is_file(follow_symlinks=False):
                            st = entry.stat(follow_symlinks=False)
                            # On macOS APFS, st_blocks * 512 reflects actual written blocks even when
                            # SteamCMD preallocates sparse/truncated target files.
                            blk_bytes = st.st_blocks * 512
                            sz = min(st.st_size, blk_bytes) if blk_bytes > 0 else st.st_size
                            total_bytes += sz
                            file_count += 1
                            if st.st_mtime >= newest_mtime:
                                newest_mtime = st.st_mtime
                                if st.st_mtime >= since_epoch - 3.0:
                                    newest_name = entry.name
                    except OSError:
                        pass
        except OSError:
            pass
    return (total_bytes, file_count, newest_name, newest_mtime)


class SpeedEstimator:
    """Sliding-window transfer rate estimator (6s window for smooth MB/s & ETA)."""

    def __init__(self, window_sec: float = 6.0):
        self.window_sec = window_sec
        self.samples: deque[tuple[float, int]] = deque()

    def reset(self, now: float, initial_bytes: int = 0):
        self.samples.clear()
        self.samples.append((now, initial_bytes))

    def record(self, now: float, cur_bytes: int) -> float:
        if self.samples and cur_bytes < self.samples[-1][1]:
            self.samples.clear()
        self.samples.append((now, cur_bytes))
        cutoff = now - self.window_sec
        while len(self.samples) > 2 and self.samples[0][0] < cutoff:
            self.samples.popleft()
        if len(self.samples) < 2:
            return 0.0
        dt = now - self.samples[0][0]
        db = cur_bytes - self.samples[0][1]
        if dt < 0.25 or db <= 0:
            return 0.0
        return db / dt


class DownloadProgressUI:
    SPIN = ('⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏')
    BAR_WIDTH = 24

    def __init__(self, label: str, total_depots: int = 1):
        self.label = label
        self.total_depots = max(1, total_depots)
        self.depots_done = 0
        self.gui = os.environ.get('MACFO4_GUI') == '1'
        self.fancy = (not self.gui) and sys.stdout.isatty() and os.environ.get('TERM', 'dumb') != 'dumb'
        self.spin_idx = 0
        self.active = False
        self.paused_for_prompt = False
        self.pct = -1.0
        self.phase = label
        self.detail = ''
        self._last_gui_emit: tuple[str, str, float] = ('', '', 0.0)
        self._last_detail_emit: tuple[str, float] = ('', 0.0)

        if self.fancy:
            self.gold = '\033[38;5;220m'
            self.green = '\033[38;5;84m'
            self.red = '\033[38;5;203m'
            self.cyan = '\033[38;5;51m'
            self.dim = '\033[2m'
            self.reset = '\033[0m'
        else:
            self.gold = self.green = self.red = self.cyan = self.dim = self.reset = ''

    def start(self, initial_phase: str | None = None):
        if initial_phase:
            self.phase = initial_phase
        if self.fancy:
            self.active = True
            sys.stdout.write('\033[?25l')
            self.tick()
        elif self.gui:
            self._emit_gui(-1.0, self.phase, force=True)

    def pause_for_prompt(self, prompt_text: str):
        if self.fancy:
            if self.active and not self.paused_for_prompt:
                sys.stdout.write('\r\033[K\033[?25h')
                sys.stdout.flush()
            self.paused_for_prompt = True
            sys.stdout.write(f'  {self.cyan}?{self.reset} {prompt_text}')
            sys.stdout.flush()
        elif not self.gui:
            sys.stdout.write(prompt_text)
            sys.stdout.flush()

    def resume_after_prompt(self):
        if self.fancy and self.paused_for_prompt:
            self.paused_for_prompt = False
            sys.stdout.write('\n\033[?25l')
            self.tick()

    def update(self, pct: float | None, phase: str | None = None, detail: str | None = None, force: bool = False):
        if pct is not None:
            self.pct = -1.0 if float(pct) < 0 else max(0.0, min(100.0, float(pct)))
        if phase:
            self.phase = phase
        if detail is not None:
            self.detail = detail
        if self.gui:
            self._emit_gui(self.pct, self.phase, force=force)
            if detail is not None:
                self._emit_detail(self.detail, force=force)
        elif self.fancy and not self.paused_for_prompt:
            self.tick()

    def _emit_gui(self, pct_val: float, msg: str, force: bool = False):
        now = time.monotonic()
        pct_str = '-1' if pct_val < 0 else f'{pct_val:.1f}'
        last_pct, last_msg, last_t = self._last_gui_emit
        if force or pct_str != last_pct or (msg != last_msg and now - last_t >= 0.25):
            self._last_gui_emit = (pct_str, msg, now)
            print(f'@@DL_PROGRESS {pct_str} {msg}', flush=True)

    def _emit_detail(self, detail_msg: str, force: bool = False):
        now = time.monotonic()
        last_d, last_t = self._last_detail_emit
        if force or (detail_msg != last_d and now - last_t >= 0.25):
            self._last_detail_emit = (detail_msg, now)
            print(f'@@DL_DETAIL {detail_msg}', flush=True)

    def tick(self):
        if not self.fancy or self.paused_for_prompt:
            return
        self.spin_idx = (self.spin_idx + 1) % len(self.SPIN)
        glyph = f'{self.cyan}{self.SPIN[self.spin_idx]}{self.reset}'
        self._draw(glyph)

    def _draw(self, glyph: str, end: str = ''):
        cols = shutil.get_terminal_size((80, 24)).columns
        max_len = max(cols - 1, 24)
        if self.pct < 0:
            text = f'{self.phase}' + (f'  {self.detail}' if self.detail else '')
            if len(text) > max_len - 5:
                text = text[: max_len - 6] + '…'
            sys.stdout.write(f'\r  {glyph} {text}\033[K{end}')
            sys.stdout.flush()
            return

        pct_i = int(round(self.pct))
        filled = (pct_i * self.BAR_WIDTH) // 100
        bar = ('█' * filled) + ('░' * (self.BAR_WIDTH - filled))
        detail_part = f'  {self.dim}{self.detail}{self.reset}' if self.detail else ''
        sys.stdout.write(f'\r  {glyph} {self.phase} {self.gold}{bar}{self.reset} {pct_i:3d}%{detail_part}\033[K{end}')
        sys.stdout.flush()

    def finish(self, ok: bool):
        if self.fancy:
            if self.paused_for_prompt:
                sys.stdout.write('\n')
                self.paused_for_prompt = False
            if ok:
                self.pct = 100.0
                self.phase = self.label
                self._draw(f'{self.green}✔{self.reset}', end='\n')
            else:
                sys.stdout.write(f'\r  {self.red}✘{self.reset} {self.label} failed\033[K\n')
            sys.stdout.write('\033[?25h')
            sys.stdout.flush()
            self.active = False
        elif self.gui and ok:
            self._emit_gui(100.0, self.label, force=True)
            self._emit_detail('Download complete.', force=True)

    def restore_cursor(self):
        if self.fancy and self.active:
            sys.stdout.write('\033[?25h')
            sys.stdout.flush()
            self.active = False


def sync_stdin_echo(stdin_fd: int, master_fd: int, orig_attrs):
    if orig_attrs is None:
        return
    try:
        pty_lflag = termios.tcgetattr(master_fd)[3]
        want_echo = bool(pty_lflag & termios.ECHO)
        cur_attrs = termios.tcgetattr(stdin_fd)
        has_echo = bool(cur_attrs[3] & termios.ECHO)
        if want_echo != has_echo:
            if want_echo:
                cur_attrs[3] |= termios.ECHO
            else:
                cur_attrs[3] &= ~termios.ECHO
            termios.tcsetattr(stdin_fd, termios.TCSANOW, cur_attrs)
    except (OSError, termios.error):
        pass


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--mode', choices=['steam', 'gog'], required=True)
    p.add_argument('--label', required=True)
    p.add_argument('--log', required=True)
    p.add_argument('--depots', type=int, default=1)
    p.add_argument('--app-id', default='377160')
    p.add_argument('--watch-dir', action='append', default=[])
    p.add_argument('--fail-on-depot-error', action='store_true')
    p.add_argument('cmd', nargs=argparse.REMAINDER)
    args = p.parse_args()

    cmd = args.cmd
    if cmd and cmd[0] == '--':
        cmd = cmd[1:]
    if not cmd:
        sys.stderr.write('download_progress.py: missing command\n')
        return 2

    ui = DownloadProgressUI(args.label, total_depots=args.depots)
    initial = 'Connecting to Steam...' if args.mode == 'steam' else f'{args.label}...'
    ui.start(initial)
    if ui.gui:
        ui._emit_detail('Starting download client...', force=True)

    content_roots = discover_steam_content_roots(args.watch_dir, cmd[0], args.app_id) if args.mode == 'steam' else [Path(w) for w in args.watch_dir]
    speed_est = SpeedEstimator(window_sec=6.0)

    # Active Steam depot tracking state (updated by live disk polling every 0.5s)
    active_depot_id: str = ''
    active_depot_name: str = ''
    active_depot_expected_bytes: int = 0
    active_depot_expected_files: int = 0
    active_depot_initial_bytes: int = 0
    active_depot_start_epoch: float = 0.0
    active_depot_last_log_bucket: int = -1
    active_depot_last_log_t: float = 0.0
    last_disk_poll_t: float = 0.0
    last_gog_text_t: float = time.monotonic()
    gog_start_epoch: float = time.time()
    gog_initial_bytes: int = 0
    if args.mode == 'gog' and content_roots:
        gog_initial_bytes = sum(scan_dir_disk_bytes(r, gog_start_epoch)[0] for r in content_roots)
        speed_est.reset(time.monotonic(), gog_initial_bytes)

    def measure_active_depot(depot_id: str, since_epoch: float) -> tuple[int, int, str]:
        best_bytes = 0
        best_files = 0
        best_name = ''
        best_mtime = 0.0
        for root in content_roots:
            # Check exact depot_<id> subdir first, then root itself if it already ends in depot_<id>
            cand = root if root.name == f'depot_{depot_id}' else (root / f'depot_{depot_id}')
            if cand.is_dir():
                b, fc, fn, mt = scan_dir_disk_bytes(cand, since_epoch)
                if b > best_bytes or (b == best_bytes and fc > best_files):
                    best_bytes, best_files = b, fc
                if fn and mt >= best_mtime:
                    best_mtime = mt
                    best_name = fn
        return (best_bytes, best_files, best_name)

    def poll_disk_progress(force: bool = False):
        nonlocal last_disk_poll_t, active_depot_last_log_bucket, active_depot_last_log_t
        now = time.monotonic()
        if not force and (now - last_disk_poll_t) < 0.5:
            return
        last_disk_poll_t = now

        if args.mode == 'steam' and active_depot_id:
            cur_b, cur_files, active_file = measure_active_depot(active_depot_id, active_depot_start_epoch)
            exp_b = active_depot_expected_bytes
            bps = speed_est.record(now, cur_b)
            cur_idx = min(ui.total_depots, ui.depots_done + 1)
            phase = f'Downloading {active_depot_name} (depot {active_depot_id} · {cur_idx}/{ui.total_depots})'

            # Distinguish verifying a pre-cached depot from active downloading
            is_cached_verify = (
                exp_b > 0
                and active_depot_initial_bytes >= int(exp_b * 0.95)
                and cur_b <= active_depot_initial_bytes + (4 * 1024 * 1024)
                and bps < 64 * 1024
            )

            parts: list[str] = []
            if is_cached_verify:
                parts.append(f'Verifying cached files ({hsize(cur_b)} on disk)')
                if active_file:
                    parts.append(active_file)
                overall_pct = -1.0 if ui.depots_done == 0 else (ui.depots_done * 100.0) / ui.total_depots
                ui.update(overall_pct, phase=phase, detail='  •  '.join(parts))
                return

            depot_frac = 0.0
            if exp_b > 0:
                depot_frac = min(0.995, max(0.0, cur_b / float(exp_b)))
                parts.append(f'{hsize(cur_b)} / {hsize(exp_b)}')
            elif cur_b > 0:
                parts.append(f'{hsize(cur_b)} downloaded')

            if bps >= 1024:
                parts.append(hspeed(bps))
                if exp_b > cur_b:
                    eta_s = heta((exp_b - cur_b) / bps)
                    if eta_s:
                        parts.append(f'ETA {eta_s}')
            elif cur_b == 0:
                parts.append('Receiving chunks from Steam CDN…')
            else:
                parts.append('Writing / verifying chunks…')

            if active_depot_expected_files > 0 and cur_files > 0:
                parts.append(f'{min(cur_files, active_depot_expected_files)}/{active_depot_expected_files} files')
            if active_file:
                parts.append(active_file)

            overall_pct = ((ui.depots_done + depot_frac) / ui.total_depots) * 100.0
            # Keep progress bar animated indeterminate until real bytes begin landing on the first depot
            display_pct = -1.0 if (ui.depots_done == 0 and cur_b == 0) else overall_pct
            detail_str = '  •  '.join(parts)
            ui.update(display_pct, phase=phase, detail=detail_str)

            # Periodically emit a concise milestone line into the Details log so it's never silent
            if ui.gui and exp_b > 0 and cur_b > 0:
                depot_pct_i = int(round(depot_frac * 100.0))
                bucket = depot_pct_i // 10
                if (bucket > active_depot_last_log_bucket and bucket > 0) or (now - active_depot_last_log_t >= 20.0):
                    active_depot_last_log_bucket = max(active_depot_last_log_bucket, bucket)
                    active_depot_last_log_t = now
                    spd_part = f' · {hspeed(bps)}' if bps >= 1024 else ''
                    eta_part = f' · ETA {heta((exp_b - cur_b) / bps)}' if (bps >= 1024 and exp_b > cur_b) else ''
                    print(
                        f'==> [Steam] {active_depot_name} ({active_depot_id}): '
                        f'{hsize(cur_b)} / {hsize(exp_b)} ({depot_pct_i}%){spd_part}{eta_part}',
                        flush=True,
                    )

        elif args.mode == 'gog' and content_roots and (now - last_gog_text_t) >= 1.5:
            cur_b = 0
            latest_f = ''
            latest_mt = 0.0
            for r in content_roots:
                b, _, fn, mt = scan_dir_disk_bytes(r, gog_start_epoch)
                cur_b += b
                if fn and mt >= latest_mt:
                    latest_mt = mt
                    latest_f = fn
            bps = speed_est.record(now, cur_b)
            delta_b = max(0, cur_b - gog_initial_bytes)
            if delta_b > 0 or bps >= 1024:
                parts = [f'{hsize(cur_b)} on disk']
                if bps >= 1024:
                    parts.append(hspeed(bps))
                if latest_f:
                    parts.append(latest_f)
                ui.update(None, phase=args.label, detail='  •  '.join(parts))

    master_fd, slave_fd = pty.openpty()
    proc = None
    stdin_fd = sys.stdin.fileno() if (args.mode == 'steam' and sys.stdin.isatty()) else None
    orig_stdin_attrs = None
    if stdin_fd is not None and not ui.gui:
        try:
            orig_stdin_attrs = termios.tcgetattr(stdin_fd)
        except (OSError, termios.error):
            orig_stdin_attrs = None
    elif args.mode == 'steam':
        try:
            stdin_fd = sys.stdin.fileno()
        except Exception:
            stdin_fd = None

    def handle_signal(signum, _frame):
        if proc and proc.poll() is None:
            try:
                proc.terminate()
            except OSError:
                pass
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    rc = 1
    buf = ''
    prompt_sent_marker = ''
    depot_errors: list[str] = []

    def handle_prompt_check(text: str):
        nonlocal prompt_sent_marker
        low = text.lower()
        if 'waiting for confirmation' in low or 'confirm the login' in low or 'steam mobile app' in low or 'steam guard mobile authenticator' in low:
            if prompt_sent_marker != 'mobile':
                prompt_sent_marker = 'mobile'
                if ui.gui:
                    print('@@PROMPT mobile Approve the login in your Steam Mobile App...', flush=True)
                ui.update(-1, phase='Waiting for Steam Mobile App confirmation...', detail='Check your Steam Mobile App to approve login')
        elif ('steam guard' in low or 'two-factor' in low or 'auth code' in low) and (':' in text or 'enter' in low):
            if prompt_sent_marker != 'steamguard':
                prompt_sent_marker = 'steamguard'
                if ui.gui:
                    print('@@PROMPT steamguard SteamCMD is asking for your Steam Guard / 2FA code:', flush=True)
                else:
                    ui.pause_for_prompt('Steam Guard / 2FA code: ')
        elif 'password:' in low and prompt_sent_marker != 'password':
            prompt_sent_marker = 'password'
            if ui.gui:
                print('@@PROMPT password SteamCMD is asking for your Steam password (or approve in Steam Mobile App):', flush=True)
            else:
                ui.pause_for_prompt('Steam password: ')

    def handle_line(line: str):
        nonlocal prompt_sent_marker, active_depot_id, active_depot_name
        nonlocal active_depot_expected_bytes, active_depot_expected_files
        nonlocal active_depot_initial_bytes, active_depot_start_epoch
        nonlocal active_depot_last_log_bucket, active_depot_last_log_t, last_gog_text_t
        s = line.strip()
        if not s:
            return
        if args.mode == 'steam':
            handle_prompt_check(s)
            m_sz = STEAM_DEPOT_START_SIZE_RE.search(s)
            m_start = STEAM_DEPOT_START_RE.search(s) if not m_sz else None
            if m_sz or m_start:
                prompt_sent_marker = ''
                ui.resume_after_prompt()
                if m_sz:
                    depot_id = m_sz.group(1)
                    exp_files = int(m_sz.group(2)) if m_sz.group(2) else 0
                    exp_bytes = parse_size_bytes(m_sz.group(3), m_sz.group(4))
                else:
                    depot_id = m_start.group(1)
                    exp_files = 0
                    exp_bytes = 0
                active_depot_id = depot_id
                active_depot_name = DEPOT_FRIENDLY_NAMES.get(depot_id, f'Depot {depot_id}')
                active_depot_expected_bytes = exp_bytes
                active_depot_expected_files = exp_files
                active_depot_start_epoch = time.time()
                active_depot_last_log_bucket = -1
                active_depot_last_log_t = time.monotonic()
                init_b, _, _ = measure_active_depot(depot_id, active_depot_start_epoch)
                active_depot_initial_bytes = init_b
                speed_est.reset(time.monotonic(), init_b)
                if ui.gui:
                    sz_txt = f' ({hsize(exp_bytes)})' if exp_bytes > 0 else ''
                    print(f'==> [Steam] Starting {active_depot_name} (depot {depot_id}){sz_txt}...', flush=True)
                poll_disk_progress(force=True)
                return

            m_done = STEAM_DEPOT_DONE_RE.search(s)
            if m_done:
                prompt_sent_marker = ''
                done_name = active_depot_name or f'Depot {active_depot_id}'
                done_id = active_depot_id
                active_depot_id = ''
                active_depot_expected_bytes = 0
                ui.depots_done = min(ui.total_depots, ui.depots_done + 1)
                pct = (ui.depots_done * 100.0) / ui.total_depots
                if ui.gui and done_id:
                    print(f'==> [Steam] Completed {done_name} (depot {done_id}) [{ui.depots_done}/{ui.total_depots}]', flush=True)
                ui.update(pct, phase=f'Completed {done_name} ({ui.depots_done}/{ui.total_depots})', detail='Preparing next depot…', force=True)
                return

            m_fail = STEAM_DEPOT_FAIL_RE.search(s)
            if m_fail:
                active_depot_id = ''
                depot_errors.append(m_fail.group(1).strip())
                return

            m = STEAM_UPDATE_RE.search(s)
            if m:
                prompt_sent_marker = ''
                raw_state = m.group(1).strip().lower()
                pct = float(m.group(2))
                cur_b = int(m.group(3))
                tot_b = int(m.group(4))
                bps = speed_est.record(time.monotonic(), cur_b)
                phase_word = STEAM_PHASE_LABELS.get(raw_state, raw_state.capitalize())
                phase = f'{phase_word} {args.label.replace("Downloading ", "", 1)}' if raw_state == 'downloading' else f'{phase_word}...'
                parts = []
                if tot_b > 0:
                    parts.append(f'{hsize(cur_b)} / {hsize(tot_b)}')
                if bps >= 1024:
                    parts.append(hspeed(bps))
                    if tot_b > cur_b:
                        eta_s = heta((tot_b - cur_b) / bps)
                        if eta_s:
                            parts.append(f'ETA {eta_s}')
                ui.update(pct, phase=phase, detail='  •  '.join(parts))
                return

            low = s.lower()
            if 'logged in ok' in low or 'waiting for user info...ok' in low:
                prompt_sent_marker = ''
                ui.resume_after_prompt()
                ui.update(-1.0, phase='Authenticated with Steam, starting depot download...', detail='Negotiating depot manifests with Steam CDN…', force=True)
            elif 'logging in user' in low:
                ui.update(-1.0, phase='Logging in to Steam...', detail='Authenticating session…')
            elif 'waiting for user info' in low:
                prompt_sent_marker = ''
                ui.update(-1.0, phase='Fetching Steam app metadata...', detail='Retrieving Fallout 4 depot list…')
        else:
            m = GOG_PROGRESS_RE.search(s)
            if m:
                last_gog_text_t = time.monotonic()
                pct = float(m.group(1))
                parts = []
                cur_b = tot_b = 0
                if m.group(2) and m.group(3):
                    cur_b, tot_b = int(m.group(2)), int(m.group(3))
                    if tot_b > 0:
                        parts.append(f'{hsize(cur_b)} / {hsize(tot_b)}')
                if not parts:
                    bm = GOG_BYTES_RE.search(s)
                    if bm:
                        parts.append(f'{bm.group(1)} / {bm.group(2)}')
                sm = GOG_SPEED_RE.search(s)
                if sm:
                    parts.append(sm.group(1))
                elif cur_b > 0:
                    bps = speed_est.record(last_gog_text_t, cur_b)
                    if bps >= 1024:
                        parts.append(hspeed(bps))
                        if tot_b > cur_b:
                            eta_s = heta((tot_b - cur_b) / bps)
                            if eta_s:
                                parts.append(f'ETA {eta_s}')
                ui.update(pct, phase=args.label, detail='  •  '.join(parts))
                return
            pm = PCT_FALLBACK_RE.search(s)
            if pm:
                last_gog_text_t = time.monotonic()
                pct = float(pm.group(1))
                if 0.0 <= pct <= 100.0:
                    parts = []
                    bm = GOG_BYTES_RE.search(s)
                    if bm:
                        parts.append(f'{bm.group(1)} / {bm.group(2)}')
                    sm = GOG_SPEED_RE.search(s)
                    if sm:
                        parts.append(sm.group(1))
                    ui.update(pct, phase=args.label, detail='  •  '.join(parts))

    try:
        os.makedirs(os.path.dirname(os.path.abspath(args.log)), exist_ok=True)
        with open(args.log, 'w', encoding='utf-8', errors='replace') as logf:
            proc = subprocess.Popen(cmd, stdin=slave_fd, stdout=slave_fd, stderr=slave_fd, close_fds=True)
            os.close(slave_fd)
            slave_fd = -1

            while True:
                if args.mode == 'steam' and stdin_fd is not None and not ui.gui:
                    sync_stdin_echo(stdin_fd, master_fd, orig_stdin_attrs)

                watch = [master_fd]
                if stdin_fd is not None:
                    watch.append(stdin_fd)
                try:
                    rlist, _, _ = select.select(watch, [], [], 0.12)
                except InterruptedError:
                    continue

                if stdin_fd is not None and stdin_fd in rlist:
                    try:
                        in_data = os.read(stdin_fd, 1024)
                    except OSError:
                        in_data = b''
                    if in_data:
                        try:
                            os.write(master_fd, in_data)
                        except OSError:
                            pass
                        if b'\n' in in_data or b'\r' in in_data:
                            ui.resume_after_prompt()
                    else:
                        stdin_fd = None

                if master_fd in rlist:
                    try:
                        chunk = os.read(master_fd, 4096)
                    except OSError:
                        chunk = b''
                    if not chunk:
                        break
                    text = ANSI_RE.sub('', chunk.decode('utf-8', errors='replace'))
                    text = text.replace('\r\n', '\n').replace('\r', '\n')
                    logf.write(text)
                    logf.flush()
                    buf += text

                    while '\n' in buf:
                        line, buf = buf.split('\n', 1)
                        handle_line(line)

                    if args.mode == 'steam' and buf.strip():
                        handle_prompt_check(buf)
                else:
                    if proc.poll() is not None:
                        break
                    poll_disk_progress()
                    ui.tick()

            if buf.strip():
                handle_line(buf)
            rc = proc.wait()
    finally:
        if slave_fd >= 0:
            try:
                os.close(slave_fd)
            except OSError:
                pass
        try:
            os.close(master_fd)
        except OSError:
            pass
        if orig_stdin_attrs is not None and sys.stdin.isatty():
            try:
                termios.tcsetattr(sys.stdin.fileno(), termios.TCSANOW, orig_stdin_attrs)
            except (OSError, termios.error):
                pass
        ui.restore_cursor()

    if args.fail_on_depot_error and depot_errors and rc == 0:
        rc = 1

    ui.finish(rc == 0)
    if rc != 0:
        try:
            with open(args.log, 'r', encoding='utf-8', errors='replace') as lf:
                lines = [ln.rstrip() for ln in lf.readlines() if ln.strip()]
            if lines:
                sys.stderr.write(f'  Last lines of {args.log}:\n')
                for ln in lines[-20:]:
                    sys.stderr.write(f'    {ln}\n')
        except OSError:
            pass
    return rc


if __name__ == '__main__':
    sys.exit(main())
