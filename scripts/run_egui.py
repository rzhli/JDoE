#!/usr/bin/env python3
"""Build and launch QingFeng with the real Julia installation behind juliaup."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

from desktop_build import (build_state, cached_build_matches, julia_install_dir, save_build_state,
                           sysimage_state)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--setup", action="store_true", help="Instantiate Julia and fetch Rust dependencies")
    parser.add_argument("--build-only", action="store_true")
    parser.add_argument("--build", action="store_true", help="Always ask Cargo to check/rebuild the desktop executable")
    parser.add_argument("--prepare", action="store_true", help="Build and warm the embedded Julia cache, then exit")
    parser.add_argument("--sysimage", action="store_true",
                        help="Build the dependency system image for fast starts, warm the cache, then exit")
    parser.add_argument("--no-sysimage", action="store_true", help="Remove the dependency system image")
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--offline", action="store_true", help="Use already downloaded Cargo dependencies")
    args, app_args = parser.parse_known_args()
    started = time.monotonic()
    timing = bool(os.environ.get("QF_STARTUP_TIMING"))
    root = Path(__file__).resolve().parent.parent
    julia = shutil.which("julia")
    cargo = shutil.which("cargo")
    if not julia:
        parser.error("Julia is required. Install Julia or add it to PATH.")
    env = os.environ.copy()
    env.setdefault("CARGO_HOME", str(root / ".runtime" / "cargo"))
    # Julia's trailing empty depot entry adds system depots but excludes ~/.julia.
    # Include the user's existing package cache explicitly after our writable cache.
    env.setdefault("JULIA_DEPOT_PATH", os.pathsep.join([
        str(root / ".runtime" / "julia-depot"), str(Path.home() / ".julia"), ""
    ]))
    env["QF_ROOT"] = str(root)
    env["JULIA_PROJECT"] = str(root)
    env.setdefault("JULIA_NUM_THREADS", "2")
    env.setdefault("JULIA_NUM_PRECOMPILE_TASKS", "4")
    # juliaup's shim is not the directory containing Julia's headers and shared library.
    # Asking Julia costs a process start before the window opens, so the answer is
    # reused until the command, juliaup's configuration or the directory changes.
    julia_dir = julia_install_dir(
        julia, env, root / ".runtime" / "desktop-build" / "julia.json",
        lambda: subprocess.check_output(
            [julia, "--startup-file=no", "-e", "print(dirname(Sys.BINDIR))"], env=env, text=True
        ).strip(),
        fresh=args.setup or args.build or args.build_only or args.prepare or args.sysimage,
    )
    if timing:
        print(f"[launcher] locate Julia: {time.monotonic() - started:.3f}s", file=sys.stderr, flush=True)
    env["JLRS_JULIA_DIR"] = julia_dir
    lib = str(Path(julia_dir) / "lib")
    loader = "DYLD_LIBRARY_PATH" if sys.platform == "darwin" else "LD_LIBRARY_PATH"
    env[loader] = lib + (os.pathsep + env[loader] if env.get(loader) else "")
    toolchain = "+stable" if shutil.which("rustup") else None
    cargo_command = [cargo] + ([toolchain] if toolchain else [])
    binary = root / "desktop" / "target" / ("release" if args.release else "debug") / "qingfeng-desktop"
    stamp = root / ".runtime" / "desktop-build" / ("release.json" if args.release else "debug.json")
    current = build_state(root, binary, julia_dir, env)
    needs_build = (args.setup or args.build_only or args.build or args.prepare or args.sysimage
                   or not cached_build_matches(stamp, current))
    if needs_build and not cargo:
        parser.error("The desktop needs rebuilding. Install Cargo and a Rust toolchain >= 1.97.")
    if args.setup:
        subprocess.run([julia, "--startup-file=no", "--project=" + str(root), "-e",
                        "using Pkg; Pkg.instantiate(); Pkg.precompile()"], env=env, check=True)
        subprocess.run(cargo_command + ["fetch", "--locked"], cwd=root / "desktop", env=env, check=True)
    build = cargo_command + ["build", "--locked"]
    if args.offline:
        build.append("--offline")
    if args.release:
        build.append("--release")
    build_started = time.monotonic()
    if needs_build:
        subprocess.run(build, cwd=root / "desktop", env=env, check=True)
        save_build_state(stamp, build_state(root, binary, julia_dir, env))
    if timing:
        action = "build" if needs_build else "reuse current executable"
        print(f"[launcher] {action}: {time.monotonic() - build_started:.3f}s", file=sys.stderr, flush=True)
        print(f"[launcher] before executable: {time.monotonic() - started:.3f}s", file=sys.stderr, flush=True)
    # The dependency system image is optional. It is named to the executable only
    # while it matches the installed Julia and the resolved package versions; a
    # stale one is ignored (the ordinary package caches still work) until
    # --prepare or --sysimage rebuilds it.
    image = root / ".runtime" / "sysimage" / "qingfeng-deps.so"
    image_stamp = image.with_suffix(".json")
    if args.no_sysimage:
        image.unlink(missing_ok=True)
        image_stamp.unlink(missing_ok=True)
    image_ready = cached_build_matches(image_stamp, sysimage_state(root, julia_dir, image))
    if not args.no_sysimage and (args.sysimage or (args.prepare and image_stamp.is_file() and not image_ready)):
        image_stamp.unlink(missing_ok=True)
        image_started = time.monotonic()
        build_env = dict(env, JULIA_PKG_OFFLINE="true") if args.offline else env
        subprocess.run([julia, "--startup-file=no", "--project=" + str(root / "scripts" / "sysimage"),
                        str(root / "scripts" / "sysimage" / "build.jl"), str(root), str(image)],
                       env=build_env, check=True)
        save_build_state(image_stamp, sysimage_state(root, julia_dir, image))
        image_ready = cached_build_matches(image_stamp, sysimage_state(root, julia_dir, image))
        if timing:
            print(f"[launcher] system image: {time.monotonic() - image_started:.3f}s", file=sys.stderr, flush=True)
    if image_ready and not env.get("QF_NO_SYSIMAGE"):
        env["QF_SYSIMAGE"] = str(image)
    if args.prepare or args.sysimage:
        # Warm with the actual embedded runtime/options, not a differently
        # configured Julia CLI. Keep the check's session out of user settings.
        with tempfile.TemporaryDirectory(prefix="qingfeng-prepare-") as directory:
            prepare_env = dict(env, XDG_CONFIG_HOME=directory, QF_PREPARE_OPTIONAL="1")
            try:
                subprocess.run([str(binary), "--startup-check"], env=prepare_env, check=True)
            except subprocess.CalledProcessError:
                # An image the runtime cannot start from must not reach a launch.
                if "QF_SYSIMAGE" in env:
                    image_stamp.unlink(missing_ok=True)
                raise
        return
    if args.build_only:
        return
    # On Linux Wayland sessions with XWayland available (DISPLAY set), prefer the
    # X11 backend unless the user explicitly requested a backend via
    # WINIT_UNIX_BACKEND. Multi-viewport winit/smithay-client-toolkit on Wayland
    # can hit a protocol race (`not a valid new object id, message data_offer(n)`)
    # when rapidly opening/activating secondary windows.
    if (sys.platform.startswith("linux")
            and env.get("DISPLAY")
            and env.get("WAYLAND_DISPLAY")
            and not env.get("WINIT_UNIX_BACKEND")
            and not env.get("QF_FORCE_WAYLAND")):
        env["WINIT_UNIX_BACKEND"] = "x11"
    os.execve(binary, [str(binary), *app_args], env)


if __name__ == "__main__":
    try:
        main()
    except (subprocess.CalledProcessError, OSError) as error:
        sys.exit(str(error))
