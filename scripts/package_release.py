#!/usr/bin/env python3
"""Package JDoE release bundles and OS installers for Linux (.tar.gz + .deb)
and Windows (.zip + NSIS .exe).
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import tomllib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

COPY_DIRS = ["src", "ext", "packages", "examples"]
COPY_FILES = ["Project.toml", "LICENSE", "README.md", "README_CN.md"]


def read_version() -> str:
    data = tomllib.loads((ROOT / "Project.toml").read_text(encoding="utf-8"))
    return str(data["version"])


def stage_payload(stage: Path, binary: Path, platform: str) -> None:
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)
    bin_dir = stage / "bin"
    bin_dir.mkdir()
    dst_bin = bin_dir / binary.name
    shutil.copy2(binary, dst_bin)
    if platform == "linux":
        dst_bin.chmod(dst_bin.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

    for fname in COPY_FILES:
        src = ROOT / fname
        if src.is_file():
            shutil.copy2(src, stage / fname)

    for dname in COPY_DIRS:
        src = ROOT / dname
        if src.is_dir():
            shutil.copytree(
                src,
                stage / dname,
                ignore=shutil.ignore_patterns("Manifest.toml", "__pycache__", "*.ji", "*.cov"),
            )

    if platform == "linux":
        launcher = stage / "jdoe"
        launcher.write_text(
            "#!/usr/bin/env bash\n"
            "set -euo pipefail\n"
            "SELF_DIR=\"$(cd \"$(dirname \"$(readlink -f \"$0\")\")\" && pwd)\"\n"
            "if ! command -v julia >/dev/null 2>&1; then\n"
            "  echo \"JDoE requires Julia >= 1.11 on PATH (https://julialang.org).\" >&2\n"
            "  exit 1\n"
            "fi\n"
            "JULIA_DIR=\"$(julia --startup-file=no -e 'print(dirname(Sys.BINDIR))')\"\n"
            "export JDOE_ROOT=\"$SELF_DIR\"\n"
            "export JULIA_PROJECT=\"$SELF_DIR\"\n"
            "export LD_LIBRARY_PATH=\"$JULIA_DIR/lib:$JULIA_DIR/lib/julia${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"\n"
            "exec \"$SELF_DIR/bin/jdoe-desktop\" \"$@\"\n",
            encoding="utf-8",
        )
        launcher.chmod(0o755)
    else:
        launcher = stage / "jdoe.bat"
        launcher.write_text(
            "@echo off\r\n"
            "setlocal\r\n"
            "set \"SELF_DIR=%~dp0\"\r\n"
            "if \"%SELF_DIR:~-1%\"==\"\\\" set \"SELF_DIR=%SELF_DIR:~0,-1%\"\r\n"
            "where julia >nul 2>&1 || (\r\n"
            "  echo JDoE requires Julia ^>= 1.11 on PATH ^(https://julialang.org^).\r\n"
            "  exit /b 1\r\n"
            ")\r\n"
            "for /f \"usebackq delims=\" %%i in (`julia --startup-file^=no -e \"print(dirname(Sys.BINDIR))\"`) do set \"JULIA_DIR=%%i\"\r\n"
            "set \"PATH=%JULIA_DIR%\\bin;%PATH%\"\r\n"
            "set \"JDOE_ROOT=%SELF_DIR%\"\r\n"
            "set \"JULIA_PROJECT=%SELF_DIR%\"\r\n"
            "\"%SELF_DIR%\\bin\\jdoe-desktop.exe\" %*\r\n",
            encoding="utf-8",
        )


def build_linux(version: str, dist: Path, binary: Path) -> list[Path]:
    outputs: list[Path] = []
    stage = dist / f"jdoe-{version}-linux-x86_64"
    stage_payload(stage, binary, "linux")

    # 1. Portable .tar.gz
    tar_path = dist / f"jdoe-{version}-linux-x86_64.tar.gz"
    with tarfile.open(tar_path, "w:gz") as tf:
        tf.add(stage, arcname=stage.name)
    outputs.append(tar_path)

    # 2. Debian .deb package (when dpkg-deb is available)
    if shutil.which("dpkg-deb"):
        deb_root = dist / f"deb-build-{version}"
        if deb_root.exists():
            shutil.rmtree(deb_root)
        (deb_root / "DEBIAN").mkdir(parents=True)
        (deb_root / "opt").mkdir(parents=True)
        (deb_root / "usr" / "bin").mkdir(parents=True)
        (deb_root / "usr" / "share" / "applications").mkdir(parents=True)
        shutil.copytree(stage, deb_root / "opt" / "jdoe")
        os.symlink("/opt/jdoe/jdoe", deb_root / "usr" / "bin" / "jdoe")
        (deb_root / "usr" / "share" / "applications" / "jdoe.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=JDoE\n"
            "Comment=Open-Source Design of Experiments & Statistical Workbench\n"
            "Exec=/usr/bin/jdoe\n"
            "Terminal=false\n"
            "Categories=Science;Math;Education;\n",
            encoding="utf-8",
        )
        (deb_root / "DEBIAN" / "control").write_text(
            f"Package: jdoe\n"
            f"Version: {version}\n"
            f"Section: science\n"
            f"Priority: optional\n"
            f"Architecture: amd64\n"
            f"Maintainer: JDoE Contributors <https://jdoe.dpdns.org>\n"
            f"Homepage: https://jdoe.dpdns.org\n"
            f"Description: Open-Source Design of Experiments and Statistical Workbench\n"
            f" Native Rust/egui desktop workbench backed by an embedded Julia statistical engine.\n",
            encoding="utf-8",
        )
        deb_path = dist / f"jdoe_{version}_amd64.deb"
        subprocess.run(["dpkg-deb", "--build", "--root-owner-group", str(deb_root), str(deb_path)], check=True)
        shutil.rmtree(deb_root)
        outputs.append(deb_path)

    shutil.rmtree(stage)
    return outputs


def build_windows(version: str, dist: Path, binary: Path) -> list[Path]:
    outputs: list[Path] = []
    stage = dist / f"jdoe-{version}-windows-x86_64"
    stage_payload(stage, binary, "windows")

    # 1. Portable .zip
    zip_path = dist / f"jdoe-{version}-windows-x86_64.zip"
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for file in stage.rglob("*"):
            if file.is_file():
                zf.write(file, arcname=str(Path(stage.name) / file.relative_to(stage)))
    outputs.append(zip_path)

    # 2. NSIS installer .exe (when makensis is available, e.g. GitHub windows-latest)
    makensis = shutil.which("makensis")
    nsi_script = ROOT / "scripts" / "windows" / "jdoe.nsi"
    if makensis and nsi_script.is_file():
        exe_out = dist / f"jdoe-{version}-windows-x86_64-setup.exe"
        subprocess.run([
            makensis,
            f"/DVERSION={version}",
            f"/DSTAGE_DIR={stage}",
            f"/DOUT_FILE={exe_out}",
            str(nsi_script),
        ], check=True)
        outputs.append(exe_out)

    shutil.rmtree(stage)
    return outputs


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--platform", choices=["linux", "windows"], default="windows" if sys.platform == "win32" else "linux")
    ap.add_argument("--version", default=None)
    ap.add_argument("--binary", default=None)
    ap.add_argument("--dist", default=str(ROOT / "dist"))
    args = ap.parse_args()

    version = (args.version or read_version()).lstrip("v")
    dist = Path(args.dist).resolve()
    dist.mkdir(parents=True, exist_ok=True)
    default_bin = ROOT / "desktop" / "target" / "release" / ("jdoe-desktop.exe" if args.platform == "windows" else "jdoe-desktop")
    binary = Path(args.binary).resolve() if args.binary else default_bin
    if not binary.is_file():
        raise SystemExit(f"Release binary not found: {binary}")

    outputs = build_linux(version, dist, binary) if args.platform == "linux" else build_windows(version, dist, binary)
    for out in outputs:
        print(f"PACKAGED: {out.name} ({out.stat().st_size // 1024} KiB) sha256={sha256_file(out)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
