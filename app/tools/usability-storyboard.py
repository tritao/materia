#!/usr/bin/env python3
"""Capture a few representative editor screens and audit their UI trees for basic usability problems.

Runs the editor as last built (it never builds) under a virtual display, one isolated workspace per shot, and writes
app/build/usability-storyboard/<shot>/ plus a contact sheet and report.md beside them.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
LAUNCHER = ROOT / "app/run-built.sh"
BUILT_APP = ROOT / "app/build/linux/app/app"
OUTPUT = ROOT / "app/build/usability-storyboard"
LUG = ROOT / "core/cadkit/examples/lug.part.hxon"
APARTMENT = ROOT / "aec/archkit/examples/apartment.hxon"
HOUSE = ROOT / "aec/archkit/examples/house.hxon"
LGS_BUILDING = ROOT / "aec/framingkit/examples/roof-to-foundation.hxon"
KITCHEN = ROOT / "aec/cabinetrykit/examples/kitchen.hxon"
SITE_DRAINAGE = ROOT / "aec/archkit/examples/site-drainage.hxon"
PICKING_STATION = ROOT / "manufacturing/machinekit/examples/picking-station/materia.project.hxon"
BENCH_MILL = ROOT / "manufacturing/machinekit/examples/bench-mill/materia.project.hxon"
FOAM_CUTTER = ROOT / "manufacturing/machinekit/examples/foam-cutter/materia.project.hxon"
EXTRUSION_FRAME = ROOT / "manufacturing/machinekit/examples/extrusion-frame/materia.project.hxon"
PRINTER = ROOT / "manufacturing/machinekit/examples/printer/materia.project.hxon"
ROBOT_ARM = ROOT / "manufacturing/machinekit/examples/robot-arm/materia.project.hxon"
MACHINE_TENDING = ROOT / "manufacturing/machinekit/examples/machine-tending/materia.project.hxon"
CAPTURED = ("frame.png", "app-state.json", "ui-tree.txt")
# Everything a run writes to a shot's directory; removed first, so a failed run cannot pass off an old capture.
WRITTEN = CAPTURED + ("layout.json", "frame-metrics.json", "events.jsonl", "frame-timeline.jsonl", "launch.log")


@dataclass(frozen=True)
class Shot:
    name: str
    width: int
    height: int
    arguments: tuple = ()
    story: str = None
    needs_objects: bool = False
    document: Path = None
    optional_assets: tuple = ()

    def missing_optional_assets(self):
        return [asset for asset in self.optional_assets if not (ROOT / asset).is_dir()]

    def app_arguments(self):
        extra = [f"--story={self.story}"] if self.story else []
        if self.document:
            extra.append(f"--project={self.document}")
        return [*self.arguments, *extra, f"--width={self.width}", f"--height={self.height}"]


SHOTS = (
    Shot("start-wide", 1600, 1000),
    Shot("demo-design-wide", 1600, 1000, ("--demo",), needs_objects=True),
    Shot("demo-design-narrow", 900, 720, ("--demo",), needs_objects=True),
    Shot("cad-lug", 1600, 1000, document=LUG, needs_objects=True),
    Shot("cad-lug-narrow", 900, 720, document=LUG, needs_objects=True),
    # --simulate presses Play once the content is open, which also switches the editor to Simulate mode.
    Shot("simulate-wide", 1600, 1000, ("--demo", "--simulate"), needs_objects=True),
    Shot("lab-buttons", 1280, 800, story="button/states"),
    Shot("lab-text-field", 1280, 800, story="text-field/editing"),
)

# Broader visual-review scenarios across domains, narrow widths, and dark theme (selected with --all or --only).
EXTENDED_SHOTS = (
    Shot("start-dark", 1600, 1000, ("--dark",)),
    Shot("cad-sketch", 1600, 1000, ("--sketch-demo",)),
    Shot("dark-cad-lug", 1600, 1000, ("--dark",), document=LUG, needs_objects=True),
    Shot("bim-apartment-wide", 1600, 1000, document=APARTMENT, needs_objects=True),
    Shot("bim-apartment-narrow", 900, 720, document=APARTMENT, needs_objects=True),
    # A two-storey house: the ground floor's plan with its section marker, and both storeys in 3D.
    Shot("bim-house-wide", 1600, 1000, document=HOUSE, needs_objects=True),
    Shot("bim-house-dark", 1600, 1000, ("--dark",), document=HOUSE, needs_objects=True),
    # Steel studs, floor joists and roof cassettes, with the 3D view's framing colours in both themes.
    Shot("bim-lgs-wide", 1600, 1000, document=LGS_BUILDING, needs_objects=True),
    Shot("bim-lgs-dark", 1600, 1000, ("--dark",), document=LGS_BUILDING, needs_objects=True),
    # A run of base cabinets against its host wall, on the plan and in 3D.
    Shot("bim-kitchen-wide", 1600, 1000, document=KITCHEN, needs_objects=True),
    # A raft on sloping ground: contours on the plan and the surveyed surface in 3D.
    Shot("bim-terrain-wide", 1600, 1000, document=SITE_DRAINAGE, needs_objects=True),
    Shot("bim-terrain-dark", 1600, 1000, ("--dark",), document=SITE_DRAINAGE, needs_objects=True),
    Shot("inspection-camera", 1600, 1000, ("--simulate", "--inspection-camera"), document=EXTRUSION_FRAME,
         needs_objects=True),
    Shot("worker-sim", 1600, 1000, ("--worker-demo=rack-to-table",), needs_objects=True),
    Shot("machine-mill", 1600, 1000, document=BENCH_MILL, needs_objects=True,
         optional_assets=("build/suppliers/vallder",)),
    Shot("machine-picking-station", 1600, 1000, document=PICKING_STATION, needs_objects=True),
    Shot("machine-foam-cutter", 1600, 1000, document=FOAM_CUTTER, needs_objects=True),
    Shot("machine-extrusion-frame", 1600, 1000, document=EXTRUSION_FRAME, needs_objects=True),
    # The main editors again in the dark theme, to compare contrast with the light shots above.
    Shot("bim-apartment-dark", 1600, 1000, ("--dark",), document=APARTMENT, needs_objects=True),
    Shot("cad-sketch-dark", 1600, 1000, ("--dark", "--sketch-demo")),
    Shot("machine-mill-dark", 1600, 1000, ("--dark",), document=BENCH_MILL, needs_objects=True,
         optional_assets=("build/suppliers/vallder",)),
    Shot("worker-sim-dark", 1600, 1000, ("--dark", "--worker-demo=rack-to-table"), needs_objects=True),
    # Non-BIM workbenches: 3D printing, foam cutting, extrusion framing, robotics/tending, vision & cutting plan.
    Shot("machine-printer", 1600, 1000, document=PRINTER, needs_objects=True),
    Shot("machine-printer-dark", 1600, 1000, ("--dark",), document=PRINTER, needs_objects=True),
    Shot("machine-foam-cutter-dark", 1600, 1000, ("--dark",), document=FOAM_CUTTER, needs_objects=True),
    Shot("machine-extrusion-frame-dark", 1600, 1000, ("--dark",), document=EXTRUSION_FRAME, needs_objects=True),
    Shot("robot-arm", 1600, 1000, document=ROBOT_ARM, needs_objects=True),
    Shot("robot-arm-dark", 1600, 1000, ("--dark",), document=ROBOT_ARM, needs_objects=True),
    Shot("machine-tending", 1600, 1000, document=MACHINE_TENDING, needs_objects=True),
    Shot("machine-tending-dark", 1600, 1000, ("--dark",), document=MACHINE_TENDING, needs_objects=True),
    Shot("inspection-camera-dark", 1600, 1000, ("--dark", "--simulate", "--inspection-camera"),
         document=EXTRUSION_FRAME, needs_objects=True),
    Shot("assembly-presentation-1024", 1024, 720, document=EXTRUSION_FRAME, needs_objects=True),
    Shot("cutting-plan-1024", 1024, 720, document=PICKING_STATION, needs_objects=True),
    Shot("cutting-plan-dark", 1600, 1000, ("--dark",), document=PICKING_STATION, needs_objects=True),
    Shot("cad-sketch-narrow", 900, 720, ("--sketch-demo",)),
    Shot("cad-sketch-dark-1024", 1024, 720, ("--dark", "--sketch-demo")),
)
ALL_SHOTS = SHOTS + EXTENDED_SHOTS


@dataclass(frozen=True)
class Finding:
    severity: str  # "error": the shot failed or the app reported a failure; "warning": a usability problem; "note".
    code: str
    detail: str


@dataclass
class Result:
    shot: Shot
    findings: list = field(default_factory=list)
    nodes: int = 0
    controls: int = 0
    scrolled_out: int = 0
    seconds: float = None

    def add(self, severity, code, detail):
        self.findings.append(Finding(severity, code, detail))

    def count(self, severity):
        return sum(finding.severity == severity for finding in self.findings)


# --- ui-tree.txt: one node a line, as haxeon's UiInspector.formatDump writes it -------------------------------------

NODE = re.compile(r"^(?P<indent> *)#(?P<id>-?\d+) (?P<kind>\S+) "
                  r"\[(?P<x>[^, ]+),(?P<y>[^ ]+) (?P<w>[^x\]]+)x(?P<h>[^\]]+)\](?P<rest>.*)$")
QUOTED = r'"((?:[^"\\]|\\.)*)"'
REST = re.compile(rf"^(?P<flags>.*?)(?: label={QUOTED})?(?: value={QUOTED})?$")
# Values of nk_accessibility_role (nativekit_accessibility.h) that a person operates.
INTERACTIVE_ROLES = {1: "button", 2: "checkbox", 3: "radio", 5: "text field", 6: "link", 11: "slider",
                     16: "menu item", 18: "tab", 20: "switch", 22: "combo box", 31: "tree item"}
SCROLL_AREA = 12
TOLERANCE = 1.0  # Layout rounds to fractions of a pixel.


@dataclass
class Node:
    id: str
    depth: int
    kind: str
    x: float
    y: float
    width: float
    height: float
    hidden: bool
    focusable: bool
    style: str
    role: int
    label: str
    parent: "Node" = None

    @property
    def interactive(self):
        return self.focusable or self.role in INTERACTIVE_ROLES

    def ancestors(self):
        node = self.parent
        while node is not None:
            yield node
            node = node.parent

    def describe(self):
        what = INTERACTIVE_ROLES.get(self.role) or self.style or self.kind
        text = f"{what} #{self.id} [{self.x:g},{self.y:g} {self.width:g}x{self.height:g}]"
        if self.label.strip():
            return f'{text} "{self.label}"'
        # An unlabeled control is found by the nearest named thing around it.
        named = next((node.label for node in self.ancestors() if node.label.strip()), None)
        return f'{text} inside "{named}"' if named else text


def parse_tree(text):
    """The tree's nodes in order, and the lines that are not in the known format."""
    nodes, unknown, path = [], [], []
    for line in text.split("\n"):
        if not line.strip():
            continue
        match = NODE.match(line)
        try:
            bounds = [float(match[key]) for key in ("x", "y", "w", "h")]
        except (TypeError, ValueError):
            unknown.append(line)
            continue
        rest = REST.match(match["rest"])
        flags = rest["flags"].split()
        role = next((int(flag[5:]) for flag in flags if re.fullmatch(r"role=\d+", flag)), None)
        style = next((flag[5:] for flag in flags if flag.startswith("type=")), "")
        node = Node(match["id"], len(match["indent"]) // 2, match["kind"], *bounds,
                    hidden="hidden" in flags, focusable="focusable" in flags, style=style, role=role,
                    label=rest[2] or "")
        del path[node.depth:]
        node.parent = path[-1] if path else None
        node.hidden = node.hidden or (node.parent is not None and node.parent.hidden)
        path.append(node)
        nodes.append(node)
    return nodes, unknown


def audit_tree(result, text):
    nodes, unknown = parse_tree(text)
    result.nodes = len(nodes)
    if unknown:
        result.add("error", "tree-format", f"{len(unknown)} unreadable ui-tree.txt lines, first: {unknown[0][:160]}")
    if not nodes:
        result.add("error", "empty-tree", "ui-tree.txt has no nodes")
        return
    root, shot = nodes[0], result.shot
    if abs(root.width - shot.width) > TOLERANCE or abs(root.height - shot.height) > TOLERANCE:
        result.add("warning", "viewport-size",
                   f"UI is {root.width:g}x{root.height:g}, shot asked for {shot.width}x{shot.height}")
    for node in nodes:
        if node.hidden or not node.interactive:
            continue
        result.controls += 1
        if not node.label.strip():
            # A scroll area takes focus only for keyboard scrolling, so its missing name matters less.
            severity = "note" if node.role == SCROLL_AREA else "warning"
            result.add(severity, "unlabeled", node.describe())
        if not all(math.isfinite(value) for value in (node.x, node.y, node.width, node.height)):
            result.add("warning", "bad-bounds", node.describe())
            continue
        if node.width <= 0 or node.height <= 0:
            result.add("warning", "zero-size", node.describe())
            continue
        left, top = node.x - root.x, node.y - root.y
        right, bottom = left + node.width, top + node.height
        overflow = max(-left, -top, right - root.width, bottom - root.height)
        if overflow <= TOLERANCE:
            continue
        # Content of a scroll area may lie outside the window and still be reached by scrolling.
        if any(ancestor.role == SCROLL_AREA for ancestor in node.ancestors()):
            result.scrolled_out += 1
        elif right <= 0 or bottom <= 0 or left >= root.width or top >= root.height:
            result.add("warning", "offscreen", node.describe())
        else:
            result.add("warning", "cut-off", f"{node.describe()} passes the window edge by {overflow:g} px")


# --- app-state.json and launch.log ----------------------------------------------------------------------------------

FAILURE = re.compile(r"\b(failed|failure|error|exception|could not|cannot|unable to|uncaught|panic|"
                     r"segmentation fault|sigsegv|abort(ed)?)\b", re.IGNORECASE)
# Graphics drivers and GTK's AT-SPI bridge complain on a virtual display without a desktop accessibility bus.
DRIVER_NOISE = re.compile(
    r"^\s*(mesa|libegl|libgl|glx|dri\d?|vulkan|x connection)\b|"
    r"\bdbind-WARNING\b.*Couldn't connect to accessibility bus",
    re.IGNORECASE,
)


def reported_errors(value, path=""):
    """Every non-empty `error` or `...Error` field in the state."""
    if isinstance(value, dict):
        for key, child in value.items():
            where = f"{path}.{key}" if path else key
            if (key == "error" or key.endswith("Error")) and child and not isinstance(child, (dict, list)):
                yield f"{where}: {child}"
            else:
                yield from reported_errors(child, where)
    elif isinstance(value, list):
        for index, child in enumerate(value):
            yield from reported_errors(child, f"{path}[{index}]")


def audit_state(result, text):
    try:
        state = json.loads(text)
    except ValueError as error:
        result.add("error", "state-format", f"app-state.json: {error}")
        return
    if not isinstance(state, dict):
        result.add("error", "state-format", "app-state.json is not an object")
        return
    for error in reported_errors(state):
        result.add("error", "app-error", error)
    for line in state.get("recentLog") or []:
        if FAILURE.search(str(line)):
            result.add("error", "app-log", str(line))
    shot = result.shot
    if shot.story:
        selected = (state.get("lab") or {}).get("selectedStory")
        if selected != shot.story:
            result.add("error", "wrong-screen", f"Component Lab shows {selected!r}, not {shot.story!r}")
    elif shot.needs_objects and not (state.get("scene") or {}).get("objects"):
        result.add("error", "empty-scene", "The scene has no objects; its content did not load")


def audit_log(result, text):
    lines = [line.strip() for line in text.splitlines()
             if FAILURE.search(line) and not DRIVER_NOISE.search(line)]
    for line in dict.fromkeys(lines[:20]):
        result.add("error", "launch-log", line[:300])


def png_size(path):
    with path.open("rb") as image:
        header = image.read(24)
    if len(header) < 24 or header[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return struct.unpack(">II", header[16:24])


def audit(result):
    directory, shot = OUTPUT / result.shot.name, result.shot
    missing = [name for name in CAPTURED if not (directory / name).is_file()]
    if missing:
        result.add("error", "missing-capture", ", ".join(missing))
    if "frame.png" not in missing:
        size = png_size(directory / "frame.png")
        if size is None:
            result.add("error", "bad-image", "frame.png is not a PNG")
        elif size != (shot.width, shot.height):
            result.add("warning", "image-size",
                       f"frame.png is {size[0]}x{size[1]}, shot asked for {shot.width}x{shot.height}")
    for name, check in (("ui-tree.txt", audit_tree), ("app-state.json", audit_state), ("launch.log", audit_log)):
        if (directory / name).is_file():
            check(result, (directory / name).read_text(encoding="utf-8", errors="replace"))


# --- capture --------------------------------------------------------------------------------------------------------

def stop_group(process):
    """Ends xvfb-run with the display and editor it started; they share the process group made for them."""
    for number in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(process.pid, number)
        except ProcessLookupError:
            return
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            continue


def skip_optional(shot, missing):
    result = Result(shot)
    result.add("note", "optional-asset-missing",
               f"skipped: optional external asset(s) not installed ({', '.join(missing)})")
    return result


def capture(shot, launcher, frames, timeout):
    result = Result(shot)
    directory = OUTPUT / shot.name
    directory.mkdir(parents=True, exist_ok=True)
    for name in WRITTEN:
        (directory / name).unlink(missing_ok=True)
    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix=f"materia-storyboard-{shot.name}-") as workspace:
        command = ["xvfb-run", "-a", "-s", f"-screen 0 {shot.width}x{shot.height}x24", str(launcher),
                   *shot.app_arguments(), f"--capture-dir={directory}", f"--frames={frames}"]
        # Settings and recent files are kept beside the workspace, so the whole profile is fresh.
        # Keep GTK's ATK/AT-SPI bridge enabled (no NO_AT_BRIDGE=1); the headless missing-bus notice is filtered in
        # DRIVER_NOISE instead of spawning xdg-desktop-portal via dbus-run-session.
        environment = dict(os.environ, REFERENCE_EDITOR_WORKSPACE=str(Path(workspace) / "workspace.json"))
        with (directory / "launch.log").open("w") as log:
            process = subprocess.Popen(command, cwd=ROOT, env=environment, stdin=subprocess.DEVNULL, stdout=log,
                                       stderr=subprocess.STDOUT, start_new_session=True)
            try:
                code = process.wait(timeout=timeout)
                if code != 0:
                    result.add("error", "exit-code", f"The editor exited with {code}; see launch.log")
            except subprocess.TimeoutExpired:
                result.add("error", "timeout", f"No finished capture after {timeout:g} s; see launch.log")
            finally:
                # Also after a clean exit: nothing of this shot may outlive it.
                stop_group(process)
    result.seconds = time.monotonic() - started
    return result


# --- contact sheet and report ---------------------------------------------------------------------------------------

def contact_sheet(results):
    """Writes contact-sheet.png and returns None, or returns why there is none."""
    path = OUTPUT / "contact-sheet.png"
    path.unlink(missing_ok=True)
    try:
        from PIL import Image, ImageDraw, ImageFont
    except ImportError:
        return "Pillow is not installed"
    cell, caption, gap, columns = (720, 450), 30, 16, min(2, len(results))
    rows = math.ceil(len(results) / columns)
    sheet = Image.new("RGB", (gap + columns * (cell[0] + gap), gap + rows * (cell[1] + caption + gap)), "#202226")
    draw = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.load_default(size=16)
    except TypeError:  # Pillow before 10.1 has one fixed size.
        font = ImageFont.load_default()
    for index, result in enumerate(results):
        left = gap + index % columns * (cell[0] + gap)
        top = gap + index // columns * (cell[1] + caption + gap)
        shot = result.shot
        draw.text((left, top + 4), f"{shot.name}  {shot.width}x{shot.height}  "
                  f"{result.count('error')} errors, {result.count('warning')} warnings", fill="#f0f0f0", font=font)
        top += caption
        try:
            with Image.open(OUTPUT / shot.name / "frame.png") as image:
                frame = image.convert("RGB")
        except (OSError, SyntaxError):
            draw.rectangle((left, top, left + cell[0] - 1, top + cell[1] - 1), outline="#c05050")
            draw.text((left + 16, top + 16), "no frame", fill="#e07070", font=font)
            continue
        frame.thumbnail(cell)
        sheet.paste(frame, (left + (cell[0] - frame.width) // 2, top))
    sheet.save(path)
    return None


def code_span(text):
    return "`" + text.replace("`", "'").replace("\n", " ") + "`"


def write_report(results, no_sheet):
    lines = ["# Usability storyboard", ""]
    lines += [f"No contact sheet: {no_sheet}." if no_sheet else "![Contact sheet](contact-sheet.png)", "",
              "| Shot | Size | Controls | Errors | Warnings | Notes | Seconds |",
              "| --- | --- | ---: | ---: | ---: | ---: | ---: |"]
    for result in results:
        shot = result.shot
        seconds = "-" if result.seconds is None else f"{result.seconds:.1f}"
        lines.append(f"| [{shot.name}](#{shot.name}) | {shot.width}x{shot.height} | {result.controls} "
                     f"| {result.count('error')} | {result.count('warning')} | {result.count('note')} | {seconds} |")
    lines += ["", "Controls are the visible nodes that take focus or have an operable role. Bounds are checked "
              "against the window only: `ui-tree.txt` has no clip rectangles, so a control cut off by its own "
              "panel is not found."]
    for result in results:
        name = result.shot.name
        lines += ["", f"## {name}", "", "Arguments: " + code_span(" ".join(result.shot.app_arguments())), ""]
        files = [file for file in CAPTURED + ("launch.log",) if (OUTPUT / name / file).is_file()]
        lines.append("Files: " + (", ".join(f"[{file}]({name}/{file})" for file in files) or "none"))
        if result.scrolled_out:
            lines += ["", f"{result.scrolled_out} controls pass the window edge inside scroll areas (not flagged)."]
        lines.append("")
        if not result.findings:
            lines.append("No findings.")
        order = ("error", "warning", "note")
        for finding in sorted(result.findings, key=lambda finding: (order.index(finding.severity), finding.code)):
            lines.append(f"- **{finding.severity}** {finding.code}: {code_span(finding.detail)}")
    (OUTPUT / "report.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def positive(kind):
    def parse(text):
        value = kind(text)
        if not 0 < value < float("inf"):
            raise argparse.ArgumentTypeError("must be a positive number")
        return value
    return parse


def selected_shots(values, include_all=False):
    names = [name.strip() for value in values or [] for name in value.split(",") if name.strip()]
    known = {shot.name for shot in ALL_SHOTS}
    unknown = [name for name in names if name not in known]
    if unknown:
        raise ValueError(f"unknown shot {', '.join(unknown)}; choose from {', '.join(shot.name for shot in ALL_SHOTS)}")
    if values and not names:
        raise ValueError("--only names no shot")
    if names:
        return [shot for shot in ALL_SHOTS if shot.name in names]
    return list(ALL_SHOTS if include_all else SHOTS)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="shots:\n" + "\n".join(f"  {shot.name:<24} {' '.join(shot.app_arguments())}" for shot in ALL_SHOTS)
        + "\n\nexit status: 0 captured, 1 a shot has errors (with --strict, also warnings), 2 could not start")
    parser.add_argument("--only", action="append", metavar="NAME[,NAME]", help="capture only these shots; repeatable")
    parser.add_argument("--all", action="store_true", help="include extended visual-review scenarios across all domains")
    parser.add_argument("--bin", type=Path, metavar="PATH", help="editor to run instead of app/run-built.sh")
    parser.add_argument("--frames", type=positive(int), default=12, help="frames before a capture (default: 12)")
    parser.add_argument("--timeout", type=positive(float), default=120, help="seconds allowed per shot (default: 120)")
    parser.add_argument("--jobs", type=positive(int), default=2, help="shots captured at once (default: 2)")
    parser.add_argument("--audit-only", action="store_true", help="audit the captures already there; run nothing")
    parser.add_argument("--strict", action="store_true", help="also exit 1 when there are warnings")
    parser.add_argument("--skip-missing-optional", action="store_true",
                        help="skip shots whose optional external supplier assets are not installed")
    options = parser.parse_args()
    try:
        shots = selected_shots(options.only, options.all)
    except ValueError as error:
        parser.error(str(error))

    if options.audit_only:
        results = [Result(shot) for shot in shots]
        OUTPUT.mkdir(parents=True, exist_ok=True)
    else:
        launcher = options.bin.resolve() if options.bin else LAUNCHER
        if shutil.which("xvfb-run") is None:
            parser.error("xvfb-run is required")
        if not launcher.is_file() or not os.access(launcher, os.X_OK):
            parser.error(f"not an executable file: {launcher}")
        if options.bin is None and not os.access(BUILT_APP, os.X_OK):
            parser.error("the editor is not built; run ./haxeon/scripts/haxeon build --project app, or pass --bin")
        runnable = []
        skipped_by_name = {}
        for shot in shots:
            missing = shot.missing_optional_assets()
            if missing and options.skip_missing_optional:
                skipped_by_name[shot.name] = skip_optional(shot, missing)
            else:
                if shot.document and not shot.document.is_file():
                    parser.error(f"{shot.name}: no such document: {shot.document}")
                runnable.append(shot)
        captured_by_name = {}
        if runnable:
            with ThreadPoolExecutor(max_workers=options.jobs) as pool:
                for res in pool.map(lambda shot: capture(shot, launcher, options.frames, options.timeout), runnable):
                    captured_by_name[res.shot.name] = res
        results = [skipped_by_name[s.name] if s.name in skipped_by_name else captured_by_name[s.name] for s in shots]

    for result in results:
        if any(f.code == "optional-asset-missing" for f in result.findings):
            print(f"{result.shot.name}: skipped (missing optional asset: {', '.join(result.shot.missing_optional_assets())})")
            continue
        audit(result)
        print(f"{result.shot.name}: {result.count('error')} errors, {result.count('warning')} warnings, "
              f"{result.controls} controls")
    no_sheet = contact_sheet(results)
    if no_sheet:
        print(f"Contact sheet skipped: {no_sheet}")
    write_report(results, no_sheet)
    print(f"Report: {OUTPUT / 'report.md'}")
    failing = ("error", "warning") if options.strict else ("error",)
    return int(any(result.count(severity) for result in results for severity in failing))


if __name__ == "__main__":
    sys.exit(main())
