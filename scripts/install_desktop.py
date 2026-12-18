#!/usr/bin/env python3
"""Register QingFeng and its supplied logo for the current Linux desktop user.

No sudo and no default file-association changes. --data-home allows staging
and verification without modifying the user's desktop directories.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def exec_quote(value):
    # Desktop Entry Exec has command quoting and string escaping layers.
    escaped = ''.join(('\\' + char) if char in '\\"`$' else char for char in str(value))
    return '"' + escaped.replace('\\', '\\\\') + '"'


def entries(root, data_home):
    source = (root / 'desktop/org.qingfeng.QingFeng.desktop').read_text()
    lines = []
    for line in source.splitlines():
        if line.startswith('Exec='):
            line = f'Exec=/usr/bin/python3 {exec_quote(root / "scripts/run_egui.py")} --offline --release --open %f'
        elif line.startswith('Path='):
            line = 'Path=' + str(root).replace('\\', '\\\\')
        lines.append(line)
    output = {data_home / 'applications/org.qingfeng.QingFeng.desktop': ('\n'.join(lines) + '\n').encode()}
    for size in (32, 64, 128, 256, 512):
        output[data_home / f'icons/hicolor/{size}x{size}/apps/org.qingfeng.QingFeng.png'] = (
            root / f'desktop/assets/qingfeng-{size}.png').read_bytes()
    output[data_home / 'mime/packages/org.qingfeng.QingFeng.xml'] = (root / 'desktop/org.qingfeng.QingFeng.xml').read_bytes()
    return output


def atomic_write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and path.read_bytes() == data:
        return
    fd, temporary = tempfile.mkstemp(prefix='.' + path.name + '-', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(data)
        os.chmod(temporary, 0o644)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data-home', type=Path, help='Override XDG_DATA_HOME (for staging)')
    parser.add_argument('--no-refresh', action='store_true', help='Skip desktop cache commands')
    parser.add_argument('--dry-run', action='store_true', help='List destinations without writing')
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    data_home = args.data_home or Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share')
    if not data_home.is_absolute():
        parser.error('The data directory must be absolute.')
    outputs = entries(root, data_home)
    for path, data in outputs.items():
        print(path)
        if not args.dry_run:
            atomic_write(path, data)
    if not args.dry_run:
        validator = shutil.which('desktop-file-validate')
        if validator:
            subprocess.run([validator, str(data_home / 'applications/org.qingfeng.QingFeng.desktop')], check=True)
        if not args.no_refresh:
            hicolor = data_home / 'icons/hicolor'
            if hicolor.is_dir():
                os.utime(hicolor, None)
                gtk_cache = shutil.which('gtk-update-icon-cache')
                if gtk_cache and (hicolor / 'index.theme').is_file():
                    subprocess.run([gtk_cache, '-f', '-t', str(hicolor)], check=False)
                elif (hicolor / 'icon-theme.cache').is_file():
                    (hicolor / 'icon-theme.cache').unlink(missing_ok=True)
            for tool, extra in [('update-desktop-database', [str(data_home / 'applications')]),
                                ('update-mime-database', [str(data_home / 'mime')])]:
                if shutil.which(tool):
                    subprocess.run([tool, *extra], check=True)
            # KService / KIconLoader uses the running desktop user's cache;
            # invalidate KDE's icon-cache.kcache so replaced icons take effect immediately.
            if args.data_home is None:
                cache_home = Path(os.environ.get('XDG_CACHE_HOME') or Path.home() / '.cache')
                kcache = cache_home / 'icon-cache.kcache'
                if kcache.is_file():
                    kcache.unlink(missing_ok=True)
                if shutil.which('kbuildsycoca6'):
                    subprocess.run(['kbuildsycoca6', '--noincremental'], check=True)
    print('Desktop integration staged.' if args.data_home else 'Restart QingFeng and pin its new launcher to the taskbar.')


if __name__ == '__main__':
    main()
