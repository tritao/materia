#!/usr/bin/env python3
"""Drives the browser editor through a fixed tour and checks the editor's state after each step.

Controls are found through the editor's own report (app.desktop.MainWeb.report, printed by window.materia.inspect()):
every visible widget with a style key or accessibility label, with its bounds. Clicks and typing go through
Chrome's input events, so they take the same path as a user's. Exits non-zero at the first failed check.

  app/web/test.sh --tour [--screenshot PATH] [--dump]
"""

import argparse
import base64
import json
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(__file__))
from smoke import Page, WebSocket, wait_for_page  # noqa: E402


class TourFailure(Exception):
    pass


# NativeKit's accessibility role codes (what the page reports), by the names WAI-ARIA gives those roles.
ROLES = {"button": 1, "checkbox": 2, "radio": 3, "text": 4, "textbox": 5, "link": 6, "slider": 11, "dialog": 13,
         "menu": 14, "menuitem": 16, "tablist": 17, "tab": 18, "tabpanel": 19, "switch": 20, "combobox": 22, "treeitem": 31}


class Editor:
    def __init__(self, page, timeout):
        self.page = page
        self.deadline = time.monotonic() + timeout

    def frames(self):
        return self.page.evaluate("window.materia ? window.materia.frames : 0") or 0

    def status(self):
        # The page defines window.materia once its scripts load.
        status = self.page.evaluate("window.materia ? JSON.stringify({state: materia.state, error: materia.error}) : null")
        return json.loads(status) if status else {"state": "loading", "error": None}

    def settle(self, frames=12):
        """Waits for a few frames so input is handled and the result drawn."""
        start = self.frames()
        while self.frames() < start + frames:
            status = self.status()
            if status["state"] != "running":
                raise TourFailure(f"the editor is {status['state']}: {status['error']}")
            if time.monotonic() > self.deadline:
                raise TourFailure("the tour ran out of time")
            time.sleep(0.05)

    def report(self):
        mark = len(self.page.console)
        result = self.page.evaluate("window.materia.inspect()")
        if result != 0:
            raise TourFailure(f"app.desktop.MainWeb.report returned {result}")
        self.page.evaluate("0")
        for line in reversed(self.page.console[mark:]):
            prefix = line.find("materia-report ")
            if prefix >= 0:
                return json.loads(line[prefix + len("materia-report "):])
        raise TourFailure("the editor printed no report")

    def widget(self, report, label=None, key=None, role=None):
        """A visible control by accessible role and name, as a user finds it, or by style key."""
        role_id = None if role is None else ROLES[role]
        matches = [w for w in report["widgets"]
                   if (label is None or w.get("label") == label) and (key is None or w.get("key") == key)
                   and (role_id is None or w.get("role") == role_id)]
        if not matches:
            raise TourFailure(f"no visible widget with role={role!r} label={label!r} key={key!r}")
        # The innermost match is the control itself rather than a container sharing its label.
        return min(matches, key=lambda w: w["width"] * w["height"])

    def open_example(self, example):
        """Opens the example with this id from its card on the Start page, which must be in view."""
        self.click(role="button", label=self.example_label(example))

    def example_label(self, example):
        """The accessible name of an example's card."""
        return "Open " + self.page.evaluate("materia.examples().titles[" + json.dumps(example) + "]")

    def mouse(self, kind, x, y, buttons=0):
        self.page.command("Input.dispatchMouseEvent", {
            "type": kind, "x": x, "y": y, "button": "none" if kind == "mouseMoved" else "left",
            "buttons": buttons, "clickCount": 0 if kind == "mouseMoved" else 1})

    def click(self, label=None, key=None, role=None):
        target = self.widget(self.report(), label, key, role)
        if not target.get("enabled", True):
            raise TourFailure(f"widget role={role!r} label={label!r} key={key!r} is disabled")
        x, y = target["x"] + target["width"] / 2, target["y"] + target["height"] / 2
        self.mouse("mouseMoved", x, y)
        self.mouse("mousePressed", x, y, 1)
        self.mouse("mouseReleased", x, y)
        self.settle()

    def key(self, key, code, key_code, modifiers=0, text=None):
        for kind in ("keyDown", "keyUp"):
            event = {"type": kind, "key": key, "code": code, "windowsVirtualKeyCode": key_code, "modifiers": modifiers}
            if text is not None and kind == "keyDown":
                event["text"] = text
            self.page.command("Input.dispatchKeyEvent", event)
        self.settle(4)

    def type_text(self, text):
        self.page.command("Input.insertText", {"text": text})
        self.settle(4)

    def set_field(self, label, value):
        """Replaces the text of a field and commits it, as a user does."""
        self.click(role="textbox", label=label)
        self.key("a", "KeyA", 65, modifiers=2)
        self.type_text(value)
        self.key("Enter", "Enter", 13, text="\r")


def check(condition, message):
    if not condition:
        raise TourFailure(message)
    print("  ok:", message)


def enabled(report, command):
    return next(entry["enabled"] for entry in report["commands"] if entry["id"] == command)


def has_cadkit(editor):
    """Whether the host links CadKit's native code, which needs a browser build of OCCT."""
    return "cadkit-core" not in json.loads(editor.page.evaluate("JSON.stringify(window.materia.unavailable)"))


def tour(editor):
    """The steps a user takes most: start a scene, add and edit objects, undo, look in 3D, simulate."""
    print("start")
    start = editor.report()
    check(start["mode"] == "design", "the editor opens in Design mode")

    print("empty scene")
    editor.click(role="button", label="Empty scene")
    empty = editor.report()
    check(len(empty["objects"]) == 0, "an empty scene has no objects")
    check(not enabled(empty, "editor.undo"), "nothing to undo in a new scene")

    print("add rectangles")
    for count in (1, 2):
        editor.click(role="button", label="Add")
        check(any(w.get("label") == "Rectangle" for w in editor.report()["widgets"]), "the Add menu lists rectangles")
        editor.click(role="menuitem", label="Rectangle")
        added = editor.report()
        check(len(added["objects"]) == count, f"the scene has {count} object(s)")
        check(added["selected"] == added["objects"][-1]["id"], "the new rectangle is selected")
    check(enabled(added, "editor.undo"), "adding can be undone")

    print("undo and redo")
    editor.click(role="button", label="Undo")
    undone = editor.report()
    check(len(undone["objects"]) == 1, "undo removes the second rectangle")
    check(enabled(undone, "editor.redo"), "the removal can be redone")
    editor.click(role="button", label="Redo")
    check(len(editor.report()["objects"]) == 2, "redo restores it")

    print("inspector")
    selected = editor.report()["selected"]
    editor.set_field("Position X (m)", "1.5")
    moved = next(o for o in editor.report()["objects"] if o["id"] == selected)
    check(abs(moved["x"] - 1.5) < 1e-6, "editing Position X moves the rectangle")
    check(editor.widget(editor.report(), role="textbox", label="Position X (m)")["value"] == "1.5",
          "the field shows the new position")

    print("delete")
    editor.click(role="button", label="Delete")
    check(len(editor.report()["objects"]) == 1, "delete removes the selected rectangle")

    print("mounting plate")
    # A mounting plate is a CadKit part. A build without OCCT lacks CadKit: the host throws runtime.wasm.HostError,
    # which the editor reports and survives.
    before = len(editor.report()["objects"])
    cadkit = has_cadkit(editor)
    editor.click(role="button", label="Add")
    editor.click(role="menuitem", label="Mounting plate")
    after = editor.report()
    if cadkit:
        check(len(after["objects"]) == before + 1, "CadKit builds a mounting plate")
        check(after["selected"] == after["objects"][-1]["id"], "the plate is selected")
    else:
        check(len(after["objects"]) == before, "a mounting plate needs CadKit, which this build lacks")
        check(any("not available in this build" in line for line in after["state"]["recentLog"]),
              "the editor logs why and keeps running")

    print("stock and workers")
    # AnimKit poses a worker; StockKit carves a stock simulation's stock, whose tool paths need CadKit.
    steps = [("Worker", "AnimKit")] + ([("Stock simulation", "StockKit")] if cadkit else [])
    for label, kit in steps:
        before = len(editor.report()["objects"])
        editor.click(role="button", label="Add")
        editor.click(role="menuitem", label=label)
        added = editor.report()
        check(len(added["objects"]) == before + 1, f"Add > {label} adds an object ({kit})")
        check(added["stateError"] is None, f"the editor state is readable after {label}")

    print("3D view")
    editor.click(role="tab", label="3D")
    check(editor.report()["state"]["perspective"] is not None, "the 3D view is open")

    print("collisions")
    # A new rectangle lands clear of the others, so nothing collides until it is moved onto the first one.
    # CollisionKit runs in the page (collisionkit_core is linked into the host); the 3D view's toolbar says what it found.
    first = next(o for o in editor.report()["objects"] if o["id"].startswith("rectangle"))
    editor.click(role="button", label="Add")
    editor.click(role="menuitem", label="Rectangle")
    editor.settle()
    clear = editor.report()["collisions"]
    check(clear is None or "collision" not in clear.lower(), f"a new rectangle lands clear of the others: {clear}")
    editor.set_field("Position X (m)", str(first["x"]))
    editor.settle()
    found = editor.report()["collisions"]
    check(found is not None and not found.startswith("Collisions unavailable"), f"the browser checks collisions: {found}")
    check("collision" in found, f"the overlapping objects collide: {found}")

    print("simulation")
    # SimKit, MuJoCo and RobotKit run in the page, single-threaded: the editor steps the session each frame.
    editor.click(role="button", label="Play")
    playing = editor.report()
    check(playing["simulationError"] is None, f"the simulation builds: {playing['simulationError']}")
    check(playing["simulationActive"] and playing["simulationRunning"], "Play starts the simulation")
    editor.settle(60)
    check(editor.report()["simulationRunning"], "the simulation keeps running")
    editor.click(role="button", label="Stop")
    stopped = editor.report()
    check(not stopped["simulationRunning"], "Stop ends the simulation")
    check(stopped["mode"] == "design", "and returns to Design mode")

def wait_until_running(editor):
    """Waits for the editor to start and draw, after the page loads or reloads."""
    while True:
        try:
            status = editor.status()
            if status["state"] == "running" and editor.frames() >= 30:
                return
        except TimeoutError:
            # The page answers late while the browser compiles the guest.
            status = {"state": "loading", "error": None}
        if status["state"] == "failed" or time.monotonic() > editor.deadline:
            raise TourFailure(f"the editor did not start: {status['error']}")
        time.sleep(0.2)


def wait_for(editor, condition, what):
    """Lets frames run until `condition()` holds."""
    while not condition():
        if time.monotonic() > editor.deadline:
            raise TourFailure(f"timed out waiting for {what}")
        editor.settle(4)


def use_file_inputs(editor):
    """Hides the File System Access API, as Firefox and Safari have none: saving then downloads the file and opening
    uses a file input, which the protocol can answer."""
    editor.page.evaluate("window.showSaveFilePicker = window.showOpenFilePicker = window.showDirectoryPicker = undefined")


def save(editor, downloads, name):
    """Saves the open document, which downloads as `name`, and returns where it went."""
    editor.page.command("Page.setDownloadBehavior", {"behavior": "allow", "downloadPath": downloads})
    editor.click(role="button", label="Save")
    target = os.path.join(downloads, name)
    wait_for(editor, lambda: os.path.exists(target) and os.path.getsize(target) > 0, "the download")
    return target


def open_file(editor, *paths, button="Open"):
    """Opens files, or a folder, from the user's disk through the browser's file chooser."""
    page = editor.page
    page.command("Page.setInterceptFileChooserDialog", {"enabled": True})
    mark = len(page.events)
    editor.click(role="button", label=button)
    wait_for(editor, lambda: any(name == "Page.fileChooserOpened" for name, _ in page.events[mark:]),
             "the file chooser")
    chooser = next(params for name, params in page.events[mark:] if name == "Page.fileChooserOpened")
    page.command("DOM.setFileInputFiles", {"files": list(paths), "backendNodeId": chooser["backendNodeId"]})
    page.command("Page.setInterceptFileChooserDialog", {"enabled": False})


def drop(editor, *paths):
    """Drops files or folders from the user's disk on the page."""
    data = {"items": [], "files": list(paths), "dragOperationsMask": 1}
    for kind in ("dragEnter", "dragOver", "drop"):
        editor.page.command("Input.dispatchDragEvent", {"type": kind, "x": 700, "y": 450, "data": data})
    editor.settle()


def documents(editor):
    """Save the scene to the user's disk and open it again."""
    print("save and open")
    use_file_inputs(editor)
    downloads = tempfile.mkdtemp(prefix="materia-tour-")
    try:
        saved = editor.report()["objects"]
        with open(save(editor, downloads, "Untitled.materia"), encoding="utf-8") as handle:
            document = json.load(handle)
        check(document.get("format") == "materia.scene", "Save downloads the scene as a Materia document")
        check(len(document.get("objects", [])) == len(saved), f"with its {len(saved)} objects")
        check("/files/Untitled.materia" in editor.report()["files"], "and keeps it in the editor's storage")

        editor.click(role="button", label="New")
        wait_for(editor, lambda: len(editor.report()["objects"]) == 0, "an empty scene")
        open_file(editor, os.path.join(downloads, "Untitled.materia"))
        wait_for(editor, lambda: len(editor.report()["objects"]) == len(saved), "the opened scene")
        opened = editor.report()
        check(sorted(o["label"] for o in opened["objects"]) == sorted(o["label"] for o in saved),
              "Open brings the saved objects back")
    finally:
        shutil.rmtree(downloads, ignore_errors=True)


# What each document has, in the order app.desktop.BuiltinWorkbenches registers them.
BUILTIN_WORKBENCHES = ["cad", "sketch", "assembly", "cnc", "simulation", "bim"]


def run_typed(editor, command):
    """Runs a command as a user does without the mouse: open the palette, type the command's id, press Enter."""
    editor.key("k", "KeyK", 75, modifiers=2)
    editor.widget(editor.report(), role="textbox", label="Search commands")
    editor.type_text(command)
    editor.key("Enter", "Enter", 13, text="\r")
    editor.settle()


def active_workbenches(report):
    return [bench["id"] for bench in report["workbenches"] if bench["active"]]


def console_errors(lines):
    """Exceptions, console errors and failures the editor recorded itself (app.desktop.MainWeb.record)."""
    return [line for line in lines if line.startswith(("[exception]", "[error]")) or "] materia: " in line]


def workbenches(editor):
    """The built-in workbenches, each turned off and on, and commands typed into the palette."""
    print("workbenches")
    mark = len(editor.page.console)
    editor.click(role="button", label="Empty scene")
    scene = editor.report()
    check([bench["id"] for bench in scene["workbenches"]] == BUILTIN_WORKBENCHES,
          f"a scene has the workbenches {', '.join(BUILTIN_WORKBENCHES)}")
    for bench in scene["workbenches"]:
        check(bench["active"] and bench["commands"] > 0 and not bench["unregistered"],
              f"{bench['title']} is on and its {bench['commands']} commands are registered")

    print("turning workbenches off and on")
    for index, bench in enumerate(BUILTIN_WORKBENCHES):
        others = [other for other in BUILTIN_WORKBENCHES if other != bench]
        editor.page.evaluate(f"window.materia.toggleWorkbench({index})")
        editor.settle()
        off = editor.report()
        check(active_workbenches(off) == others, f"{bench} turns off and leaves the others on")
        check(not any(entry["unregistered"] for entry in off["workbenches"]), "with every command still registered")
        editor.page.evaluate(f"window.materia.toggleWorkbench({index})")
        editor.settle()
        check(active_workbenches(editor.report()) == BUILTIN_WORKBENCHES, "and turns on again")

    print("typed commands")
    run_typed(editor, "scene.create-worker")
    added = editor.report()
    check([entry["type"] for entry in added["objects"]] == ["human-worker"], "typing scene.create-worker adds a worker")
    run_typed(editor, "editor.undo")
    check(len(editor.report()["objects"]) == 0, "typing editor.undo takes it back")
    run_typed(editor, "editor.mode.simulate")
    check(editor.report()["mode"] == "simulate", "typing editor.mode.simulate switches to Simulate mode")
    run_typed(editor, "editor.mode.design")
    check(editor.report()["mode"] == "design", "and editor.mode.design switches back")

    errors = console_errors(editor.page.console[mark:])
    check(not errors, "no console or Wasm errors: " + ("none" if not errors else " | ".join(errors[:5])))


def reload(editor):
    """Loads the page again, once its files are stored, and waits for the editor to start."""
    editor.page.command("Runtime.evaluate", {"expression": "window.materia.filesSettled()", "awaitPromise": True})
    editor.page.command("Page.reload")
    wait_until_running(editor)


def lgs(report):
    """The report's entry for the workbench that frames a building's walls in light-gauge steel; a scene has none."""
    return next((bench for bench in report["workbenches"] if bench["id"] == "lgs"), None)


def document_error(report):
    return report["state"]["document"]["error"]


def buildings(editor):
    """A building: open it, turn its LGS workbench on and off, edit a level, and save and open it again.

    The Empty template has a level and no solids, so it opens without CadKit; the House's walls need it."""
    reload(editor)
    mark = len(editor.page.console)

    print("house")
    editor.click(role="button", label="House")
    house = editor.report()
    if has_cadkit(editor):
        check(document_error(house) is None, f"a house opens: {document_error(house)}")
        check(len(house["objects"]) > 0 and lgs(house) is not None, f"with its {len(house['objects'])} elements")
        reload(editor)
    else:
        check("not available in this build" in (document_error(house) or ""),
              "a house needs CadKit, which this build lacks, and the editor says so")
        check(lgs(house) is None and house["stateError"] is None, "and keeps the scene that was open")
        editor.click(role="button", label="Close")

    print("building")
    use_file_inputs(editor)
    editor.click(role="button", label="Empty")
    opened = editor.report()
    check(document_error(opened) is None, f"an empty building opens: {document_error(opened)}")
    check(lgs(opened) is not None and not lgs(opened)["active"], "it has the LGS workbench, turned off")
    check(not lgs(opened)["unregistered"], f"whose {lgs(opened)['commands']} commands are registered")

    print("LGS workbench")
    editor.click(role="button", label="Toggle simple BIM toolbar")
    run_typed(editor, "lgs.toggle")
    check(lgs(editor.report())["active"], "typing lgs.toggle turns it on")
    editor.click(role="button", label="Show LGS tools")
    editor.click(role="button", label="Steel in the 3D viewport")
    steel = editor.report()
    check(lgs(steel)["active"] and document_error(steel) is None, "its ribbon tab shows the steel")
    editor.click(role="button", label="Toggle framing controls")
    check(not lgs(editor.report())["active"], "and turns it off again")

    print("editing the building")
    height = "Height (mm)"

    def shown():
        return editor.widget(editor.report(), role="textbox", label=height)["value"]

    before = shown()
    editor.set_field(height, "2800")
    check(before != "2800" and shown() == "2800", f"the level's height changes from {before} to 2800 mm")
    editor.click(role="button", label="Undo")
    check(shown() == before, "undo restores it")
    editor.click(role="button", label="Redo")
    check(shown() == "2800", "redo changes it again")
    downloads = tempfile.mkdtemp(prefix="materia-tour-")
    try:
        target = save(editor, downloads, "Untitled.hxon")
        with open(target, encoding="utf-8") as handle:
            source = handle.read()
        check(source.lstrip().startswith("Building ") and "height = 2.8m" in source,
              "Save downloads it as HXON, with the edit")
        editor.click(role="button", label="New")
        wait_for(editor, lambda: lgs(editor.report()) is None, "an empty scene")
        open_file(editor, target)
        wait_for(editor, lambda: lgs(editor.report()) is not None, "the opened building")
        check(shown() == "2800", "Open brings the edited building back")
    finally:
        shutil.rmtree(downloads, ignore_errors=True)

    errors = console_errors(editor.page.console[mark:])
    check(not errors, "no console or Wasm errors: " + ("none" if not errors else " | ".join(errors[:5])))


# A building, two options for it, and the option that combines them. They have no walls, so they open without CadKit.
VARIANT_FILES = {
    "house.hxon": 'Building "House" #1 { exterior = "x" partition = "p" '
                  'assembly "Exterior" #x { layer "Core" #x1 { thickness = 200mm } } '
                  'assembly "Partition" #p { layer "Core" #p1 { thickness = 100mm } } '
                  'level "Ground" #g { elevation = 0mm height = 3m slab = 200mm } }',
    "z-roof.hxon": 'variant "High" { base = "house.hxon" set "g" { height = 3400mm } }',
    "slab.hxon": 'variant "Thick slab" { base = "house.hxon" set "g" { slab = 300mm } }',
    "workshop.hxon": 'variant "Workshop" { base = "house.hxon" overlays = ["z-roof.hxon", "slab.hxon"] }',
}


def variants(editor):
    """A building variant opens in one step with the files it builds on: dropped, picked, or from their folder."""
    reload(editor)
    use_file_inputs(editor)
    mark = len(editor.page.console)
    disk = tempfile.mkdtemp(prefix="materia-tour-")
    try:
        def folder(name):
            """A folder of its own for each way of opening, so that none finds the files of the one before."""
            path = os.path.join(disk, name)
            os.mkdir(path)
            for file, text in VARIANT_FILES.items():
                with open(os.path.join(path, file), "w", encoding="utf-8") as handle:
                    handle.write(text)
            return path

        def opened(path):
            """Whether the document at `path` is the open one, with the values of the whole stack."""
            report = editor.report()
            if document_error(report) is not None:
                raise TourFailure(f"the variant does not open: {document_error(report)}")
            return report["state"]["document"]["path"] == path and any(
                w.get("label") == "Height (mm)" and w.get("value") == "3400" for w in report["widgets"])

        print("a variant without its base")
        loose = folder("loose")
        drop(editor, os.path.join(loose, "workshop.hxon"))
        wait_for(editor, lambda: document_error(editor.report()) is not None, "the missing base")
        check("Drop house.hxon together with this variant" in document_error(editor.report()),
              "the editor says which file is missing and what to do")
        editor.click(role="button", label="Close")

        print("dropped files")
        drop(editor, *(os.path.join(loose, name) for name in VARIANT_FILES))
        wait_for(editor, lambda: opened("/files/workshop.hxon"), "the dropped variant")
        check(True, "dropping a variant with its base and overlays opens it, composed")
        check({"/files/" + name for name in VARIANT_FILES} <= set(editor.report()["files"]), "and keeps every file")

        print("dropped folder")
        drop(editor, folder("cabin"))
        wait_for(editor, lambda: opened("/files/cabin/workshop.hxon"), "the dropped folder")
        check(True, "dropping their folder opens the variant that combines the others")

        print("picked folder")
        reload(editor)
        use_file_inputs(editor)
        open_file(editor, folder("picked"), button="Open folder...")
        wait_for(editor, lambda: opened("/files/picked/workshop.hxon"), "the picked folder")
        check(True, "Open folder does the same")
        reload(editor)
        # The protocol cannot answer Chrome's own folder picker, so the page gives it a folder that it stored.
        editor.page.evaluate("""window.showDirectoryPicker = async () => {
          let folder = await navigator.storage.getDirectory();
          for (const name of ["materia-files", "files", "cabin"]) folder = await folder.getDirectoryHandle(name);
          return folder;
        }""")
        editor.click(role="button", label="Open folder...")
        wait_for(editor, lambda: opened("/files/cabin/workshop.hxon"), "the folder from the browser's picker")
        check(True, "and so it does with the browser's own folder picker")

        print("saving a variant")
        use_file_inputs(editor)
        below = [name for name in VARIANT_FILES if name != "workshop.hxon"]
        editor.set_field("Height (mm)", "3600")
        editor.click(role="button", label="Save")
        editor.page.command("Runtime.evaluate", {"expression": "window.materia.filesSettled()", "awaitPromise": True})
        stored = editor.page.command("Runtime.evaluate", {"awaitPromise": True, "returnByValue": True, "expression": """
          (async () => {
            let folder = await navigator.storage.getDirectory();
            for (const name of ["materia-files", "files", "cabin"]) folder = await folder.getDirectoryHandle(name);
            const result = {};
            for await (const [name, file] of folder.entries()) result[name] = await (await file.getFile()).text();
            return result;
          })()"""})["result"]["value"]
        check(all(stored[name] == VARIANT_FILES[name] for name in below), "saving leaves the files below alone")
        check("variant" in stored["workshop.hxon"] and "3600mm" in stored["workshop.hxon"].replace("3.6m", "3600mm"),
              "and writes the edit into the variant")

        print("picked files")
        reload(editor)
        use_file_inputs(editor)
        open_file(editor, *(os.path.join(loose, name) for name in VARIANT_FILES))
        wait_for(editor, lambda: opened("/files/workshop.hxon"), "the picked files")
        check(True, "Open takes the files together too")
    finally:
        shutil.rmtree(disk, ignore_errors=True)
    errors = [line for line in console_errors(editor.page.console[mark:]) if "house.hxon" not in line]
    check(not errors, "no console or Wasm errors: " + ("none" if not errors else " | ".join(errors[:5])))


def persistence(editor):
    """The editor's files (settings, workspace, documents) outlive the page: reload it and look for them."""
    print("files across a reload")
    before = editor.report()["files"]
    check(len(before) > 0, f"the editor keeps files: {', '.join(before)}")
    reload(editor)
    restored = editor.page.evaluate("window.materia.restoredFiles")
    check(restored >= len(before), f"the page restored {restored} file(s) from storage")
    after = editor.report()["files"]
    check(set(before) <= set(after), "they are all back after a reload")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--debug-port", type=int, required=True)
    parser.add_argument("--page-url", required=True)
    parser.add_argument("--timeout", type=float, default=180.0)
    parser.add_argument("--screenshot")
    parser.add_argument("--dump", action="store_true", help="print the first report's widgets and stop")
    options = parser.parse_args()

    target = wait_for_page(options.debug_port, options.page_url, 30)
    socket = WebSocket(target["webSocketDebuggerUrl"])
    # The first report can take many seconds: Json.stringify's wasm-gc reflection is slow until the browser
    # optimizes it.
    socket.socket.settimeout(90)
    page = Page(socket)
    page.command("Runtime.enable")
    page.command("Page.enable")
    editor = Editor(page, options.timeout)
    try:
        wait_until_running(editor)
    except TourFailure as error:
        print("tour:", error, file=sys.stderr)
        return 1
    failure = None
    try:
        if options.dump:
            report = editor.report()
            for widget in report["widgets"]:
                print(json.dumps(widget))
            print("stateError:", report["stateError"])
        else:
            tour(editor)
            documents(editor)
            persistence(editor)
            workbenches(editor)
            buildings(editor)
            variants(editor)
    except TourFailure as error:
        failure = str(error)
    if options.screenshot:
        shot = page.command("Page.captureScreenshot", {"format": "png"})
        with open(options.screenshot, "wb") as handle:
            handle.write(base64.b64decode(shot["data"]))
    for line in page.console:
        if "materia-report " not in line:
            print(line)
    if failure is not None:
        print("tour: FAILED:", failure, file=sys.stderr)
        return 1
    print("tour: passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
