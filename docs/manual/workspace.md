---
title: The workspace
description: The editor window, its toolbar and status bar, the dock layout, and what every panel shows.
status: draft
---

# The workspace

The editor window has a two-row toolbar at the top, a status bar at the bottom,
and between them a dock of panels that you can rearrange.

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-scene-editing.webp" width="1600" height="1000" alt="The Materia workspace in Design mode with Hierarchy, 3D viewport, Inspector and Console" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-scene-editing-dark.webp" width="1600" height="1000" alt="The Materia workspace in Design mode (dark theme) with Hierarchy, 3D viewport, Inspector and Console" loading="lazy">
<figcaption>Design layout: Hierarchy on the left, 3D viewport with Console below in the centre, and Inspector on the right.</figcaption>
</figure>

## The toolbar

**Top row (file).** From left to right: **New**, **Open**, **Save**, **Undo**,
**Redo**, the open documents, and **More**. **Save** is filled while the document
has unsaved changes.

- Each open document has a tab with its file name, a dot when it has unsaved
  changes, and a close button. When two files have the same name, their folders are
  added to tell them apart. Long names are shortened; hover over a tab to see the
  whole path. The **+** button (Ctrl+T) adds an empty tab. See
  [Document tabs](start-and-projects.md#document-tabs).
- **More** opens a menu with New part, Save As, Export STEP, Undo, Redo, Frame selected,
  Fit all, Reset perspective view, the three lighting presets, Toggle grid,
  Viewport overlays, Toggle dark theme, Show Start page, Open command palette,
  Editor Settings..., a **Panels** section, and Reset workspace. See
  [Closing and reopening panels](#closing-and-reopening-panels).

Menus that list commands show each command's current shortcut and a check mark
beside options that are on.

**Bottom row (mode and simulation).** From left to right: the **Design** and
**Simulate** mode buttons, the transport controls (**Play** or **Pause**,
**Preview**, **Step**, **Reset**, **Stop**) and a state chip. Hover
over a transport button to see what it does and its shortcut, if it has one. The
chip reads **Design**, **Paused** or **Running**, or the mission's state while
one runs, followed by the fidelity level while a simulation exists, and by "rebuild
pending" when the scene changed since the simulation was
built.
The whole row is tinted while a simulation exists. See
[Simulating](simulate.md).

While a project or a simulation is being prepared, the bottom row is replaced
by a progress line with a spinner, the phase, the elapsed time and **Cancel**.

When a project cannot be loaded, the row becomes a red banner with the start of
the message. **Details** opens the Console at the full message, **Copy** copies
the full message to the clipboard, and the close icon dismisses the banner.

On a narrow window the buttons lose their labels (below about 940 pixels); hover
over one to see its name and shortcut. Below about 630 pixels Undo and Redo are
only in **More**.

## The status bar

From left to right:

- **Selection or problem.** The selected object ("Gantry carriage selected"),
  or "Ready". Click the selected object's name to copy a reference to it. It
  shows instead, in this order of priority: the project being opened, the last
  failure (in red), the number of stale project edits, the running mission's
  step, or a simulation error (in red).

  A **failure** is an edit, import, export or simulation start that was refused,
  with the reason. Click it to open the Console, which has the full message. It
  goes away after the next edit that succeeds, or when you select something
  else.
- **Mates**, when the open assembly has mates: whether they are satisfied,
  in red when they conflict.
- **Grid and snap**, on wide windows: "Grid 0.2 m · Snap Off".
- **Runtime**: Design, Paused or Running (with the fidelity level and "Rebuild
  pending"), the physics
  backend (MuJoCo or Test backend), and the robot world's state (World
  Offline, Connecting, Ready or Fault).

## Modes

**Design** (Ctrl+1) and **Simulate** (Ctrl+2) are two dock layouts over the
same document. Switching changes which panels are shown and where; the
document, selection and undo history stay the same. Play switches to Simulate
for you, and Stop switches back. See
[The editor and projects](../concepts/platform/editor-and-projects.md#modes-and-play).

**Design layout:** the left column holds Hierarchy, BIM and Sensors as tabs;
the 3D view is in the middle with Inspector and Machine as tabs to its right;
Console and Telemetry are tabs along the bottom.

**Simulate layout:** a wide 3D view with Console and Telemetry below, and one
tab group on the right: Mission (when the project has one), Sensors, CNC,
Machine, Inspector and Hierarchy. The Machine tab is in front when the machine
has movable joints, otherwise Mission, otherwise Sensors.

## Rearranging panels

- Drag a tab onto another panel to dock it there: onto the middle to add it as
  a tab, onto an edge to split, or between tabs to reorder.
- Drag the divider between two panels to resize them.
- When a tab group is too narrow, tabs other than the active one show only
  their icon. Machine has a gear and Inspector has sliders.
- **Reset workspace** (in **More** or the palette) restores the current mode's
  default layout.

### Closing and reopening panels

To close a panel, click the close button in its tab, which appears when you point
at the tab or move the keyboard focus to it. You can also middle-click the tab,
or run **Close panel** from the command palette to close the active panel.
Hierarchy, BIM, 3D, Inspector and Sensors cannot be closed, so their tabs have no
close button.

To bring a panel back, choose it under **Panels** in **More**: Hierarchy,
Inspector, Cutting Plan, Sensors, Machine, CNC, Console or Telemetry. A check mark shows which are
open. The panel returns beside the panels it usually sits with and the rest of
the layout stays as it is; choosing one that is already open brings it to the
front. The palette has the same commands as **Show Console**, **Show Machine**
and so on. Mission is not in the list; if you close it, use **Show steps** or **Show
mission** on the card in the 3D view, or **Reset workspace**.

Each mode remembers its layout for the rest of the session. Only the Design
layout is saved, to `workspace.json` in your
[configuration directory](settings.md#where-settings-are-stored), a moment after
each change and when the editor closes; **Save workspace** in the palette
writes it at once. The Start page and the inspection camera are never saved in
a layout.

## Panels

### Start

The Start page: new file, recent files, and the example catalog. See
[Starting the editor](start-and-projects.md#the-start-page).

### Documents

For a document that belongs to a design project: the project's **BUILDINGS**,
**ASSEMBLIES** and **PARTS**. The current one is highlighted, and the others say
whether they are open or have unsaved changes. Click one to switch to its tab, or to
open it in a new one. During a simulation the others are disabled; press **Stop**
first.

### Hierarchy

The scene tree, under the heading **SCENE**.

- **Add** opens a menu of things to add: a rectangle, an empty part, a mounting
  plate, an L bracket, the extrusion library, a stock simulation, a worker, or
  an imported STEP part. Items that cannot be added now are greyed. CAD features
  such as sketches and extrusions are in the Inspector.
- The **Duplicate** (Ctrl+D) and **Delete** (Delete) buttons act on the selected
  object. Hover over one to see its name and shortcut.
- **Search objects...** filters the tree by name or type, including CAD
  features. The selected row stays visible while filtering, with a note when it
  does not match. When nothing matches, the panel says "No matching objects" and
  offers **Clear search**.
- Generated machines are grouped by their subassemblies. Each part appears
  once, under the assembly that owns it, and an assembly row shows its part
  count.
- The eye at the right of a row shows or hides it. A hidden row keeps its
  place with a muted label. An open eye on a muted row means the row itself is
  visible but a parent hides it; a dash in a group's eye means some children
  are hidden.
- Click a row to select it; double-click to frame it in the 3D view.
- Right-click a row (or press Menu or Shift+F10) for **Copy reference**, **Copy
  name**, **Show / hide (Space)**, **Isolate selected**, **Show all**, **Rename
  (F2)**, **Reset name**, **Duplicate**, **Delete** and **Frame selected**.

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-hierarchy-menu.webp" width="920" height="620" alt="The Hierarchy panel with the row context menu open in light mode" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-hierarchy-menu-dark.webp" width="920" height="620" alt="The Hierarchy panel with the row context menu open in dark mode" loading="lazy">
<figcaption>The Hierarchy row context menu with visibility, isolation, rename and framing actions.</figcaption>
</figure>

With the tree focused: Up and Down move the selection, Left and Right collapse
and expand, Home, End, Page Up and Page Down jump, F2 renames, and Space shows
or hides the selected row.

**In a part document** (`.part.hxon`) the panel is headed **PART** and starts with
the tree of the part's features. The modelling tools for the current sketch or
face are below it, under **PART TOOLS**. In a short panel the tools scroll and the
tree keeps at least three rows. Messages about a sketch or a refused edit appear
between the two.

While a simulation exists the panel says "Simulation active. Press Stop to
edit." with a **Stop** button beside it, and editing commands are disabled;
visibility still works. The Inspector shows the same hint and button.

### BIM

What it shows depends on the document:

- **A building** (`.hxon`): its floor plans, views, sheets and schedules, library and
  source, under the heading **Documents**. Click an entry to open it.
- **A scene**: the building model's **Spatial** and **Types** trees with the selected
  object's or type's properties. Use the toolbar's Undo and Redo for changes made
  here. Without a building model, as in most scenes, the panel offers **Go to Start
  page** and **Open building**. The `--demo` scene has a model.

### 2D Plan and Code

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-bim-apartment.webp" width="1600" height="1000" alt="A building document open with the 2D Plan beside the 3D view and Building Inspector in light mode" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-bim-apartment-dark.webp" width="1600" height="1000" alt="A building document open with the 2D Plan beside the 3D view and Building Inspector in dark mode" loading="lazy">
<figcaption>A building document showing the 2D Plan and 3D viewport side by side with live room areas in the Inspector.</figcaption>
</figure>

Only for buildings. **2D Plan** draws and edits the open floor plan and the other
drawing views.

**Code** is the building's HXON text. What you type is checked as you go, and changes
the building when you choose **Apply** (Ctrl+Enter). **Revert** drops it. **Format**
lays the text out the standard way, and Apply then takes it over. The panel says whether
the text is in sync, being checked, not applied or in error. Click an error to go to its
line. Ctrl+click a reference to jump to what it names.

### 3D

The viewport. See [The 3D viewport](viewport.md).

### Inspector

<figure class="manual-figure">
<video class="manual-clip shot-light" autoplay loop muted playsinline controls width="1600" height="1000" poster="/clips/basic-scene-editing.webp">
<source src="/clips/basic-scene-editing.webm" type="video/webm">
<source src="/clips/basic-scene-editing.mp4" type="video/mp4">
</video>
<video class="manual-clip shot-dark" autoplay loop muted playsinline controls width="1600" height="1000" poster="/clips/basic-scene-editing-dark.webp">
<source src="/clips/basic-scene-editing-dark.webm" type="video/webm">
<source src="/clips/basic-scene-editing-dark.mp4" type="video/mp4">
</video>
<figcaption>Adding a scene object, editing its properties in the Inspector, and renaming it in the Hierarchy.</figcaption>
</figure>

The selected object's properties. With nothing selected it says "Select an
object to edit its properties."

- **Scene objects** have these sections, from the top: Object (Name), Transform
  (Position X and Y), Geometry (Width, Height and Depth in metres), Rendering
  (Visible, Colour as `#RRGGBB`, Finish, Metallic, Roughness) and Physics
  (Collision, Dynamic body, Mass in kg). Sections that do not apply to an object
  are left out, and some kinds add their own. Edits are undoable.
- **Assemblies** selected in the tree show their part count and path, with
  **Frame assembly**, **Hide assembly** or **Show assembly**, and **Isolate
  assembly**.
- **CAD parts** add buttons for the feature commands that apply: Create sketch,
  Sketch on face, Extrude, Pocket, Fillet vertical edges, Create sheet base,
  Create edge flange, Export flat DXF and SVG, and the selected face or edge.
  While a sketch is being edited: Add rectangle, Clear sketch, **Apply sketch**
  and **Cancel sketch**. When a recompute cannot find a face or edge it used, the
  Inspector offers the candidates to choose from. See
  [CAD documents](../concepts/modelling/cad-documents.md).
- **Parts with mates** say whether they are still free to move and offer
  **Make ... joint** when the mates describe one. See
  [Assemblies and mates](../concepts/modelling/assemblies-and-mates.md).
- **Workers** show their job steps with Add step, Remove step, Move step up and
  Move step down.
- **Script-owned objects** show where each value comes from and **Revert object
  overrides**.
- Projects with a UI extension (the picking station) add their own rows and
  buttons here.

### Extrusions

The extrusion library, opened by **Add > Extrusion library…** in the Hierarchy.

- Search, or filter by series and type, then pick a part to preview it. A cut length
  can have a unit, such as `1.2 m`.
- **Insert part** adds it, and **Repeat last** adds the same part again. An accessory
  can be mounted to a slot or an end of a profile.
- **Build rectangular frame…** makes a whole frame, in a new tab when you choose
  **Create new frame project…**.
- **Cut list & BOM…** lists the parts to buy and cut, plans the stock bars, and
  exports CSV files.
- **Motedis product catalog…** opens the supplier's catalog.

Extrusions can be added only to scene documents. In others the panel says why and
offers **New scene**.

### Cutting Plan

How to cut sheet parts from stock sheets, for projects that make them, such as the
picking station. The plan is a file beside the project, named after it with
`.sheet.json` added. Open the panel from **Panels** in **More**. While it is closed,
an existing plan is shown at the bottom of the Inspector instead.

- Without a plan, **Create cutting plan** makes the file, with one stock sheet and no
  parts. Save a new document first. Parts are added by editing the file; **Reload
  plan file** reads it again.
- The drawing shows the parts numbered, the cuts in red and the reusable remnants in
  green. **Validate** checks the plan. **Export CSV…** and **Export SVG…** ask where to
  save.
- **Changes are saved immediately**, separately from the document. The panel has its
  own Undo and Redo.
- **Show operations** follows real sheets: **Register sheet…** records one you have,
  with its measured size; **Allocate** and **Release** reserve it for the plan;
  **Confirm completed cutting…** records the cut after asking, and **Revert last cut**
  takes that back.

### Machine

Design positions for every movable joint, under **MACHINE CONTROL**. It opens
in front automatically when a project with movable joints opens.

- Each linear axis has a slider and a field in millimetres. Each rotary axis has a
  dial, a horizontal scrubber that turns endlessly, and a field in degrees.
- Type a position and press Enter or **Apply**. One outside the travel is refused,
  with the reason in red at the top of the panel.
- **Min**, **Max**, **Reset** (the initial position) and, where it differs, **Zero**
  move the axis there.
- Hold Shift while dragging for one-tenth sensitivity. With the keyboard, the arrows
  step, Shift+arrows step finely, Page Up and Page Down step far, and Home and End go
  to the limits.
- An axis with fixed positions, such as a selector, snaps to them. **Turn freely**
  lets it stop in between.
- The axis of the selected part is highlighted.
- **Inspect** beside an axis frames its moving part and cuts away the near half
  of the view. **Flip side** reverses the cut; **Close section** returns to the view
  and camera you had before.
- **Save as initial** makes the pose shown now the one **Reset** returns to. Undo
  restores the previous one.
- Joints that follow another axis (screws, belts, closed loops) have no control of
  their own. They are listed under **Joints that move with the others**.

Slider drags preview live and become one undo step when you release. These are
design positions, not machine commands. The panel is read-only while a simulation
exists, with a **Stop** button beside the reason, or while a setup script owns the
machine. During a simulation each axis shows its **Live** position beside the design
one. Machines with a guarded enclosure also show
door preview controls here, and in Simulate the guard's state. See
[Machine-axis views](../concepts/motion/machine-axes.md).

### Sensors

The robots and sensors in the document, and the simulation's configuration.

- Problems, such as a camera or laser that has stopped, are at the top in red.
- **ROBOTS** lists the configured robots; click one to select it. **Add robot** adds
  one in a scene without an assembly.
- **PHYSICS** names the backend, with a choice of **Test backend** or **MuJoCo**.
- **DEVICES** lists the robot's sensors. **LiDAR**, **IMU** and **Camera mount** add
  one; **Remove** removes the selected one, whose settings appear below. While
  simulating, each shows its latest reading. See [Sensors](simulate.md#sensors).
- **PREVIEW FIDELITY** sets what **Preview** in the toolbar runs.
- **SIMULATION** has **Apply**, or **Rebuild** once a simulation has been built.
  It is the filled button only while a simulation exists and has changes waiting;
  the top of the panel then says "Pending changes · rebuild required". Without a
  simulation there is no need to press it, because Play builds the current
  configuration. Use the toolbar to play, pause, step, reset and stop, and to undo
  and redo.
- For a script-owned setup, **SIMULATION** also has **Undo**, **Redo**, **Run**,
  **Pause**, **Step**, **Reset** and **Stop**, and the panel adds
  **Reload script**, **Enable overrides** or
  **Disable overrides**, **Revert simulation**, **Remove stale**, and per-sensor
  rate and revert buttons. Each value is marked as coming from the script or an
  override.

Remote robots (from `--robot`) are shown read-only.

### Mission

In Simulate, for projects with a mission. See
[Simulating](simulate.md#missions-and-jobs).

### CNC

The machining or print program and its controls, and the real printer for print
projects. See [Simulating](simulate.md#cnc-and-print-programs) and
[A real printer](simulate.md#a-real-printer). It is part of the Simulate layout.

### Inspection camera

In Simulate only: a second live view of the assembly. See
[Simulating](simulate.md#the-inspection-camera).

### Console

The editor's log, under **CONSOLE**: every command result, warning and error,
newest at the bottom. It keeps the last 1000 lines and follows new output until
you scroll up. Select text with the mouse and copy it with Ctrl+C, or use
**Copy all**. Stale project edits are listed at the top with **Discard stale
edits**.

### Telemetry

Under **TELEMETRY**: a plot of the editor's own frame time, the physics step number
and simulated time, and, for each simulated worker, its current step, the zones it
is in and its distance from each robot. See [Telemetry](simulate.md#telemetry).

## See also

- [The editor and projects](../concepts/platform/editor-and-projects.md)
- [NativeKit and UIKit](../concepts/platform/nativekit-and-ui.md): the widgets
  and dock the editor is built from
- [Commands and shortcuts](commands.md)

## Open questions

- **The Project panel is unreachable.** A `project` panel is registered
  (`createWorkspaceModel` in `app/src/Main.hx`) but is in neither default layout
  nor the **Panels** menu (`app/core/src/ui/EditorWorkspaceLayout.hx`), and nothing
  opens it; variants are reachable only from the card in the 3D view.
- **Add menu sections.** `app/README.md` ("Workers in scene documents") says
  **Worker** is under **People** in the **+** menu; the menu has no People
  section, and **Worker** is directly in it
  (`app/src/editor/SceneAddMenu.hx`).
