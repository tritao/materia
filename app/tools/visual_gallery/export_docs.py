"""Curated documentation screenshot/clip exporter and caption burner."""

import json
from pathlib import Path
import subprocess

from .config import ROOT, load_json

def resolve_crop(crop_spec, meta: dict, img_size: tuple):
    """Computes a pixel crop box (left, top, right, bottom) from a declarative crop spec + step meta.json."""
    if not crop_spec or crop_spec == "full":
        return None
    scale = float(meta.get("pixelScale", 1.0))
    if isinstance(crop_spec, dict) and "rect" in crop_spec:
        rx, ry, rw, rh = [float(v) for v in crop_spec["rect"]]
        left = max(0, round(rx * scale))
        top = max(0, round(ry * scale))
        right = min(img_size[0], round((rx + rw) * scale))
        bottom = min(img_size[1], round((ry + rh) * scale))
        return (left, top, right, bottom) if right > left and bottom > top else None
    widgets = meta.get("widgets", [])
    pad = 0
    wanted_labels = []
    if crop_spec == "viewport":
        wanted_labels = ["Scene perspective GPU view", "2D floor plan"]
    elif isinstance(crop_spec, dict) and "widget" in crop_spec:
        wanted_labels = [crop_spec["widget"]]
        pad = int(crop_spec.get("padding", 0))
    else:
        return None

    matches = [w for w in widgets if w.get("label") in wanted_labels]
    if not matches:
        return None
    best = max(matches, key=lambda w: w["bounds"]["width"] * w["bounds"]["height"])
    b = best["bounds"]
    left = max(0, round((b["x"] - pad) * scale))
    top = max(0, round((b["y"] - pad) * scale))
    right = min(img_size[0], round((b["x"] + b["width"] + pad) * scale))
    bottom = min(img_size[1], round((b["y"] + b["height"] + pad) * scale))
    return (left, top, right, bottom) if right > left and bottom > top else None


def find_step(manifest: dict, journey_name: str, step_name: str):
    for j in manifest.get("journeys", []):
        if j["name"] != journey_name:
            continue
        for s in j.get("steps", []):
            if s["name"] == step_name:
                return j, s
    return None, None


def export_one_shot(entry: dict, capture_dir: Path, out_path: Path):
    from PIL import Image
    manifest = load_json(capture_dir / "manifest.json")
    _, step = find_step(manifest, entry["journey"], entry["step"])
    if step is None:
        raise RuntimeError(f"Step {entry['journey']}/{entry['step']} not found in {capture_dir}")
    meta = load_json(capture_dir / step["meta"])
    with Image.open(capture_dir / step["image"]) as im:
        img = im.convert("RGB")
        box = resolve_crop(entry.get("crop"), meta, img.size)
        if box is not None:
            img = img.crop(box)
        target_w = entry.get("width")
        if target_w and target_w < img.width:
            target_h = round(img.height * target_w / img.width)
            img = img.resize((target_w, target_h), Image.LANCZOS)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        if out_path.suffix.lower() == ".webp":
            img.save(out_path, format="WEBP", quality=int(entry.get("quality", 86)), method=6)
        else:
            img.save(out_path, optimize=True)


def burn_captions(src_mp4: Path, vtt_path: Path, dst_mp4: Path):
    """Burns a WebVTT caption track cleanly into a standalone MP4 (crisp dark bottom bar via libass)."""
    # Escape special characters for FFmpeg filtergraph filename parsing.
    escaped = str(vtt_path).replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'")
    style = (
        "FontName=DejaVu Sans,FontSize=15,PrimaryColour=&H00F4F6FA&,"
        "BackColour=&H9914171D&,OutlineColour=&H9914171D&,BorderStyle=4,"
        "Outline=6,Shadow=0,Alignment=2,MarginV=18"
    )
    vf = f"subtitles='{escaped}':force_style='{style}'"
    dst_mp4.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-i", str(src_mp4),
            "-vf", vf,
            "-c:v", "libx264", "-preset", "fast", "-crf", "22",
            "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-an",
            str(dst_mp4),
        ],
        check=True,
    )


def burn_capture_videos(capture_dir: Path):
    """Generates `journey-captioned.mp4` beside each journey video that has a `journey.vtt` track."""
    manifest_path = capture_dir / "manifest.json"
    if not manifest_path.is_file():
        return
    manifest = load_json(manifest_path)
    changed = False
    for j in manifest.get("journeys", []):
        if not j.get("video") or not j.get("captions"):
            continue
        src_mp4 = capture_dir / j["video"]
        vtt_path = capture_dir / j["captions"]
        if not src_mp4.is_file() or not vtt_path.is_file():
            continue
        out_rel = f"{j['name']}/journey-captioned.mp4"
        burn_captions(src_mp4, vtt_path, capture_dir / out_rel)
        j["captionedVideo"] = out_rel
        changed = True
    if changed:
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def export_one_clip(entry: dict, capture_dir: Path, out_path: Path, is_dark: bool = False):
    manifest = load_json(capture_dir / "manifest.json")
    journey, start_step = find_step(manifest, entry["journey"], entry["startStep"])
    if journey is None or start_step is None or not journey.get("video"):
        raise RuntimeError(f"Video/startStep {entry['journey']}/{entry['startStep']} not found in {capture_dir}")
    end_step = None
    if entry.get("endStep"):
        _, end_step = find_step(manifest, entry["journey"], entry["endStep"])
    src_video = capture_dir / (journey["captionedVideo"] if entry.get("burnCaptions") and journey.get("captionedVideo") else journey["video"])
    start_t = max(0.0, float(start_step.get("videoTimeSeconds", 0.0)) - float(entry.get("leadSeconds", 0.3)))
    args = ["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-ss", f"{start_t:.3f}", "-i", str(src_video)]
    if end_step is not None:
        end_t = float(end_step.get("videoTimeSeconds", start_t + 4.0)) + float(entry.get("tailSeconds", 1.8))
        duration = max(0.5, end_t - start_t)
        args += ["-t", f"{duration:.3f}"]
    elif entry.get("durationSeconds"):
        args += ["-t", f"{float(entry['durationSeconds']):.3f}"]

    vf_parts = []
    if entry.get("width"):
        w = int(entry["width"])
        vf_parts.append(f"scale={w}:-2:flags=lanczos")
    if vf_parts:
        args += ["-vf", ",".join(vf_parts)]

    out_path.parent.mkdir(parents=True, exist_ok=True)
    base_args = list(args)
    if out_path.suffix.lower() == ".webm":
        args = base_args + ["-c:v", "libvpx-vp9", "-b:v", "0", "-crf", str(int(entry.get("crf", 34))),
                            "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p", "-an", str(out_path)]
    else:
        args = base_args + ["-c:v", "libx264", "-preset", "medium", "-crf", str(int(entry.get("crf", 23))),
                            "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-an", str(out_path)]
    subprocess.run(args, check=True)

    # Optionally emit a sibling WebM for tiny browser playback alongside MP4.
    if entry.get("webm") and out_path.suffix.lower() != ".webm":
        webm_path = out_path.with_suffix(".webm")
        webm_args = base_args + ["-c:v", "libvpx-vp9", "-b:v", "0", "-crf", str(int(entry.get("webmCrf", 34))),
                                 "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p", "-an", str(webm_path)]
        subprocess.run(webm_args, check=True)

    # Also write a matching poster WebP beside the clip if requested.
    if entry.get("poster"):
        poster_path = ROOT / entry["poster"]
        if is_dark:
            poster_path = suffix_dark(poster_path)
        export_one_shot({"journey": entry["journey"], "step": entry.get("posterStep", entry["startStep"]),
                         "crop": entry.get("crop"), "width": entry.get("width")}, capture_dir, poster_path)


def suffix_dark(path: Path) -> Path:
    return path.with_name(f"{path.stem}-dark{path.suffix}")


def cmd_export_docs(args) -> int:
    spec = load_json(args.manifest)
    exported = 0
    for entry in spec.get("items", []):
        kind = entry.get("kind", "shot")
        out_path = ROOT / entry["output"]
        if kind == "shot":
            export_one_shot(entry, args.capture_dir, out_path)
            exported += 1
            print(f"shot {entry['id']} -> {out_path.relative_to(ROOT)}")
            if args.dark_dir and entry.get("dark", True):
                dark_out = suffix_dark(out_path)
                export_one_shot(entry, args.dark_dir, dark_out)
                exported += 1
                print(f"shot {entry['id']} (dark) -> {dark_out.relative_to(ROOT)}")
        elif kind == "clip":
            export_one_clip(entry, args.capture_dir, out_path)
            exported += 1
            print(f"clip {entry['id']} -> {out_path.relative_to(ROOT)}")
            if args.dark_dir and entry.get("dark", False):
                dark_out = suffix_dark(out_path)
                export_one_clip(entry, args.dark_dir, dark_out, is_dark=True)
                exported += 1
                print(f"clip {entry['id']} (dark) -> {dark_out.relative_to(ROOT)}")
        else:
            raise ValueError(f"Unknown export kind {kind!r} in {entry['id']}")
    print(f"Exported {exported} documentation assets.")
    return 0

