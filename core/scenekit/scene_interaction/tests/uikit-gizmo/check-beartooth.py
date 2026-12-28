#!/usr/bin/env python3
"""Independent UIKit consumer against accepted native libraries, without Documents or pin edits."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import tomllib


def _toml_str(value: str) -> str:
    return json.dumps(value)


def _dump_toml(doc: dict) -> str:
    lines: list[str] = []

    def emit(table: dict, prefix: list[str], root: bool) -> None:
        sections: list[tuple[str, dict]] = []
        for k, v in table.items():
            if v is None:
                continue
            if isinstance(v, dict) and (root or any(isinstance(x, dict) for x in v.values())):
                sections.append((k, v))
            else:
                lines.append(f'{k} = {_format(v)}')
        for k, v in sections:
            path = prefix + [k]
            if lines:
                lines.append('')
            lines.append('[' + '.'.join(path) + ']')
            emit(v, path, False)

    def _format(v) -> str:
        if isinstance(v, bool):
            return 'true' if v else 'false'
        if isinstance(v, int):
            return str(v)
        if isinstance(v, str):
            return _toml_str(v)
        if isinstance(v, list):
            return '[' + ', '.join(_format(x) for x in v) + ']'
        if isinstance(v, dict):
            items = [f'{k} = {_format(x)}' for k, x in v.items() if x is not None]
            return '{}' if not items else '{ ' + ', '.join(items) + ' }'
        raise TypeError(f'Unsupported TOML value: {v!r}')

    emit(doc, [], True)
    return '\n'.join(lines) + '\n'


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--haxeon', type=Path, required=True)
    parser.add_argument('--preview-project', type=Path, required=True)
    args = parser.parse_args()
    project = args.preview_project.resolve()
    base = project.parent
    fixture = Path(__file__).resolve().parent
    package = fixture.parents[1] / 'gizmo'
    adapter = fixture.parents[1] / 'gizmo/uikit/src'
    manifest = tomllib.loads(project.read_text('utf-8')) if project.suffix == '.toml' else json.loads(project.read_text('utf-8'))
    if manifest['package']['name'] != 'beartooth-scene-preview':
        raise ValueError('Expected the Beartooth scene preview manifest')
    with tempfile.TemporaryDirectory(prefix='scenekit-uikit-compat-') as directory:
        temporary = Path(directory)
        shutil.copyfile(fixture / 'UIKitGizmoTests.hx', temporary / 'UIKitGizmoTests.hx')
        manifest['package']['name'] = 'scenekit-gizmo-uikit-compat'
        manifest['entry'] = 'UIKitGizmoTests'
        # Test this checkout's core even after the consumer adopts a prepared package.
        manifest['dependencies'].pop('scenekit.gizmo', None)
        manifest['dependencies'].pop('beartooth-document-world', None)
        manifest['dependencies'].pop('beartooth-document-assets', None)
        manifest['sourceRoots'] = [str(adapter), str(temporary)]
        manifest['outputDir'] = 'build'
        for dependency in manifest['dependencies'].values():
            dependency['path'] = str((base / dependency['path']).resolve())
        manifest['dependencies']['scenekit.gizmo'] = {'path': str(package)}
        cmake = manifest['native']['cmake']
        cmake['source'] = os.path.relpath((base / cmake['source']).resolve(), temporary)
        cmake['inputs'] = [str((base / source).resolve()) for source in cmake['inputs']]
        for key in ['interfaces', 'projections']:
            if key in manifest['ffi']:
                manifest['ffi'][key] = [str((base / source).resolve()) for source in manifest['ffi'][key]]
        destination = temporary / 'haxeon.toml'
        destination.write_text(_dump_toml(manifest), encoding='utf-8')
        subprocess.run([str(args.haxeon.resolve()), 'run', '--project', str(destination)], check=True, timeout=180)


if __name__ == '__main__':
    main()
