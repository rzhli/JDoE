"""Launcher regressions: avoid shell-triggered rebuilds without stale binaries."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import desktop_build
import run_egui


class DesktopLauncherTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='qingfeng launcher 中文 ')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.binary = self.root / 'desktop/target/debug/qingfeng-desktop'
        self.source = self.root / 'desktop/src/main.rs'
        self.manifest = self.root / 'desktop/Cargo.toml'
        self.julia = self.root / 'julia'
        for path, content in ((self.binary, 'executable'), (self.source, 'fn main() {}'),
                              (self.manifest, '[package]'), (self.julia / 'bin/julia', 'julia'),
                              (self.julia / 'lib/libjulia.so', 'abi')):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        self.binary.chmod(0o755)
        escape = lambda path: str(path).replace(' ', r'\ ')
        self.binary.with_suffix('.d').write_text(f'{escape(self.binary)}: {escape(self.source)}\n')
        self.env = {'CARGO_HOME': str(self.root / 'cargo'), 'PATH': '/desktop/bin'}
        self.stamp = self.root / '.runtime/desktop-build/debug.json'

    def state(self):
        return desktop_build.build_state(self.root, self.binary, self.julia, self.env)

    def launch(self, *args, failure=False):
        with patch.dict(os.environ, self.env, clear=True), \
             patch.object(run_egui, '__file__', str(self.root / 'scripts/run_egui.py')), \
             patch.object(sys, 'argv', ['run_egui.py', '--offline', *args]), \
             patch.object(run_egui.shutil, 'which', side_effect=lambda name: '/bin/' + name), \
             patch.object(run_egui.subprocess, 'check_output', return_value=str(self.julia)) as probe, \
             patch.object(run_egui.subprocess, 'run') as command, \
             patch.object(run_egui.os, 'execve') as execute:
            if failure:
                command.side_effect = subprocess.CalledProcessError(1, 'cargo')
            elif getattr(self, 'run_effect', None):
                command.side_effect = self.run_effect
            try:
                run_egui.main()
            finally:
                self.probes = probe.call_count
            return command.call_args_list, execute.call_args

    def test_first_launch_builds_then_different_path_reuses_executable(self):
        commands, execute = self.launch('--open', '/tmp/研究 数据.qf')
        self.assertEqual(len(commands), 1)
        self.assertIn('build', commands[0].args[0])
        self.assertEqual(execute.args[1][-1], '/tmp/研究 数据.qf')
        self.env['PATH'] = '/a/different/shell/bin'
        commands, _ = self.launch()
        self.assertEqual(commands, [])

    def test_source_manifest_and_julia_changes_rebuild(self):
        for path in (self.source, self.manifest, self.julia / 'lib/libjulia.so'):
            with self.subTest(path=path):
                self.launch()
                path.write_text(path.read_text() + ' modified')
                commands, _ = self.launch()
                self.assertEqual(len(commands), 1)

    def test_added_config_and_changed_build_flags_invalidate(self):
        before = self.state()
        self.env['RUSTFLAGS'] = '-C target-cpu=native'
        self.assertNotEqual(before, self.state())
        self.env.pop('RUSTFLAGS')
        config = self.root / '.cargo/config.toml'
        config.parent.mkdir()
        config.write_text('[build]')
        self.assertNotEqual(before, self.state())

    def test_local_bridge_source_and_workspace_manifest_invalidate(self):
        bridge = self.root / 'bridge/crates/ffi/src/lib.rs'
        workspace = self.root / 'bridge/Cargo.toml'
        bridge.parent.mkdir(parents=True)
        bridge.write_text('bridge source')
        dependency = self.binary.with_suffix('.d')
        dependency.write_text(dependency.read_text().strip() + ' ' + str(bridge).replace(' ', r'\ ') + '\n')
        before = self.state()
        workspace.write_text('[workspace]')
        self.assertNotEqual(before, self.state())
        before = self.state()
        bridge.write_text('new bridge source')
        self.assertNotEqual(before, self.state())

    def test_missing_binary_or_dependency_and_malformed_metadata_are_not_fresh(self):
        self.binary.unlink()
        self.assertIsNone(self.state())
        self.binary.write_text('executable')
        self.binary.chmod(0o755)
        self.source.unlink()
        self.assertIsNone(self.state())
        self.source.write_text('restored')
        self.binary.with_suffix('.d').write_text('invalid dependency file')
        self.assertIsNone(self.state())

    def test_force_and_build_only_run_cargo(self):
        self.launch()
        commands, execute = self.launch('--build-only')
        self.assertEqual(len(commands), 1)
        self.assertIsNone(execute)
        commands, _ = self.launch('--build')
        self.assertEqual(len(commands), 1)

    def test_failed_build_does_not_publish_fresh_state(self):
        self.launch()
        previous = self.stamp.read_text()
        self.source.write_text('changed source')
        with self.assertRaises(subprocess.CalledProcessError):
            self.launch(failure=True)
        self.assertEqual(self.stamp.read_text(), previous)
        self.assertFalse(desktop_build.cached_build_matches(self.stamp, self.state()))

    def test_prepare_warms_embedded_runtime_with_isolated_settings_and_no_window(self):
        commands, execute = self.launch('--prepare')
        self.assertEqual(len(commands), 2)
        self.assertEqual(commands[1].args[0], [str(self.binary), '--startup-check'])
        self.assertNotEqual(commands[1].kwargs['env']['XDG_CONFIG_HOME'], self.env.get('XDG_CONFIG_HOME'))
        self.assertFalse(Path(commands[1].kwargs['env']['XDG_CONFIG_HOME']).exists())
        self.assertIsNone(execute)

    def test_julia_is_located_once_until_its_selection_can_change(self):
        depot = self.root / 'juliaup depot'
        config = depot / 'juliaup/juliaup.json'
        config.parent.mkdir(parents=True)
        config.write_text('{"Default": "release"}')
        self.env['JULIAUP_DEPOT_PATH'] = str(depot)
        self.launch()
        self.assertEqual(self.probes, 1)
        self.env['PATH'] = '/a/different/shell/bin'
        commands, execute = self.launch()
        self.assertEqual((self.probes, commands), (0, []))
        self.assertEqual(execute.args[2]['JLRS_JULIA_DIR'], str(self.julia))
        cache = self.root / '.runtime/desktop-build/julia.json'
        for change in (lambda: config.write_text('{"Default": "1.13.4"}'),
                       lambda: self.env.update(JULIAUP_CHANNEL='lts'),
                       lambda: cache.write_text('{bad json'),
                       lambda: cache.write_text(json.dumps({'key': desktop_build.julia_probe_key('/bin/julia', self.env),
                                                             'directory': str(self.root / 'removed julia')}))):
            with self.subTest(change=change):
                change()
                self.launch()
                self.assertEqual(self.probes, 1)
                self.launch()
                self.assertEqual(self.probes, 0)
        for flag in ('--build', '--build-only', '--prepare'):
            self.launch(flag)
            self.assertEqual(self.probes, 1)

    def test_julia_probe_ignores_cwd_without_juliaup_overrides(self):
        depot = self.root / 'juliaup depot'
        config = depot / 'juliaup/juliaup.json'
        config.parent.mkdir(parents=True)
        config.write_text('{"Default": "1.13.4", "Overrides": {}}')
        self.env['JULIAUP_DEPOT_PATH'] = str(depot)
        with patch.object(desktop_build.os, 'getcwd', return_value='/dir/one'):
            k1 = desktop_build.julia_probe_key('/bin/julia', self.env)
        with patch.object(desktop_build.os, 'getcwd', return_value='/dir/two'):
            k2 = desktop_build.julia_probe_key('/bin/julia', self.env)
        self.assertEqual(k1, k2)
        config.write_text('{"Default": "1.13.4", "Overrides": [{"Path": "/dir/one", "Channel": "lts"}]}')
        with patch.object(desktop_build.os, 'getcwd', return_value='/dir/one'):
            k3 = desktop_build.julia_probe_key('/bin/julia', self.env)
        with patch.object(desktop_build.os, 'getcwd', return_value='/dir/two'):
            k4 = desktop_build.julia_probe_key('/bin/julia', self.env)
        self.assertNotEqual(k3, k4)

    def test_system_image_is_named_only_while_current_and_prepare_refreshes_it(self):
        image = self.root / '.runtime/sysimage/qingfeng-deps.so'
        manifest = self.root / 'Manifest.toml'
        manifest.write_text('julia_version = "1.13.4"')
        (self.julia / 'lib/julia').mkdir()
        (self.julia / 'lib/julia/sys.so').write_text('base image')
        builds = []

        def run(command, **options):
            if str(command[-2]) == str(self.root) and str(command[-1]) == str(image):
                builds.append(command)
                image.parent.mkdir(parents=True, exist_ok=True)
                image.write_text(f'image {len(builds)}')
        self.run_effect = run
        named = lambda call: call.args[2].get('QF_SYSIMAGE')

        _, execute = self.launch()
        self.assertEqual((named(execute), builds), (None, []))
        commands, execute = self.launch('--prepare')
        self.assertEqual((len(commands), builds), (2, []))          # not opted in: no image is built
        commands, execute = self.launch('--sysimage')
        self.assertEqual(len(builds), 1)
        self.assertIn('build.jl', builds[0][-3])
        self.assertEqual(commands[-1].args[0], [str(self.binary), '--startup-check'])
        self.assertEqual(commands[-1].kwargs['env']['QF_SYSIMAGE'], str(image))
        self.assertIsNone(execute)
        _, execute = self.launch()
        self.assertEqual(named(execute), str(image))
        self.source.write_text('fn main() { /* desktop change */ }')
        _, execute = self.launch()
        self.assertEqual(named(execute), str(image))                 # QingFeng sources are not in the image
        self.env['QF_NO_SYSIMAGE'] = '1'
        _, execute = self.launch()
        self.assertIsNone(named(execute))
        self.env.pop('QF_NO_SYSIMAGE')
        for stale in (lambda: manifest.write_text('julia_version = "1.13.5"'),
                      lambda: (self.julia / 'lib/julia/sys.so').write_text('another base image'),
                      lambda: image.write_text('replaced')):
            with self.subTest(stale=stale):
                stale()
                _, execute = self.launch()
                self.assertIsNone(named(execute))
                before = len(builds)
                self.launch('--prepare')
                self.assertEqual(len(builds), before + 1)
                _, execute = self.launch()
                self.assertEqual(named(execute), str(image))
        self.launch('--no-sysimage')
        self.assertFalse(image.exists())
        _, execute = self.launch()
        self.assertIsNone(named(execute))

    def test_an_image_the_runtime_cannot_start_from_is_withdrawn(self):
        image = self.root / '.runtime/sysimage/qingfeng-deps.so'

        def run(command, **options):
            if str(command[-1]) == str(image):
                image.parent.mkdir(parents=True, exist_ok=True)
                image.write_text('unloadable image')
            elif command == [str(self.binary), '--startup-check']:
                raise subprocess.CalledProcessError(1, command)
        self.run_effect = run
        with self.assertRaises(subprocess.CalledProcessError):
            self.launch('--sysimage')
        self.run_effect = None
        _, execute = self.launch()
        self.assertIsNone(execute.args[2].get('QF_SYSIMAGE'))

    def test_corrupt_stamp_rebuilds(self):
        self.stamp.parent.mkdir(parents=True)
        self.stamp.write_text('{bad json')
        commands, _ = self.launch()
        self.assertEqual(len(commands), 1)
        self.assertIsInstance(json.loads(self.stamp.read_text()), dict)


if __name__ == '__main__':
    unittest.main()
