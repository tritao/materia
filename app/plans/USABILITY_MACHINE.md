# Usability: machine control and simulation

Scope: the Machine, Mission, CNC and Telemetry panels, preview fidelity, enclosure
guard, inspection camera, hobber scenarios, project variants, and the scene card in the
3D view. General basics are in [USABILITY_BASICS.md](USABILITY_BASICS.md), and part
authoring is in [USABILITY_CAD.md](USABILITY_CAD.md).

**Method.** Audited by reading the code at `9fcec4b622` on 2026-12-23. Nothing was
built, and neither the editor nor any test was run. Every finding was checked against
the code it cites. Findings marked *trace* depend on a sequence of calls, or on how
something is drawn, and should be reproduced before being fixed.

**Status updated 2026-12-23**, after wave 15 in `bedf80a0c6`. All P0 items are **Done** (wave 10 in
`620eff8ca2`, then wave 11A for the leftovers of P0-5 and P0-10). Of the P1 items, 1, 5 to 9, 11
and 12 are **Done**; 2, 3 and 10 are **Partly done**; 4 is **Open**. Wave 14 (`a016a9ea03`) also fixed
five defects found while running the machine and CNC controls. The fixes were read in the code, not
tried in the editor. P0-1 is also covered by `MachineControlTests`. Two journeys cover
parts of section 3: `machineControlAndCnc` (wave 13) parts of M1 and M5, and
`previewAvailabilityAndTelemetry` parts of M3 and M6. M2 and M4 are not written. The wave 11 run of UsabilitySuite passed 19/19 with `--strict`: 0 findings across
123 frames. The corrections to `docs/manual/simulate.md` are Done. Descriptions of a problem, their
line numbers and the "Today" predictions say how the code was at the audit.

Paths are relative to `app/src/editor/`, except `Main.hx` and other files marked
`src/`, which are in `app/src/`. "Manual" is `docs/manual/simulate.md`.

## Summary

| ID | Problem | Area | Status |
|---|---|---|---|
| P0-1 | **Inspect** changes the document, and can overwrite a saved view | Machine | Done |
| P0-2 | **Preview** defaults to a level that only works for print jobs | Fidelity | Done |
| P0-3 | Play after pausing a geometry preview discards it and starts physics | Fidelity | Done |
| P0-4 | Scrubbing backward replays from zero and forgets assumed inputs | Fidelity | Done |
| P0-5 | Machine controls stay live during a geometry preview, and close it | Machine | Done |
| P0-6 | On a joint with detents, the dial shows a position the joint is not in | Machine | Done |
| P0-7 | Machine errors appear only below the last axis | Machine | Done |
| P0-8 | The inspection camera cannot change view during a simulation | Camera | Done |
| P0-9 | Telemetry shows an empty plot and a caption that stays wrong | Telemetry | Done |
| P0-10 | A failed mission offers no recovery, and a failed job is not red | Mission | Done |
| P0-11 | **Restart at line** can do nothing without saying so | CNC | Done |
| P1-1 | Slider and dial ergonomics | Machine | Done |
| P1-2 | Axis rows are long, and named and labelled inconsistently | Machine | Partly done |
| P1-3 | Locked states do not offer the way out | Several | Partly done |
| P1-4 | The machine panel shows no live positions while running | Machine | Done |
| P1-5 | The CNC listing pulls the user back to the current line | CNC | Done |
| P1-6 | The speed override has no visible label, and the manual has the wrong range | CNC | Done |
| P1-7 | Rows of buttons do not wrap in narrow panels | Several | Done |
| P1-8 | The scene card hides mission status when Play starts | Scene card | Done |
| P1-9 | View controls are hidden behind an unrelated label | Scene card | Done |
| P1-10 | Variant switching gives little context | Variants | Done |
| P1-11 | Mission details are raw numbers, and program markers may not draw | Mission | Done |
| P1-12 | Hobber scenarios reset a paused run without asking | Hobber | Done |

Next: P1-4, then the rest of P1-10, P1-3 and P1-2. Leftovers of the finished items are listed under each.

## 1. P0: broken or confusing basics

### P0-1. Inspect changes the document, and can overwrite a saved view (*trace*)

Every axis has an **Inspect** button (`MachineControlPanel.hx:399-415`). It sounds
read-only, but it cuts the model with a section plane and saves that as a view:

- `inspectObject` frames the part, then calls `onSectionEdit`
  (`src/EditorPerspectiveViewport.hx:1069-1090`), which is `saveViewportView`
  (`src/Main.hx:3418-3419`). That applies an undoable document edit
  (`src/ProjectDocumentSession.hx:1378-1401`).
- If the current view is one the user saved, its ID is reused
  (`src/Main.hx:3440-3448`). Its camera, sections and label are replaced, and it is
  renamed "Section view" (`3449-3451`).
- **Close section** saves the view again with no planes
  (`src/EditorPerspectiveViewport.hx:1109-1111`). It does not return to the earlier view
  or camera, and the extra "Section view" stays in the list. **Flip side** is an edit too.
- Inspect passes no enabled state, so it also edits the document during a simulation.

**Fix.** Make the section temporary viewport state: no document edit, and closing it
restores the previous view and camera. Keep **Save current view** as the only way to
store it. Rename the button **Section view**, or make Inspect only select and frame.

**Done when.** Inspect, Flip and Close leave the document unmodified, the view list
unchanged, and the camera where it was.

**Status: Done.** The section is temporary state in `PresentationController.showInspection`.
**Close section** restores the camera and view, and neither it nor **Flip side** edits the
document. Leftover: the button is still called **Inspect**.

### P0-2. Preview defaults to a level that only works for print jobs

`previewFidelity` starts as Kinematic (`src/Main.hx:813`), and **Preview** is always in the
transport bar (`src/Main.hx:2620-2626`). `ProjectKinematicPreview` refuses any project
without a print job, and any with a CNC job, mission, sheets, mobile base, robot motions
or several controllers (`src/ProjectKinematicPreview.hx:46-58`). It also refuses assembly
closures (line 60).

So on most machine examples the button is enabled, and fails with "Kinematic preview
currently needs a generated print job". The level is chosen in the Sensors panel
(`SensorPanel.hx:215-216`), away from the button. The manual states no such limit (line 42).

**Fix.** Expose the check as a reason. Disable Kinematic with that reason, and default to
the first level the project supports. Put the level beside Preview in the toolbar.

**Done when.** Preview is never enabled for a level the project cannot run.

**Status: Done.** `ApplicationSimulation.previewBlock` gives the reason. Preview starts at the
first supported level, unsupported levels are disabled with the reason below them, and the
Preview tooltip names the level. Leftover: the level is still chosen in Sensors.

### P0-3. Play after pausing a geometry preview discards it

`sim.toggle` pauses while the geometry plays, and otherwise calls `play()`
(`SimulationCommands.hx:85-90`). `play()` closes the preview and builds a physical
simulation (`22-33`). F5, F5 is therefore pause, then lose the preview and its time. The
toolbar's Play runs the same command (`src/Main.hx:2653-2656`). Only **Preview** resumes
(`SimulationCommands.hx:52-55`).

**Fix.** While a geometry preview is open, the toggle resumes it. Starting physics from
there should be a separate, named action.

**Done when.** F5 twice returns to the same preview, still playing from the same time.

**Status: Done.** F5 pauses and resumes the open preview. Physics starts from **Close preview
and start physics** in the Sensors panel, or the Play command.

### P0-4. Scrubbing backward replays from zero and forgets assumed inputs (*trace*)

The slider seeks on every change (`FidelityPanel.hx:52-56`). A backward seek disposes the
replay and restarts at time 0 (`src/KinematicPreview.hx:94-103`, `85-88`). The replay then
catches up in 4 ms slices per frame (`116-149`). As a result:

- The model jumps to the start and runs forward again on every backward movement. The
  thumb follows `cursor.time`, so it can leave the pointer.
- The new replay does not have the inputs given by **Assume input satisfied**
  (`175-185`). Scrubbing back to a time after that wait stops at the wait again, before
  the chosen time.
- The slider ends at `max(1, furthest)`, not at the program's end. Its scale grows while
  playing, and nothing says that later time exists but has not been computed.

**Fix.** Keep cached samples, or periodic checkpoints, up to `furthest`, and replay
recorded assumptions. Hold the thumb at the requested time and show "Computing…". Mark the
computed range.

**Done when.** Dragging back and forth over an assumed wait lands on the requested time,
and the thumb stays under the pointer.

**Status: Done.** `GeometryPreviewTransport` (`FidelityPanel.hx`) holds the thumb at the
requested time, shows "Computing…" and repeats inputs already assumed. A backward drag seeks
once, when the slider rests. Leftovers: going back still replays from zero, so the model jumps
to the start first, and the slider still ends at the furthest computed time, now stated as
"computed through".

### P0-5. Machine controls stay live during a geometry preview

The panel locks only for `simulation.isActive()`, script ownership or a blocked document
(`MachineControlPanel.hx:92-95`). A geometry preview is none of these, although the
Inspector and object editing do check for it (`InspectorPanel.hx:151`, `src/Main.hx:3785`).

The panel shows design positions while the 3D view shows preview positions. **Min**, **Max**,
**Set**, an arrow key or a door button edits the design and calls `documentChanged`
(`MachineControlPanel.hx:207-217`), which closes the preview without a message
(`src/Main.hx:3694-3696`). Dragging a dial edits the design but leaves the preview open
(`MachineControlPanel.hx:223-237`).

Variant switching has the same gap (`src/ProjectVariantController.hx:91`).

**Fix.** Use one shared "design is editable" check that includes `kinematicPreview`.

**Done when.** During a preview the axis controls are locked, with a reason and Stop.

**Status: Done.** During a preview the panel shows only the reason and **Stop**
(`Main.machinePreviewLock`). Variant switching is blocked too, and since wave 11A the variant view
says "Stop preview to switch variants." When something else closes the preview, the Console says
why. Leftover: the variant view has no Stop button of its own (P1-3).

### P0-6. With detents, the dial shows a position the joint is not in (*trace*)

Values snap to the nearest detent (`src/MachineControlModel.hx:104`), but the control keeps
its own unsnapped value until the caller gives a *different* one
(`MachineAngleControl.hx:95-99`). If the joint does not move, it never gets one. Drag 10°
on a switch with 30° positions: the joint stays at 0°, the readout says 0°, and the needle
and scrub strip stay at 10°. Arrow keys add up invisibly in the same way (`176-183`). A
refused edit also leaves the needle at the refused angle.

The shared slider adopts values by the same rule
(`haxeon/packages/ui/src/widgets/controls/Slider.hx:237-241`), which affects linear joints
with detents, such as push buttons.

The caption is wrong too. Between detents it says "Between positions N and *count*"
(`MachineControlPanel.hx:342-343`): at position 2.5 of 8, "Between positions 2 and 8".

**Fix.** Return the accepted value from `change` and show it, at least on release. Step the
arrow keys from detent to detent. Name the two actual neighbours in the caption.

**Done when.** After any drag, key or refusal, the needle, readout and joint agree.

**Status: Done.** The dial and strip show the value the joint accepted, arrow keys step between
detents, and the caption names the two neighbours. Leftover: linear joints with detents use the
shared slider, which was not changed.

### P0-7. Machine errors appear only below the last axis

Every failure sets `error`, which becomes the last row of a scrolling panel, in normal text
colour (`MachineControlPanel.hx:429`). It is not logged or sent to the status bar. On a
machine with several axes, typing an out-of-range value and pressing Enter near the top
appears to do nothing.

**Fix.** Show the error in red under the axis it belongs to, keep the typed text, and also
call `reportFailure`.

**Done when.** An out-of-range entry on the first axis shows its reason without scrolling.

**Status: Done.** The error is red and fixed above the scrolling axes, and the typed text stays.
Leftovers: it is not beside its axis, and is not sent to the status bar.

### P0-8. The inspection camera cannot change view during a simulation

The camera is only available in Simulate (`src/Main.hx:3380-3381`), and is described as an
"independent view" (`InspectionCameraPanel.hx:130`). Its view picker is enabled by
`presentationControlsEnabled()`, which is false whenever a simulation is active
(`PresentationControls.hx:40-43`, `src/EditorPerspectiveViewport.hx:384`), and
`InspectionCameraPanel.hx:69-75` passes that state on. So the picker is locked exactly when
the camera is useful, and no reason is shown. The same applies to **Reset view**.

The manual (lines 163-173) describes following **Selected part** and a **Reset** button.
The panel has neither: it offers assembly views, and **Reset view** only after opening
"Explode & procedures".

**Fix.** Separate choosing a view, which is safe while running, from explode and procedures,
which move parts. Lock only the second group, with a reason. Then correct the manual.

**Done when.** The camera's view can be changed while running, without affecting the main view.

**Status: Done.** While a simulation is active, the camera shows its own view list and **Reset
view**, and says that explode and procedures need Stop (`InspectionCameraPanel.liveViews`).
The manual says so too.

### P0-9. Telemetry shows an empty plot and a caption that stays wrong

Points are added only in demo mode (`TelemetryPanel.hx:35-38`), and nothing else in
`app/src` feeds the two series. A normal session gives most of the panel to an empty plot.
The caption below it is fixed at construction: "Telemetry is available when a runtime is
active" (`57`). It stays there while the simulation runs, directly above live physics text.

**Fix.** Remove the plot until it has data, or feed it real frame times. Before Play, show
one empty state: "Press Play to see live data", with a Play button. While running, show the
time, step and workers.

**Done when.** The panel never shows an empty plot or claims that no runtime is active
while one is.

**Status: Done.** The plot shows real frame times, and appears once there are samples. Before
that the caption says "Press Play to record live frame times.", then "Recording frame times…".
Leftover: there is no Play button in the panel.

### P0-10. A failed mission offers no recovery, and a failed job is not red

- "Simulation: Reset Fault and Retry Mission" exists only in the command palette
  (`SimulationCommands.hx:120-125`). After a failure the Mission panel offers no action, so
  the obvious way out is Stop, which discards the run. **Emergency Stop** is palette-only
  too (`114-119`).
- A failed CNC mission is meant to be red: the view tests for `"Failed"`
  (`MissionStatusView.hx:31-32`). The controller writes `"Stopped · …"`
  (`src/MissionController.hx:97`), so that test never matches.

**Fix.** Show **Retry step** and **Reset simulation** beside a failure, with the reason if
retry is impossible. Pass a typed failure flag instead of matching text. Put Emergency Stop
in the transport area while a simulation is active.

**Done when.** A failed mission can be retried from its panel, and both kinds of failure
are red.

**Status: Done.** After a failure the Mission panel offers **Retry step** and **Restart
mission**, and says why a retry is refused. A failed CNC job offers only **Restart mission**.
Since wave 11A `MissionStatusView` reads the CNC player's failure instead of matching text, so a
failed job is red in the scene card over the 3D view and in the panel's top line as well.
Leftover: Emergency Stop is still only in the command palette.

### P0-11. Restart at line can do nothing without saying so

`restartToolpath` returns false if the job cannot restart, the robot's safety cannot be
reset, or no later line moves (`src/ApplicationSimulation.hx:1064-1068`,
`manufacturing/toolpathkit/motion/haxe/toolpathkit/motion/CncProgramPlayer.hx:457-466`).
The panel ignores the result (`CncPanel.hx:183-188`). Choosing a trailing comment or
`M30` and pressing the button has no visible effect. If the line chosen does not move,
the restart uses a later line, also without saying so. Print jobs never support restart
(`ToolpathPlayer.hx:286`), but still show the disabled button without a reason.

**Fix.** Report the result: "Restarting at line 42 (first move after 40)" or "No motion
after line 40". Hide the button for programs that never support it.

**Done when.** Every press either restarts and names the line, or gives a reason.

**Status: Done.** The result names the line where motion starts, or says that it could not
restart. A line with no motion after it, or a machine that is not ready, disables the button and
shows the reason. Leftover: print programs still show the button, disabled with a reason.

## 2. P1: friction and discoverability

### P1-1. Slider and dial ergonomics

- The dial is 72 px and the scrub strip 120 px (`MachineAngleControl.hx:81-82`,
  `MachineControlPanel.hx:297`), even in a wide panel. One pixel of scrub is 1°, so a full
  turn takes three strip widths.
- The dial does not mark its limits, initial position or detents (`195-219`). On a limited
  joint it looks as if it turns fully, then stops.
- Holding an arrow key moves the dial once: it handles `KeyDown` only (`176`), while the
  shared slider also handles `KeyRepeat` (`Slider.hx:192-193`). The dial also has no
  Home, End or Page keys.
- Shift gives fine control on the dial and strip, but not on linear sliders. Only the dial
  has a hint.
- Each arrow press is a separate undo step (`MachineControlPanel.hx:223-227`).

**Fix.** Let the strip fill the width, draw limits and detents, and give both controls the
same keys and Shift behaviour. Merge a burst of key presses into one undo step.

**Status: Done.** The strip fills the width. The dial marks its limits, initial position and detents,
and the strip blocks out what is past a limit. Dial, strip and linear sliders share arrows, Shift for
fine steps, Page Up and Page Down, and Home and End; the label's tooltip lists them. A held key is one
undo step. Leftover: separate presses are still separate steps, and the dial is still 72 px.

### P1-2. Axis rows are long and inconsistent

- Rotary joints get readable titles. Linear joints show the raw ID, such as
  `gantry/x-slide` (`MachineControlPanel.hx:267`).
- The same actions are **Apply** and **Reset** on rotary joints, but **Set** and **Initial**
  on linear ones (`389`, `417`).
- Each axis can show six buttons, a field, a range and a slider, always expanded. There is
  no filter, no collapse, and no link to the selected part.
- "N linked or closure joints follow automatically" (`426-427`) does not name them.
- **Save current pose as initial** is at the top of the list and looks like any other
  button, although it changes what Reset means.

**Fix.** One naming function and one set of verbs. Collapse axes to name, value and slider,
with the rest on expand. Highlight the axis of the selected part, and list linked joints.

**Status: Partly done.** Linear joints have readable titles, with the ID in the tooltip, and both
kinds use **Apply** and **Reset**. The selected part's axis is highlighted, linked joints are listed
with what they follow, and the button that sets the initial pose says what it changes; it is now labelled **Save as
initial**. Open: axes cannot be collapsed or filtered.

### P1-3. Locked states do not offer the way out

- The Machine panel says "Stop simulation to edit these design positions" but has no Stop
  button (`MachineControlPanel.hx:182-185`). The Hierarchy and Inspector have one.
- The same line says "The project currently controls this machine" when a dialog or file
  operation is the real cause, because `blocked` falls into the last branch.
- The variant view has the same missing button (`ProjectVariantView.hx:49-50`).
- Explode, procedures and view saving go grey during a simulation with no reason at all
  (`PresentationControls.hx:43-134`).
- The fidelity buttons go grey with no reason (`FidelityPanel.hx:22-30`).

**Fix.** Reuse the Hierarchy's lock hint with its Stop button, and give the true reason.

**Status: Partly done.** The Machine panel shows the Hierarchy's lock hint with **Stop**, and tells a
script's control apart from an open dialog or file operation. Locked views, explode and procedures
give a reason, as do unsupported fidelity levels. Open: the variant view has no Stop button, and the
fidelity buttons still go grey during a simulation with no reason.

### P1-4. No live positions while running

During a simulation the panel shows locked *design* positions
(`MachineControlPanel.hx:185`), under the same labels and dials as before. The moving
machine's axis positions are not shown there, and are easy to mistake for these.

**Fix.** Show live positions, read-only and labelled **Live**, while a simulation exists.

**Status: Open.** Since wave 12 the panel says that these are the design positions and that the
simulated machine moves on its own. It still shows no live positions.

### P1-5. The CNC listing pulls the user back

Each new line scrolls the list to it (`CncPanel.hx:85-88`). Reading ahead, or picking a
restart line, is difficult unless the program is held. The Mission panel already stops
following on scroll and offers **Follow current step** (`MissionPanel.hx:51-54`, `95-102`).

**Fix.** Use the same behaviour, with **Follow current line**.

Also: **Hold** stays enabled before the program starts and after it finishes
(`CncPanel.hx:179-180`), and nothing explains how Hold differs from Pause.

**Status: Done.** Scrolling the listing or picking a line stops following, and **Follow current
line** resumes it. **Hold** is off before the program starts and after it finishes, with a reason, and
its tooltip explains how it differs from Pause.

### P1-6. Speed override is unlabelled

The shared slider draws no label (`Slider.hx:26-27`), and the panel adds none
(`CncPanel.hx:194-196`). The user sees a bare slider between the buttons and the listing;
its value is at the end of the status line. The slider runs from 5% to 100%, and the player
caps at 100% (`ToolpathPlayer.hx:317`), but the manual says 200% (line 130).

**Fix.** Add "Speed override · 60%" and a 100% reset button. Correct the manual. The
geometry-time slider needs a label too; its time is two rows above it.

**Status: Done.** The slider has a "Speed override · 60%" label and a **100%** reset button, and the
manual says 5% to 100%. Leftover: the geometry-time slider still has no label of its own.

### P1-7. Narrow widths

Rows do not wrap by default. The Machine panel uses the wrapping `actionRowStyle`
(`src/Main.hx:3068-3075`), but these do not:

- CNC Hold, Resume and Restart at line, and the failure actions (`CncPanel.hx:174-190`, `214`)
- Enclosure guard buttons (`EnclosureGuardPanel.hx:35`, `63-64`)
- Fidelity levels (`FidelityPanel.hx:20-21`, `41`)
- Camera tools (`InspectionCameraPanel.hx:127`), in an overlay as narrow as 180 px
  (`src/Main.hx:3301`)
- Procedure transport (`PresentationControls.hx:100`)

The scene card has no maximum height or scrolling (`SceneControlsCard.hx:315-335`), so an
expanded card can outgrow a short viewport.

**Fix.** Use the wrapping style in all of these, and let the card's body scroll.

**Status: Done.** The CNC, enclosure guard, fidelity and procedure rows wrap, and so do the
mission's recovery buttons and, since wave 15, the camera tools (`InspectionCameraPanel.toolRowStyle`).
The scene card's body scrolls in a short viewport.

### P1-8. The scene card hides mission status when Play starts

Play collapses the card (`SceneControlsCard.hx:84-88`). Its collapsed header shows only the
view and configuration (`205-208`), so the mission status disappears just as it starts to
matter. The toolbar's state chip shows it, but is dropped when the toolbar is compact
(`src/Main.hx:2648`).

**Fix.** While running, show the mission status in the collapsed header.

**Status: Done.** While the mission runs, the collapsed card keeps its status line, red for a
failure and green when complete (`MissionStatusView.headline`).

### P1-9. View controls are hidden behind an unrelated label

**Reset view**, **Save current view**, **Add step** and **Edit explode offset** all sit
behind "Explode & procedures" (`PresentationControls.hx:46-56`, `117-140`), even when the
assembly has neither. After **Hide controls**, nothing shows that the model is still
exploded. **Add step** without a selected part only writes to the Console
(`src/Main.hx:3460-3462`).

**Fix.** Keep Reset and Save beside the view picker. Show "Exploded 40%" when collapsed.
Disable Add step without a selection, with a reason.

**Status: Done.** **Reset view** and **Save current view** sit under the view picker, and the folded
controls show "Exploded 40%". **Add step** and **Edit explode offset** are off without a selected
part, with a reason.

### P1-10. Variant switching gives little context

- Summaries appear only for the installed variant (`src/ProjectVariantController.hx:86`), so
  users must rebuild the scene to learn what an option is.
- Choosing a study returns the Configuration list to "Choose configuration…"
  (`ProjectVariantView.hx:33-40`). Nothing says the two exclude each other.
- "Choose configuration…" can be selected but does nothing (`41-43`).

**Fix.** Show each summary in the list. Say "Study replaces the configuration". Make the
placeholder unselectable.

**Status: Partly done.** The placeholder is offered only while no variant of that kind is installed.
After a cancelled, refused or failed switch the list names the installed variant again, and **Try
again** stands beside the error (Code P0-7). Open: summaries of the variants that are not installed,
and a note that a study replaces the configuration.

### P1-11. Mission details

- Joint targets are listed without units, and poses without rounding
  (`MissionPanel.hx:123-127`).
- The program buttons use `●` and `○` (`78`). `src/Main.hx:2703` says the bullet is missing
  from the UI font and shows as a box (*trace*). Use the button's selected state.
- Selecting a step with no target part, such as "Move joints", changes nothing in the 3D
  view, without saying so (`src/MissionController.hx:127-128`).

**Status: Done.** Joint targets have units (mm or degrees) and poses are rounded. The program buttons
use the selected state. A selected step with no target part says that it has none to show.

### P1-12. Hobber scenarios

- The selector locks while running, but the tooltip still says "Select a scenario, then
  press Play" (`HobberScenarioSelector.hx:31`, `HobberScenePanel.hx:15`).
- When paused, changing the scenario resets the run at once
  (`src/HobbingScenarioControl.hx:13`). Only the tooltip warns of this.
- The scenario's status is not shown below 640 px (`HobberScenarioSelector.hx:78`).
- **Blank**, **Clamped** and **Finished** pause the simulation as a side effect
  (`MachineControlPanel.hx:132-134`).

**Fix.** Say "Pause to change the scenario" when locked, and "Change and reset" when a run
would be lost.

**Status: Done.** The bar says "Pause to change the scenario" while running and "Changing it resets
this run" when paused. The cup views say that they pause the simulation. Leftover: below 560 px the
notice and status are only in the tooltip.

## 3. Scenarios M1-M6

For `app/tests/usability/src/usability/UsabilitySuite.hx`, one journey each, run at
1600 x 1000 and 900 x 720.

### Harness work needed first

1. **Open a project.** `UiDriver.openPart` copies a single part file. Add `openProject(path)`
   with a detached host, which waits for the background load. Copy any project the journey
   saves.
2. **Drag.** Add `drag(node, dx, dy, ?modifiers)` with real pointer events, for dials,
   sliders and the card.
3. **Read the result.** Add read-only access to joint positions, the view list, the current
   view and the modified state, for checks only.
4. **Fail on purpose.** M4 needs a mission that fails in a known way, preferably a small
   fixture beside `app/tests/fixtures/project-variants`.

"Today" is a prediction from the code, not a test result. Steps marked **(new)** need the
named fix. Example paths are under `manufacturing/machinekit/examples/`.

### M1. `machineAxisTravel`

Fixture: `bench-mill/materia.bench.project.hxon`. Covers P0-1, P0-7, P1-2.

1. Open it. Check that the **Machine** tab is in front and lists the axes.
2. Drag the first linear slider. Check that the joint moved and one Undo restores it.
3. Type a value inside the range and press Enter. Check the position, and that **Set** is
   disabled again.
4. Type a value beyond the maximum and press Enter. Check that the joint did not move.
   **(new)** The reason is on screen without scrolling.
5. Press **Max**, then **Initial**. Check both positions.
6. Save the current view, then press **Inspect** and **Close section**. **(new)** The saved
   view, view list and camera are unchanged, and neither press added an undo step.

Today: 1-3 and 5 should pass; 4 and 6 fail.

### M2. `machineDetentsAndDial`

Fixture: `pendant/materia.project.hxon`, if its rotary switch is listed in the Machine
panel; otherwise a small assembly with one detented rotary joint. Covers P0-6, P1-1.

1. Drag the dial by less than half a position and release. Check that the joint stayed.
   **(new)** The dial's accessible value matches the readout.
2. Drag to the next position. Check "Position 2 of N".
3. **(new)** Press Right once. The joint moves to the next detent.
4. Turn on **Turn freely** and drag between two detents. **(new)** The caption names both
   neighbours.
5. Escape or a cancelled pointer during a drag restores the start.

Today: 2 should pass, as should pointer cancel in 5; 1, 3 and 4 fail. Escape is unchecked.

### M3. `geometryPreviewScrub`

Fixture: `printer/materia.project.hxon`. Covers P0-2 to P0-5.

1. Open it and press **Preview**. Check "Kinematic · geometry only".
2. Press F5, note the time, press F5 again. **(new)** The same preview resumes.
3. Drag the time slider back to half. **(new)** The thumb stays there, and the time
   arrives at that value.
4. If the program waits for an input, assume it, continue, then scrub back to just after the
   wait. **(new)** It does not ask again.
5. **(new)** Check that the Machine panel's axis controls are locked and give a reason.
6. Press **Stop**. Check that the design pose and editing are back.
7. Open `cnc-router/materia.project.hxon`. **(new)** Kinematic is disabled, with a reason.

Today: 1 and 6 should pass; the rest fail.

### M4. `missionRunAndRecover`

Fixture: `robot-welder/materia.project.hxon`, plus the failing fixture. Covers P0-10, P1-8,
P1-11.

1. Check the Mission panel's steps and "Ready · Play to start".
2. Press Play. Check that a step becomes **Current**. **(new)** The collapsed scene card
   shows the same status.
3. Scroll the list. Check that following stops, then choose **Follow current step**.
4. Pause. Check "Paused ·" and that the steps keep their state.
5. Run the failing fixture. Check the step says **Failed**, in red. **(new)** The panel
   offers **Retry step** and **Reset simulation**.
6. Stop. Check that the scene can be edited.

Today: 1, 3, 4 and 6 should pass, as should the first check in 2 and in 5; the **(new)**
checks fail.

### M5. `cncHoldAndRestart`

Fixture: `cnc-router/materia.project.hxon`. Covers P0-11, P1-5, P1-6.

1. Open the CNC panel. Check the program and "Ready · Play to start".
2. Press Play, then **Hold**. Check "Held" while the simulation still runs, then **Resume**.
3. Set the speed to 50%. Check the status. **(new)** A visible label shows the value.
4. **(new)** Scroll while running. The list stays put until **Follow current line**.
5. Hold, choose an earlier cutting line, and restart. Check that execution returns there.
6. Choose the last line and restart. **(new)** The panel says why nothing happened.
7. At 900 x 720, check that all three buttons are fully visible and usable.

Today: 1, 2, 5 and the status check in 3 should pass; 4 and 6 fail. 7 depends on the dock
width.

### M6. `variantsCameraAndTelemetry`

Fixtures: `app/tests/fixtures/project-variants/materia.project.hxon` for steps 1-3, and
`bench-mill/materia.project.hxon` for the rest. Covers P0-8, P0-9, P1-3, P1-10.

1. Choose another configuration, then **Cancel** while it loads. Check that the scene and
   selection are unchanged.
2. Choose it again and wait. Check the new selection and summary.
3. Press Play. Check that the lists are locked with a reason. **(new)** **Stop** is beside it.
4. In Simulate, open **Camera** and press Play. **(new)** Change its view while running, and
   check that the main view did not change.
5. Switch to **Picture in picture** and back. Check that it docks again, and at 900 x 720
   that all its buttons are usable.
6. Open **Telemetry** before Play. **(new)** It says how to get data.
7. While running, check that the physics line advances. **(new)** No empty plot and no "when
   a runtime is active" caption.

Today: 1, 2 and the lock in 3 should pass, as should docking in 5 and the first check in
7; the **(new)** checks fail.

## Manual corrections

**Status: Done** in `620eff8ca2`, all three, in `docs/manual/simulate.md`:

- Line 42: Kinematic preview currently supports single-machine print jobs only.
- Line 130: speed override runs from 5% to 100%.
- Lines 163-173: the camera uses assembly views; there is no **Selected part** or **Reset**.

The same commit's fixes made two more statements there out of date. Both are now corrected:

- Preview starts at the first level the project supports, not always at Kinematic (P0-2).
- The camera's view list and **Reset view** work while a simulation exists; only explode and
  procedures are locked (P0-8).

## Not covered

- Drag feel, contrast, frame rate, and how text wraps or clips: these need the running
  editor.
- The hobbing gear report, which replaces the whole CNC panel for hobbing jobs
  (`CncPanel.hx:146`), including Hold, Resume and speed.
- Whether the enclosure guard's messages are clear; its button conditions were read
  (`EnclosureGuardStatus.hx:98-103`) and looked consistent.
- Real printer control through Moonraker; see [USABILITY_PRINT_VISION.md](USABILITY_PRINT_VISION.md).
