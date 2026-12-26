#!/usr/bin/env python3
"""Unit tests for tools/check-compile-all.py."""

import argparse
import contextlib
import importlib.util
import io
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-compile-all.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_compile_all', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class CheckCompileAllTests(unittest.TestCase):
    def _write_files(self, root: Path, files: dict[str, str]) -> None:
        for rel, text in files.items():
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding='utf-8')

    def test_is_manifest_accepts_valid_toml_and_json_and_rejects_invalid(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'valid_entry/haxeon.toml': 'version = 1\nentry = "app.Main"\n',
                    'valid_pkg/haxeon.toml': 'version = 1\n[package]\nname = "lib"\n',
                    'valid_entry_json/haxeon.json': json.dumps({'version': 1, 'entry': 'app.Main'}),
                    'valid_pkg_json/haxeon.json': json.dumps({'version': 1, 'package': {'name': 'lib'}}),
                    'no_version/haxeon.toml': 'entry = "app.Main"\n',
                    'no_entry_or_pkg/haxeon.toml': 'version = 1\ntarget = "host"\n',
                    'no_entry_or_pkg_json/haxeon.json': json.dumps({'version': 1}),
                    'list_json/haxeon.json': json.dumps(['not', 'a', 'dict']),
                    'bad_toml/haxeon.toml': 'version = [unterminated\n',
                    'bad_json/haxeon.json': '{not valid json',
                },
            )
            with mock.patch.object(MOD, 'ROOT', root):
                self.assertTrue(MOD.is_manifest('valid_entry/haxeon.toml'))
                self.assertTrue(MOD.is_manifest('valid_pkg/haxeon.toml'))
                self.assertTrue(MOD.is_manifest('valid_entry_json/haxeon.json'))
                self.assertTrue(MOD.is_manifest('valid_pkg_json/haxeon.json'))
                self.assertFalse(MOD.is_manifest('no_version/haxeon.toml'))
                self.assertFalse(MOD.is_manifest('no_entry_or_pkg/haxeon.toml'))
                self.assertFalse(MOD.is_manifest('no_entry_or_pkg_json/haxeon.json'))
                self.assertFalse(MOD.is_manifest('list_json/haxeon.json'))
                self.assertFalse(MOD.is_manifest('bad_toml/haxeon.toml'))
                self.assertFalse(MOD.is_manifest('bad_json/haxeon.json'))
                self.assertFalse(MOD.is_manifest('missing/haxeon.toml'))

    def test_target_name_formats_standard_variants_and_root(self) -> None:
        self.assertEqual(MOD.target_name('dir/haxeon.toml'), 'dir')
        self.assertEqual(MOD.target_name('a/b/haxeon.json'), 'a/b')
        self.assertEqual(MOD.target_name('dir/haxeon.variant.toml'), 'dir:variant')
        self.assertEqual(MOD.target_name('dir/haxeon.variant.json'), 'dir:variant')
        self.assertEqual(MOD.target_name('haxeon.toml'), '.')
        self.assertEqual(MOD.target_name('haxeon.json'), '.')
        self.assertEqual(MOD.target_name('haxeon.live.toml'), '.:live')
        self.assertEqual(MOD.target_name('dir/custom.toml'), 'dir:custom.toml')

    def test_setup_steps_matches_prefixes_and_omits_unused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            registry = Path(tmp) / 'compile-sweep.json'
            registry.write_text(
                json.dumps(
                    {
                        'skip': {},
                        'setup': [
                            {
                                'name': 'arms assets',
                                'command': ['python3', 'gen_arms.py'],
                                'before': ['examples/arms'],
                            },
                            {
                                'name': 'unused assets',
                                'command': ['python3', 'gen_unused.py'],
                                'before': ['examples/other'],
                            },
                        ],
                        'commands': [],
                    }
                ),
                encoding='utf-8',
            )
            runnable = [
                {'name': 'examples/arms', 'kind': 'project'},
                {'name': 'examples/arms:checks', 'kind': 'project'},
                {'name': 'app', 'kind': 'project'},
            ]
            with mock.patch.object(MOD, 'REGISTRY', registry):
                steps = MOD.setup_steps(runnable)
                self.assertEqual(len(steps), 1)
                self.assertEqual(steps[0]['name'], 'arms assets')
                self.assertEqual(steps[0]['targets'], ['examples/arms', 'examples/arms:checks'])
                self.assertEqual(MOD.setup_steps([]), [])

            with mock.patch.object(MOD, 'REGISTRY', Path(tmp) / 'nonexistent.json'):
                self.assertEqual(MOD.setup_steps(runnable), [])

    def test_targets_filtering_only_fast_skip_library_and_commands(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'app/haxeon.toml': 'version = 1\nentry = "app.Main"\n',
                    'app/haxeon.live.toml': 'version = 1\nentry = "app.Live"\n',
                    'core/lib/haxeon.toml': 'version = 1\n[package]\nname = "lib"\n',
                    'examples/broken/haxeon.toml': 'version = 1\nentry = "Broken"\n',
                    'tools/compile-sweep.json': json.dumps(
                        {
                            'skip': {'examples/broken': 'known wip'},
                            'setup': [],
                            'commands': [
                                {'name': 'fast script', 'command': ['echo', 'fast']},
                                {'name': 'slow showcase', 'command': ['echo', 'slow'], 'slow': True},
                            ],
                        }
                    ),
                },
            )
            discovered = [
                'app/haxeon.live.toml',
                'app/haxeon.toml',
                'core/lib/haxeon.toml',
                'examples/broken/haxeon.toml',
            ]
            with (
                mock.patch.object(MOD, 'ROOT', root),
                mock.patch.object(MOD, 'REGISTRY', root / 'tools/compile-sweep.json'),
                mock.patch.object(MOD, 'discover_projects', return_value=discovered),
            ):
                all_targets = MOD.targets(argparse.Namespace(only=None, fast=False))
                by_name = {t['name']: t for t in all_targets}
                self.assertEqual(by_name['app']['kind'], 'project')
                self.assertEqual(by_name['app:live']['kind'], 'project')
                self.assertEqual(by_name['core/lib']['kind'], 'skipped')
                self.assertIn('library package', by_name['core/lib']['reason'])
                self.assertEqual(by_name['examples/broken']['kind'], 'skipped')
                self.assertEqual(by_name['examples/broken']['reason'], 'known wip')
                self.assertEqual(by_name['fast script']['kind'], 'command')
                self.assertFalse(by_name['fast script']['slow'])
                self.assertEqual(by_name['slow showcase']['kind'], 'command')
                self.assertTrue(by_name['slow showcase']['slow'])

                fast_targets = MOD.targets(argparse.Namespace(only=None, fast=True))
                fast_names = {t['name'] for t in fast_targets}
                self.assertIn('fast script', fast_names)
                self.assertNotIn('slow showcase', fast_names)

                only_targets = MOD.targets(argparse.Namespace(only=['live', 'fast'], fast=False))
                self.assertEqual([t['name'] for t in only_targets], ['app:live', 'fast script'])

    def test_first_error_extracts_code_exception_ir_fallback_and_truncates(self) -> None:
        multiline_code = (
            'building project...\n'
            'src/Foo.hx:12: E0412: unknown identifier bar\n'
            'Build failed with 1 error\n'
        )
        self.assertEqual(MOD.first_error(multiline_code), 'src/Foo.hx:12: E0412: unknown identifier bar')

        # Non-word-boundary codes (AE1234, E12345) should not match the E\d{4} diagnostic pattern.
        non_code = 'note AE1234 and E12345\nfirst error line\nfinal error line\n'
        self.assertEqual(MOD.first_error(non_code), 'final error line')

        self.assertEqual(
            MOD.first_error('step 1\nUncaught exception: Null access\nfailed later\n'),
            'Uncaught exception: Null access',
        )
        self.assertEqual(
            MOD.first_error('step 1\nIR verification failed in Main.run\nerror summary\n'),
            'IR verification failed in Main.run',
        )
        self.assertEqual(MOD.first_error('line one\nline two\n'), 'line two')
        self.assertEqual(MOD.first_error('   \n\n  '), 'no output')

        long_line = 'E9999: ' + ('x' * 400)
        self.assertEqual(len(MOD.first_error(long_line)), 300)

    def test_run_setup_and_build_handle_success_failure_and_timeout(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            scratch = root / 'scratch'
            scratch.mkdir()
            args = argparse.Namespace(timeout=15, scratch=str(scratch))
            step = {'name': 'prep', 'command': ['python3', 'prep.py']}

            with mock.patch.object(MOD, 'ROOT', root):
                with mock.patch.object(
                    MOD.subprocess,
                    'run',
                    return_value=subprocess.CompletedProcess(step['command'], 0, stdout='ok\n', stderr=''),
                ):
                    self.assertIsNone(MOD.run_setup(step, args))

                with mock.patch.object(
                    MOD.subprocess,
                    'run',
                    return_value=subprocess.CompletedProcess(step['command'], 1, stdout='', stderr='E1001: bad input\n'),
                ):
                    self.assertEqual(MOD.run_setup(step, args), 'E1001: bad input')

                with mock.patch.object(
                    MOD.subprocess,
                    'run',
                    side_effect=subprocess.TimeoutExpired(step['command'], 15),
                ):
                    self.assertEqual(MOD.run_setup(step, args), 'timed out after 15s')

                project_target = {'name': 'app/demo:live', 'kind': 'project', 'manifest': 'app/demo/haxeon.live.toml'}
                captured = {}

                def fake_run(cmd, cwd, env, capture_output, text, timeout):
                    captured['cmd'] = cmd
                    captured['cwd'] = cwd
                    return subprocess.CompletedProcess(cmd, 0, stdout='built\n', stderr='')

                with (
                    mock.patch.object(MOD, 'HAXEON', root / 'haxeon/scripts/haxeon'),
                    mock.patch.object(MOD.subprocess, 'run', side_effect=fake_run),
                ):
                    res = MOD.build(project_target, args)
                    self.assertTrue(res['ok'])
                    self.assertIsNone(res['error'])
                    self.assertEqual(captured['cwd'], root / 'app/demo')
                    self.assertIn('--compiler-only', captured['cmd'])
                    self.assertTrue(captured['cmd'][-1].endswith('app_demo_live.hl'))

                cmd_target = {'name': 'custom cmd', 'kind': 'command', 'command': ['sh', '-c', 'exit 1']}
                with mock.patch.object(
                    MOD.subprocess,
                    'run',
                    return_value=subprocess.CompletedProcess(cmd_target['command'], 1, stdout='a' * 5000, stderr='\nE2020: fail\n'),
                ):
                    res = MOD.build(cmd_target, args)
                    self.assertFalse(res['ok'])
                    self.assertEqual(res['error'], 'E2020: fail')
                    self.assertEqual(len(res['output']), 4000)

                with mock.patch.object(
                    MOD.subprocess,
                    'run',
                    side_effect=subprocess.TimeoutExpired(cmd_target['command'], 15),
                ):
                    res = MOD.build(cmd_target, args)
                    self.assertFalse(res['ok'])
                    self.assertEqual(res['error'], 'timed out after 15s')

    def test_main_setup_failure_blocks_dependent_targets_and_writes_json(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            out_json = root / 'report.json'
            scratch = root / 'scratch'
            self._write_files(
                root,
                {
                    'examples/arms/haxeon.toml': 'version = 1\nentry = "Arms"\n',
                    'app/haxeon.toml': 'version = 1\nentry = "App"\n',
                    'libs/core/haxeon.toml': 'version = 1\n[package]\nname = "core"\n',
                    'tools/compile-sweep.json': json.dumps(
                        {
                            'skip': {},
                            'setup': [
                                {
                                    'name': 'arms prep',
                                    'command': ['python3', 'prep.py'],
                                    'before': ['examples/arms'],
                                }
                            ],
                            'commands': [],
                        }
                    ),
                },
            )
            discovered = ['app/haxeon.toml', 'examples/arms/haxeon.toml', 'libs/core/haxeon.toml']
            built_names: list[str] = []

            def fake_build(target, arguments):
                built_names.append(target['name'])
                return {'name': target['name'], 'ok': True, 'seconds': 0.1, 'error': None, 'output': None}

            with (
                mock.patch.object(MOD, 'ROOT', root),
                mock.patch.object(MOD, 'REGISTRY', root / 'tools/compile-sweep.json'),
                mock.patch.object(MOD, 'discover_projects', return_value=discovered),
                mock.patch.object(MOD, 'run_setup', return_value='prep boom'),
                mock.patch.object(MOD, 'build', side_effect=fake_build),
            ):
                buf = io.StringIO()
                with contextlib.redirect_stdout(buf):
                    rc = MOD.main(['--jobs', '1', '--scratch', str(scratch), '--json', str(out_json)])
                self.assertEqual(rc, 1)
                self.assertEqual(built_names, ['app'])
                payload = json.loads(out_json.read_text(encoding='utf-8'))
                results_by_name = {r['name']: r for r in payload['results']}
                self.assertFalse(results_by_name['examples/arms']['ok'])
                self.assertIn('setup arms prep failed: prep boom', results_by_name['examples/arms']['error'])
                self.assertTrue(results_by_name['app']['ok'])
                self.assertEqual([s['name'] for s in payload['skipped']], ['libs/core'])

    def test_real_compile_sweep_registry_schema_and_list_mode(self) -> None:
        self.assertTrue(MOD.REGISTRY.is_file(), f'missing {MOD.REGISTRY}')
        data = json.loads(MOD.REGISTRY.read_text(encoding='utf-8'))
        self.assertIsInstance(data, dict)
        self.assertIsInstance(data.get('skip'), dict)
        self.assertIsInstance(data.get('setup'), list)
        self.assertIsInstance(data.get('commands'), list)

        for target, reason in data['skip'].items():
            self.assertIsInstance(target, str)
            self.assertIsInstance(reason, str)
            self.assertTrue(reason.strip(), f'empty skip reason for {target}')

        discovered_names = {MOD.target_name(m) for m in MOD.discover_projects()}
        haxeon_checked_out = (MOD.ROOT / 'haxeon/scripts/haxeon').is_file()

        for step in data['setup']:
            self.assertIsInstance(step['name'], str)
            self.assertIsInstance(step['command'], list)
            self.assertGreater(len(step['command']), 0)
            self.assertIsInstance(step['before'], list)
            self.assertGreater(len(step['before']), 0)
            for prefix in step['before']:
                self.assertTrue(
                    any(name.startswith(prefix) for name in discovered_names),
                    f'setup step {step["name"]!r} prefix {prefix!r} matches no tracked target',
                )
            script_arg = step['command'][1] if step['command'][0] in ('python3', 'bash', 'sh') and len(step['command']) > 1 else step['command'][0]
            if not script_arg.startswith('haxeon/') or haxeon_checked_out:
                self.assertTrue((MOD.ROOT / script_arg).exists(), f'missing setup script: {script_arg}')

        for cmd in data['commands']:
            self.assertIsInstance(cmd['name'], str)
            self.assertIsInstance(cmd['command'], list)
            self.assertGreater(len(cmd['command']), 0)
            exe = cmd['command'][0]
            if '/' in exe and (not exe.startswith('haxeon/') or haxeon_checked_out):
                self.assertTrue((MOD.ROOT / exe).exists(), f'missing command executable: {exe}')

        with tempfile.TemporaryDirectory() as tmp:
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = MOD.main(['--list', '--scratch', tmp])
            self.assertEqual(rc, 0)
            self.assertIn('project', buf.getvalue())


if __name__ == '__main__':
    unittest.main()
