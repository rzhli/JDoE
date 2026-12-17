"""Reuse a verified desktop build without asking Cargo to recheck shell PATH."""
import hashlib
import json
import os
from pathlib import Path
import shlex


def file_state(path):
    try:
        stat = path.stat()
        return [stat.st_size, stat.st_mtime_ns]
    except FileNotFoundError:
        return None


def build_state(root, binary, julia_dir, env):
    """Track Cargo's emitted dependencies, manifests, configuration and Julia ABI.

    PATH and loader search paths deliberately do not invalidate a built executable.
    An explicit --build still delegates all environment-sensitive checks to Cargo.
    """
    if not binary.is_file() or not os.access(binary, os.X_OK):
        return None
    try:
        dependency_line = binary.with_suffix('.d').read_text().splitlines()[0]
        _, separator, dependencies = dependency_line.partition(': ')
        if not separator:
            return None
        paths = {Path(name) for name in shlex.split(dependencies)}
        if not paths or any(not path.is_file() for path in paths):
            return None
    except (OSError, ValueError, IndexError):
        return None

    # Dep-info includes local crate sources and build-script inputs, but not
    # their manifests or Cargo configuration. Include missing config paths so
    # adding a config/manifest invalidates the launch cache too.
    parents = {root, root / 'desktop'}
    for path in paths:
        if path.is_relative_to(root):
            for parent in path.parents:
                if not parent.is_relative_to(root):
                    break
                parents.add(parent)
    paths.update(root / 'desktop' / name for name in ('Cargo.toml', 'Cargo.lock'))
    for parent in parents:
        paths.update(parent / name for name in ('Cargo.toml', 'rust-toolchain', 'rust-toolchain.toml'))
    config_parents = {root / 'desktop', *root.parents, root}
    for parent in config_parents:
        paths.update(parent / '.cargo' / name for name in ('config', 'config.toml'))
    for cargo_home in (Path.home() / '.cargo', Path(env['CARGO_HOME'])):
        paths.update(cargo_home / name for name in ('config', 'config.toml'))
    julia_dir = Path(julia_dir)
    paths.update(julia_dir / name for name in ('bin/julia', 'include/julia/julia_version.h'))
    paths.update((julia_dir / 'lib').glob('libjulia.*'))
    options = {key: value for key, value in env.items() if key in (
        'RUSTFLAGS', 'CARGO_ENCODED_RUSTFLAGS', 'RUSTUP_TOOLCHAIN',
        'CC', 'CXX', 'CFLAGS', 'CXXFLAGS', 'CPPFLAGS', 'AR', 'LIBRARY_PATH',
    ) or key.startswith(('CARGO_PROFILE_', 'CARGO_BUILD_', 'CARGO_TARGET_'))}
    return {
        'version': 1, 'binary': [str(binary), file_state(binary)],
        'julia_dir': str(julia_dir), 'options': options,
        'files': {str(path): file_state(path) for path in sorted(paths)},
    }


def cached_build_matches(path, current):
    if current is None:
        return False
    try:
        return json.loads(path.read_text()) == current
    except (OSError, ValueError):
        return False


def save_build_state(path, state):
    if state is None:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + f'.{os.getpid()}.tmp')
    temporary.write_text(json.dumps(state, sort_keys=True) + '\n')
    temporary.replace(path)


def _juliaup_has_directory_overrides(configs):
    """True when any existing juliaup.json declares per-directory overrides (or is unreadable)."""
    for path in configs:
        if not path.is_file():
            continue
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            return True
        overrides = data.get('Overrides') if isinstance(data, dict) else None
        if overrides:
            return True
    return False


def julia_probe_key(julia, env):
    """Everything that decides which installation the `julia` command starts.

    juliaup's launcher picks the channel from its configuration, the channel
    override variable and per-directory overrides. Include `cwd` only when a
    juliaup configuration actually defines per-directory overrides so launches
    from different directories do not pay a redundant Julia startup probe.
    """
    command = Path(julia)
    try:
        command = command.resolve()
    except OSError:
        pass
    depots = [Path(entry) for entry in env.get('JULIAUP_DEPOT_PATH', '').split(os.pathsep) if entry]
    configs = [depot / 'juliaup' / 'juliaup.json' for depot in depots or [Path.home() / '.julia']]
    return {
        'version': 2, 'command': [str(command), file_state(command)],
        'configs': {str(path): file_state(path) for path in configs},
        'channel': env.get('JULIAUP_CHANNEL'),
        'directory': os.getcwd() if _juliaup_has_directory_overrides(configs) else None,
    }


def julia_install_dir(julia, env, cache, probe, fresh=False):
    """Answer Julia's installation directory, starting Julia only when it may have moved."""
    key = julia_probe_key(julia, env)
    if not fresh:
        try:
            saved = json.loads(cache.read_text())
            if saved['key'] == key and (Path(saved['directory']) / 'bin' / 'julia').is_file():
                return saved['directory']
        except (OSError, ValueError, KeyError, TypeError):
            pass
    directory = probe()
    try:
        save_build_state(cache, {'key': key, 'directory': directory})
    except OSError:
        pass  # A read-only runtime directory only costs the next launch a probe.
    return directory


def content_hash(path):
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()
    except OSError:
        return None


def sysimage_state(root, julia_dir, image):
    """Inputs a built system image depends on; None when there is no image.

    The image holds the dependency packages at the Manifest's versions and is
    linked against one Julia installation. QingFeng sources are not part of it, so
    editing them never makes it stale. Contents, not timestamps, are compared
    for the project files: resolving without a change must not discard it.
    """
    if not image.is_file():
        return None
    julia_dir = Path(julia_dir)
    inputs = [root / 'Manifest.toml', root / 'Project.toml',
              *sorted((root / 'packages').glob('*/Project.toml'))]
    runtime = [*(julia_dir / 'lib').glob('libjulia.*'), *(julia_dir / 'lib' / 'julia').glob('sys.*')]
    return {
        'version': 2, 'image': [str(image), file_state(image)], 'julia_dir': str(julia_dir),
        'inputs': {str(path.relative_to(root)): content_hash(path) for path in inputs},
        'runtime': {str(path): file_state(path) for path in sorted(runtime)},
    }
