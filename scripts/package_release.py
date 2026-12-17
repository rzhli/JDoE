#!/usr/bin/env python3
"""Package self-contained offline QingFeng release bundles and OS installers for
Linux (.tar.gz + .deb + Arch .pkg.tar.zst) and Windows (.zip + NSIS -setup.exe).

Each self-contained bundle embeds:
  - bin/qingfeng-desktop(.exe)
  - julia/                      matched Julia 1.13 runtime (docs & C headers pruned)
  - depot/{packages,artifacts}  exact offline Julia package & JLL artifact set
  - Project.toml + Manifest.toml
  - src/, ext/, packages/, examples/
  - OS launchers configured with JULIA_PKG_OFFLINE=true and user-writable depot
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
import time
import tomllib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

COPY_DIRS = ["src", "ext", "packages", "examples"]
COPY_FILES = ["Project.toml", "LICENSE", "README.md", "README_CN.md"]
DEPOT_SUBDIRS = ("packages", "artifacts", "prefs")
JULIA_PRUNE_SUBDIRS = {"include", str(Path("share") / "doc"), str(Path("share") / "man")}


def read_version() -> str:
    data = tomllib.loads((ROOT / "Project.toml").read_text(encoding="utf-8"))
    return str(data["version"])


def _handle_remove_readonly(func, path, _exc):
    try:
        os.chmod(path, stat.S_IWRITE | stat.S_IREAD)
    except OSError:
        pass
    func(path)


def rmtree_force(path: Path) -> None:
    if not path.exists() and not path.is_symlink():
        return
    if sys.version_info >= (3, 12):
        shutil.rmtree(path, onexc=_handle_remove_readonly)
    else:
        shutil.rmtree(path, onerror=_handle_remove_readonly)


def copy_tree_safe(
    src: Path,
    dst: Path,
    *,
    platform: str,
    ignore_names: set[str] | None = None,
    prune_rel: set[str] | None = None,
) -> None:
    """Copy a directory tree safely across POSIX and Windows.

    On POSIX, preserves symlinks (required for versioned lib*.so.* in Julia).
    On Windows, avoids creating symlinks (which fail without elevation or break
    zipfile/NSIS on cyclic JLL links such as Ncurses_jll include/ncurses -> .):
    copies regular-file symlink targets as plain files, skips cyclic/dangling
    directory symlinks, and clears read-only bits on copied files.
    """
    src_root = src.resolve()
    ignore_names = ignore_names or set()
    prune_rel = prune_rel or set()
    dst.mkdir(parents=True, exist_ok=True)

    for dirpath, dirnames, filenames in os.walk(src_root, followlinks=False):
        cur = Path(dirpath)
        rel = cur.relative_to(src_root)
        dst_dir = dst / rel
        dst_dir.mkdir(parents=True, exist_ok=True)

        kept_dirs: list[str] = []
        for dname in dirnames:
            if dname in ignore_names:
                continue
            rel_child = str(rel / dname) if str(rel) != "." else dname
            if rel_child in prune_rel:
                continue
            src_child = cur / dname
            dst_child = dst_dir / dname
            if os.path.islink(src_child):
                if platform != "windows":
                    os.symlink(os.readlink(src_child), dst_child)
                continue
            kept_dirs.append(dname)
        dirnames[:] = kept_dirs

        for fname in filenames:
            if fname in ignore_names:
                continue
            src_file = cur / fname
            dst_file = dst_dir / fname
            if os.path.islink(src_file):
                if platform != "windows":
                    os.symlink(os.readlink(src_file), dst_file)
                else:
                    try:
                        target = src_file.resolve(strict=True)
                        if target.is_file():
                            shutil.copy2(target, dst_file)
                            os.chmod(dst_file, os.stat(dst_file).st_mode | stat.S_IWRITE)
                    except OSError:
                        continue
                continue
            shutil.copy2(src_file, dst_file)
            if platform == "windows":
                try:
                    os.chmod(dst_file, os.stat(dst_file).st_mode | stat.S_IWRITE)
                except OSError:
                    pass


def detect_julia_dir() -> Path:
    julia = shutil.which("julia")
    if not julia:
        raise SystemExit("Julia executable not found on PATH; pass --julia-dir explicitly.")
    out = subprocess.check_output(
        [julia, "--startup-file=no", "-e", "print(dirname(Sys.BINDIR))"],
        text=True,
    ).strip()
    return Path(out).resolve()


def copy_julia_runtime(src_julia: Path, dst_julia: Path, platform: str) -> None:
    if not src_julia.is_dir():
        raise SystemExit(f"Julia runtime directory not found: {src_julia}")
    copy_tree_safe(src_julia, dst_julia, platform=platform, prune_rel=JULIA_PRUNE_SUBDIRS)


def copy_offline_depot(src_depot: Path, dst_depot: Path, platform: str) -> None:
    if not src_depot.is_dir():
        raise SystemExit(f"Bundled Julia depot directory not found: {src_depot}")
    packages_dir = src_depot / "packages"
    if not packages_dir.is_dir() or not any(packages_dir.iterdir()):
        raise SystemExit(f"Bundled Julia depot has no packages/: {src_depot}")
    dst_depot.mkdir(parents=True, exist_ok=True)
    for sub in DEPOT_SUBDIRS:
        src_sub = src_depot / sub
        if src_sub.is_dir():
            copy_tree_safe(
                src_sub,
                dst_depot / sub,
                platform=platform,
                ignore_names={"__pycache__", ".git"},
            )


def stage_payload(
    stage: Path,
    binary: Path,
    platform: str,
    *,
    self_contained: bool,
    julia_dir: Path | None,
    depot_dir: Path | None,
    manifest: Path | None,
) -> None:
    rmtree_force(stage)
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

    if self_contained:
        if julia_dir is None or depot_dir is None:
            raise SystemExit("Self-contained build requires --julia-dir and --depot-dir.")
        manifest_path = manifest or (ROOT / "Manifest.toml")
        if not manifest_path.is_file():
            raise SystemExit(f"Self-contained build requires Manifest.toml at {manifest_path}")
        shutil.copy2(manifest_path, stage / "Manifest.toml")
        print(f"Staging Julia runtime from {julia_dir} ...", flush=True)
        copy_julia_runtime(julia_dir, stage / "julia", platform)
        print(f"Staging offline Julia depot from {depot_dir} ...", flush=True)
        copy_offline_depot(depot_dir, stage / "depot", platform)

    if platform == "linux":
        launcher = stage / "qingfeng"
        if self_contained:
            launcher.write_text(
                "#!/usr/bin/env bash\n"
                "set -euo pipefail\n"
                "SELF_DIR=\"$(cd \"$(dirname \"$(readlink -f \"$0\")\")\" && pwd)\"\n"
                "JULIA_DIR=\"$SELF_DIR/julia\"\n"
                "USER_DEPOT=\"${XDG_DATA_HOME:-$HOME/.local/share}/qingfeng/depot\"\n"
                "mkdir -p \"$USER_DEPOT\"\n"
                "export QF_ROOT=\"$SELF_DIR\"\n"
                "export JLRS_JULIA_DIR=\"$JULIA_DIR\"\n"
                "export JULIA_PROJECT=\"$SELF_DIR\"\n"
                "export JULIA_PKG_OFFLINE=\"true\"\n"
                "export JULIA_DEPOT_PATH=\"$USER_DEPOT:$SELF_DIR/depot:\"\n"
                "export JULIA_LOAD_PATH=\"@:@v#.#:@stdlib\"\n"
                "export JULIA_NUM_THREADS=\"${JULIA_NUM_THREADS:-2}\"\n"
                "export JULIA_NUM_PRECOMPILE_TASKS=\"${JULIA_NUM_PRECOMPILE_TASKS:-4}\"\n"
                "export LD_LIBRARY_PATH=\"$JULIA_DIR/lib:$JULIA_DIR/lib/julia${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"\n"
                "exec \"$SELF_DIR/bin/qingfeng-desktop\" \"$@\"\n",
                encoding="utf-8",
            )
            precompile_sh = bin_dir / "precompile.sh"
            precompile_sh.write_text(
                "#!/usr/bin/env bash\n"
                "set -euo pipefail\n"
                "SELF_DIR=\"$(cd \"$(dirname \"$(readlink -f \"$0\")\")/..\" && pwd)\"\n"
                "JULIA_DIR=\"$SELF_DIR/julia\"\n"
                "TARGET_DEPOT=\"${1:-${XDG_DATA_HOME:-$HOME/.local/share}/qingfeng/depot}\"\n"
                "mkdir -p \"$TARGET_DEPOT\"\n"
                "export QF_ROOT=\"$SELF_DIR\"\n"
                "export JLRS_JULIA_DIR=\"$JULIA_DIR\"\n"
                "export JULIA_PROJECT=\"$SELF_DIR\"\n"
                "export JULIA_PKG_OFFLINE=\"true\"\n"
                "export JULIA_DEPOT_PATH=\"$TARGET_DEPOT:$SELF_DIR/depot:\"\n"
                "export JULIA_LOAD_PATH=\"@:@v#.#:@stdlib\"\n"
                "export JULIA_NUM_THREADS=\"${JULIA_NUM_THREADS:-2}\"\n"
                "export JULIA_NUM_PRECOMPILE_TASKS=\"${JULIA_NUM_PRECOMPILE_TASKS:-4}\"\n"
                "exec \"$JULIA_DIR/bin/julia\" --startup-file=no --project=\"$SELF_DIR\" "
                "-e 'using Pkg; Pkg.offline(true); Pkg.precompile([\"QingFeng\", \"JlrsCore\"])'\n",
                encoding="utf-8",
            )
            precompile_sh.chmod(0o755)
        else:
            launcher.write_text(
                "#!/usr/bin/env bash\n"
                "set -euo pipefail\n"
                "SELF_DIR=\"$(cd \"$(dirname \"$(readlink -f \"$0\")\")\" && pwd)\"\n"
                "if ! command -v julia >/dev/null 2>&1; then\n"
                "  echo \"QingFeng requires Julia >= 1.11 on PATH (https://julialang.org).\" >&2\n"
                "  exit 1\n"
                "fi\n"
                "JULIA_DIR=\"$(julia --startup-file=no -e 'print(dirname(Sys.BINDIR))')\"\n"
                "export QF_ROOT=\"$SELF_DIR\"\n"
                "export JLRS_JULIA_DIR=\"$JULIA_DIR\"\n"
                "export JULIA_PROJECT=\"$SELF_DIR\"\n"
                "export LD_LIBRARY_PATH=\"$JULIA_DIR/lib:$JULIA_DIR/lib/julia${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"\n"
                "exec \"$SELF_DIR/bin/qingfeng-desktop\" \"$@\"\n",
                encoding="utf-8",
            )
        launcher.chmod(0o755)
    else:
        launcher = stage / "qingfeng.bat"
        if self_contained:
            launcher.write_text(
                "@echo off\r\n"
                "setlocal\r\n"
                "set \"SELF_DIR=%~dp0\"\r\n"
                "if \"%SELF_DIR:~-1%\"==\"\\\" set \"SELF_DIR=%SELF_DIR:~0,-1%\"\r\n"
                "set \"JULIA_DIR=%SELF_DIR%\\julia\"\r\n"
                "set \"USER_DEPOT=%LOCALAPPDATA%\\QingFeng\\depot\"\r\n"
                "if not exist \"%USER_DEPOT%\" mkdir \"%USER_DEPOT%\"\r\n"
                "set \"PATH=%JULIA_DIR%\\bin;%PATH%\"\r\n"
                "set \"QF_ROOT=%SELF_DIR%\"\r\n"
                "set \"JLRS_JULIA_DIR=%JULIA_DIR%\"\r\n"
                "set \"JULIA_PROJECT=%SELF_DIR%\"\r\n"
                "set \"JULIA_PKG_OFFLINE=true\"\r\n"
                "set \"JULIA_DEPOT_PATH=%USER_DEPOT%;%SELF_DIR%\\depot;\"\r\n"
                "set \"JULIA_LOAD_PATH=@;@v#.#;@stdlib\"\r\n"
                "if not defined JULIA_NUM_THREADS set \"JULIA_NUM_THREADS=2\"\r\n"
                "if not defined JULIA_NUM_PRECOMPILE_TASKS set \"JULIA_NUM_PRECOMPILE_TASKS=4\"\r\n"
                "\"%SELF_DIR%\\bin\\qingfeng-desktop.exe\" %*\r\n",
                encoding="utf-8",
            )
            # Silent launcher for Start Menu / Desktop shortcuts (no flashing cmd window)
            (stage / "qingfeng.vbs").write_text(
                "Set shell = CreateObject(\"WScript.Shell\")\r\n"
                "Set fso = CreateObject(\"Scripting.FileSystemObject\")\r\n"
                "dir = fso.GetParentFolderName(WScript.ScriptFullName)\r\n"
                "cmd = \"\"\"\" & dir & \"\\qingfeng.bat\"\"\"\r\n"
                "For Each arg In WScript.Arguments\r\n"
                "  cmd = cmd & \" \"\"\" & arg & \"\"\"\"\r\n"
                "Next\r\n"
                "shell.Run cmd, 0, False\r\n",
                encoding="utf-8",
            )
            # Offline precompile helper invoked by NSIS installer during setup
            (bin_dir / "precompile.bat").write_text(
                "@echo off\r\n"
                "setlocal\r\n"
                "set \"SELF_DIR=%~dp0..\"\r\n"
                "for %%I in (\"%SELF_DIR%\") do set \"SELF_DIR=%%~fI\"\r\n"
                "set \"JULIA_DIR=%SELF_DIR%\\julia\"\r\n"
                "set \"USER_DEPOT=%LOCALAPPDATA%\\QingFeng\\depot\"\r\n"
                "if not exist \"%USER_DEPOT%\" mkdir \"%USER_DEPOT%\"\r\n"
                "set \"PATH=%JULIA_DIR%\\bin;%PATH%\"\r\n"
                "set \"QF_ROOT=%SELF_DIR%\"\r\n"
                "set \"JLRS_JULIA_DIR=%JULIA_DIR%\"\r\n"
                "set \"JULIA_PROJECT=%SELF_DIR%\"\r\n"
                "set \"JULIA_PKG_OFFLINE=true\"\r\n"
                "set \"JULIA_DEPOT_PATH=%USER_DEPOT%;%SELF_DIR%\\depot;\"\r\n"
                "set \"JULIA_LOAD_PATH=@;@v#.#;@stdlib\"\r\n"
                "if not defined JULIA_NUM_THREADS set \"JULIA_NUM_THREADS=2\"\r\n"
                "if not defined JULIA_NUM_PRECOMPILE_TASKS set \"JULIA_NUM_PRECOMPILE_TASKS=4\"\r\n"
                "echo Precompiling QingFeng core Julia engine offline into %USER_DEPOT% ...\r\n"
                "\"%JULIA_DIR%\\bin\\julia.exe\" --startup-file=no --project=\"%SELF_DIR%\" "
                "-e \"using Pkg; Pkg.offline(true); Pkg.precompile([\\\"QingFeng\\\", \\\"JlrsCore\\\"])\"\r\n"
                "exit /b %ERRORLEVEL%\r\n",
                encoding="utf-8",
            )
        else:
            launcher.write_text(
                "@echo off\r\n"
                "setlocal\r\n"
                "set \"SELF_DIR=%~dp0\"\r\n"
                "if \"%SELF_DIR:~-1%\"==\"\\\" set \"SELF_DIR=%SELF_DIR:~0,-1%\"\r\n"
                "where julia >nul 2>&1 || (\r\n"
                "  echo QingFeng requires Julia ^>= 1.11 on PATH ^(https://julialang.org^).\r\n"
                "  exit /b 1\r\n"
                ")\r\n"
                "for /f \"usebackq delims=\" %%i in (`julia --startup-file^=no -e \"print(dirname(Sys.BINDIR))\"`) do set \"JULIA_DIR=%%i\"\r\n"
                "set \"PATH=%JULIA_DIR%\\bin;%PATH%\"\r\n"
                "set \"QF_ROOT=%SELF_DIR%\"\r\n"
                "set \"JLRS_JULIA_DIR=%JULIA_DIR%\"\r\n"
                "set \"JULIA_PROJECT=%SELF_DIR%\"\r\n"
                "\"%SELF_DIR%\\bin\\qingfeng-desktop.exe\" %*\r\n",
                encoding="utf-8",
            )


def build_linux(
    version: str,
    dist: Path,
    binary: Path,
    *,
    self_contained: bool,
    julia_dir: Path | None,
    depot_dir: Path | None,
    manifest: Path | None,
) -> list[Path]:
    outputs: list[Path] = []
    stage = dist / f"qingfeng-{version}-linux-x86_64"
    stage_payload(
        stage,
        binary,
        "linux",
        self_contained=self_contained,
        julia_dir=julia_dir,
        depot_dir=depot_dir,
        manifest=manifest,
    )

    # 1. Portable .tar.gz
    tar_path = dist / f"qingfeng-{version}-linux-x86_64.tar.gz"
    with tarfile.open(tar_path, "w:gz", compresslevel=6) as tf:
        tf.add(stage, arcname=stage.name)
    outputs.append(tar_path)

    # 2. Debian .deb package (when dpkg-deb is available)
    if shutil.which("dpkg-deb"):
        deb_root = dist / f"deb-build-{version}"
        rmtree_force(deb_root)
        (deb_root / "DEBIAN").mkdir(parents=True)
        (deb_root / "opt").mkdir(parents=True)
        (deb_root / "usr" / "bin").mkdir(parents=True)
        (deb_root / "usr" / "share" / "applications").mkdir(parents=True)
        (deb_root / "usr" / "share" / "icons" / "hicolor" / "256x256" / "apps").mkdir(parents=True)
        shutil.copytree(stage, deb_root / "opt" / "qingfeng", symlinks=True)
        os.symlink("/opt/qingfeng/qingfeng", deb_root / "usr" / "bin" / "qingfeng")
        icon_src = ROOT / "desktop" / "assets" / "qingfeng-256.png"
        if icon_src.is_file():
            shutil.copy2(
                icon_src,
                deb_root / "usr" / "share" / "icons" / "hicolor" / "256x256" / "apps" / "qingfeng.png",
            )
        (deb_root / "usr" / "share" / "applications" / "qingfeng.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=QingFeng\n"
            "Comment=Open-Source Design of Experiments & Statistical Workbench\n"
            "Exec=/usr/bin/qingfeng\n"
            "Icon=qingfeng\n"
            "Terminal=false\n"
            "Categories=Science;Math;Education;\n",
            encoding="utf-8",
        )
        (deb_root / "DEBIAN" / "control").write_text(
            f"Package: qingfeng\n"
            f"Version: {version}\n"
            f"Section: science\n"
            f"Priority: optional\n"
            f"Architecture: amd64\n"
            f"Maintainer: QingFeng Contributors <https://jdoe.dpdns.org>\n"
            f"Homepage: https://jdoe.dpdns.org\n"
            f"Description: Open-Source Design of Experiments and Statistical Workbench\n"
            f" Self-contained Rust/egui desktop workbench with embedded Julia statistical engine.\n",
            encoding="utf-8",
        )
        if self_contained:
            postinst = deb_root / "DEBIAN" / "postinst"
            postinst.write_text(
                "#!/usr/bin/env bash\n"
                "set -e\n"
                "if [ \"$1\" = \"configure\" ] && [ -x /opt/qingfeng/bin/precompile.sh ]; then\n"
                "  echo \"QingFeng: precompiling bundled Julia engine offline (one-time setup)...\"\n"
                "  /opt/qingfeng/bin/precompile.sh /opt/qingfeng/depot || true\n"
                "  chmod -R a+rX /opt/qingfeng/depot/compiled 2>/dev/null || true\n"
                "fi\n",
                encoding="utf-8",
            )
            postinst.chmod(0o755)
            prerm = deb_root / "DEBIAN" / "prerm"
            prerm.write_text(
                "#!/usr/bin/env bash\n"
                "set -e\n"
                "if [ \"$1\" = \"remove\" ] || [ \"$1\" = \"purge\" ]; then\n"
                "  rm -rf /opt/qingfeng/depot/compiled /opt/qingfeng/depot/logs\n"
                "fi\n",
                encoding="utf-8",
            )
            prerm.chmod(0o755)
        deb_path = dist / f"qf_{version}_amd64.deb"
        subprocess.run(
            ["dpkg-deb", "--build", "--root-owner-group", str(deb_root), str(deb_path)],
            check=True,
        )
        rmtree_force(deb_root)
        outputs.append(deb_path)

    # 3. Arch Linux .pkg.tar.zst package (when bsdtar + zstd are available)
    if shutil.which("bsdtar") and shutil.which("zstd"):
        print("Building Arch Linux .pkg.tar.zst package ...", flush=True)
        pkg_root = dist / f"arch-build-{version}"
        rmtree_force(pkg_root)
        (pkg_root / "opt").mkdir(parents=True)
        (pkg_root / "usr" / "bin").mkdir(parents=True)
        (pkg_root / "usr" / "share" / "applications").mkdir(parents=True)
        (pkg_root / "usr" / "share" / "mime" / "packages").mkdir(parents=True)
        (pkg_root / "usr" / "share" / "licenses" / "qingfeng").mkdir(parents=True)
        shutil.copytree(stage, pkg_root / "opt" / "qingfeng", symlinks=True)
        os.symlink("/opt/qingfeng/qingfeng", pkg_root / "usr" / "bin" / "qingfeng")

        for sz in (32, 64, 128, 256, 512):
            icon_src = ROOT / "desktop" / "assets" / f"qingfeng-{sz}.png"
            if icon_src.is_file():
                icon_dir = pkg_root / "usr" / "share" / "icons" / "hicolor" / f"{sz}x{sz}" / "apps"
                icon_dir.mkdir(parents=True, exist_ok=True)
                shutil.copy2(icon_src, icon_dir / "org.qingfeng.QingFeng.png")

        mime_src = ROOT / "desktop" / "org.qingfeng.QingFeng.xml"
        if mime_src.is_file():
            shutil.copy2(mime_src, pkg_root / "usr" / "share" / "mime" / "packages" / "org.qingfeng.QingFeng.xml")

        lic_src = ROOT / "LICENSE"
        if lic_src.is_file():
            shutil.copy2(lic_src, pkg_root / "usr" / "share" / "licenses" / "qingfeng" / "LICENSE")

        (pkg_root / "usr" / "share" / "applications" / "org.qingfeng.QingFeng.desktop").write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Version=1.0\n"
            "Name=QingFeng\n"
            "Name[zh_CN]=QingFeng 实验设计\n"
            "Comment=Open-Source Design of Experiments & Statistical Workbench\n"
            "Comment[zh_CN]=开源实验设计与统计分析工作台\n"
            "Exec=/usr/bin/qingfeng --open %f\n"
            "Icon=org.qingfeng.QingFeng\n"
            "Terminal=false\n"
            "Categories=Science;Math;Education;\n"
            "StartupNotify=true\n"
            "StartupWMClass=org.qingfeng.QingFeng\n"
            "MimeType=application/x-qf;text/csv;text/tab-separated-values;\n"
            "Keywords=doe;experiment;statistics;实验设计;统计;\n",
            encoding="utf-8",
        )

        installed_size = 0
        for dirpath, _dirnames, filenames in os.walk(pkg_root, followlinks=False):
            for fname in filenames:
                fp = Path(dirpath) / fname
                try:
                    installed_size += os.lstat(fp).st_size
                except OSError:
                    pass

        pkgrel = "1"
        pkgver = f"{version}-{pkgrel}"
        (pkg_root / ".PKGINFO").write_text(
            "# Generated by QingFeng release packager\n"
            "pkgname = qingfeng\n"
            "pkgbase = qingfeng\n"
            f"pkgver = {pkgver}\n"
            "pkgdesc = Open-Source Design of Experiments and Statistical Workbench\n"
            "url = https://jdoe.dpdns.org\n"
            f"builddate = {int(time.time())}\n"
            "packager = QingFeng Contributors <https://jdoe.dpdns.org>\n"
            f"size = {installed_size}\n"
            "arch = x86_64\n"
            "license = MIT\n"
            "depend = fontconfig\n"
            "depend = libxkbcommon\n"
            "depend = libglvnd\n",
            encoding="utf-8",
        )

        install_entries = [".PKGINFO"]
        if self_contained:
            (pkg_root / ".INSTALL").write_text(
                "post_install() {\n"
                "  if [ -x /opt/qingfeng/bin/precompile.sh ]; then\n"
                "    echo 'QingFeng: precompiling bundled Julia engine offline (one-time setup)...'\n"
                "    /opt/qingfeng/bin/precompile.sh /opt/qingfeng/depot || true\n"
                "    chmod -R a+rX /opt/qingfeng/depot/compiled 2>/dev/null || true\n"
                "  fi\n"
                "  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q /usr/share/applications || true\n"
                "  command -v update-mime-database >/dev/null 2>&1 && update-mime-database /usr/share/mime >/dev/null 2>&1 || true\n"
                "}\n"
                "post_upgrade() {\n"
                "  post_install\n"
                "}\n"
                "pre_remove() {\n"
                "  rm -rf /opt/qingfeng/depot/compiled /opt/qingfeng/depot/logs\n"
                "}\n"
                "post_remove() {\n"
                "  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q /usr/share/applications || true\n"
                "  command -v update-mime-database >/dev/null 2>&1 && update-mime-database /usr/share/mime >/dev/null 2>&1 || true\n"
                "}\n",
                encoding="utf-8",
            )
            install_entries.append(".INSTALL")

        payload_entries = ["opt", "usr"]
        subprocess.run(
            [
                "bsdtar",
                "-czf",
                ".MTREE",
                "--format=mtree",
                "--options=!all,use-set,type,uid,gid,mode,time,size,md5,sha256,link",
                "--uid",
                "0",
                "--gid",
                "0",
                "--uname",
                "root",
                "--gname",
                "root",
                "--exclude=.MTREE",
                *install_entries,
                *payload_entries,
            ],
            cwd=pkg_root,
            check=True,
        )

        pkg_path = dist / f"qingfeng-{pkgver}-x86_64.pkg.tar.zst"
        tar_entries = [".PKGINFO", ".MTREE", *([".INSTALL"] if self_contained else []), *payload_entries]
        tar_proc = subprocess.Popen(
            [
                "bsdtar",
                "--uid",
                "0",
                "--gid",
                "0",
                "--uname",
                "root",
                "--gname",
                "root",
                "-cf",
                "-",
                *tar_entries,
            ],
            cwd=pkg_root,
            stdout=subprocess.PIPE,
        )
        zstd_proc = subprocess.Popen(
            ["zstd", "-T0", "-12", "-q", "-f", "-o", str(pkg_path)],
            stdin=tar_proc.stdout,
        )
        assert tar_proc.stdout is not None
        tar_proc.stdout.close()
        zstd_rc = zstd_proc.wait()
        tar_rc = tar_proc.wait()
        if tar_rc != 0 or zstd_rc != 0:
            raise SystemExit(f"Arch .pkg.tar.zst packaging failed (bsdtar={tar_rc}, zstd={zstd_rc})")
        rmtree_force(pkg_root)
        outputs.append(pkg_path)

    rmtree_force(stage)
    return outputs


def find_makensis() -> str | None:
    found = shutil.which("makensis")
    if found:
        return found
    for candidate in (
        Path(r"C:\Program Files (x86)\NSIS\makensis.exe"),
        Path(r"C:\Program Files\NSIS\makensis.exe"),
    ):
        if candidate.is_file():
            return str(candidate)
    return None


def build_windows(
    version: str,
    dist: Path,
    binary: Path,
    *,
    self_contained: bool,
    julia_dir: Path | None,
    depot_dir: Path | None,
    manifest: Path | None,
) -> list[Path]:
    outputs: list[Path] = []
    stage = dist / f"qingfeng-{version}-windows-x86_64"
    stage_payload(
        stage,
        binary,
        "windows",
        self_contained=self_contained,
        julia_dir=julia_dir,
        depot_dir=depot_dir,
        manifest=manifest,
    )

    # 1. Portable .zip (os.walk with followlinks=False avoids reparse-point errors)
    print("Building portable Windows .zip ...", flush=True)
    zip_path = dist / f"qingfeng-{version}-windows-x86_64.zip"
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for dirpath, _dirnames, filenames in os.walk(stage, followlinks=False):
            cur = Path(dirpath)
            for fname in filenames:
                file = cur / fname
                if os.path.islink(file):
                    continue
                arcname = (Path(stage.name) / file.relative_to(stage)).as_posix()
                zf.write(file, arcname=arcname)
    outputs.append(zip_path)

    # 2. NSIS installer .exe
    makensis = find_makensis()
    nsi_script = ROOT / "scripts" / "windows" / "qingfeng.nsi"
    if makensis and nsi_script.is_file():
        print(f"Building Windows NSIS installer via {makensis} ...", flush=True)
        exe_out = dist / f"qingfeng-{version}-windows-x86_64-setup.exe"
        subprocess.run(
            [
                makensis,
                f"/DVERSION={version}",
                f"/DSTAGE_DIR={stage}",
                f"/DOUT_FILE={exe_out}",
                f"/DSELF_CONTAINED={1 if self_contained else 0}",
                str(nsi_script),
            ],
            check=True,
        )
        outputs.append(exe_out)
    elif os.environ.get("QF_REQUIRE_NSIS") == "1":
        raise SystemExit("makensis not found while QF_REQUIRE_NSIS=1")

    rmtree_force(stage)
    return outputs


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument(
        "--platform",
        choices=["linux", "windows"],
        default="windows" if sys.platform == "win32" else "linux",
    )
    ap.add_argument("--version", default=None)
    ap.add_argument("--binary", default=None)
    ap.add_argument("--dist", default=str(ROOT / "dist"))
    ap.add_argument("--julia-dir", default=None, help="Path to matched Julia runtime root (parent of bin/)")
    ap.add_argument("--depot-dir", default=None, help="Path to clean instantiated Julia depot (packages/ + artifacts/)")
    ap.add_argument("--manifest", default=None, help="Path to locked Manifest.toml (default: <repo>/Manifest.toml)")
    ap.add_argument(
        "--lite",
        action="store_true",
        help="Build lightweight bundle without bundled Julia runtime or offline package depot",
    )
    args = ap.parse_args()

    version = (args.version or read_version()).lstrip("v")
    dist = Path(args.dist).resolve()
    dist.mkdir(parents=True, exist_ok=True)
    default_bin = (
        ROOT
        / "desktop"
        / "target"
        / "release"
        / ("qingfeng-desktop.exe" if args.platform == "windows" else "qingfeng-desktop")
    )
    binary = Path(args.binary).resolve() if args.binary else default_bin
    if not binary.is_file():
        raise SystemExit(f"Release binary not found: {binary}")

    self_contained = not args.lite
    julia_dir = Path(args.julia_dir).resolve() if args.julia_dir else (detect_julia_dir() if self_contained else None)
    depot_dir = Path(args.depot_dir).resolve() if args.depot_dir else None
    manifest = Path(args.manifest).resolve() if args.manifest else None

    if args.platform == "linux":
        outputs = build_linux(
            version,
            dist,
            binary,
            self_contained=self_contained,
            julia_dir=julia_dir,
            depot_dir=depot_dir,
            manifest=manifest,
        )
    else:
        outputs = build_windows(
            version,
            dist,
            binary,
            self_contained=self_contained,
            julia_dir=julia_dir,
            depot_dir=depot_dir,
            manifest=manifest,
        )

    for out in outputs:
        print(f"PACKAGED: {out.name} ({out.stat().st_size / (1024 * 1024):.2f} MiB) sha256={sha256_file(out)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
