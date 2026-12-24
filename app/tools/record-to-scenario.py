#!/usr/bin/env python3
"""Turn a recorded editor session (`materia --record[=PATH]`) into a readable timeline or a usability journey.

  record-to-scenario.py --summary SESSION.jsonl
  record-to-scenario.py --emit-haxe SESSION.jsonl --name renameAPart > journey.hx

--summary prints what the user did and where they seem to have struggled. --emit-haxe prints a method for
app/tests/usability/src/usability/UsabilitySuite.hx that repeats the session with UiDriver; whatever the recording does
not identify (which control a click hit, what was drawn on a canvas) is left as a REVIEW comment.

A recording holds one JSON object a line, each with `kind` and `at` (Unix seconds):

  start    width, height, metadata {arguments, cwd}
  event    a native event as text, such as "Key(7,90,44,1,2)" or "PointerButton(7,0,1,0,12.5,30)"
  action   what the editor did: `action` is command, selection, property.edit, drag.commit or drag.cancel, with `data`
  failure  stage, message, stack, appState
  stop     exitCode

The window writes the first, second and last two through its own file position while the editor appends `action` lines,
so later events can overwrite actions. Lines are therefore read leniently, ordered by `at`, and losses are reported.
"""

import argparse
from collections import Counter
from dataclasses import dataclass, field
import json
import math
from pathlib import Path
import re
import signal
import sys

SUITE = Path(__file__).resolve().parents[1] / "tests/usability/src/usability/UsabilitySuite.hx"

SHIFT, CONTROL, ALT, SUPER = 1, 2, 4, 8
MODIFIERS = ((CONTROL, "Control", "Ctrl"), (SHIFT, "Shift", "Shift"), (ALT, "Alt", "Alt"), (SUPER, "Super", "Super"))
RELEASE, PRESS, REPEAT = 0, 1, 2

# NativeKit key codes and the UiKey names they have in Haxe.
KEYS = {
    32: "Space", 39: "Apostrophe", 44: "Comma", 45: "Minus", 46: "Period", 47: "Slash", 59: "Semicolon", 61: "Equal",
    91: "LeftBracket", 92: "Backslash", 93: "RightBracket", 96: "GraveAccent",
    **dict(enumerate(("Escape", "Enter", "Tab", "Backspace", "Insert", "Delete", "Right", "Left", "Down", "Up",
                      "PageUp", "PageDown", "Home", "End"), 256)),
    **dict(enumerate(("CapsLock", "ScrollLock", "NumLock", "PrintScreen", "Pause"), 280)),
    335: "KpEnter", 348: "Menu",
    **{48 + digit: f"Value{digit}" for digit in range(10)},
    **{code: chr(code) for code in range(65, 91)},
    **{289 + number: f"F{number}" for number in range(1, 26)},
}
MODIFIER_KEYS = set(range(340, 348)) | {280, 281, 282}
KEYPAD = range(320, 337)
Z, K, A, ESCAPE, BACKSPACE = 90, 75, 65, 256, 259
# Keys that only edit or leave a text field, so an Inspector edit that follows covers them.
FIELD_KEYS = {BACKSPACE, 258, 261, 262, 263, 268, 269}

BUTTON, MENU_ITEM = "AccessibilityRole.Button", "AccessibilityRole.MenuItem"
TEXT_FIELD, CHECKBOX = "AccessibilityRole.TextField", "AccessibilityRole.Checkbox"

# Where a command that was run with the pointer has a visible control, and that control's name.
TOOLBAR = {"editor.new": "New", "editor.open": "Open", "editor.save": "Save", "editor.undo": "Undo",
           "editor.redo": "Redo", "scene.delete": "Delete"}
# Buttons named by their command when the toolbar is too narrow for labels.
RESPONSIVE = {"editor.mode.design": ("Design", "Design mode"), "editor.mode.simulate": ("Simulate", "Simulate mode"),
              "sim.preview": ("Preview", "Simulation: Preview selected fidelity"),
              "sim.step": ("Step", "Simulation: Step"), "sim.reset": ("Reset", "Simulation: Reset"),
              "sim.stop": ("Stop", "Simulation: Stop and return to Design")}
ADD_MENU = {"scene.create": "Rectangle", "scene.create-part": "Empty part", "scene.create-plate": "Mounting plate",
            "scene.create-bracket": "L bracket", "scene.create-stock-simulation": "Stock simulation",
            "scene.create-worker": "Worker", "scene.import-step": "Import STEP part…",
            "extrusion.browse": "Extrusion library…"}
MORE_MENU = {"editor.save-as": "Save As", "scene.export-step": "Export STEP", "scene.frame-selected": "Frame selected",
             "scene.fit-all": "Fit all", "scene.reset-perspective": "Reset perspective view",
             "scene.toggle-grid": "Toggle grid", "scene.toggle-simulation-overlays": "Viewport overlays",
             "editor.toggle-dark-theme": "Toggle dark theme", "start.show": "Show Start page",
             "editor.command-palette": "Open command palette", "editor.settings": "Editor Settings...",
             "workspace.show.hierarchy": "Hierarchy", "workspace.show.inspector": "Inspector",
             "workspace.show.sensors": "Sensors", "workspace.show.console": "Console"}
INSPECTOR = {"scene.create-sketch": "Create sketch", "scene.create-face-sketch": "Sketch on face",
             "scene.create-extrusion": "Extrude", "scene.create-sheet-base": "Create sheet base",
             "scene.create-sheet-flange": "Create edge flange", "scene.create-pocket": "Pocket",
             "scene.create-vertical-fillet": "Fillet vertical edges", "scene.edit-sketch": "Edit sketch",
             "scene.apply-sketch": "Apply sketch", "scene.add-sketch-rectangle": "Add rectangle",
             "scene.clear-sketch-draft": "Clear sketch", "scene.roll-forward": "Roll forward",
             "scene.roll-back-to-feature": "Roll back to here"}
FILE_DIALOGS = {"editor.open", "editor.save", "editor.save-as", "scene.import-step", "scene.export-step"}
# The row a first new object gets. Later ones of a kind are named by the editor.
CREATED_ROWS = {"scene.create": "Rectangle", "scene.create-plate": "Mounting plate", "scene.create-part": "Part"}
# Inspector fields whose accessible name is known; recordings leave out the unit it ends in.
FIELDS = {"Position X": "Position X (m)", "Position Y": "Position Y (m)", "Name": "Name"}

UNDO = {"editor.undo", "sketch.undo"}
CANCEL = {"scene.cancel-sketch", "scene.cancel-drag", "sketch.escape", "printer.cancel"}

EFFECT_SECONDS = 2.0  # An action this soon after an input is taken as its result.
UNDO_GAP, UNDO_COUNT = 3.0, 3
CANCEL_WINDOW, CANCEL_COUNT = 15.0, 2
RAGE_WINDOW, RAGE_RADIUS, RAGE_COUNT = 2.0, 12.0, 3
DRAG_DISTANCE = 4.0


# Reading

@dataclass
class Record:
    kind: str
    at: float
    body: dict


@dataclass
class Recording:
    records: list
    damaged: list  # Line numbers that hold no whole record.
    unknown: Counter


def salvage(line, decoder):
    """The whole records inside a line of which another write overwrote part."""
    found, start = [], line.find('{"kind"')
    while start >= 0:
        try:
            value, end = decoder.raw_decode(line, start)
            found.append(value)
        except ValueError:
            end = start + 1
        start = line.find('{"kind"', end)
    return found


def read(path):
    decoder, records, damaged, unknown = json.JSONDecoder(), [], [], Counter()
    with open(path, encoding="utf-8", errors="replace") as source:
        for number, line in enumerate(source, 1):
            line = line.strip("\0 \t\r\n")
            if not line:
                continue
            try:
                values = [json.loads(line)]
            except ValueError:
                values = salvage(line, decoder)
                damaged.append(number)
            for value in values:
                at = value.get("at") if isinstance(value, dict) else None
                if isinstance(at, bool) or not isinstance(at, (int, float)) or not math.isfinite(at):
                    damaged.append(number)
                    continue
                kind = value.get("kind")
                if kind not in ("start", "event", "action", "failure", "stop"):
                    unknown[f"record {kind}"] += 1
                    continue
                records.append(Record(kind, at, value))
    records.sort(key=lambda record: record.at)  # Stable: records of the same moment keep their order.
    return Recording(records, sorted(set(damaged)), unknown)


def native_event(text):
    """The name and arguments of a native event; the arguments are numbers when all of them are, else one string."""
    match = re.fullmatch(r"(\w+)(?:\((.*)\))?", str(text), re.S)
    if match is None:
        return str(text), []
    name, inside = match.groups()
    if not inside:
        return name, []
    try:
        return name, [float(part) for part in inside.split(",")]
    except ValueError:
        return name, [inside]


def variant(text):
    """`Float(2.5)` as ("Float", "2.5") and `Executed` as ("Executed", ""). The text inside is not quoted."""
    match = re.fullmatch(r"(\w+)(?:\((.*)\))?", str(text), re.S)
    return (match.group(1), match.group(2) or "") if match else (str(text), "")


# Grouping: one input, and what the editor did because of it

@dataclass
class Step:
    kind: str  # click, drag, key, text, scroll, resize, native, action, failure, stop
    start: float
    end: float
    x: float = 0.0
    y: float = 0.0
    to_x: float = 0.0
    to_y: float = 0.0
    button: int = 0
    held: bool = False
    code: int = 0
    modifiers: int = 0
    count: int = 1
    text: str = ""
    moves: int = 0  # Pointer moves since the step before.
    effects: list = field(default_factory=list)  # (action, data, at)

    def commands(self):
        return [data for action, data, _ in self.effects if action == "command"]


def printable(step):
    return step.kind == "key" and 32 <= step.code < 127 and not step.modifiers & (CONTROL | ALT | SUPER)


class Grouper:
    """Joins records into steps."""

    def __init__(self, recording):
        self.steps, self.unknown, self.moves = [], recording.unknown, 0
        self.actions = self.events = 0
        self.last_key = None  # The key step that typed the last character of the last text step.
        for record in recording.records:
            if record.kind == "event":
                self.events += 1
                self.event(record.at, *native_event(record.body.get("event", "")))
            elif record.kind == "action":
                self.actions += 1
                self.action(record.at, str(record.body.get("action")), record.body.get("data"))
            elif record.kind == "failure":
                self.add(Step("failure", record.at, record.at,
                              text=f"{record.body.get('stage')}: {record.body.get('message')}"))
            elif record.kind == "stop":
                code = record.body.get("exitCode")
                self.add(Step("stop", record.at, record.at, code=code if isinstance(code, int) else -1))

    def add(self, step):
        step.moves, self.moves = self.moves, 0
        self.steps.append(step)
        return step

    def last(self, *kinds):
        step = self.steps[-1] if self.steps else None
        return step if step is not None and step.kind in kinds else None

    def event(self, at, name, args):
        handler = {"PointerMove": (3, self.moved), "PointerButton": (6, self.pressed), "Key": (5, self.key),
                   "TextInput": (2, self.typed), "PointerScroll": (4, self.scrolled),
                   "WindowResize": (3, self.resized)}.get(name)
        if handler is not None:
            count, handle = handler
            if len(args) == count and all(isinstance(arg, float) and math.isfinite(arg) for arg in args):
                handle(at, *args[1:])  # The first is the window.
            else:
                self.unknown[f"unreadable {name} event"] += 1
        elif name in ("Touch", "TextEdit", "AccessibilityAction", "DropText", "DropFiles", "ResourceDrop",
                      "WindowClose"):
            step = self.last("native")
            if step is not None and step.text == name and at - step.end < 1.0:
                step.end, step.count = at, step.count + 1
            else:
                self.add(Step("native", at, at, text=name))
        # Everything else reports the window, surface or device state, not something the user meant.

    def moved(self, _at, _x, _y):
        self.moves += 1

    def pressed(self, at, button, action, modifiers, x, y):
        if action == PRESS:
            self.add(Step("click", at, at, x, y, x, y, int(button), True, modifiers=int(modifiers)))
            return
        for step in reversed(self.steps):
            if step.held and step.button == int(button):
                step.held, step.end, step.to_x, step.to_y = False, at, x, y
                if math.hypot(x - step.x, y - step.y) > DRAG_DISTANCE:
                    step.kind = "drag"
                return

    def key(self, at, code, _scancode, action, modifiers):
        code, modifiers = int(code), int(modifiers) & (SHIFT | CONTROL | ALT | SUPER)
        if action == RELEASE or code in MODIFIER_KEYS:
            return
        text = self.last("text")
        if code == BACKSPACE and not modifiers and text is not None and text.text and not text.effects:
            text.text, text.end, self.last_key = text.text[:-1], at, None
            return
        step = self.last("key")
        if step is not None and step.code == code and step.modifiers == modifiers and action == REPEAT:
            step.count, step.end = step.count + 1, at
            return
        self.add(Step("key", at, at, code=code, modifiers=modifiers))

    def typed(self, at, codepoint):
        codepoint = int(codepoint)
        if codepoint < 32 or codepoint == 127 or codepoint > 0x10FFFF or 0xD800 <= codepoint < 0xE000:
            return
        key = self.last("key")
        if key is not None and at - key.end < 0.25 and (printable(key) or key.code in KEYPAD):
            if key.effects:
                return  # The key ran a shortcut; its character went nowhere.
            if key.count > 1:  # A repeat of a key whose first character was already taken as text.
                key.count -= 1
            self.steps.pop()
            self.moves += key.moves
        else:
            key = None
        text = self.last("text")
        if text is None or text.effects:
            text = self.add(Step("text", key.start if key else at, at))
        text.text, text.end, self.last_key = text.text + chr(codepoint), at, key

    def scrolled(self, at, x, y, _device):
        step = self.last("scroll")
        if step is None or at - step.end > 1.0:
            step = self.add(Step("scroll", at, at, count=0))
        step.end, step.count, step.to_x, step.to_y = at, step.count + 1, step.to_x + x, step.to_y + y

    def resized(self, at, width, height):
        step = self.last("resize")
        if step is None or at - step.end > 2.0:
            step = self.add(Step("resize", at, at))
        step.end, step.to_x, step.to_y = at, width, height

    def action(self, at, action, data):
        if action not in ("command", "selection", "property.edit", "drag.commit", "drag.cancel"):
            self.unknown[f"action {action}"] += 1
        data = data if isinstance(data, dict) else {}
        cause = self.cause(at)
        if cause is not None and cause.kind == "text" and action == "command" and self.last_key is not None:
            # A letter that ran a command was a shortcut, not text.
            key, self.last_key = self.last_key, None
            cause.text = cause.text[:-1]
            if not cause.text:
                self.steps.pop()
                key.moves = cause.moves
            self.steps.append(key)
            cause = key
        if cause is None:
            cause = self.add(Step("action", at, at))
        cause.end = max(cause.end, at)
        # A slider or a drag in a number field edits continuously; only where it ends matters.
        if action == "property.edit" and cause.effects:
            before = cause.effects[-1]
            if before[0] == action and before[1].get("id") == data.get("id") \
                    and before[1].get("result") == data.get("result"):
                cause.effects.pop()
        cause.effects.append((action, data, at))

    def cause(self, at):
        """The input that `at` follows closely enough to have come from it."""
        step = self.steps[-1] if self.steps else None
        if step is None:
            return None
        if step.held:
            return step
        if step.kind in ("click", "drag", "key", "text"):
            return step if at - step.end <= EFFECT_SECONDS else None
        # Without its input, a selection right after a command is still that command's.
        if step.kind == "action" and step.commands() and at - step.end <= 0.5:
            return step
        return None


# Describing

def one_line(text, limit=160):
    text = "".join(char if char.isprintable() else " " for char in str(text))
    text = re.sub(r"\s+", " ", text).strip()
    return text if len(text) <= limit else text[:limit - 1] + "…"


def key_label(step):
    held = [short for bit, _, short in MODIFIERS if step.modifiers & bit]
    return "+".join(held + [KEYS.get(step.code, f"key {step.code}").removeprefix("Value")])


def number(value):
    return f"{value:.6g}" if isinstance(value, (int, float)) and not isinstance(value, bool) else one_line(value)


def point(values):
    return "(" + ", ".join(number(value) for value in values) + ")" if isinstance(values, list) else "(?)"


def effect_label(action, data):
    if action == "command":
        status, message = variant(data.get("status", ""))
        return f"{data.get('id')}" + ("" if status == "Executed" else f" [{status}{': ' + message if message else ''}]")
    if action == "selection":
        return f"selected {data.get('id') or 'nothing'}"
    if action == "property.edit":
        result, message = variant(data.get("result", ""))
        return f"set {data.get('label')} = {variant(data.get('value', ''))[1]}" \
            + ("" if result == "Applied" else f" [{result}{': ' + message if message else ''}]")
    if action == "drag.commit":
        return f"moved {data.get('id')} {point(data.get('from'))} -> {point(data.get('to'))}"
    if action == "drag.cancel":
        return f"cancelled drag of {data.get('id')} at {point(data.get('preview'))}"
    return f"{action} {json.dumps(data, ensure_ascii=False)}"


def step_label(step):
    times = f" x{step.count}" if step.count > 1 else ""
    button = {0: "", 1: "right-", 2: "middle-"}.get(step.button, f"button {step.button} ")
    return {
        "click": lambda: f"{button}click at {point([step.x, step.y])}",
        "drag": lambda: f"{button}drag {point([step.x, step.y])} -> {point([step.to_x, step.to_y])}",
        "key": lambda: f"key {key_label(step)}{times}",
        "text": lambda: f'typed "{one_line(step.text)}"',
        "scroll": lambda: f"scroll {point([step.to_x, step.to_y])}",
        "resize": lambda: f"window resized to {number(step.to_x)}x{number(step.to_y)}",
        "native": lambda: f"{step.text} event{times}",
        "failure": lambda: f"FAILURE {one_line(step.text)}",
        "stop": lambda: f"stopped with exit code {step.code}",
        "action": lambda: "",
    }[step.kind]()


def problems(step):
    """What went wrong in a step, as (subject, message)."""
    if step.kind == "failure":
        return [("editor", step.text)]
    if step.kind == "stop" and step.code != 0:
        return [("editor", f"stopped with exit code {step.code}")]
    found = []
    for action, data, _ in step.effects:
        if action == "command":
            status, message = variant(data.get("status", ""))
            if status in ("Failed", "Rejected", "Disabled"):
                found.append((str(data.get("id")), f"{status}{': ' + message if message else ''}"))
        elif action == "property.edit":
            result, message = variant(data.get("result", ""))
            if result == "Rejected":
                found.append((f"property {data.get('label')}", f"Rejected: {message}"))
    return found


def is_undo(step):
    commands = [data.get("id") for data in step.commands()]
    if commands:
        return any(command in UNDO for command in commands)
    # Without its command (a text field's own undo, or a lost line) the shortcut still tells.
    return step.kind == "key" and step.code == Z and step.modifiers == CONTROL


def is_cancel(step):
    for action, data, _ in step.effects:
        if action == "drag.cancel" or action == "command" and (
                data.get("id") in CANCEL or variant(data.get("status", ""))[0] == "Cancelled"):
            return True
    return step.kind == "key" and step.code == ESCAPE


# Friction

def runs(steps, accepts, gap):
    """The runs of steps `accepts` takes with nothing else but failed clicks between and at most `gap` s apart."""
    run = []
    for step in steps:
        if accepts(step):
            if run and step.start - run[-1].end > gap:
                yield run
                run = []
            run.append(step)
        elif step.effects and run:
            yield run
            run = []
    if run:
        yield run


def friction(steps, pause):
    """(time, title, detail) of everything that looks like trouble, in time order."""
    found = []
    for step in steps:
        for subject, message in problems(step):
            found.append((step.start, "error", f"{subject}: {one_line(message)}"))

    for run in runs(steps, is_undo, UNDO_GAP):
        count = sum(step.count if step.kind == "key" else 1 for step in run)
        if count >= UNDO_COUNT:
            found.append((run[0].start, "undo burst", f"{count} undos in {run[-1].end - run[0].start:.1f} s"))

    cancels = [step for step in steps if is_cancel(step)]
    index = 0
    while index < len(cancels):
        last = index
        while last + 1 < len(cancels) and cancels[last + 1].start - cancels[last].start <= CANCEL_WINDOW:
            last += 1
        first, final = cancels[index], cancels[last]
        # What was started again after a cancel: a command both before and after one.
        nearby = [(step.start, data.get("id")) for step in steps for data in step.commands()
                  if first.start - CANCEL_WINDOW <= step.start <= final.start + CANCEL_WINDOW
                  and data.get("id") not in CANCEL | UNDO]
        again = sorted({name for at, name in nearby for cancel in cancels[index:last + 1]
                        if at < cancel.start and any(other == name and cancel.start < later <= at + CANCEL_WINDOW * 2
                                                     for later, other in nearby)})
        if last - index + 1 >= CANCEL_COUNT or again:
            detail = f"{last - index + 1} cancel(s) in {final.start - first.start:.1f} s"
            found.append((first.start, "cancel/retry" if again else "repeated cancel",
                          detail + (f", retrying {', '.join(map(str, again))}" if again else "")))
        index = last + 1

    clicks = []
    for step in steps + [None]:
        if step is not None and step.kind == "click" and not step.effects and (not clicks or (
                step.start - clicks[-1].start <= RAGE_WINDOW
                and math.hypot(step.x - clicks[0].x, step.y - clicks[0].y) <= RAGE_RADIUS)):
            clicks.append(step)
            continue
        if len(clicks) >= RAGE_COUNT:
            found.append((clicks[0].start, "clicks without result",
                          f"{len(clicks)} clicks around {point([clicks[0].x, clicks[0].y])} with no recorded action"))
        clicks = [step] if step is not None and step.kind == "click" and not step.effects else []

    for before, after in zip(steps, steps[1:]):
        idle = after.start - before.end
        if idle >= pause and after.kind != "stop":
            how = f"pointer moving ({after.moves} moves), perhaps searching" if after.moves > 5 else "no input"
            found.append((before.end, "long pause", f"{idle:.1f} s, {how}; next: {describe(after)}"))
    return sorted(found, key=lambda item: item[0])


def describe(step):
    effects = "; ".join(one_line(effect_label(action, data)) for action, data, _ in step.effects)
    return " => ".join(part for part in (step_label(step), effects) if part)


def loss_notes(recording, grouper):
    notes = []
    if recording.damaged:
        lines = ", ".join(map(str, recording.damaged[:8])) + (", …" if len(recording.damaged) > 8 else "")
        notes.append(f"line(s) {lines} are damaged: the window's events overwrote editor actions in this file, so "
                     "earlier actions are probably missing and the counts are lower bounds")
    if not grouper.actions:
        notes.append("no editor actions are left, only raw input: the editor records at least its first selection, so the "
                     "window's events overwrote them all")
    if not grouper.events:
        notes.append("no native input was recorded, only editor actions")
    for name, count in sorted(recording.unknown.items()):
        notes.append(f"skipped or not understood: {name} x{count}")
    return notes


def summarize(path, recording, pause):
    grouper = Grouper(recording)
    steps, origin = grouper.steps, recording.records[0].at

    def clock(at):
        return format_clock(at - origin)

    print(f"Session {path}")
    print(f"  {recording.records[-1].at - origin:.1f} s, {grouper.events} native events, {grouper.actions} actions")
    start = next((record.body for record in recording.records if record.kind == "start"), None)
    if start is not None:
        metadata = start.get("metadata")
        arguments = metadata.get("arguments") if isinstance(metadata, dict) else None
        print(f"  window {start.get('width')}x{start.get('height')}"
              + (f", arguments: {one_line(' '.join(map(str, arguments)))}" if arguments else ""))
    if not any(step.kind == "stop" for step in steps):
        print("  no stop record: the editor was killed or crashed, or is still running")
    for note in loss_notes(recording, grouper):
        print(f"  WARNING: {note}")

    signals = friction(steps, pause)
    print(f"\nFriction signals ({len(signals)})")
    for at, title, detail in signals:
        print(f"  {clock(at)}  {title:<22} {detail}")
    if not signals:
        print("  none found")

    commands = Counter(str(data.get("id")) for step in steps for data in step.commands())
    print(f"\nCommands ({sum(commands.values())})")
    for name, count in sorted(commands.items(), key=lambda item: (-item[1], item[0])):
        print(f"  {count:4d}  {name}")

    print("\nTimeline")
    marks = {at for at, title, _ in signals if title != "long pause"}
    index = 0
    while index < len(steps):
        step, text = steps[index], describe(steps[index])
        if index and step.start - steps[index - 1].end >= pause:
            print(f"             ... {step.start - steps[index - 1].end:.1f} s ...")
        last = index
        while last + 1 < len(steps) and describe(steps[last + 1]) == text \
                and steps[last + 1].start - steps[last].end < pause:
            last += 1
        mark = "!" if any(item.start in marks for item in steps[index:last + 1]) else " "
        print(f"{mark} {clock(step.start)}  {text}" + (f"  (x{last - index + 1})" if last > index else ""))
        index = last + 1


def format_clock(seconds):
    tenths = max(0, round(seconds * 10))
    return f"{tenths // 600:3d}:{tenths % 600 // 10:02d}.{tenths % 10}"


# Haxe

def quoted(text):
    """A Haxe string literal; double quotes, so `$` stays as it is."""
    escapes = {"\\": "\\\\", '"': '\\"', "\n": "\\n", "\r": "\\r", "\t": "\\t"}
    return '"' + "".join(escapes.get(char, char if ord(char) >= 32 else f"\\u{{{ord(char):x}}}")
                         for char in str(text)) + '"'


@dataclass
class Item:
    lines: list
    kind: str = ""  # click, text or key while only a guess at what an Inspector edit was made of.


class Emitter:
    def __init__(self, recording, name):
        self.recording, self.name = recording, name
        self.items, self.step_names = [], Counter()
        self.pending = None  # (name, key, index in items) of an audit not yet written.
        self.rows, self.created, self.selected = {}, Counter(), ""
        self.focus = False  # Whether the journey, not only the recorded user, has the keyboard focus set.
        self.running = False
        self.tool = ""
        self.just_created = None  # The command whose new object the next selection names.
        self.reviews = 0
        self.need_field = self.need_palette = False

    def add(self, *lines, kind=""):
        self.items.append(Item(list(lines), kind))

    def review(self, text, kind=""):
        self.reviews += 1
        self.add("// REVIEW: " + one_line(text, 400), kind=kind)

    def note(self, text):
        self.add("// " + one_line(text, 400))

    def audit(self, name, key):
        """Audits after this, or after the last of a run with the same `key`."""
        if self.pending is not None and self.pending[1] != key:
            self.flush()
        self.pending = (name, key, len(self.items))

    def flush(self):
        if self.pending is None:
            return
        name, index = one_line(self.pending[0], 60), self.pending[2]
        self.pending = None
        self.step_names[name] += 1
        count = self.step_names[name]
        # Where the audited action ended, before what has been written since.
        self.items.insert(index, Item([f"step({quoted(name if count == 1 else f'{name} {count}')});"]))

    # Whole journey

    def emit(self):
        grouper = Grouper(self.recording)
        start = next((record.body for record in self.recording.records if record.kind == "start"), {})
        size = (start.get("width"), start.get("height"))
        if all(isinstance(value, int) and value > 0 for value in size) and size != (1600, 1000):
            self.add(f"editor.resize({size[0]}.0, {size[1]}.0);")
            self.audit("recorded window size", "resize")
        metadata = start.get("metadata")
        arguments = metadata.get("arguments") if isinstance(metadata, dict) else None
        arguments = [value for value in map(str, arguments or []) if not value.startswith("--record")]
        if arguments:
            self.review(f"recorded with arguments {' '.join(arguments)}; the journey starts from a new scene")
        for step in grouper.steps:
            self.step(step)
        self.flush()

        actions = [record for record in self.recording.records if record.kind == "action"]
        output = ["// Register in UsabilitySuite.journeys:",
                  f"//   {{name: {quoted(self.name)}, run: suite -> suite.{self.name}()}},", ""]
        output += [f"/** Repeats a recorded session of {len(actions)} actions. TODO: say what the user is after. */",
                   f"function {self.name}():Void {{", "  var editor = launch();"]
        for note in loss_notes(self.recording, grouper):
            output.append(f"  // WARNING: {one_line(note, 400)}")
        output += [f"  {line}" for item in self.items for line in item.lines]
        output += ["  // TODO: check(...) what the user should see at the end.", "}"]
        if self.need_field:
            output += ["", *FIELD_HELPER]
        print("\n".join("  " + line if line else line for line in output))
        summary = f"{self.reviews} REVIEW comment(s)"
        if self.need_palette:
            summary += "; uses the suite's runFromPalette"
        print(f"{self.name}: {len(self.items)} statements, {summary}", file=sys.stderr)

    def step(self, step):
        if step.kind in ("failure", "stop", "native", "scroll", "resize") or not step.effects:
            self.without_effect(step)
            return
        edits = [data for action, data, _ in step.effects if action == "property.edit"]
        commands = step.commands()
        drags = [(action, data) for action, data, _ in step.effects if action.startswith("drag.")]
        selections = [data for action, data, _ in step.effects if action == "selection"]
        others = [(action, data) for action, data, _ in step.effects
                  if action not in ("command", "property.edit", "selection") and not action.startswith("drag.")]

        # Leaving a field commits it before the click or key that left it does anything else.
        for data in edits:
            self.edit(data)
        if commands:
            self.command(step, commands)
        # The selection an object is dragged by comes before its move, the one a command makes after the command.
        for data in selections:
            self.selection(step, data, alone=not commands)
        for action, data in drags:
            self.drag(action, data)
        for action, data in others:
            self.review(f"unknown action {effect_label(action, data)}")
        if step.kind == "text" and not edits:
            self.typed(step.text)

    # Input the editor recorded no action for

    def without_effect(self, step):
        if step.kind == "resize":
            self.add(f"editor.resize({number(step.to_x)}, {number(step.to_y)});")
            self.audit("window resized", "resize")
        elif step.kind == "failure":
            self.flush()
            self.review(f"the editor failed here: {step.text}")
        elif step.kind == "stop":
            if step.code != 0:
                self.review(f"the editor stopped with exit code {step.code}")
        elif step.kind == "text":
            self.typed(step.text)
        elif step.kind == "key":
            self.key(step)
        elif step.kind == "native":
            self.review(f"{step.text} event x{step.count} has no UiDriver call")
        elif step.kind == "scroll":
            self.review(f"{step_label(step)}; use editor.reveal(\"<control>\") or "
                        "editor.scroll(\"<control>\", deltaY) if the journey needs it")
        else:
            self.pointer(step)

    def pointer(self, step):
        where = f" with the {self.tool} sketch tool" if self.tool else ""
        if step.kind == "drag":
            self.review(f"raw {step_label(step)}{where}; UiDriver has no drag")
        elif self.tool:
            self.review(f"raw {step_label(step)}{where}; draw through controls or the sketch commands instead")
        else:
            call = {0: 'editor.click("<control>")', 1: 'editor.rightClick("<control>")'}.get(step.button)
            self.review(f"raw {step_label(step)}, control not recorded; " + (call or "UiDriver has no such button"),
                        kind="click")
        self.focus = False

    def typed(self, text):
        if not text:
            return
        if self.focus:
            self.add(f"editor.typeText({quoted(text)});", kind="text")
        else:
            self.review(f'typed into a control that is not recorded; editor.replaceText("<field>", {quoted(text)})',
                        kind="text")

    def key(self, step, ran=""):
        """Presses the key, unless it would go to a control the journey has not focused."""
        kind = "" if ran else "key" if step.code in FIELD_KEYS or step.code == A and step.modifiers == CONTROL else ""
        name = KEYS.get(step.code)
        if name is None:
            self.review(f"{step_label(step)} has no name here", kind=kind)
            return
        anywhere = ran or step.modifiers & (CONTROL | ALT | SUPER) or step.code == ESCAPE or 290 <= step.code <= 314
        if not anywhere and not self.focus:
            self.review(f"{step_label(step)} went to a control that is not recorded", kind=kind)
            return
        held = " | ".join(f"UiModifier.{full}" for bit, full, _ in MODIFIERS if step.modifiers & bit)
        call = f"editor.pressKey(UiKey.{name}{', ' + held if held else ''});"
        if step.count > 1:
            call = f"for (_ in 0...{step.count}) {call}"
        self.add(call + (f" // {one_line(ran)}" if ran else ""), kind=kind)
        if step.code == K and step.modifiers == CONTROL:
            self.focus = True

    # What the editor did

    def command(self, step, commands):
        names = [str(data.get("id")) for data in commands]
        first = commands[0]
        status, message = variant(first.get("status", ""))
        if status in ("Disabled", "NotHandled"):
            self.review(f"{describe(step)}: the command did not run ({status})")
            return
        if step.kind == "key":
            repeated = Step("key", step.start, step.end, code=step.code, modifiers=step.modifiers,
                            count=max(step.count, 1))
            self.key(repeated, ", ".join(dict.fromkeys(names)))
        else:
            if step.kind == "click" and self.items and self.items[-1].kind == "click" \
                    and (names[0] in ADD_MENU or names[0] in MORE_MENU):
                self.items.pop()  # The click that opened the menu, which the route below opens itself.
                self.reviews -= 1
            self.route(names[0])
            if len(set(names)) > 1:
                self.note(f"the same input also ran {', '.join(names[1:])}")
        self.after(names[0], status == "Executed")
        if status != "Executed":
            self.review(f"{names[0]} answered {status}{': ' + message if message else ''}; check what the user is told")
        if names[0] in FILE_DIALOGS:
            self.review(f"{names[0]} may open a file dialog, which the journey has to answer")
        self.audit(names[0].split(".", 1)[-1].replace("-", " ").replace(".", " "), names[0])

    def route(self, command):
        """Runs a command the way the pointer does: through its button or menu when that is known."""
        if command in TOOLBAR:
            self.add(f"editor.click({quoted(TOOLBAR[command])}, {BUTTON});")
        elif command in RESPONSIVE or command == "sim.toggle":
            word = "Pause" if self.running else "Play"
            names = RESPONSIVE.get(command, (word, f"Simulation: {word}"))
            self.add(f"editor.click(named(editor, [{', '.join(map(quoted, names))}], \"\"), {BUTTON});")
        elif command in ADD_MENU:
            self.add(f"editor.click(\"Add\", {BUTTON});", f"editor.click({quoted(ADD_MENU[command])}, {MENU_ITEM});")
        elif command in MORE_MENU:
            self.add("editor.click(\"More editor actions\");",
                     f"editor.clickNode(editor.reveal({quoted(MORE_MENU[command])}, {MENU_ITEM}));")
        elif command in INSPECTOR:
            self.add(f"editor.clickNode(editor.reveal({quoted(INSPECTOR[command])}, {BUTTON}));")
        else:
            self.need_palette = True
            self.reviews += 1
            self.add("// REVIEW: the control that ran this is not known here, so the command palette runs it.",
                     f"runFromPalette(editor, {quoted(command)});")

    def after(self, command, executed):
        """Keeps track of what later input depends on."""
        self.focus = command == "editor.command-palette"
        if not executed:
            return
        if command.startswith("sketch.tool."):
            tool = command.removeprefix("sketch.tool.")
            self.tool = "" if tool == "select" else tool
        elif command in ("scene.apply-sketch", "scene.cancel-sketch"):
            self.tool = ""
        if command in ("sim.toggle", "sim.play", "sim.pause"):
            self.running = command == "sim.play" or command == "sim.toggle" and not self.running
            if self.running:
                self.add('editor.waitFor("the simulation to run", _ -> editor.shows("Running ·"));')
        elif command == "sim.stop":
            self.running = False
            self.add('editor.waitFor("the return to Design", _ -> editor.shows("Design ·"));')
        elif command == "sim.reset":
            self.running = False
        if command in ADD_MENU:
            self.created[command] += 1
            self.just_created = command

    def selection(self, step, data, alone):
        key = str(data.get("id") or "")
        self.selected = key
        created, self.just_created = self.just_created, None
        if not alone:
            if created is not None and key not in self.rows and created in CREATED_ROWS \
                    and self.created[created] == 1:
                self.rows[key] = CREATED_ROWS[created]
            return
        if step.kind == "text":
            self.note(f"typing selected {key or 'nothing'}")
            return
        if step.kind == "key":
            self.key(step, f"selected {key or 'nothing'}")
            return
        if key in ("", "scene"):
            self.review(f"{step_label(step) or 'something'} cleared the selection; UiDriver cannot click an empty spot")
            return
        label = self.rows.get(key)
        if label is None:
            self.review(f'"{key}" is an ID; put the name its hierarchy row shows')
        if step.kind == "click":
            self.note(f"recorded as a {step_label(step)}, in the hierarchy or the 3D view")
        call = "rightClickNode" if step.kind == "click" and step.button == 1 else "clickNode"
        self.add(f"editor.{call}(editor.requireRow({quoted(label or key)}));")
        self.focus = True
        self.audit(f"selected {label or key}", "selection")

    def field_name(self, label, role):
        if label in FIELDS:
            return quoted(FIELDS[label])
        self.need_field = True
        return f"recordedField(editor, {quoted(label)}, {role})"

    def edit(self, data):
        label = str(data.get("label"))
        kind, value = variant(data.get("value", ""))
        result, message = variant(data.get("result", ""))
        self.absorb()
        if kind in ("Text", "Float", "Int"):
            self.add(f"editor.replaceText({self.field_name(label, TEXT_FIELD)}, {quoted(value)});",
                     "editor.pressKey(UiKey.Enter);")
            self.focus = True
        elif kind == "Bool":
            self.add(f"editor.clickNode(editor.reveal({self.field_name(label, CHECKBOX)}, {CHECKBOX}));"
                     f" // {one_line(value)}")
        elif kind == "Enum":
            self.review(f"chose the option with key {quoted(value)} in {quoted(label)}: click the field, then the "
                        "option by its label")
        else:
            self.review(f"set {quoted(label)} to {kind} {value}, which has its own editor")
        if result == "Applied" and label == "Name" and kind == "Text" and self.selected:
            self.rows[self.selected] = value
        elif result == "Rejected":
            self.review(f"the edit was rejected: {message}; check what the user is told")
        elif result not in ("Applied", "Unchanged"):
            self.note(f"the edit answered {result}")
        self.audit(f"{label} edited", f"edit {data.get('id')}")

    def absorb(self):
        """Drops the click into the field and the typing that the edit about to be written stands for."""
        while self.items and self.items[-1].kind in ("text", "key", "click"):
            item = self.items.pop()
            if item.lines[0].startswith("// REVIEW"):
                self.reviews -= 1
            if item.kind == "click":
                return

    def drag(self, action, data):
        self.review(f"{effect_label(action, data)}; UiDriver has no drag"
                    + (", so the Inspector makes the same move" if action == "drag.commit" else ""))
        target = data.get("to")
        if action != "drag.commit" or not (isinstance(target, list) and len(target) == 2):
            return
        for label, value in zip(("Position X", "Position Y"), target):
            self.add(f"editor.replaceText({quoted(FIELDS[label])}, {quoted(number(value))});",
                     "editor.pressKey(UiKey.Enter);")
        self.focus = True
        self.audit("object moved", "drag")


FIELD_HELPER = """\
/** The Inspector field recorded as `label`: its accessible name also ends in its unit, which recordings leave out. */
static function recordedField(editor:UiDriver, label:String, role:AccessibilityRole):String {
  var found:Null<String> = null;
  editor.tree().walk(node -> {
    var semantics = node.semantics;
    if (found != null || semantics == null || semantics.role != role) return;
    var name = semantics.label;
    if (name != null && (name == label || name.startsWith(label + " ("))) found = name;
  });
  if (found == null) throw 'No Inspector field is named "$label"';
  return found;
}""".split("\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--summary", metavar="FILE", type=Path, help="print a timeline and the friction signals")
    mode.add_argument("--emit-haxe", metavar="FILE", type=Path, help="print a UsabilitySuite journey method")
    parser.add_argument("--name", help="the journey's method name, for --emit-haxe")
    parser.add_argument("--pause", type=float, default=10.0, metavar="SECONDS",
                        help="the shortest pause --summary reports (default: %(default)s)")
    options = parser.parse_args()
    if options.emit_haxe is not None:
        if options.name is None:
            parser.error("--emit-haxe needs --name")
        if not re.fullmatch(r"[a-z][A-Za-z0-9]*", options.name):
            parser.error("--name must be a Haxe method name such as renameAPart")
    elif options.name is not None:
        parser.error("--name goes with --emit-haxe")
    if not options.pause > 0:
        parser.error("--pause must be positive")

    path = options.summary or options.emit_haxe
    try:
        recording = read(path)
    except OSError as error:
        parser.exit(1, f"{parser.prog}: {error}\n")
    if not recording.records:
        parser.exit(1, f"{parser.prog}: {path} holds no session records\n")
    if options.summary is not None:
        summarize(path, recording, options.pause)
        return
    if SUITE.is_file() and re.search(rf"\bfunction {options.name}\b", SUITE.read_text(encoding="utf-8")):
        print(f"warning: UsabilitySuite already has a function named {options.name}", file=sys.stderr)
    Emitter(recording, options.name).emit()


if __name__ == "__main__":
    if hasattr(signal, "SIGPIPE"):
        signal.signal(signal.SIGPIPE, signal.SIG_DFL)  # `| head` ends the output quietly.
    main()
