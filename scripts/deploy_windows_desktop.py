"""把 Windows Release 构建同步到固定桌面版目录，并维护固定的桌面快捷方式。

固定布局（以后更新版本也只覆盖这里的程序文件，快捷方式目标永远不变）：
  F:\\DeepSeek Gemini AI program\\亨泰之神电脑版\\亨泰之神.exe
  桌面\\亨泰之神.lnk

运行前先执行：
  flutter build windows --release --no-pub
然后：
  python scripts/deploy_windows_desktop.py

更新时会保留 userdata（便携数据）、portable_config、dlsite_jp_proxy 和
WebView2 缓存，不会清掉用户数据。
"""

from __future__ import annotations

import argparse
import ctypes
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXE_NAME = '亨泰之神.exe'
SHORTCUT_NAME = '亨泰之神.lnk'
DEFAULT_INSTALL_DIR = ROOT.parent / '亨泰之神电脑版'
USER_DATA_DIR = 'userdata'
RUNTIME_DIRS = {'portable_config', 'dlsite_jp_proxy', 'userdata'}


def desktop_directory() -> Path:
    """读取真实桌面目录（兼容 OneDrive 重定向后的中文“桌面”路径）。"""
    if os.name == 'nt':
        buffer = ctypes.create_unicode_buffer(260)
        # CSIDL_DESKTOPDIRECTORY = 0x10
        result = ctypes.windll.shell32.SHGetFolderPathW(
            None, 0x10, None, 0, buffer
        )
        if result == 0 and buffer.value:
            return Path(buffer.value)
    return Path.home() / 'Desktop'


def should_copy(relative: Path) -> bool:
    parts = relative.parts
    if not parts:
        return False
    first = parts[0]
    if first in RUNTIME_DIRS or first.endswith('.WebView2'):
        return False
    if relative.name.endswith('.log'):
        return False
    if relative.name in {'.DS_Store', 'Thumbs.db'}:
        return False
    return True


def deploy(install_dir: Path) -> Path:
    source = ROOT / 'build' / 'windows' / 'x64' / 'runner' / 'Release'
    source_exe = source / EXE_NAME
    if not source_exe.is_file():
        raise SystemExit(f'找不到 Windows Release 构建：{source_exe}\n请先运行 flutter build windows --release --no-pub')

    install_dir.mkdir(parents=True, exist_ok=True)
    copied = 0
    for file in sorted(source.rglob('*')):
        if not file.is_file():
            continue
        relative = file.relative_to(source)
        if not should_copy(relative):
            continue
        target = install_dir / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_file():
            src_stat = file.stat()
            dst_stat = target.stat()
            if (
                src_stat.st_size == dst_stat.st_size
                and int(src_stat.st_mtime) == int(dst_stat.st_mtime)
            ):
                continue
        shutil.copy2(file, target)
        copied += 1

    # 创建空的 userdata 目录后，应用会在固定目录内以便携模式保存数据（F 盘），
    # 不会占用 C 盘 AppData；已有内容不会被覆盖。
    (install_dir / USER_DATA_DIR).mkdir(parents=True, exist_ok=True)
    print(f'已同步 {copied} 个文件到：{install_dir}')
    return install_dir / EXE_NAME


def ensure_shortcut(target_exe: Path, shortcut_dir: Path | None = None) -> Path:
    desktop = shortcut_dir or desktop_directory()
    desktop.mkdir(parents=True, exist_ok=True)
    shortcut = desktop / SHORTCUT_NAME
    install_dir = target_exe.parent

    script = r'''
$Shortcut = $env:HT_LNK_SHORTCUT
$Target = $env:HT_LNK_TARGET
$WorkDir = $env:HT_LNK_WORKDIR
$Icon = $env:HT_LNK_ICON
$shell = New-Object -ComObject WScript.Shell
if (Test-Path -LiteralPath $Shortcut) {
  $existing = $shell.CreateShortcut($Shortcut)
  if ($existing.TargetPath -eq $Target -and $existing.IconLocation -eq $Icon) {
    Write-Output 'KEEP'
    exit 0
  }
}
$s = $shell.CreateShortcut($Shortcut)
$s.TargetPath = $Target
$s.WorkingDirectory = $WorkDir
$s.IconLocation = $Icon
$s.Description = '亨泰之神电脑版'
$s.WindowStyle = 1
$s.Save()
Write-Output 'CREATED'
'''
    icon = f'{target_exe},0'
    env = os.environ.copy()
    env.update(
        {
            'HT_LNK_SHORTCUT': str(shortcut),
            'HT_LNK_TARGET': str(target_exe),
            'HT_LNK_WORKDIR': str(install_dir),
            'HT_LNK_ICON': icon,
        }
    )
    result = subprocess.run(
        [
            'powershell',
            '-NoProfile',
            '-NonInteractive',
            '-ExecutionPolicy',
            'Bypass',
            '-Command',
            script,
        ],
        env=env,
        capture_output=True,
        text=True,
        encoding='utf-8',
        errors='replace',
    )
    if result.returncode != 0:
        raise SystemExit(f'创建桌面快捷方式失败：{result.stderr.strip()}')
    if not shortcut.is_file():
        raise SystemExit(f'桌面快捷方式没有生成：{shortcut}')
    state = result.stdout.strip().splitlines()[-1] if result.stdout.strip() else ''
    print(f'桌面快捷方式：{shortcut}' + ('（保持不变）' if state == 'KEEP' else '（已创建）'))
    return shortcut


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        '--install-dir',
        type=Path,
        default=DEFAULT_INSTALL_DIR,
        help='固定桌面版目录（默认在项目同级的 F 盘目录）',
    )
    parser.add_argument('--desktop-dir', type=Path, default=None)
    options = parser.parse_args()
    target = deploy(options.install_dir.resolve())
    ensure_shortcut(target, options.desktop_dir)


if __name__ == '__main__':
    main()