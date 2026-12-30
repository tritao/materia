---
title: Simulating
description: Run a machine in simulation with Play, Pause, Step, Reset and Stop; follow missions and CNC jobs; choose project variants; record a session.
status: draft
---

# Simulating

Pressing **Play** turns the open scene into a running simulation: the assembly
becomes a robot model, the parts become physics bodies, and whatever the
project carries (a mission, a CNC or print program, joint tracks) starts
driving it. What gets built, and at which fidelity, is explained in
[Simulation worlds](../concepts/execution/simulation-worlds.md) and
[Fidelity levels](../concepts/execution/fidelity.md).

## Design and Simulate

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-simulate-running.webp" width="1600" height="1000" alt="Materia in Simulate mode while a MuJoCo physics simulation is running with the Sensors panel" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-simulate-running-dark.webp" width="1600" height="1000" alt="Materia in Simulate mode (dark theme) while a MuJoCo physics simulation is running with the Sensors panel" loading="lazy">
<figcaption>Simulate layout during an active MuJoCo run, with transport controls, Sensors panel and live status bar.</figcaption>
</figure>

The editor has two modes, **Design** (Ctrl+1) and **Simulate** (Ctrl+2). They
are layouts, not states: you can look at the Simulate layout without a
simulation, and switching back to Design does not stop one. To edit again, press
**Stop**. See [The workspace](workspace.md#modes).

A simulation exists from the first Play or Step until Stop. While it exists:

- the lower toolbar row is tinted and the 3D view shows the simulated
  positions;
- adding, deleting, moving and renaming objects, Machine panel positions and
  variant selection are disabled. The Hierarchy and Inspector say "Simulation
  active. Press Stop to edit." with a **Stop** button beside it;
- visibility, the camera and every view option still work;
- saving writes the design state, never the simulated poses.

## The transport controls

<figure class="manual-figure">
<video class="manual-clip shot-light" autoplay loop muted playsinline controls width="1600" height="1000" poster="/clips/design-simulate-loop.webp">
<source src="/clips/design-simulate-loop.webm" type="video/webm">
<source src="/clips/design-simulate-loop.mp4" type="video/mp4">
</video>
<video class="manual-clip shot-dark" autoplay loop muted playsinline controls width="1600" height="1000" poster="/clips/design-simulate-loop-dark.webp">
<source src="/clips/design-simulate-loop-dark.webm" type="video/webm">
<source src="/clips/design-simulate-loop-dark.mp4" type="video/mp4">
</video>
<figcaption>Switching from Design to Simulate, running and pausing physics, and stopping back to Design.</figcaption>
</figure>

The transport buttons are in the middle of the lower toolbar row. In a
scene owned by a setup script, the Sensors panel has them too, except Preview.

| Button | Shortcut | What it does |
|---|---|---|
| **Play** | F5 | Builds the simulation if needed, runs it, and switches to Simulate. |
| **Pause** | F5 | Freezes time and keeps the simulation. Shown in place of Play while running. |
| **Preview** | none | Runs at the fidelity chosen under **PREVIEW FIDELITY** in the Sensors panel. It starts at the first level the project supports, in the order Kinematic, Ideal, Physical; levels it cannot use are disabled, with the reason below them. Kinematic moves the geometry only, without physics, and currently supports only single-machine print jobs. |
| **Step** | F10 | Builds the simulation if needed and advances it by one step. Disabled while running. |
| **Reset** | Shift+F5 | Returns the simulation to its starting state and stays in Simulate. |
| **Stop** | F8 | Discards the simulation, returns the scene to its design pose, and switches back to the mode you were in before Play. |

The button tooltips show the current shortcuts, including any you changed.

**Building.** The first Play or Step builds the simulation in the background.
The transport area shows a spinner, the current phase and **Cancel**; the rest
of the editor stays responsive. If the build fails or Play is refused, the reason
appears in the Console and in red on the status bar, and nothing is replaced.
Click the status bar message to open the Console.

**Stopping** also takes a moment: the transport area shows "Stopping
simulation…" until it is done.

Switching to another document tab, or opening a document in a new one, also
discards the simulation and returns to Design. The Console logs "Simulation
stopped". The editor asks before you switch tabs: **Stop and switch** or **Keep
running**.

**Rebuild pending.** If the configuration changes while a simulation exists
(for example a sensor setting), the state chip and status bar add "rebuild
pending". Play and Step rebuild first; **Apply** or **Rebuild** in the Sensors
panel rebuilds without running. A failed rebuild keeps the running simulation.

Two more commands are in the command palette only:

- **Simulation: Emergency Stop** asks every simulated robot to stop.
- **Simulation: Reset Fault and Retry Mission** recovers a failed mission, when
  the failure allows it.

### Geometry preview

**Preview** at the Kinematic level opens a geometry preview: the program moves the
model, without physics. The state chip reads "Kinematic · geometry only".

- F5 pauses and resumes the preview, and **Stop** ends it.
- **Geometry time** in the Sensors panel moves to another moment. **Close preview
  and start physics** beside it starts a real simulation instead.
- The Machine panel's axes and the project variants are locked until you press
  **Stop**.

### Physics backend

Simulations use MuJoCo by default. The Sensors panel switches between
**MuJoCo** and **Test backend** (a simpler deterministic backend used by
automated checks); the change applies on the next rebuild. The status bar names
the active backend.

## What the status bar and chip show

The **state chip** beside the transport buttons reads **Design**, **Paused**
or **Running**, followed by the fidelity level while a simulation exists, for
example "Running · Physical". While a mission runs or has failed it shows the mission's state
instead, such as "Step 3 / 12 · pick", "Homing X", "Mission complete" or
"Mission failed", with a red dot for a failure.

The **status bar** shows, on the left, the same mission state in more detail
(for example "Homing X · finding switch", or the failure message), a simulation
error in red, or the reason the last command was refused. On the right it shows Design, Paused or Running, the
backend, and the robot world's state. See
[The workspace](workspace.md#the-status-bar).

## Missions and jobs

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-machine-control.webp" width="1600" height="1000" alt="A CNC mill project with the scene controls card in the 3D view and Machine Control axis sliders on the right" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-machine-control-dark.webp" width="1600" height="1000" alt="A CNC mill project (dark theme) with the scene controls card in the 3D view and Machine Control axis sliders on the right" loading="lazy">
<figcaption>A generated machine project showing the draggable scene controls card with mission status and the Machine Control axis sliders.</figcaption>
</figure>

A project can carry a **mission**: an ordered list of steps for its robots,
such as picks, places and moves. Projects with a mission show a card in the 3D
view with the mission's status and **Show steps**, and Simulate opens the
**Mission** panel.

The Mission panel shows:

- the status: startup (homing), the current step and loop, completion or the
  failure;
- one button per robot program when the cell has several controllers; pick one
  to follow it;
- the list of steps, each marked Current, Done or Failed. Click a step to
  select its target part and see its connector. The list follows the current
  step until you scroll; **Follow current step** resumes following.

Steps are read-only here; they come from the project's code. A mission failure
is also written to the Console.

**After a failure** the panel offers **Retry step** and **Restart mission**, and
gives the reason when a retry is not possible. A failed CNC job offers only
**Restart mission**.

A CNC job can be named as a machining mission. The Mission panel then shows its
label and state with **Open CNC program**. A job marked as a kinematic preview
says "Kinematic preview · motor loads are not qualified." See
[Execution plans](../concepts/motion/execution-plans.md) and
[Process vs. robot](../concepts/process/process-and-robots.md).

## CNC and print programs

Projects with a machining or print program show it in the **CNC** panel, under
**CNC PROGRAM** or **SIMULATED PRINT**. These controls drive only the simulation. A
print project has a separate **REAL PRINTER** section above them; see
[A real printer](#a-real-printer).

Before Play the panel lists the program with "Ready · Play to start". While it runs:

- the listing follows the current line until you scroll or pick a line; **Follow
  current line** resumes following;
- the status line shows Ready, Running, Paused, Held or Completed, the line
  number and the speed override;
- **Hold** stops the feed while simulated time runs on, and **Resume** carries on.
  To stop time as well, use **Pause** in the toolbar;
- click a line, then **Restart at line N** to continue from there. The panel says
  which line motion starts on, or why it cannot restart. Print programs cannot
  restart at a line;
- the **Speed override** slider scales the feed from 5% to 100%, and the **100%**
  button returns to the programmed feed. Both are disabled for print programs,
  which show the reason;
- after a failure the status names the problem and the line, with **Reset
  program** and **Technical details**.

A print job needs a machine with heaters. Without one the simulation runs, but
does not print, and the panel says so.

See [Toolpaths](../concepts/process/toolpaths.md) and
[Stock and material removal](../concepts/process/stock.md).

### A real printer

The 3D printer example can talk to a Klipper printer through Moonraker. Set its
address, and optionally a `printer.cfg`, under **Editor Settings > Machine >
Printer**; **Open printer settings** in the CNC panel goes there.

The **REAL PRINTER** section of the CNC panel shows the connection, the printer's
state, the file, its progress and the temperatures, with errors in red. Its buttons
follow the printer's state, and a disabled one gives the reason when you hover over
it. The same actions are in the command palette under **Printer:**.

- **Connect** and **Disconnect** open and close the link. A print goes on without
  it.
- **Upload & print…** sends the program and starts it.
- **Pause print**, **Resume print** and **Cancel print…** act on the machine, not on
  the simulation.
- **Printer: Upload G-code** (palette only) stores the file on the printer without
  starting it.
- **Printer: Install Klipper config…** (palette only) replaces the printer's
  `printer.cfg` and restarts its firmware. The previous file is kept beside it as
  `printer.cfg.<date>_<time>.bak`. It is refused while printing.

**Actions that ask first.** Upload and print, install and cancel open a question
that says what will happen, with **Go back** and a button named after the action.
The question for a print names the file, the printer and the highest hotend and bed
temperatures in the program. Check that the bed is clear before you confirm.

**When the link is lost** the editor keeps trying to reopen it; **Reconnect** tries
at once. Pausing and cancelling stay available from the last known state. A first
connection that gets no answer ends with an error. **Dismiss** clears an error of the
link or of an action, not a problem the machine itself reports.

The Console logs changes of state and the results of actions, not every temperature.
Failures also appear on the status bar.

**Mirror.** **Printer: Mirror the machine in the model** (palette only) moves the
model to the printer's reported position. It needs a connection and a print project,
and no simulation or preview. An axis that the printer moves past its limit in the
model stays at the limit, with a message. Mirroring stops, and says why, when you
bring another document to the front, start a simulation or preview, or disconnect.
The model then returns to its design pose.

## Project variants

Some projects offer alternative scenes: machine **configurations** or design
**studies**. When a project has them, the card in the 3D
view shows one drop-down per kind. Choose an entry to rebuild the scene with
it. Only one variant is installed at a time; picking a study does not keep the
chosen configuration.

The card names the active variant and describes it. **Describe other variants**
lists what the others are, so you can compare them without loading them.

The rebuild runs in the background with a spinner and **Cancel**. A failure or
cancellation keeps the current scene, and the lists go back to the variant that is
loaded. A failure is shown in red with **Try again**. Variants are locked while a
simulation or geometry preview exists; **Stop** beside the reason ends it.
A scene opened from a prebuilt `.mtrg` has only the variant it was built with.
The chosen variant is saved with the document.

## The scene controls card

Projects with assembly views, variants or a mission show a card over the 3D view. It
holds the view list with **Reset view** and **Save current view**, **Explode &
procedures**, the variant lists and the mission's status.

- Drag its header to move it to another corner of the view.
- Click the arrow, or double-click the header, to fold it. Play folds it and Pause or
  Stop unfolds it. A folded card still shows the mission's status while it runs.
- The corner and whether it is folded are remembered.

Views, explode and procedures are locked during a simulation.

## The inspection camera

In Simulate, **Camera** in the viewport toolbar opens a second live view of an
assembly, docked with the right-hand panels. It needs a project with an
assembly; other scenes show a message instead.

- Choose one of the assembly's views from the list, before or during a
  simulation. The main viewport keeps its own view. The camera does not follow
  the selected part.
- Orbit and pan with the usual viewport gestures; the wheel or **Zoom +** and
  **Zoom -** change the lens, with the zoom shown between them. **Reset view** returns to the default view. It is
  under **Explode & procedures** while editing, and beside the view list while a
  simulation exists. Explode and procedures themselves need **Stop** first.
- **Picture in picture** moves the view into a corner of the main viewport;
  **Dock** puts it back in a panel. The close button, or Escape while the focus is
  inside, closes it. Explode and procedures are only in the docked panel.
- It follows a geometry preview as the main view does.
- A view anchored to a part follows that part's position but keeps its own
  orientation; other views stay where they are. Each view can hide its own set
  of parts, and the camera never changes the selection or the document.

The camera closes when you leave Simulate and reopens when you return, unless you
closed it yourself.
`--inspection-camera` opens it on entering Simulate.

## Sensors

The **Sensors** panel lists the document's robots and sensors and edits the selected
sensor. Adding and editing are for scene documents. The sensors of a generated
machine are listed as "defined in the project", and cannot be edited here.

- **LiDAR**, **IMU** and **Camera mount** add a sensor to the selected robot. A
  camera mount only marks a place, "(mount only)": it gives no image. Only cameras
  declared by a project do.
- **Mount X**, **Mount Y** and **Mount Z** place it, in metres. **Roll**, **Pitch**
  and **Yaw** turn it, in degrees: roll about X first, then pitch about Y (-90° to 90°), then yaw about Z.
- A LiDAR's start angle and field of view are in degrees.
- An update rate of 0 Hz means every simulation step.
- When several sensors share a mount, **Moves with** names the others.

While simulating, each sensor shows its latest reading and how old it is, such as a
LiDAR's nearest distance. A project's cameras and laser profilers show their state,
but not their picture. Problems are listed in red at the top of the panel.

## Telemetry

The **Telemetry** panel plots the *editor's* own frame time, not the simulation's
speed, over the last 240 frames. Below it are the physics step and simulated time,
and a section for each worker. The panel scrolls when they do not fit.

## Workers

Scenes with human workers show each worker's current step, zones and distance
from each robot in the **Telemetry** panel while the simulation runs. Failures and
warnings are red. The two
worker examples on the Start page start running as soon as they open.

## Session recordings

`--record` writes a session recording, a JSON-lines file under
`app/build/recordings/`, or `--record=PATH` to choose the file. It records
window events and every command, selection change and property edit, with the
command line and window size at the start and the exit code at the end. It is
for reproducing what someone did in the editor, not a recording of the
simulation: there is no simulation playback or export in the editor.

## See also

- [The editor and projects](../concepts/platform/editor-and-projects.md#modes-and-play)
- [The robot runtime](../concepts/execution/robot-runtime.md)
- [Commands and shortcuts](commands.md)
