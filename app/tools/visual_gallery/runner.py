"""Headless UsabilitySuite runner and incremental capture directory merger."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from .config import HAXEON, ROOT, USABILITY_PROJECT, load_json
from .export_docs import burn_capture_videos, cmd_export_docs
from .gallery import write_gallery
from .narrate import _maybe_reexec_tts_venv, narrate_capture_dirs


def run_suite(out_dir: Path, video: bool, dark: bool, scale: float, fps: int, strict: bool, journeys: list,
              pace: float = 1.0) -> int:
    flag = f"--video={out_dir}" if video else f"--visual={out_dir}"
    cmd = [
        str(HAXEON), "run", "--project", str(USABILITY_PROJECT), "--",
        flag, f"--scale={scale}", f"--fps={fps}", f"--pace={pace}",
    ]
    if dark:
        cmd.append("--dark")
    if strict:
        cmd.append("--strict")
    cmd.extend(journeys)
    print("+", " ".join(cmd), flush=True)
    result = subprocess.run(cmd, cwd=ROOT)
    return result.returncode


def merge_capture_dir(src_dir: Path, dst_dir: Path) -> list:
    """Merges journeys captured in `src_dir` into an existing `dst_dir` without discarding unrelated journeys."""
    src_manifest_path = src_dir / "manifest.json"
    if not src_manifest_path.is_file():
        return []
    src_manifest = load_json(src_manifest_path)
    dst_dir.mkdir(parents=True, exist_ok=True)
    dst_manifest_path = dst_dir / "manifest.json"
    updated = {j["name"]: j for j in src_manifest.get("journeys", [])}

    for name in updated:
        src_jdir = src_dir / name
        dst_jdir = dst_dir / name
        if dst_jdir.exists():
            shutil.rmtree(dst_jdir)
        if src_jdir.is_dir():
            shutil.copytree(src_jdir, dst_jdir)

    if dst_manifest_path.is_file():
        dst_manifest = load_json(dst_manifest_path)
        merged = []
        seen = set()
        for existing in dst_manifest.get("journeys", []):
            name = existing["name"]
            if name in updated:
                merged.append(updated[name])
                seen.add(name)
            else:
                merged.append(existing)
        for name, entry in updated.items():
            if name not in seen:
                merged.append(entry)
        dst_manifest["journeys"] = merged
    else:
        dst_manifest = src_manifest

    dst_manifest_path.write_text(json.dumps(dst_manifest, indent=2) + "\n", encoding="utf-8")
    return list(updated.keys())


def cmd_run(args) -> int:
    if args.narrate and args.video and args.tts_engine != "none":
        _maybe_reexec_tts_venv(args.tts_engine)
    journeys = [name.strip() for item in (args.only or []) for name in item.split(",") if name.strip()]
    out_dir = args.out.resolve()
    dark_dir = out_dir.with_name(out_dir.name + "-dark") if args.both_themes else None
    use_merge = bool(args.merge and journeys and (out_dir / "manifest.json").is_file())

    if use_merge:
        with tempfile.TemporaryDirectory(prefix="materia-visual-merge-") as tmp:
            tmp_light = Path(tmp) / "light"
            tmp_dark = Path(tmp) / "dark"
            code = run_suite(tmp_light, args.video, args.dark and not args.both_themes,
                             args.scale, args.fps, args.strict, journeys, pace=args.pace)
            merged_names = set(merge_capture_dir(tmp_light, out_dir))
            if dark_dir is not None:
                dark_code = run_suite(tmp_dark, args.video, True, args.scale, args.fps, args.strict,
                                      journeys, pace=args.pace)
                code = code or dark_code
                merged_names.update(merge_capture_dir(tmp_dark, dark_dir))
        narrate_only = merged_names or set(journeys)
    else:
        code = run_suite(out_dir, args.video, args.dark and not args.both_themes,
                         args.scale, args.fps, args.strict, journeys, pace=args.pace)
        if dark_dir is not None:
            dark_code = run_suite(dark_dir, args.video, True, args.scale, args.fps, args.strict,
                                  journeys, pace=args.pace)
            code = code or dark_code
        narrate_only = set(journeys) if journeys else None

    if (out_dir / "manifest.json").is_file():
        if args.narrate and args.video and args.tts_engine != "none":
            narrate_capture_dirs(
                out_dir,
                dark_dir=dark_dir,
                engine=args.tts_engine,
                voice=args.tts_voice,
                cache_dir=args.tts_cache.resolve(),
                only=narrate_only,
                jobs=args.jobs,
            )
        if args.burn_captions and args.video:
            burn_capture_videos(out_dir)
            if dark_dir is not None and (dark_dir / "manifest.json").is_file():
                burn_capture_videos(dark_dir)
        gallery = write_gallery(out_dir, dark_dir=dark_dir, baseline_dir=args.baseline)
        print(f"Gallery: file://{gallery}")
        if args.export_docs:
            export_args = argparse.Namespace(
                manifest=args.export_docs,
                capture_dir=out_dir,
                dark_dir=dark_dir,
                output_root=ROOT,
                only_kind="all",
                check=False,
                write_manifest=None,
            )
            export_code = cmd_export_docs(export_args)
            code = code or export_code
    return code
