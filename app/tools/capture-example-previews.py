#!/usr/bin/env python3
"""Capture the pictures on the Start page's example cards from the real editor.

Reads the examples and their families from ExampleCatalog.hx and ExampleBrowser.hx, opens each family's first example in
the editor as last built (it never builds the editor) under a virtual display with an isolated workspace, and writes a
500x220 PNG framed on the model to app/assets/previews/<family>.png. A card whose picture is missing shows a line
drawing, so an example that cannot be opened here is reported and left out.

    app/tools/capture-example-previews.py --bootstrap-docs     # start from the docs site's renders, then capture the rest
    app/tools/capture-example-previews.py --only mill,cobots --force

Logs and whole frames are kept in app/build/example-previews/<id>/.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
LAUNCHER = ROOT / "app/run-built.sh"
BUILT_APP = ROOT / "app/build/linux/app/app"
CATALOG = ROOT / "app/persistence/src/ExampleCatalogData.hx"
BROWSER = ROOT / "app/shell/src/chrome/ExampleBrowser.hx"
DOCS = ROOT / "docs/site/public/screens"
PREVIEWS = ROOT / "app/assets/previews"
WORK = ROOT / "app/build/example-previews"

SIZE = (500, 220)
# Wide, so the model stays clear of the view's overlays, which sit in its corners.
WINDOW = (2000, 1000)
MARGIN = 0.07  # Space around the model, as a part of the picture's height.
MINIMUM_FREE_MB = 4000  # Opening an example takes 1-3 GB; do not start one that would get other programs killed.

# Examples whose 3D view does not show what they are about; their cards keep the line drawing.
NOT_PICTURED = {"two-robot": "its robots have no visible geometry, so the view shows only an obstacle"}

# Only the 3D view, without its grid, axes and annotations.
LAYOUT = {"version": 1, "activePanelId": "perspective", "root": {"kind": "panel", "id": "perspective"}}
SETTINGS = {"version": 1, "state": {}, "values": {
    "interface/start_page/show_at_startup": False,
    "interface/theme/color_scheme": "light",
    "editors/3d/grid/show_grid": False,
    "editors/3d/simulation/show_overlays": False,
    # Otherwise parts that touch are tinted orange.
    "editors/3d/collision/show": False,
}}


def load_storyboard():
    """usability-storyboard.py, for its ui-tree.txt reader and process handling."""
    path = Path(__file__).with_name("usability-storyboard.py")
    spec = importlib.util.spec_from_file_location("usability_storyboard", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    writes, sys.dont_write_bytecode = sys.dont_write_bytecode, True
    try:
        spec.loader.exec_module(module)
    finally:
        sys.dont_write_bytecode = writes
    return module


storyboard = load_storyboard()


# --- the catalog ----------------------------------------------------------------------------------------------------

@dataclass(frozen=True)
class Example:
    id: str
    family: str
    arguments: tuple
    source: str = None  # The repository file it opens, when it names one.
    headless: bool = False
    variant: str = None


def read_catalog():
    browser = BROWSER.read_text(encoding="utf-8")
    families = {}
    body = re.search(r"function familyId\(.*?switch id \{(.*?)default:", browser, re.S)
    if body is not None:
        for names, family in re.findall(r'case ([^:]*):\s*"([^"]+)"', body[1]):
            families.update((name, family) for name in re.findall(r'"([^"]+)"', names))

    source = CATALOG.read_text(encoding="utf-8")
    entries = re.search(r"entries:(?:Readonly)?Array<ExampleEntry> = \[(.*?)\n  \];", source, re.S)
    if entries is None:
        raise ValueError(f"no entries in {CATALOG}")
    examples = []
    for block in re.findall(r"\n    \{(.*?)\n    \}", entries[1], re.S):
        name = re.search(r'\bid: "([^"]+)"', block)[1]
        kind = re.search(r'\bkind: (\w+)(?:\("([^"]+)"\))?', block)
        variant = re.search(r'\bvariantId: "([^"]+)"', block)
        variant_id = variant[1] if variant else None
        path = None
        headless = False
        if kind[1] in ("DocumentProject", "DesignFile"):
            path = kind[2]
            headless = True
            arguments = ["materia-mcp", "previews", "--only", name]
        elif kind[1] == "Project":
            path = kind[2]
            arguments = [f"--project={ROOT / path}"] + ([f"--variant={variant_id}"] if variant_id else [])
        else:
            arguments = {"Script": [f"--setup-script={kind[2]}"],
                         "WorkerRackToTable": ["--worker-demo=rack-to-table"],
                         "WorkerGallery": ["--worker-demo=gallery"]}.get(kind[1])
            if arguments is None:
                raise ValueError(f"{name}: unknown example kind {kind[1]}")
            # Projects are framed as they open; these are not.
            arguments.append("--frame=scene")
        examples.append(Example(name, families.get(name, name), tuple(arguments), path, headless, variant_id))
    if not examples:
        raise ValueError(f"no examples read from {CATALOG}")
    return examples


def targets(examples, only, variants):
    """The pictures to make, as (picture id, example)."""
    first = {}
    for example in examples:
        first.setdefault(example.family, example)
    entries = {example.id: example for example in examples}
    if only:
        unknown = [name for name in only if name not in first and name not in entries]
        if unknown:
            raise ValueError(f"unknown example {', '.join(unknown)}; choose from {', '.join([*first, *entries])}")
        return [(name, first.get(name) or entries[name]) for name in dict.fromkeys(only)]
    chosen = dict(first)
    if variants:
        chosen.update(entries)
    return list(chosen.items())


# --- framing --------------------------------------------------------------------------------------------------------

def backdrop(view):
    """The view's background: a vertical gradient, sampled at its left and right edges."""
    width, height = view.size
    edges = [view.crop((x, 0, x + 1, height)) for x in (2, width - 3)]
    return Image.blend(*edges, 0.5).resize(view.size)


def model_mask(view, background):
    """White where the view differs clearly from its background."""
    red, green, blue = ImageChops.difference(view, background).split()
    total = ImageChops.add(ImageChops.add(red, green), blue)
    # The median drops specks, which would otherwise widen the crop.
    return total.point(lambda value: 255 if value > 40 else 0).filter(ImageFilter.MedianFilter(3))


def frame_model(view):
    """The model centred in a picture of SIZE, or None when the view shows none.

    Where the picture is wider than the view, the background at the view's sides is continued.
    """
    box = model_mask(view, backdrop(view)).getbbox()
    if box is None or (box[2] - box[0]) * (box[3] - box[1]) < 0.005 * view.width * view.height:
        return None
    ratio = SIZE[0] / SIZE[1]
    height = max(box[3] - box[1], (box[2] - box[0]) / ratio) / (1 - 2 * MARGIN)
    # A tall model may run out of the view at its top or bottom; the picture then ends there too.
    height = min(round(height), view.height)
    width = round(height * ratio)
    top = min(max(0, (box[1] + box[3] - height) // 2), view.height - height)
    left = (box[0] + box[2] - width) // 2
    right = left + width
    before, after = max(0, -left), max(0, right - view.width)
    wide = Image.new("RGB", (view.width + before + after, view.height))
    wide.paste(view, (before, 0))
    for start, size, sample in ((0, before, before), (before + view.width, after, before + view.width - 1)):
        if size:
            strip = wide.crop((sample, 0, sample + 1, wide.height))
            wide.paste(strip.resize((size, wide.height)), (start, 0))
    picture = wide.crop((left + before, top, right + before, top + height))
    picture = picture.resize(SIZE, Image.LANCZOS)
    return picture.filter(ImageFilter.UnsharpMask(radius=0.8, percent=60, threshold=2))


def save(picture, name):
    PREVIEWS.mkdir(parents=True, exist_ok=True)
    partial = PREVIEWS / f".{name}.png.part"
    picture.save(partial, format="PNG", optimize=True)
    os.replace(partial, PREVIEWS / f"{name}.png")


def view_without_overlays(frame, tree):
    """The 3D view with the controls on it painted over, and whether any of them covered the model."""
    nodes, _ = storyboard.parse_tree(tree)
    views = [node for node in nodes if not node.hidden and node.label == "Scene perspective GPU view"]
    if not views:
        raise ValueError("ui-tree.txt has no 3D view")
    viewport = max(views, key=lambda node: node.width * node.height)
    scale = frame.width / nodes[0].width

    def pixels(node):
        return [round(value * scale) for value in
                (node.x, node.y, node.x + node.width, node.y + node.height)]

    area = pixels(viewport)
    # The view's outermost pixels may hold its focus ring.
    area = [area[0] + 2, area[1] + 2, area[2] - 2, area[3] - 2]
    view = frame.crop(area)
    background = backdrop(view)
    covered = False
    for node in nodes:
        if node is viewport or node.hidden or viewport.parent not in node.ancestors():
            continue
        # Skip containers that only position overlays across the view.
        if node.width * node.height > 0.4 * viewport.width * viewport.height or min(node.width, node.height) <= 0:
            continue
        x0, y0, x1, y1 = pixels(node)
        box = (max(0, x0 - area[0] - 3), max(0, y0 - area[1] - 3),
               min(view.width, x1 - area[0] + 3), min(view.height, y1 - area[1] + 3))
        if box[0] >= box[2] or box[1] >= box[3]:
            continue
        view.paste(background.crop(box), box[:2])
        # Model right beside the painted area means that the overlay hid some of it.
        ring = (max(0, box[0] - 3), max(0, box[1] - 3), min(view.width, box[2] + 3), min(view.height, box[3] + 3))
        covered = covered or model_mask(view.crop(ring), background.crop(ring)).getbbox() is not None
    return view, covered


# --- making pictures ------------------------------------------------------------------------------------------------

@dataclass
class Outcome:
    name: str
    status: str  # "captured", "docs", "kept", "skipped" or "failed"
    detail: str = ""
    seconds: float = 0.0
    timed_out: bool = False


def bootstrap(examples, wanted, force):
    """Pictures made from the docs site's renders, for the wanted ids that have one."""
    outcomes = []
    for name, example in wanted:
        render = DOCS / f"{example.id}.webp"
        if not render.is_file() or (not force and (PREVIEWS / f"{name}.png").is_file()):
            continue
        with Image.open(render) as image:
            picture = frame_model(image.convert("RGB"))
        if picture is None:
            outcomes.append(Outcome(name, "failed", f"no model found in {render.name}"))
            continue
        save(picture, name)
        outcomes.append(Outcome(name, "docs", render.name))
    return outcomes


def available_mb():
    match = re.search(r"MemAvailable:\s+(\d+)", Path("/proc/meminfo").read_text())
    return int(match[1]) // 1024


def log_tail(path):
    lines = [line.strip() for line in path.read_text(errors="replace").splitlines()
             if line.strip() and not storyboard.DRIVER_NOISE.search(line) and not line.startswith("project-open-profile")]
    failures = [line for line in lines if storyboard.FAILURE.search(line)]
    return (failures or lines or ["no output"])[-1][:240]


def stop_session(process):
    """Ends the capture, and the project build the editor may have started in a process group of its own."""
    storyboard.stop_group(process)
    for entry in Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        try:
            # After the command name in parentheses: state, parent, process group, session.
            session = int((entry / "stat").read_text().rpartition(")")[2].split()[3])
            if session == process.pid:
                os.kill(int(entry.name), signal.SIGKILL)
        except (OSError, ValueError, IndexError):
            continue  # It ended meanwhile.


def capture(index, name, example, timeout):
    started = time.monotonic()

    def failed(detail):
        return Outcome(name, "failed", " ".join(detail.split()), time.monotonic() - started)

    if example.source and not (ROOT / example.source).is_file():
        return failed(f"{example.source} does not exist")
    while available_mb() < MINIMUM_FREE_MB:
        if time.monotonic() - started > timeout:
            return failed(f"less than {MINIMUM_FREE_MB} MB of memory available")
        time.sleep(2)
    started = time.monotonic()
    directory = WORK / name
    shutil.rmtree(directory, ignore_errors=True)
    directory.mkdir(parents=True)
    log = directory / "launch.log"
    with tempfile.TemporaryDirectory(prefix="materia-preview-") as temporary:
        profile, output = Path(temporary) / "profile", Path(temporary) / "capture"
        profile.mkdir()
        (profile / "workspace.json").write_text(json.dumps(LAYOUT))
        (profile / "settings.json").write_text(json.dumps(SETTINGS))
        # Separate first display numbers keep parallel xvfb-run searches from choosing the same one.
        command = ["xvfb-run", "-a", "-n", str(200 + 10 * index), "-s", f"-screen 0 {WINDOW[0]}x{WINDOW[1]}x24",
                   str(LAUNCHER), *example.arguments, f"--width={WINDOW[0]}", f"--height={WINDOW[1]}",
                   f"--capture-dir={output}", "--frames=12"]
        environment = dict(os.environ, REFERENCE_EDITOR_WORKSPACE=str(profile / "workspace.json"))
        with log.open("w") as stream:
            process = subprocess.Popen(command, cwd=ROOT, env=environment, stdin=subprocess.DEVNULL, stdout=stream,
                                       stderr=subprocess.STDOUT, start_new_session=True)
            try:
                code = process.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                outcome = failed(f"not open after {timeout:g} s; last output: {log_tail(log)}")
                outcome.timed_out = True
                return outcome
            finally:
                stop_session(process)
        for file in storyboard.CAPTURED:
            if (output / file).is_file():
                shutil.copyfile(output / file, directory / file)
    if code != 0:
        return failed(f"the editor exited with {code}: {log_tail(log)}")
    missing = [file for file in storyboard.CAPTURED if not (directory / file).is_file()]
    if missing:
        return failed(f"the editor wrote no {', '.join(missing)}")
    try:
        state = json.loads((directory / "app-state.json").read_text())
        errors = [str(line) for line in state.get("recentLog") or [] if storyboard.FAILURE.search(str(line))]
        if not (state.get("scene") or {}).get("objects"):
            return failed("the scene is empty: " + (errors[-1][:400] if errors else log_tail(log)))
        with Image.open(directory / "frame.png") as image:
            view, covered = view_without_overlays(image.convert("RGB"), (directory / "ui-tree.txt").read_text())
        picture = frame_model(view)
    except (OSError, ValueError) as error:
        return failed(str(error))
    if picture is None:
        return failed("the 3D view shows no model")
    save(picture, name)
    notes = ["a view control covered part of the model"] if covered else []
    notes += [f"editor log: {errors[-1][:160]}"] if errors else []
    return Outcome(name, "captured", "; ".join(notes), time.monotonic() - started)


def find_mcp_command(root=ROOT):
    """Resolve the command prefix to run `materia-mcp` (prefer prebuilt host binary/bytecode)."""
    for candidate in (
        root / "tools/mcp/build/host/materia-mcp",
        root / "tools/mcp/build/linux/materia-mcp",
    ):
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return [str(candidate)]
    hl = root / "haxeon/out/sdk/bin/hl"
    main_hl = root / "tools/mcp/build/host/main.hl"
    if hl.is_file() and os.access(hl, os.X_OK) and main_hl.is_file():
        return [str(hl), str(main_hl)]
    return [str(root / "haxeon/scripts/haxeon"), "run", "--project", "tools/mcp", "--"]


def build_headless_command(items, backend="auto", command=None, root=ROOT, out_dir=PREVIEWS, size=SIZE):
    """Build the single batched `materia-mcp previews` command line for `items`."""
    prefix = list(command) if command is not None else find_mcp_command(root)
    ids = list(dict.fromkeys(example.id for _, example in items))
    return [
        *prefix,
        "previews",
        "--out-dir", str(out_dir),
        "--only", ",".join(ids),
        "--width", str(size[0]),
        "--height", str(size[1]),
        "--backend", backend,
        "--root", str(root),
    ]


def parse_previews_json(output):
    """Parse the JSON object emitted by `materia-mcp previews`, skipping any leading build lines."""
    decoder = json.JSONDecoder()
    for index, char in enumerate(output):
        if char != "{":
            continue
        try:
            payload, _ = decoder.raw_decode(output[index:])
        except json.JSONDecodeError:
            continue
        if isinstance(payload, dict) and "rendered" in payload:
            return payload
    raise ValueError("materia-mcp previews emitted no JSON payload")


def capture_headless_batch(items, backend, timeout, command=None):
    """Render all headless (`DocumentProject`/`DesignFile`) targets in one `materia-mcp previews` call."""
    if not items:
        return []
    PREVIEWS.mkdir(parents=True, exist_ok=True)
    cmd = build_headless_command(items, backend=backend, command=command)
    env = {k: v for k, v in os.environ.items() if k not in ("DISPLAY", "WAYLAND_DISPLAY")}
    batch_timeout = max(timeout, timeout * len(items))
    started = time.monotonic()
    try:
        completed = subprocess.run(
            cmd,
            cwd=ROOT,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=batch_timeout,
        )
    except subprocess.TimeoutExpired:
        elapsed = time.monotonic() - started
        detail = f"materia-mcp previews timed out after {batch_timeout:g} s"
        return [Outcome(name, "failed", detail, elapsed, timed_out=True) for name, _ in items]
    except OSError as error:
        elapsed = time.monotonic() - started
        detail = f"failed to launch materia-mcp previews: {error}"
        return [Outcome(name, "failed", detail, elapsed) for name, _ in items]

    elapsed = time.monotonic() - started
    per_item = elapsed / max(1, len(items))
    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout or f"exit {completed.returncode}").strip()
        tail = " ".join(detail.splitlines()[-3:])[:240]
        return [Outcome(name, "failed", f"materia-mcp previews exited with {completed.returncode}: {tail}", per_item)
                for name, _ in items]

    try:
        payload = parse_previews_json(completed.stdout)
    except ValueError as error:
        detail = (completed.stderr or completed.stdout or str(error)).strip()
        tail = " ".join(detail.splitlines()[-3:])[:240]
        return [Outcome(name, "failed", f"{error}: {tail}", per_item) for name, _ in items]

    rendered_by_id = {
        entry.get("id"): entry
        for entry in (payload.get("rendered") or [])
        if isinstance(entry, dict) and entry.get("id")
    }
    wanted_names = {name for name, _ in items}
    outcomes = []
    for name, example in items:
        info = rendered_by_id.get(example.id)
        if info is None:
            outcomes.append(Outcome(name, "failed", f"missing from previews output for {example.id}", per_item))
            continue
        written = Path(info.get("outputPath") or (PREVIEWS / f"{example.id}.png"))
        dest = PREVIEWS / f"{name}.png"
        if not written.is_file():
            outcomes.append(Outcome(name, "failed", f"expected preview file missing: {written}", per_item))
            continue
        if name != example.id and written != dest:
            if example.id in wanted_names:
                shutil.copyfile(written, dest)
            else:
                os.replace(written, dest)
        w = info.get("width", SIZE[0])
        h = info.get("height", SIZE[1])
        size_bytes = info.get("byteSize", dest.stat().st_size if dest.is_file() else 0)
        outcomes.append(Outcome(name, "captured", f"headless {backend} {w}x{h} ({size_bytes} B)", per_item))
    return outcomes


def contact_sheet(names):
    """Every picture with its name, for looking them over."""
    present = [name for name in names if (PREVIEWS / f"{name}.png").is_file()]
    if not present:
        return None
    columns, caption, gap = 4, 18, 8
    rows = -(-len(present) // columns)
    sheet = Image.new("RGB", (gap + columns * (SIZE[0] + gap), gap + rows * (SIZE[1] + caption + gap)), "#202226")
    draw = ImageDraw.Draw(sheet)
    for index, name in enumerate(present):
        left = gap + index % columns * (SIZE[0] + gap)
        top = gap + index // columns * (SIZE[1] + caption + gap)
        draw.text((left, top + 2), name, fill="#f0f0f0")
        with Image.open(PREVIEWS / f"{name}.png") as image:
            sheet.paste(image, (left, top + caption))
    WORK.mkdir(parents=True, exist_ok=True)
    path = WORK / "contact-sheet.png"
    sheet.save(path)
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
                                     epilog="exit status: 0 every picture is there, 1 some failed, 2 could not start")
    parser.add_argument("--bootstrap-docs", action="store_true",
                        help="first make pictures from docs/site/public/screens/*.webp")
    parser.add_argument("--docs-only", action="store_true", help="with --bootstrap-docs, capture nothing live")
    parser.add_argument("--only", action="append", metavar="ID[,ID]", help="only these family or example ids; repeatable")
    parser.add_argument("--variants", action="store_true", help="also a picture for each example in a family")
    parser.add_argument("--force", action="store_true", help="replace pictures that are already there")
    parser.add_argument("--jobs", type=storyboard.positive(int), default=2, help="editors at once (default: 2)")
    parser.add_argument("--timeout", type=storyboard.positive(float), default=90, metavar="SECONDS",
                        help="seconds allowed per example (default: 90)")
    parser.add_argument("--retries", type=int, choices=range(0, 6), default=1,
                        help="further tries for examples that ran out of time; what they compiled is cached, so they "
                        "open faster then (default: 1)")
    parser.add_argument("--headless-only", action="store_true",
                        help="only capture DocumentProject/DesignFile targets via materia-mcp previews; skip GUI targets")
    parser.add_argument("--backend", choices=("auto", "gpu", "cpu"), default="auto",
                        help="render backend forwarded to materia-mcp previews (default: auto)")
    parser.add_argument("--list", action="store_true", help="list the pictures and how each is opened, and stop")
    options = parser.parse_args()
    if options.docs_only and not options.bootstrap_docs:
        parser.error("--docs-only needs --bootstrap-docs")
    only = [name.strip() for value in options.only or [] for name in value.split(",") if name.strip()]
    try:
        examples = read_catalog()
        wanted = targets(examples, only, options.variants)
    except ValueError as error:
        parser.error(str(error))
    if options.headless_only:
        wanted = [(name, example) for name, example in wanted if example.headless]
    if options.list:
        for name, example in wanted:
            mode = "headless" if example.headless else "gui"
            print(f"{name:<26} [{mode:<8}] {' '.join(example.arguments)}")
        return 0

    outcomes = bootstrap(examples, wanted, options.force) if options.bootstrap_docs else []
    for outcome in outcomes:
        print(f"{outcome.status} {outcome.name}: {outcome.detail}", flush=True)
    made = {outcome.name for outcome in outcomes if outcome.status == "docs"}
    if not options.docs_only:
        pending_headless = []
        pending_gui = []
        for name, example in wanted:
            if name in made:
                continue
            if example.id in NOT_PICTURED:
                outcomes.append(Outcome(name, "skipped", NOT_PICTURED[example.id]))
                print(f"skipped {name}: {NOT_PICTURED[example.id]}", flush=True)
                continue
            if not options.force and (PREVIEWS / f"{name}.png").is_file():
                outcomes.append(Outcome(name, "kept"))
            elif example.headless:
                pending_headless.append((name, example))
            else:
                pending_gui.append((name, example))

        if pending_headless:
            batch_outcomes = capture_headless_batch(pending_headless, options.backend, options.timeout)
            for outcome in batch_outcomes:
                print(f"{outcome.status} {outcome.name} ({outcome.seconds:.0f} s)"
                      f"{': ' if outcome.detail else ''}{outcome.detail}", flush=True)
            outcomes += batch_outcomes

        if pending_gui:
            if shutil.which("xvfb-run") is None:
                parser.error("xvfb-run is required")
            if not os.access(BUILT_APP, os.X_OK):
                parser.error("the editor is not built; run ./haxeon/scripts/haxeon build --project app")

            def run(item):
                index, (name, example) = item
                outcome = capture(index, name, example, options.timeout)
                print(f"{outcome.status} {name} ({outcome.seconds:.0f} s){': ' if outcome.detail else ''}{outcome.detail}",
                      flush=True)
                return outcome

            pending = pending_gui
            for attempt in range(options.retries + 1):
                with ThreadPoolExecutor(max_workers=options.jobs) as pool:
                    results = list(pool.map(run, enumerate(pending)))
                late = {outcome.name for outcome in results if outcome.timed_out} if attempt < options.retries else set()
                outcomes += [outcome for outcome in results if outcome.name not in late]
                pending = [item for item in pending if item[0] in late]
                if not pending:
                    break
                print(f"trying again: {', '.join(name for name, _ in pending)}", flush=True)

    print()
    for status, title in (("captured", "Captured"), ("docs", "From the docs site"), ("kept", "Already there"),
                          ("skipped", "Skipped"), ("failed", "Failed")):
        names = [outcome.name for outcome in outcomes if outcome.status == status]
        if names:
            print(f"{title} ({len(names)}): {', '.join(names)}")
    drawings = [name for name, _ in wanted if not (PREVIEWS / f"{name}.png").is_file()]
    if drawings:
        print(f"No picture, so no screenshot of its own on the Start page: {', '.join(drawings)}")
    sheet = contact_sheet(list(dict.fromkeys([name for name, _ in targets(examples, [], True)])))
    if sheet:
        print(f"Contact sheet: {sheet}")
    return int(any(outcome.status == "failed" for outcome in outcomes))


if __name__ == "__main__":
    sys.exit(main())
