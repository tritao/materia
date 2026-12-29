"""Run the compiled contour sampler and bind its exports to planner identities.

Linux loader tracing records the libraries actually used by HashLink. Build
through the normal project tools first; this launcher never builds native code.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    root = Path(__file__).resolve().parents[5]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', type=Path, required=True)
    parser.add_argument('--output-prefix', type=Path, required=True)
    parser.add_argument('--manifest', type=Path)
    parser.add_argument('--hashlink', type=Path, default=root/'haxeon/.tools/hashlink/hl')
    parser.add_argument('--bytecode', type=Path, default=Path(__file__).with_name('contour-sampler')/'build/host/main.hl')
    parser.add_argument('--native-root', type=Path, default=Path(__file__).with_name('contour-sampler')/'build/host/native')
    parser.add_argument('--library-dir', type=Path, action='append', default=[])
    args = parser.parse_args()
    if not sys.platform.startswith('linux'):
        parser.error('Linux loader identities are required for this analysis launcher')
    names = ['libmotionkit_core.so', 'libtrajectory_core.so']
    native_root = args.native_root.resolve(strict=True)
    libraries = set()
    for name in names:
        for pattern in [name+'*', '*/'+name+'*']:
            libraries.update(path.resolve(strict=True) for path in native_root.glob(pattern) if path.is_file())
    if any(not any(name in path.name for path in libraries) for name in names):
        parser.error('Both planner libraries must be present under native-root')
    watched = [args.bytecode.resolve(strict=True), args.config.resolve(strict=True), *sorted(libraries)]
    before = {str(path): digest(path) for path in watched}
    environment = os.environ.copy()
    paths = [root/'haxeon/out', args.hashlink.resolve().parent, *args.library_dir, native_root,
             *sorted(path for path in native_root.iterdir() if path.is_dir())]
    environment['LD_LIBRARY_PATH'] = ':'.join(str(path.resolve()) for path in paths)
    args.output_prefix.parent.mkdir(parents=True, exist_ok=True)
    began = time.monotonic()
    result = subprocess.run(['env', 'LD_DEBUG=libs', str(args.hashlink.resolve(strict=True)),
                             str(args.bytecode.resolve()), str(args.config.resolve()),
                             str(args.output_prefix.resolve())], env=environment, capture_output=True, text=True)
    elapsed = time.monotonic()-began
    args.output_prefix.with_suffix('.stdout.txt').write_text(result.stdout)
    args.output_prefix.with_suffix('.stderr.txt').write_text(result.stderr)
    loaded = {}
    for line in result.stderr.splitlines():
        if 'calling init:' in line and any(name in line for name in names):
            path = Path(line.split('calling init:', 1)[1].strip()).resolve(strict=True)
            if path not in libraries:
                raise ValueError(f'Planner loaded outside the declared native root: {path}')
            loaded[str(path)] = digest(path)
    unchanged = all(path.exists() and digest(path) == before[str(path)] for path in watched)
    outputs = [args.output_prefix.with_suffix(suffix) for suffix in ['.csv', '.json']]
    success = result.returncode == 0 and unchanged and len(loaded) == 2
    report = dict(exit=result.returncode if result.returncode else (0 if success else 2),
                  identity=before, identityUnchanged=unchanged, actualLoadedPlannerLibraries=loaded,
                  outputSha256={path.name: digest(path) for path in outputs} if success else {},
                  executionWallS=elapsed, command=[str(args.bytecode), str(args.config)],
                  sourceSha256=digest(Path(__file__)))
    manifest = args.manifest or args.output_prefix.with_suffix('.manifest.json')
    manifest.write_text(json.dumps(report, indent=2))
    print(json.dumps(report))
    if not success:
        print(result.stdout[-2000:]+'\n'+result.stderr[-2000:], file=sys.stderr)
    raise SystemExit(report['exit'])


if __name__ == '__main__':
    main()
