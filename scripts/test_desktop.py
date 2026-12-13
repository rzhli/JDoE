#!/usr/bin/env python3
"""Run offline Rust desktop unit tests with the active Julia lib directory."""
import os
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
jdir = subprocess.check_output(
    ["julia", "--startup-file=no", "-e", "print(dirname(Sys.BINDIR))"],
    text=True,
).strip()
env = os.environ.copy()
env["CARGO_HOME"] = str(root / ".runtime" / "cargo")
env["JLRS_JULIA_DIR"] = jdir
env["LD_LIBRARY_PATH"] = f"{jdir}/lib:{jdir}/lib/julia:" + env.get("LD_LIBRARY_PATH", "")
cmd = ["cargo", "+stable", "test", "--manifest-path", str(root / "desktop" / "Cargo.toml"), "--locked", "--offline"] + sys.argv[1:]
raise SystemExit(subprocess.call(cmd, env=env))
