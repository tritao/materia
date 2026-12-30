---
title: Starting the editor and opening projects
description: Launch the editor, use its command-line flags, open examples from the Start page, and open and save documents.
status: draft
---

# Starting the editor and opening projects

## Launch the editor

From the repository root, after a build:

```sh
./app/run-built.sh
```

The script runs the built editor (`app/build/host/main.hl`) with the runtime
and native libraries it needs, from the repository root. If there is no build
it says so and exits. The window opens at 1600 × 1000.

A plain launch shows the **Start page** beside the 3D view, unless you turned
it off (see [Settings](settings.md)). Launching with a project, a setup script,
a demo or a preview goes straight to the model instead.

## Open a project from the command line

```sh
./app/run-built.sh --project=./manufacturing/machine/examples/gantry-picker/materia.project.hxon
```

`--project` takes a `materia.project.hxon` manifest or a prebuilt `.mtrg`
artifact. The window appears first, then the project builds in the
background. While it builds, the lower toolbar row shows a spinner, the
project's name, the current phase and the elapsed seconds, with a **Cancel**
button. The rest of the editor stays usable. If the build fails, the same row
shows the start of the error, with **Details** to open the Console at the full
message, **Copy** to copy it, and a close icon to dismiss it.

The first open of a project compiles its code, which can take a while. Later
opens reuse the cached build and, for most examples, the cached geometry. What
is cached and why is in
[The editor and projects](../concepts/platform/editor-and-projects.md#caching).

Add `--simulate` to press Play as soon as the project has opened, and
`--frame=OBJECT-ID` to frame the camera on one scene object.

## Command-line flags

Flags are passed after the script name, for example
`./app/run-built.sh --dark --project=...`. An unknown flag prints the usage
line and exits with status 2. The parser is `Main.main` and
`ReferenceEditorLaunchOptions.fromArgs` in `app/src/Main.hx`.

### Opening content

| Flag | What it does |
|---|---|
| `--project=PATH` | Open a project manifest or `.mtrg` artifact in the background. Cannot be combined with `--setup-script`. |
| `--setup-script=REFERENCE` | Open a registered setup script, such as `materia.examples.two-robot`. |
| `--demo` | Start with the demo scene: two starter boxes, the BIM example and sample telemetry. |
| `--worker-demo=rack-to-table` | Open the saved worker document and start its simulation. |
| `--worker-demo=gallery` | Open the six-worker gallery and start its simulation. |
| `--project-action=ID` | Send an initial action to the project's UI extension (only projects that have one, such as the picking station). |
| `--robot=HOST:PORT` | Connect to a running headless robot process over TCP. Its robot appears read-only. |

### Window and view

| Flag | What it does |
|---|---|
| `--dark` | Use the dark theme for this run without changing the saved setting. |
| `--width=PX`, `--height=PX` | Window size; at least 480 × 360. |
| `--perspective` | Bring the 3D view to the front at launch. |
| `--inspection-camera` | Open the inspection camera when Simulate is entered. |
| `--msaa=SAMPLES` | Anti-aliasing samples for this run only (`1` turns it off); the saved setting is untouched. |
| `--reset-workspace` | Discard the saved panel arrangement before starting. |
| `--simulate` | Press Play once the launch project has opened. |
| `--frame=OBJECT-ID` | Frame the camera on that object once the project has opened, leaving nothing selected. |

### Recording and capture

| Flag | What it does |
|---|---|
| `--record` | Record the session to `app/build/recordings/materia-<time>-<pid>.jsonl`. |
| `--record=PATH` | Record the session to `PATH`. |
| `--capture-dir=PATH` | Render a bounded run and write `frame.png`, `ui-tree.txt`, `layout.json`, `app-state.json`, `frame-metrics.json`, `events.jsonl` and `frame-timeline.jsonl` there. |
| `--frames=N` | With `--capture-dir`: stop after N frames (default 3). |
| `--capture-seconds=N` | With `--capture-dir`, instead of `--frames`: stop after N seconds. |

A recording is a JSON-lines file. It starts with the window size and the
command line, then holds every window event, every command run (with the
selection and document state at that moment), selection changes and property
edits, and ends with the exit code. It does not record the simulation; see
[Simulating](simulate.md#session-recordings).

### Headless checks and developer previews

These are for automated checks and kit development rather than everyday use.

| Flag | What it does |
|---|---|
| `--snapshot` | Run without a window and print the workspace layout as JSON. |
| `--snapshot --simulate` | Also build and start the simulation and print its state. |
| `--example=ID[,ID...]` | With `--snapshot`: open Start page examples in order. |
| `--example-settle=SECONDS`, `--example-play` | With `--example`: let each example run, or press Play on each. |
| `--worker-demo-step=N`, `--worker-demo-trace` | Step a worker demo N ticks (0 to 3600) and print the result. |
| `--lab`, `--story=ID` | Open the UI Component Lab instead of the editor. |
| `--character=GLTF` and the `--character-*` options | Preview an animated character walking in the scene. |

## The Start page

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-start-page.webp" width="1600" height="1000" alt="The Materia Start page in light mode with new-file starters, category filters and example cards" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-start-page-dark.webp" width="1600" height="1000" alt="The Materia Start page in dark mode with new-file starters, category filters and example cards" loading="lazy">
<figcaption>The Start page tab beside the 3D view, with new-file templates, category filters and bundled examples.</figcaption>
</figure>

The Start page is a tab beside the 3D view. It has four parts, top to bottom:

1. **New file**: **Empty scene** (the New command), **New part** (the New part
   command) and **Open file...** (the Open command). Builds with building support
   also have **New building**: Empty, House or Apartment.
2. **Recent files**: the three most recent files that still exist. Click one
   to open it. Files appear here once you open or save them. A card shows a picture
   of the 3D view from the last save, if there is one.
3. **Examples**: a search field, category buttons, and one card per example.
   Categories are All, Robotics & handling, Welding, Machining, Gear cutting,
   3D printing, CAD & design, and People & simulation. Related examples (the
   welding cells, the cobots, the mills) appear together under a family
   heading. Cards show a picture of the model. Search matches titles, families, categories and descriptions;
   **Clear filters** resets both. Only examples whose files exist next to this
   build are listed.
4. **Show this page at startup**: untick it to stop the page opening at
   launch.

<figure class="manual-figure">
<video class="manual-clip shot-light" autoplay loop muted playsinline controls width="1600" height="1000" poster="/clips/start-page-discovery.webp">
<source src="/clips/start-page-discovery.webm" type="video/webm">
<source src="/clips/start-page-discovery.mp4" type="video/mp4">
</video>
<video class="manual-clip shot-dark" autoplay loop muted playsinline controls width="1600" height="1000" poster="/clips/start-page-discovery-dark.webp">
<source src="/clips/start-page-discovery-dark.webm" type="video/webm">
<source src="/clips/start-page-discovery-dark.mp4" type="video/mp4">
</video>
<figcaption>Opening the Start page from More, filtering examples by category, and searching.</figcaption>
</figure>

Click anywhere on an example card to open it. A project example builds in the
background exactly like `--project`: the Start page shows a spinner, the phase
and the elapsed time with **Cancel**. When it finishes the example opens in its
own tab and the editor shows the 3D view, framed on the whole model. Cancelling,
or a build that fails, leaves your open documents as they were.

**Empty scene**, **New part**, **Open file...** and recent files also bring the
document to the front when they finish.

**New part** starts an untitled CAD part with its first sketch already open on the
XY plane. To make the first solid:

1. Draw a closed profile and choose **Apply**.
2. In the Hierarchy, set **Depth** and choose **Pad**.

To start on another plane, choose **Cancel**, then **Sketch XZ** or **Sketch YZ**
in the Hierarchy.

The Start page is not part of any saved layout. To bring it back, run **Show
Start page** from the **More** menu or the command palette.

The examples list is fixed in the editor (`app/src/editor/ExampleCatalog.hx`).
Projects cannot add themselves to it; open any other project with `--project`.

## Open, save and close documents

| Action | Command | Shortcut |
|---|---|---|
| Start an empty scene | New | Ctrl+N |
| Start a CAD part | New part | |
| Open a file | Open | Ctrl+O |
| Save | Save | Ctrl+S |
| Save under a new name | Save As | Ctrl+Shift+S |

New, Open and Save are on the left of the top toolbar; New part and Save As are in
**More**. Open and Save use the system file chooser. Save suggests
`Untitled.materia` for a scene that has never been saved, and `Untitled.part.hxon`
for a part. A part must keep the `.part.hxon` extension.

**Open** accepts:

- a `.materia` scene document saved by the editor;
- a project manifest (`materia.project.hxon`), after the prompt described under
  **Running project code** below;
- an HXON design (`.hxon`), such as a part or a building;
- a `.mtrg` scene artifact, which opens in the background like a project.

In the browser, the editor sees only the files you give it. A variant (an `.hxon` file
that starts from another one) needs its base and overlays too, so choose them together
in **Open**, use **Open folder...** on the Start page, or drop the files or their folder on
the window. The editor opens the file that uses the others. If several could open, the
rest are under **Recent files**. The browser keeps its own copies: **Save** changes
those, and **Save As** writes to your disk.

Once you accept the prompt, a project manifest builds in the background like
`--project`: the lower toolbar row shows the phase, the elapsed time and
**Cancel**, and the window stays responsive. A saved `.materia` document that
belongs to a project still rebuilds it without progress or **Cancel**, and the
window does not respond until it is done.

### Document tabs

Each document has its own tab, so opening one never replaces another. New, New part,
Open, recent files and examples use the current tab only if it is empty and untitled;
otherwise they add one. Opening a file that is already open switches to its tab.
Open adds the tab only when the document is ready: declining the **Run project
code?** prompt, cancelling the build, or a file that fails to open leaves your
tabs as they were.

| Action | Shortcut |
|---|---|
| New tab | Ctrl+T, or **+** in the toolbar |
| Close the tab | Ctrl+W, or the tab's close button |
| Next or previous tab | Ctrl+Tab, Ctrl+Shift+Tab |

Closing the last tab leaves an empty document behind the Start page. Switching tabs
keeps an open sketch, but discards a simulation, so the editor asks first: **Stop and
switch** or **Keep running**.

A document that belongs to a design project also has a **Documents** panel, which
opens the project's other buildings, assemblies and parts in tabs. During a simulation
its entries are disabled until you press **Stop**. See
[The workspace](workspace.md#documents).

**Unsaved changes.** A tab with unsaved changes has a dot, and its tooltip shows the
path with "(unsaved)". When two open files have the same name, their tabs add the
folder.

Closing such a tab or the window asks **Save**, **Discard** or **Cancel** first.
Changes to an open sketch count. Cancelling the prompt or the chooser, or a save
that fails, keeps the document and any open sketch as they were. Two cases have more
to choose from:

- A part with an unfinished edit offers **Apply and save**, **Discard edit and save**,
  **Don't save** and **Cancel**.
- A building whose Code has an error offers **Save last valid version**, **Don't
  save** and **Cancel**.

**Running project code.** Opening a project manifest, or a saved document that
belongs to a project or a setup script, runs that code. The editor asks **Run project code?** and
names the code; choose **Run code and open** or **Cancel**. A document that
refers to a prebuilt `.mtrg` opens without asking.

**Errors.** A file that cannot be read or saved shows a **Scene document
error** dialog; **Close** dismisses it and the previous document stays open. A
project that fails while building in the background shows its error in the lower
toolbar row instead, with **Details** and **Copy**.

## What a saved document holds

Saving a plain scene writes its objects, sensors, workers and BIM model.

Saving while a project is open writes a document that points at the project
and holds only your edits on top of it: visibility, mass and collision
settings, joint positions, added mates, the chosen variant. It never copies the
generated geometry. Reopening it rebuilds the project and reapplies the edits.
If the project's code has changed so that some edits no longer apply, the
Console lists them as **Stale project edits** with a **Discard stale edits**
button. See [Data vs. runtime](../concepts/foundations/data-and-runtime.md).

Selection, camera, undo history and panel layout are not saved in documents.

## Files you will see

| File | What it is | Written by |
|---|---|---|
| `materia.project.hxon` | A project manifest | The project's author |
| `*.materia` | A saved scene or project document | Save |
| `*.part.hxon` | A CAD part | Save, in a part document |
| `*.mtrg` | A scene artifact produced by a project | The project build; the browser build's exports |
| `~/.config/Materia/workspace.json` | The saved Design layout | The editor, automatically |
| `~/.config/Materia/settings.json` | Settings, shortcuts and recent files | The editor, automatically |
| `app/build/recordings/*.jsonl` | Session recordings | `--record` |
| `~/.cache/Materia/thumbnails/` | Pictures for the recent files on the Start page | Save; safe to delete |
| `~/.cache/materia/` | Compiled generators, cached artifacts and prepared scenes | The editor; safe to delete |

The two configuration paths are Linux's; macOS keeps them in
`~/Library/Application Support/Materia/` and Windows in `%APPDATA%\Materia\`,
and `XDG_CONFIG_HOME` moves them on Linux. Set `REFERENCE_EDITOR_WORKSPACE`
to move the layout file; `settings.json` always sits beside it. The cache
follows `XDG_CACHE_HOME` when it is set.

## See also

- [The editor and projects](../concepts/platform/editor-and-projects.md): what a
  project, an artifact and the caches are
- [The workspace](workspace.md)
- [Simulating](simulate.md)
