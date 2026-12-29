# Usability: printing, printer link, sensors, cameras and live displays

Scope: print jobs and the link to a real Klipper printer; the Sensors and Telemetry panels; the
inspection camera; simulated cameras and laser profilers; and live displays. The CNC panel's own
controls and the preview levels are in [USABILITY_MACHINE.md](USABILITY_MACHINE.md), and general
basics are in [USABILITY_BASICS.md](USABILITY_BASICS.md).

**Method.** Audited by reading the code at `7b97c6f8f1` on 2026-12-23. The editor was not run,
nothing was built and no tests were run. Findings marked *trace* depend on a sequence of calls, on
layout, or on how a real printer answers: reproduce them before fixing.

**Status updated 2026-12-23**, after waves 14 (`a016a9ea03`) and 15 (`bedf80a0c6`). All P0 items are
**Done**. Of the P1 items, 2, 4, 10 and 13 have parts left and the rest are **Done**. The fixes were
read in the code; they were not tried in the editor or on a real printer. The scenarios in section 4
are not written as journeys. The P2 items are still open. Descriptions, line numbers and "Today"
predictions say how the code was at the audit.

Paths are relative to `app/src/`. "Moonraker" files are in
`robotics/processkit/haxe/processkit/moonraker/`.

**What exists today:**

- There is no slicer: no slice settings, layer preview, or time and filament estimate. A print is
  G-code made by the project's generator, shown in the CNC panel.
- The real printer has a **REAL PRINTER** section with buttons in the CNC panel, 13 command palette
  entries and two settings. At the audit it had only eight palette entries and a line of text.
- Simulated camera frames and laser profiles go only to missions. Sensors shows their state and
  failures, but not the pictures.

## Summary

| ID | Problem | Area | Status |
|---|---|---|---|
| P0-1 | One slow or refused request drops the link, and Cancel with it | Printer | Done |
| P0-2 | **Send to printer** starts printing, and **Install config** restarts the firmware, without asking | Printer | Done |
| P0-3 | After a config install, live status never comes back | Printer | Done |
| P0-4 | A print that fails on the machine does not say why | Printer | Done |
| P0-5 | Setting **Rotation W** to 0 can close the editor | Sensors | Done |
| P0-6 | A half-edited rotation or duplicate name saves a scene that will not reopen | Sensors | Done |
| P0-7 | After changing a sensor's mount, its fields edit the old mount | Sensors | Done |
| P0-8 | In an assembly, the Sensors panel adds a separate robot, and can break Play | Sensors | Done |
| P0-9 | **Camera** adds a sensor that never produces an image | Sensors | Done |
| P0-10 | LiDAR rays are drawn in the wrong directions | Sensors | Done |
| P0-11 | The inspection camera ignores a geometry preview | Camera | Done |
| P1-1 | The real printer is hard to find and has no controls on screen | Printer | Done |
| P1-2 | Printer messages go only to the Console, and flood it | Printer | Done |
| P1-3 | Printer commands do not follow the printer's state | Printer | Done |
| P1-4 | **Mirror** overwrites the shown pose and can stop silently | Printer | Done |
| P1-5 | A print job without heaters is skipped silently | Printing | Done |
| P1-6 | Sensor sliders cover up to ±1,000,000 m | Sensors | Done |
| P1-7 | Angles are in radians, and rotation is a raw quaternion | Sensors | Done |
| P1-8 | Mount choices can jump links, and Undo does not restore them | Sensors | Done |
| P1-9 | Sensors shows no readings, and problems appear at the bottom | Sensors | Done |
| P1-10 | Camera frames, laser profiles and laser failures are invisible | Vision | Partly done (status + failures in Sensors & status bar; image/profile preview open) |
| P1-11 | Picture in picture is cramped and cannot be closed | Camera | Done |
| P1-12 | Telemetry does not scroll and shows raw numbers | Telemetry | Done |
| P1-13 | Live displays fail silently and ignore the simulation | Displays | Done |

P2 items are in section 3.

## 1. P0: unsafe, broken or misleading

### P0-1. One slow or refused request drops the link (*trace*)

- The HTTP client allows 2 seconds per request, uploads included (`MoonrakerClient.hx:76`,
  `324`, `341`). A large G-code file on slow Wi-Fi can take longer.
- Any timeout or error status becomes a permanent `fault` (`295-300`, `319`, `365-367`). So one
  refused Pause ends the connection too.
- `poll` then closes both connections (`PrinterLink.hx:186-190`), and nothing reconnects.
- **Pause**, **Resume** and **Cancel** need a connection (`editor/PrinterCommands.hx:66-80`), so
  they go grey while the printer may still be heating or printing.
- Requests run one at a time, so Cancel waits behind an upload (`MoonrakerClient.hx:320`).
- If the printer answers Pause or Cancel only after its macro finishes, a slow macro also counts
  as a failure. Check this on a real printer.

**Fix.** Separate a refused request from a lost connection: report the first and keep the link.
Give uploads a timeout based on size, with progress, and use a longer one for printer actions.
Reconnect automatically, and let Cancel jump the queue.

**Done when.** A refused Pause shows its reason and Cancel still works. A 50 MB upload over a slow
link shows progress and completes.

### P0-2. Physical actions run without asking

- **Printer: Send to printer** uploads and starts the print: it always passes `print = true`
  (`editor/PrinterCommands.hx:50-56`). The name does not say so, and there is no upload-only choice.
- The file is always named after the assembly (`Main.hx:1149-1152`), so each send targets the same
  file on the printer.
- **Install Klipper config** uploads over `printer.cfg` and restarts the firmware
  (`editor/PrinterCommands.hx:57-65`, `ConfigInstaller.hx:46-57`). It makes no backup, and does not
  check whether a print is running.
- **Cancel print** has no confirmation either (`76-80`).

**Fix.** Offer **Upload** and **Upload and print…**. Confirm with the printer's address, file name,
and target temperatures. Block a config install while printing, and keep the previous file. Confirm
Cancel.

**Done when.** No single Enter in the palette can start heaters, restart firmware or end a print.

### P0-3. After a config install, live status never comes back

`summary()` returns the install result before it looks at the live state
(`PrinterLink.hx:163-165`). `configMismatches` is cleared only by the next install (`132`), not by
`connect` or `disconnect` (`76-109`). The CNC panel then says "Klipper runs the config that was
sent" for the rest of the session, through later prints and reconnects.

Action results have the opposite problem. "Print paused", "Sent …" and "Printing …" are stored in
`note` (`121`, `153-157`), but `summary()` shows `note` only before the first status (`166`). They
are therefore never shown.

**Fix.** Report install and action results once, as events, and keep the summary for live state.

**Done when.** After an install, the next temperature change is visible, and Pause confirms itself.

### P0-4. A failed print does not say why

Moonraker's `print_stats.message` is subscribed and parsed (`MoonrakerStatus.hx`, `message`), but
`summary()` leaves it out (`PrinterLink.hx:167-168`). A failure reads "error part.gcode 43 %,
hotend …" in the normal text colour (`editor/CncPanel.hx:180`).

After a lost link, the opposite happens: `error` stays until a later connect succeeds
(`PrinterLink.hx:97`). **Disconnect** cannot clear it, since it is disabled when not connected
(`editor/PrinterCommands.hx:46-49`).

**Fix.** Show the message in red with the state. Add **Reconnect** and **Dismiss** beside a link
failure.

**Done when.** A Klipper error's reason is visible without another program, and a stale one can be
dismissed.

### P0-5. Setting Rotation W to 0 can close the editor (*trace*)

A new sensor's rotation is `[0, 0, 0, 1]`. Each component is edited alone
(`SensorConfiguration.hx:529-532`), so W = 0 gives a zero-length quaternion. That is a natural
first step towards a 180° turn, and dragging the slider can also pass through it.

While Sensors is open, the selected sensor's annotations are rebuilt before each frame
(`Main.hx:1583-1597`). This normalizes the rotation, which throws for zero length
(`RobotKinematics.hx:83-85`, `Quat.hx:109`). Nothing catches it in the frame, so the host stops the
application (`haxeon/packages/ui/src/host/UiHostRuntime.hx:249-274`).

**Fix.** Edit rotation as one value (P1-7), and refuse an invalid one in the field. Also catch
annotation errors, so that a drawing aid cannot end the session.

**Done when.** No value typed or dragged in Sensors closes the editor.

### P0-6. A valid-looking edit saves a scene that will not reopen (*trace*)

Changing one rotation component gives a non-unit rotation, and two sensors can be given the same
name: the name check only refuses an empty one (`SensorConfiguration.hx:662-667`). Both are applied
at once. The panel reports the first problem as its last line (`editor/SensorPanel.hx:317-319`).

Saving does not run that check (`SceneCodec.hx:40`). Loading does, and throws
(`SensorConfiguration.hx:388`), so the whole scene is refused, not only the sensor.

**Fix.** Reject these edits in the field, with the reason. On load, keep the scene and mark the
sensor as invalid.

**Done when.** Any scene the editor saves can be opened again.

### P0-7. After changing a mount, its fields edit the old one

The position and rotation rows capture the frame the sensor has when they are built
(`SensorConfiguration.hx:522-533`). **Mount ownership** and **Mounted link** give the sensor another
frame (`546-593`). The panel rebuilds the rows only when the selected sensor or the model object
changes (`editor/SensorPanel.hx:301-308`), and neither does.

So choosing **Independent frame** and then editing **Mount X** moves the old *shared* frame. The
selected sensor stays put, and every other sensor on that frame moves. Selecting another sensor and
returning fixes it, which makes the cause hard to see.

**Fix.** Read `sensor.frame` inside each row's getter and setter, or rebuild the rows when the frame
changes.

**Done when.** After either mount change, Mount X moves only the selected sensor.

### P0-8. In an assembly, the panel edits a different robot (*trace*)

Generated projects start with an empty sensor configuration (`ProjectDocumentSession.hx:572`).

- **LiDAR**, **IMU** and **Camera** then add a sensor to a new one-link robot named
  `materia/robot`, at the origin (`SensorConfiguration.hx:186-200`), not to the machine on screen.
- While simulating, the machine's robot is listed as `assembly:…` and is clickable
  (`editor/SensorPanel.hx:80-91`). Selecting it creates a *new* robot with that ID and a LiDAR, as a
  document edit (`SensorConfiguration.hx:98-116`).
- The next build then has two robots with one ID, and is refused: "RobotWorld already contains…"
  (`ApplicationSimulation.hx:453`, `490`, `757-767`). Play keeps failing until Undo.

**Fix.** Selecting must never edit. List an assembly's robots and declared sensors read-only, and
disable the add buttons with "Sensors of this machine are defined in its project". Make **Add robot
configuration** a named action.

**Done when.** Clicking every row in Sensors leaves the document unmodified, and Play still works.

### P0-9. Camera adds a sensor that never produces an image

The button creates a sensor with no resolution or field of view, and its properties offer neither
(`SensorConfiguration.hx:230-236`, `456-507`). Simulated cameras are built only from sensors the
*project* declares (`ApplicationSimulation.hx:721-729`, `SimulatedCameras.hx:80-87`). The new camera
is accepted, listed, given noise and rate settings, and stays silent.

**Fix.** Remove the button until it works, or add resolution and field of view and connect it to
`SimulatedCameras`.

**Done when.** Every sensor that can be added reports data in a simulation, or is marked as
"mount only".

### P0-10. LiDAR rays are drawn in the wrong directions

The viewport spreads the rays over a full circle from angle 0
(`EditorPerspectiveViewport.hx:2232-2234`). The simulation uses **Start angle** and **Field of
view** (`robotics/robotkit/runtime/src/simulation_robot.cpp:677-684`). A 90° scan therefore appears
as a 360° one, with each distance drawn at the wrong bearing. The readings are right; the picture
is not.

**Fix.** Pass both angles to the annotation and use the simulation's formula, including its
`count - 1` spacing for partial scans.

**Done when.** A 90° scanner facing a wall draws a 90° fan that ends on the wall.

### P0-11. The inspection camera ignores a geometry preview (*trace*)

The panel passes `simulation.isActive()` as its state (`editor/InspectionCameraPanel.hx:72-74`),
which is false during a geometry preview. The viewport then ignores the preview's poses
(`EditorPerspectiveViewport.hx:1341-1348`). The main view includes the preview in the same call
(`Main.hx:1570-1576`). So the main view moves while the camera shows the design pose.

Explode and procedures also stay enabled there, although the main view locks them.

**Fix.** Use the same condition as the main view.

**Done when.** Both views show the same pose at every preview time.

## 2. P1: friction and discoverability

### P1-1. The real printer is hard to find and has no controls on screen

- All eight commands are palette-only (`editor/PrinterCommands.hx:41-85`), and the address is only
  in Editor Settings (`AppSettings.hx:80-88`). Nothing in the printer project mentions either.
- The only status is a line in the panel titled **CNC** (`Main.hx:2968-2971`). It appears only once
  a link exists, and that panel is not in the default Design layout.
- The CNC panel has no `workspace.show` command (`EditorWorkspaceLayout.hx:11-18`). In a project
  without a mission, closing it leaves no direct way back.
- The status sits directly above **Hold** and **Resume** (`editor/CncPanel.hx:285-286`), which
  control the *simulation*. Beside "Printer: printing …", they look like controls for the machine.

**Fix.** Add a **Printer** panel for projects with a print job: address, connection state,
temperatures, progress, message, and the P0-2 actions. Label the other controls **Simulated
print**, and add a show command for CNC.

**Status: Done**, as a **REAL PRINTER** section of the CNC panel rather than a panel of its own. The
simulation's controls are headed **SIMULATED PRINT**, and `workspace.show.cnc` exists.

### P1-2. Printer messages go only to the Console, and flood it

- Every rejection uses `log`, not `reportFailure` (`editor/PrinterCommands.hx:26`, `30`, `37`), so
  the status bar shows nothing. With the Console closed, Connect without an address appears to do
  nothing. The message names a settings path but does not open it.
- The summary includes rounded temperatures and progress, and is logged at every change
  (`Main.hx:1999-2007`). Heating to 210 °C can write hundreds of lines, and the Console keeps
  1,000 (`Main.hx:1170`), so useful messages are pushed out.

**Fix.** Report failures in the status bar, with **Open printer settings**. Log state changes only,
not temperatures.

**Status: Partly done.** Failures reach the status bar, and only state changes are logged. Open:
**Open printer settings**.

### P1-3. Printer commands do not follow the printer's state

- Pause, Resume and Cancel are all enabled whenever a link exists
  (`editor/PrinterCommands.hx:66-80`), including in `standby`. The state is known (`status.state`).
- `connected()` is true as soon as the connections are created, before the printer answers
  (`PrinterLink.hx:72-73`). Connecting and connected look the same to commands.
- Disabled palette entries give no reason.

**Fix.** Use explicit states: disconnected, connecting, ready, printing, paused, failed. Enable each
command from its state, and give the reason when disabled.

### P1-4. Mirror overwrites the shown pose and can stop silently

- Each update replaces the assembly's shown pose (`PrinterMirror.hx:13-22`,
  `ProjectDocumentSession.hx:1411-1421`). Turning Mirror off, or losing the link, leaves the model
  at the last position without a stale mark.
- The Machine panel stays editable, so the user and the printer move the same joints.
- A position outside a joint's limits, for example when parked, throws and turns Mirror off
  (`editor/PrinterCommands.hx:15-18`). Only the Console says so.
- Mirror can be on without a connection, and logs "The printer model follows the machine"
  (`81-85`).
- The link is shared by all tabs, but Mirror moves whichever document is active (`14-15`).

**Fix.** Show the mirrored pose as a temporary overlay with a **Live printer** badge and its age.
Tie it to one document, restore the design pose at the end, and clamp and mark out-of-range axes.

**Status: Partly done.** Mirror needs a connection and belongs to one document. It stops with a
message when a simulation or preview starts or another document comes to the front. Open: restoring
the design pose, clamping axes, and a badge with the pose's age.

### P1-5. A print job without heaters is skipped silently (*trace*)

If the machine has no heaters, the provider returns without a message
(`PrintSessionProvider.hx:39`). The CNC panel still shows the program with "Ready · Play to start"
(`editor/CncPanel.hx:182-194`), and Play runs a simulation that never prints.

**Fix.** Fail the build with "This print job needs a heated printer", or show that as the panel's
status.

### P1-6. Sensor sliders cover up to ±1,000,000 m

A number with a minimum and maximum gets a slider beside its field
(`haxeon/packages/ui/src/properties/PropertyEditor.hx:299-313`). The Sensors ranges are safety
limits, not useful ranges:

| Field | Range | Line in `SensorConfiguration.hx` |
|---|---|---|
| Mount X, Y, Z | ±1,000,000 m | 528 |
| Maximum range | 0.000001 to 1,000,000 m | 469-470 |
| Noise σ | 0 to 1,000,000 | 497-498 |
| Update rate | 0 to 10,000 Hz | 452-453 |
| Noise seed | 0 to 2,147,483,647 | 506-507 |

Touching a mount slider moves the sensor by kilometres. The sliders also take width from the fields
in a narrow dock.

**Fix.** Use plain fields for these, or separate a slider range from the limits. Keep sliders for
ray count and angles.

### P1-7. Units and rotation

- Start angle and Field of view are in radians (`SensorConfiguration.hx:480`, `489`), but the
  Machine panel uses degrees.
- Rotation is four quaternion components, X, Y, Z and W, set one at a time (`529-532`). Few users
  can turn a sensor 90° this way, and it causes P0-5 and P0-6.
- Mounts are in metres (`528`), while machine axes use millimetres.
- An update rate of 0 means every simulation step
  (`robotics/robotkit/runtime/include/robotkit_runtime.h:347`). It is the default, and reads as "off".
- Noise σ has no unit (`499`), although it depends on the sensor.

**Fix.** Show degrees, and roll, pitch and yaw edited as one rotation. Show 0 Hz as "Every step".
Give the noise unit per sensor kind, and a description for each row.

### P1-8. Mount choices can jump links, and Undo does not restore them (*trace*)

- Independent frames are found by ID without checking their link
  (`SensorConfiguration.hx:561-566`). Choose Independent on Base, change the link to Arm, choose
  Shared, then Independent: the sensor silently returns to **Base**.
- Undoing a link change selects the old link again (`576-593`), which makes a new frame instead of
  restoring the original shared one.
- "Shared frame" does not say which sensors share it, or that moving it moves them all.

**Fix.** Store the previous frame in the edit and restore exactly that. Match on link as well as ID.
Show "Shared with 2 other sensors".

### P1-9. Sensors shows no readings, and problems appear at the bottom

- The panel shows settings only. Readings appear only in the 3D view, and only for LiDAR
  (`EditorPerspectiveViewport.hx:2229`). IMU, encoder, switch and force values are shown nowhere.
- Diagnostics are the last content of a long scrolling panel, only the first is shown, and it starts
  with a code such as `RK_SENSOR_RATE` (`editor/SensorPanel.hx:317-319`). Collision warnings are
  below the simulation buttons (`220-221`).
- **Test backend** and **MuJoCo** do not show which is selected (`174-191`); only the heading does.
  Neither says that a rebuild is needed.
- The preview level and script controls are in the same panel, which pushes the selected sensor's
  properties below everything else.
- The remove button stays enabled with nothing to remove (`114-117`). On a read-only robot, the add
  and remove buttons are enabled, but their actions throw (`SensorConfiguration.hx:187`, `213`).

**Fix.** Put a **Live** value with its age on each sensor row, and errors beside their field and at
the top. Move the properties under the device list, and mark the selected backend.

### P1-10. Camera frames, laser profiles and laser failures are invisible

- No panel shows what a simulated camera or laser sees. `simulatedCameras()`
  (`ApplicationSimulation.hx:1120`) and `LaserProfileSessionProvider.host` (line 21) have no callers
  in `app/src`. The only aid is the `MATERIA_CAMERA_DUMP` variable (`SimulatedCameras.hx:142`), which
  prints poses.
- A laser failure stops all its lasers (`SimulatedLaserProfiles.hx:161`, `197-200`). The user sees
  it only if a mission later asks for a measurement (`205`).
- Setup errors use internal terms: "Rendered laser capture requires a synchronized localization
  host" means that the project must have exactly one mission
  (`LaserProfileSessionProvider.hx:40-46`).
- **Inspection camera** is a second 3D view, not a machine camera. In a cell with real cameras, the
  toolbar's **Camera** suggests otherwise (`Main.hx:3228-3233`).

**Fix.** Show the last colour, depth or profile frame for the selected sensor, with its time and
latency, and **Trigger** for cameras. Show laser failures there and in the status bar. Rename the
toolbar button **Second view**.

**Status: Partly done.** Sensors shows the state of cameras and lasers, and failures there and in the
status bar. Open: a preview of the picture or profile, and the toolbar button's name.

### P1-11. Picture in picture is cramped and cannot be closed (*trace*)

- The overlay is 180 to 360 px wide and 280 px high (`Main.hx:3355-3362`). The view list, **Reset
  view**, **Explode & procedures**, the tools and the caption leave little room for the picture.
- It sets no background or padding (`editor/InspectionCameraPanel.hx:111-115`), so its controls are
  drawn straight over the main 3D view.
- The tools row does not wrap (`158`; also Machine P1-7).
- The only way out is **Dock**, then closing the tab. After a visit to Design, the overlay returns
  (`29-32`, `Main.hx:3354`).
- The camera has no command, so it cannot be opened from the palette or by a shortcut.
- **Camera** is enabled without an assembly, and opens a panel that says to open one (`128`).
- **Zoom +** and **Zoom -** give no zoom level, and do nothing at their limits without saying so
  (`140-149`).

**Fix.** Give the overlay a surface, a one-line header with view, zoom, Dock and **Close**, and a
drag-to-resize edge. Add `scene.inspection-camera`, disabled with a reason when there is no assembly.

**Status: Done** for the surface, the wrapping tools, the zoom level and **Close**. Leftovers: the
resize edge, the command, and **Camera** being enabled without an assembly.

### P1-12. Telemetry does not scroll and shows raw numbers

- The panel is a plain column with a growing plot (`editor/TelemetryPanel.hx:164`), without
  scrolling. In the short bottom dock, several workers push rows out of sight (*trace*).
- Simulation time and worker distance are unrounded (`112`, `152`).
- "Frame time" is how fast the *editor* draws, but nothing says so. It is easy to read as the
  simulation or sensor rate.
- Frames are sampled only while the panel is shown (`184-207`), so opening it after a stutter shows
  nothing of it.
- "Zones:" is blank when a worker is in none (`145`). A dash is shown only when there are no signals.
- Worker failures share a line with the step, in normal text colour (`167-174`).

**Fix.** Scroll the content below a fixed-height plot. Round to 0.01 s and 0.01 m, label the plot
**Editor frame time**, and show failures in red.

### P1-13. Live displays fail silently and ignore the simulation

- A display with no driver gets no picture and no message
  (`editor/CosmeticThreadPresentation.hx:223-225`). The browser editor registers none
  (`Main.hx:1340-1344`).
- A binding to a joint that does not exist reads as 0 or "not pressed"
  (`editor/LiveControls.hx:14-23`), so a misspelt project looks like a working pendant.
- Displays read the *design* pose (`MachineControlModel.hx:26-31`). During a simulation, the pendant
  shows positions that the moving machine is not in.
- A pendant jog moves the design pose without the usual lock check, also during a simulation or a
  preview (`Main.hx:2021-2022`, `ProjectDocumentSession.hx:1300-1313`). It has no undo, and ignores
  linked joints silently.
- An error in a display driver is not caught in `tick` (`Main.hx:2018-2022`, *trace*).

**Fix.** Show "No driver: …" on the display's face, and log missing joints once when loading. Use
live positions while simulating, and the shared "design is editable" check for jogs. Turn off only
the display that failed.

**Status: Partly done.** A binding to a missing joint is reported. Open: driver errors, live positions
while simulating, and the check for jogs.

## 3. P2: polish

- The add buttons are named **LiDAR**, **IMU** and **Camera**, with only a plus icon to say "add"
  (`editor/SensorPanel.hx:102-113`). Their accessible names should be "Add LiDAR sensor" and so on.
- New sensors are named `lidar 1`, and rows repeat it: "lidar 1 · lidar"
  (`SensorConfiguration.hx:233`, `editor/SensorPanel.hx:96`).
- Robots are listed by raw ID, such as `warehouse/forklift-17` (`editor/SensorPanel.hx:86`).
- "Origin: document" and "Mode: Design" (`201-203`) repeat what the state chip and tab already say.
- A script's update rate changes by 1 Hz per press (`273-284`). 0 to 100 Hz takes 100 presses.
- **Reload script**, **Revert simulation** and **Remove stale** (`225-243`) have no tooltips. The
  last two do nothing, without a message, when there is nothing to change.
- Printer temperatures use "C" (`PrinterLink.hx:167-168`), while the simulated print uses "°C".
- **Klipper Config File** is a plain text field without **Browse** (`AppSettings.hx:84-88`). A wrong
  path is found only at install.
- Printed pattern errors stop the project from loading and give no sizes
  (`PrintedPatternTextures.hx:87-101`). "Prints more than one texture holds" means over 512 mm of
  printed faces, side by side, at 8 pixels per mm. Give both sizes in the message.
- "Open an assembly to inspect its views." and "Inspection camera is not ready."
  (`editor/InspectionCameraPanel.hx:128-131`) offer no action.

## 4. Scenarios V1-V6

For `app/tests/usability/src/usability/UsabilitySuite.hx`, at 1600 x 1000 and 900 x 720.

### Harness work needed first

1. **A fake printer.** `FakeMoonrakerServer`, used by `app/tests/project-source/src/app/PrinterProjectTests.hx`,
   can print, pause and cancel. Add slow uploads, a refused request, a print error with a message,
   and a dropped connection.
2. **Open a project** and **drag**, as listed in USABILITY_MACHINE.md.
3. **Read the result.** Read-only access to sensor frames, robot IDs and the modified state.

"Today" is a prediction from the code. Steps marked **(new)** need the named fix.

### V1. `printerConnectAndPrint`

Fixture: `manufacturing/machinekit/examples/printer/materia.project.hxon` and the fake printer.
Covers P0-2, P0-4, P1-1, P1-2.

1. Run **Printer: Connect** without an address, with the Console closed. **(new)** The status bar
   says what is missing and opens the setting.
2. Set the address and connect. **(new)** The Printer panel goes from Connecting to Ready.
3. Choose **Upload and print…** **(new)**. Cancel the prompt, and check that nothing was sent.
4. Confirm. Check that the printer has the whole program and the state is `printing`.
5. Fail the print with a message. **(new)** The message is shown in red.

Today: the transfer in 4 should pass; the rest fail.

### V2. `printerLinkRecovery`

Covers P0-1, P0-3, P1-3.

1. While printing, make the printer refuse Pause. **(new)** The reason is shown and Cancel is enabled.
2. Delay an upload by 5 seconds. **(new)** Progress is shown and the link survives.
3. Install a config, then change the temperature. **(new)** The new temperature is shown.
4. Drop the connection. **(new)** The panel offers Reconnect, and the mirrored pose is marked stale.

Today: all fail.

### V3. `sensorMountEditing`

Fixture: an empty scene with two LiDARs. Covers P0-5 to P0-7, P1-6 to P1-8.

1. Give the second an **Independent frame**, then set Mount X to 0.5. Check that only it moved.
2. Undo twice. Check that both sensors share the original frame again.
3. Set Rotation W to 0. Check that the editor is still running and the value is refused.
4. Give both the same name. Check that the field refuses it.
5. Save and reopen. Check that both sensors are there.

Today: 1, 3 and 4 fail. 2 and 5 depend on the edits before them.

### V4. `assemblySensors`

Fixture: `manufacturing/machinekit/examples/bench-mill/materia.project.hxon`. Covers P0-8, P0-9.

1. Open Sensors. **(new)** The add buttons are disabled with a reason.
2. Press Play and click the assembly's robot row. Check that the document is unmodified.
3. Stop, then press Play again. Check that it starts.

Today: 1 and 2 fail, and so does 3 after 2.

### V5. `lidarReadings`

Fixture: a scene with one LiDAR facing a box. Covers P0-10, P1-9.

1. Set a 90° field of view and press Play.
2. Check that the drawn rays span 90° and end on the box.
3. **(new)** The sensor's row shows a live value and its age.

Today: 2 and 3 fail.

### V6. `secondViewAndTelemetry`

Fixture: the printer project; a worker example for step 4. Covers P0-11, P1-11, P1-12.

1. In Simulate, open **Camera** and press **Preview** at the Kinematic level. Check that both views
   show the same pose.
2. Choose **Picture in picture**. Check that every control is usable at 900 x 720, and that the
   picture takes at least half the overlay.
3. **(new)** Close it, visit Design and return. Check that it stays closed.
4. Open Telemetry with the worker example running. Check that every worker row can be reached.

Today: 1 and 3 fail; 2 and 4 depend on the layout.

## Suggested order

The P0 items and most of the P1 items are done. Next:

1. **Tests for finished work:** V1 and V2 with the fake printer before anyone relies on the link for a
   long print, then V3 and V4.
2. **Mirror and displays:** the rest of P1-4 and P1-13.
3. **Vision:** the picture and profile preview in P1-10.
4. **Polish:** the P2 items and the leftovers of P1-2 and P1-11.

## Not covered

- Behaviour on a real printer: how long requests take, and what a busy Klipper refuses.
- Drag feel, contrast, frame rate and actual text wrapping, which need the running editor.
- Remote robots (`--robot`), beyond the read-only state in Sensors.
- Image quality of the simulated cameras and lasers.
