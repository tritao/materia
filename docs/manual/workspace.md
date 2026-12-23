---
title: The workspace
description: The editor window, its toolbar and status bar, the dock layout, and what every panel shows.
status: draft
---

# The workspace

The editor window has a two-row toolbar at the top, a status bar at the bottom,
and between them a dock of panels that you can rearrange.

## The toolbar

**Top row (file).** From left to right: **New**, **Open**, **Save**, **Undo**,
**Redo**, the open documents, and **More**. **Save** is filled while the document
has unsaved changes.

- With one document open, the bar shows its path, or the project manifest for a
  generated scene, with `*` when there are unsaved changes. A path too long for
  the bar is shortened from the left; hover over it to see all of it.
- With several open, each has a tab with its file name, a dot when it has
  unsaved changes, and a close button. The **+** button (Ctrl+T) adds an empty
  tab. See [Document tabs](start-and-projects.md#document-tabs).
- **More** opens a menu with Save As, Export STEP, Undo, Redo, Frame selected,
  Fit all, Reset perspective view, the three lighting presets, Toggle grid,
  Viewport overlays, Toggle dark theme, Show Start page, Open command palette,
  Editor Settings..., a **Panels** section, and Reset workspace. See
  [Closing and reopening panels](#closing-and-reopening-panels).

Menus that list commands show each command's current shortcut and a check mark
beside options that are on.

**Bottom row (mode and simulation).** From left to right: the **Design** and
**Simulate** mode buttons, the transport controls (**Play** or **Pause**,
**Preview**, **Step**, **Reset**, **Stop**), a state chip, and **Frame**. Hover
over a transport button to see what it does and its shortcut, if it has one. The
chip reads **Design**, **Paused** or **Running**, or the mission's state while
one runs, with "rebuild pending" when the scene changed since the simulation was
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
- **Runtime**: Design, Paused or Running (with "Rebuild pending"), the physics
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
Inspector, Sensors, Machine, Console or Telemetry. A check mark shows which are
open. The panel returns beside the panels it usually sits with and the rest of
the layout stays as it is; choosing one that is already open brings it to the
front. The palette has the same commands as **Show Console**, **Show Machine**
and so on. Mission and CNC are not in the list; if you close one, **Reset
workspace** brings it back.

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

With the tree focused: Up and Down move the selection, Left and Right collapse
and expand, Home, End, Page Up and Page Down jump, F2 renames, and Space shows
or hides the selected row.

**In a part document** (`.part.hxd`) the panel is headed **PART** and starts with
the tree of the part's features. The modelling tools for the current sketch or
face are below it, under **PART TOOLS**. In a short panel the tools scroll and the
tree keeps at least three rows. Messages about a sketch or a refused edit appear
between the two.

While a simulation exists the panel says "Simulation active. Press Stop to
edit." with a **Stop** button beside it, and editing commands are disabled;
visibility still works. The Inspector shows the same hint and button.

### BIM

The building model editor: **Spatial** and **Types** trees with the selected
object's or type's properties, and its own **Undo BIM** and **Redo BIM**. It is
empty unless the document has a BIM model (the `--demo` scene has one).

### 3D

The viewport. See [The 3D viewport](viewport.md).

### Inspector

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
  and Cancel. When a recompute cannot find a face or edge it used, the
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

### Machine

Design positions for every movable joint, under **MACHINE CONTROL**. It opens
in front automatically when a project with movable joints opens.

- Each linear axis has a slider, a number field in millimetres with **Set**,
  and **Min**, **Max** and **Initial**.
- Each rotary axis has a dial, a horizontal scrubber that turns endlessly, and
  a number field in degrees with **Apply** and **Reset**. Hold Shift while
  dragging for one-tenth sensitivity.
- **Inspect** beside an axis frames its moving part and cuts away the near half
  of the view. **Flip side** reverses the cut; **Close section** removes it.
- **Save current pose as initial** makes the current joint positions the
  machine's starting pose.
- Joints that follow another axis (screws, belts, closed loops) move with it
  and have no control of their own.

Slider drags preview live and become one undo step when you release. These are
design positions, not machine commands. The panel is read-only while a
simulation exists ("Stop simulation to edit these design positions") or while
a setup script owns the machine. Machines with a guarded enclosure also show
door preview controls here, and in Simulate the guard's state. See
[Machine-axis views](../concepts/motion/machine-axes.md).

### Sensors

The robots and sensors in the document, and the simulation's configuration.

- **ROBOTS** lists the configured robots; click one to select it.
- **SENSORS** lists its sensors. **LiDAR**, **IMU** and **Camera** add one;
  **Remove** removes the selected one. The selected sensor's settings appear
  below.
- **PHYSICS** names the backend, with a choice of **Test backend** or **MuJoCo**.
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

In Simulate, for projects with a machining or print program. See
[Simulating](simulate.md#cnc-and-print-programs).

### Inspection camera

In Simulate only: a second live view that follows a part. See
[Simulating](simulate.md#the-inspection-camera).

### Console

The editor's log, under **CONSOLE**: every command result, warning and error,
newest at the bottom. It keeps the last 1000 lines and follows new output until
you scroll up. Select text with the mouse and copy it with Ctrl+C, or use
**Copy all**. Stale project edits are listed at the top with **Discard stale
edits**.

### Telemetry

Under **TELEMETRY**: a frame-time plot, the physics step number and simulated
time, and, for each simulated worker, its current step, the zones it is in and
its distance from each robot. The plot has data only in the `--demo` scene.

## See also

- [The editor and projects](../concepts/platform/editor-and-projects.md)
- [NativeKit and UIKit](../concepts/platform/nativekit-and-ui.md): the widgets
  and dock the editor is built from
- [Commands and shortcuts](commands.md)

## Open questions

- **No shortcut for Reset workspace.** `app/README.md:13-14` lists a keyboard
  shortcut for workspace reset; `workspace.reset` is registered without one
  (`DockWorkspaceCommands` in
  `haxeon/packages/ui/src/docking/DockWorkspaceModel.hx`).
- **The Project panel is unreachable.** A `project` panel is registered
  (`createWorkspaceModel` in `app/src/Main.hx`) but is in neither default layout
  nor the **Panels** menu (`app/src/EditorWorkspaceLayout.hx`), and nothing
  opens it; variants are reachable only from the card in the 3D view.
  `app/README.md:731` says the selectors are in "the viewport card or Project
  panel".
- **Add menu sections.** `app/README.md:774` says **Add → People → Worker**; the
  menu has no People section, and **Worker** is directly in it
  (`app/src/editor/SceneAddMenu.hx`).
- **Telemetry plot.** The frame-time plot is filled only with generated sample
  data in demo mode (`app/src/editor/TelemetryPanel.hx`); otherwise it
  stays empty.
