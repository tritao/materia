"""CLI dispatcher for app/tools/visual-gallery.py."""

import argparse
from pathlib import Path

from .audit import cmd_audit
from .config import DEFAULT_OUT, DEFAULT_TTS_CACHE, ROOT, load_json, resolve_flagship_journeys
from .export_docs import cmd_export_docs
from .export_video import cmd_export_video
from .gallery import write_gallery, write_lab_gallery
from .narrate import _maybe_reexec_tts_venv, narrate_capture_dirs
from .runner import cmd_run
from .server import cmd_serve


def cmd_narrate(args) -> int:
    _maybe_reexec_tts_venv(args.tts_engine)
    capture_dir = args.capture_dir.resolve()
    only = {name.strip() for item in (args.only or []) for name in item.split(",") if name.strip()} or None
    if getattr(args, "flagships", False):
        manifest_path = capture_dir / "manifest.json"
        if not manifest_path.is_file():
            raise FileNotFoundError(f"No manifest.json in {capture_dir}")
        flagships = resolve_flagship_journeys(load_json(manifest_path))
        only = flagships if only is None else (only & flagships)
    dark_dir = args.dark_dir.resolve() if args.dark_dir else None
    narrate_capture_dirs(
        capture_dir,
        dark_dir=dark_dir,
        engine=args.tts_engine,
        voice=args.tts_voice,
        cache_dir=args.cache_dir.resolve(),
        only=only,
        jobs=args.jobs,
        lang=getattr(args, "lang", "en"),
        audio_only=getattr(args, "audio_only", False),
    )
    if not args.no_gallery:
        gallery = write_gallery(capture_dir, dark_dir=dark_dir)
        print(f"Gallery: file://{gallery}")
    return 0


def cmd_gallery(args) -> int:
    gallery = write_gallery(
        args.capture_dir.resolve(),
        dark_dir=args.dark_dir.resolve() if args.dark_dir else None,
        baseline_dir=args.baseline.resolve() if args.baseline else None,
    )
    print(f"Gallery: file://{gallery}")
    return 0


def cmd_lab(args) -> int:
    gallery = write_lab_gallery(args.capture_dir.resolve())
    print(f"Component Lab gallery: file://{gallery}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Run headless GPU usability captures, build the visual review gallery, narrate, audit, and serve.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_run = sub.add_parser("run", help="run UsabilitySuite headlessly with GPU capture and generate index.html")
    p_run.add_argument("--out", type=Path, default=DEFAULT_OUT, help="output directory (default: app/build/usability-visual)")
    p_run.add_argument("--video", action="store_true", help="record smooth MP4 journey videos in addition to step PNGs")
    p_run.add_argument("--burn-captions", action="store_true",
                       help="also render journey-captioned.mp4 with WebVTT captions burned in")
    p_run.add_argument("--narrate", action="store_true",
                       help="synthesize hash-cached TTS voiceover and write journey-narrated.mp4")
    p_run.add_argument("--tts-engine", choices=["kokoro", "edge", "mock", "silent", "none"], default="kokoro",
                       help="TTS backend used with --narrate (default: kokoro)")
    p_run.add_argument("--tts-voice", default=None, help="optional voice id override for the TTS backend")
    p_run.add_argument("--tts-cache", type=Path, default=DEFAULT_TTS_CACHE,
                       help="directory for SHA-256 cached TTS WAV clips")
    p_run.add_argument("--jobs", type=int, default=4, help="parallel ffmpeg mux workers for --narrate (default: 4)")
    p_run.add_argument("--merge", action="store_true",
                       help="merge --only journeys into an existing manifest.json instead of overwriting it")
    mode_group = p_run.add_mutually_exclusive_group()
    mode_group.add_argument("--per-journey", dest="per_journey", action="store_true", default=None,
                            help="build once and run each journey in an isolated hl subprocess")
    mode_group.add_argument("--in-process", dest="per_journey", action="store_false",
                            help="run all requested journeys inside a single hl process")
    p_run.add_argument("--dark", action="store_true", help="capture in dark theme")
    p_run.add_argument("--both-themes", action="store_true", help="capture light and dark themes and link side-by-side")
    p_run.add_argument("--scale", type=float, default=1.0, help="pixel scale (1.0 default, 2.0 for HiDPI docs)")
    p_run.add_argument("--fps", type=int, default=30, help="video frame rate (default: 30)")
    p_run.add_argument("--pace", type=float, default=1.0,
                       help="video pacing multiplier (1.0 default human-readable, <1 faster, >1 slower)")
    p_run.add_argument("--strict", action="store_true", help="fail on UiAudit findings and observations")
    p_run.add_argument("--only", action="append", metavar="NAME[,NAME]", help="journeys to run (repeatable)")
    p_run.add_argument("--baseline", type=Path, help="previous capture directory for pixel diffing")
    p_run.add_argument("--export-docs", type=Path, help="also export curated doc shots/clips from this manifest")
    p_run.set_defaults(func=cmd_run)

    p_gal = sub.add_parser("gallery", help="generate index.html from an existing capture directory")
    p_gal.add_argument("capture_dir", type=Path)
    p_gal.add_argument("--dark-dir", type=Path, help="dark-theme capture directory to pair with light")
    p_gal.add_argument("--baseline", type=Path, help="baseline capture directory for pixel diffing")
    p_gal.set_defaults(func=cmd_gallery)

    p_lab = sub.add_parser("lab", help="generate Component Lab golden index.html from manifest.json")
    p_lab.add_argument("capture_dir", type=Path)
    p_lab.set_defaults(func=cmd_lab)

    p_exp = sub.add_parser("export-docs", help="export or verify curated documentation screenshots and clips from a manifest")
    p_exp.add_argument("--manifest", type=Path, required=True)
    p_exp.add_argument("--capture-dir", type=Path,
                       help="light-theme capture directory (required for export; optional for --check)")
    p_exp.add_argument("--dark-dir", type=Path, help="optional dark-theme capture directory")
    p_exp.add_argument("--output-root", type=Path, default=ROOT,
                       help="root directory to write/check output paths under (default: repository root)")
    p_exp.add_argument("--only-kind", choices=["all", "shot", "clip"], default="all",
                       help="limit export/check to shots, clips, or all items (default: all)")
    p_exp.add_argument("--check", action="store_true",
                       help="validate manifest entries, crop boxes, output files, and docs/manual/*.md refs without exporting")
    p_exp.add_argument("--write-manifest", type=Path,
                       help="write a deterministic SHA-256 media-manifest.json describing exported/checked assets")
    p_exp.set_defaults(func=cmd_export_docs)

    p_nar = sub.add_parser("narrate", help="synthesize hash-cached TTS voiceover into journey-narrated.mp4")
    p_nar.add_argument("capture_dir", type=Path)
    p_nar.add_argument("--dark-dir", type=Path, help="optional dark-theme capture directory")
    p_nar.add_argument("--tts-engine", choices=["kokoro", "edge", "mock", "silent", "none"], default="kokoro")
    p_nar.add_argument("--tts-voice", default=None)
    p_nar.add_argument("--cache-dir", type=Path, default=DEFAULT_TTS_CACHE)
    p_nar.add_argument("--jobs", type=int, default=4, help="parallel ffmpeg mux workers (default: 4)")
    p_nar.add_argument("--only", action="append", metavar="NAME[,NAME]", help="journeys to narrate (repeatable)")
    p_nar.add_argument("--flagships", action="store_true",
                       help="narrate only flagship walkthrough journeys (from manifest.json or fallback list)")
    p_nar.add_argument("--lang", default="en",
                       help="language code for captions.<lang>.json and optional audio.<lang>.m4a (default: en)")
    p_nar.add_argument("--audio-only", action="store_true",
                       help="export lightweight audio.<lang>.m4a + captions.<lang>.json without re-encoding MP4")
    p_nar.add_argument("--no-gallery", action="store_true", help="skip regenerating index.html")
    p_nar.set_defaults(func=cmd_narrate)

    p_expv = sub.add_parser("export-video",
                            help="burn crisp TrueType subtitle cards and keycap/typing badges into an MP4")
    p_expv.add_argument("capture_dir", type=Path)
    p_expv.add_argument("--journey", required=True, help="journey name to export")
    p_expv.add_argument("--lang", default="en", help="caption language code (default: en)")
    p_expv.add_argument("--out", type=Path, required=True, help="output MP4 path")
    p_expv.add_argument("--no-keys", action="store_true", help="omit keycap and typing pill overlays")
    p_expv.add_argument("--no-subtitles", action="store_true", help="omit subtitle card overlays")
    p_expv.add_argument("--silent", action="store_true", help="use silent journey.mp4 instead of narrated MP4")
    p_expv.set_defaults(func=cmd_export_video)

    p_srv = sub.add_parser("serve", help="serve a gallery directory over HTTP/1.1 with byte-range video seeking")
    p_srv.add_argument("--dir", dest="directory", type=Path, default=ROOT / "app/build",
                       help="directory to serve (default: app/build)")
    p_srv.add_argument("--bind", default="127.0.0.1", help="bind address (default: 127.0.0.1)")
    p_srv.add_argument("--port", type=int, default=4322, help="TCP port (default: 4322)")
    p_srv.set_defaults(func=cmd_serve)

    p_aud = sub.add_parser("audit", help="audit recorded walkthrough videos for pacing, cue quality, and resize flashes")
    p_aud.add_argument("capture_dir", type=Path)
    p_aud.add_argument("--only", action="append", metavar="NAME[,NAME]", help="journeys to audit (repeatable)")
    p_aud.add_argument("--flagships", action="store_true",
                       help="audit only flagship walkthrough journeys (from manifest.json or fallback list)")
    p_aud.add_argument("--cache-dir", type=Path, default=DEFAULT_TTS_CACHE)
    p_aud.add_argument("--check-frames", action="store_true",
                       help="decode videos at 2 fps via ffmpeg to detect letterboxed resize frames")
    p_aud.add_argument("--max-burst", type=float, default=16.0,
                       help="maximum un-narrated action burst in seconds before warning (default: 16.0)")
    p_aud.add_argument("--strict", action="store_true", help="exit non-zero if any warnings are found")
    p_aud.set_defaults(func=cmd_audit)

    args = parser.parse_args()
    return args.func(args)
