# Usability: CAD part authoring basics

Scope: editing a `.part.hxon` part: dimensions, sketching, the feature timeline,
rollback, suppress and reorder, face picking, and recovery from broken references.
General editor basics are in [USABILITY_BASICS.md](USABILITY_BASICS.md).

**Method.** Audited by reading the code on 2026-12-23, at `241cc5e44` plus the
uncommitted working tree. The editor was not run, nothing was built, and no tests
were run. Every finding was checked against the code it cites. Findings marked
*trace* depend on a sequence of calls and should be reproduced before being fixed.
Of the cited files, `HierarchyPanel.hx`, `Main.hx` and `SceneDocumentController.hx`
had uncommitted changes, so their line numbers may move.

**Status updated 2026-12-23**, after waves 8 and 9. Every P0 is **Done**: P0-1, P0-2, P0-3
and P0-7 in `44179b120` (wave 6D), P0-4, P0-5 and P0-6 in `18d99ddb99` (wave 7). Of the P1
items, nine are **Done** and four **Partly done**, in `9fcec4b622` (wave 8: P1-1 to P1-6
and P1-13) and `f060289d36` (wave 9: P1-7 to P1-12 and feature Rename). The fixes were read
in the code. `UsabilitySuite` has five CAD journeys, and the wave 10 run of the whole suite
passed `--strict` with 0 findings; it was not run again for this update. The "Done when"
checks and scenarios C1 to C6 were not gone through in full.

Waves 10 to 15 changed no status here. In wave 15, the message for a dimension that cannot
be edited started to name the `.part.hxon` file to change; parts still have no Code panel
(Code P1-3). For all six plans, see the table in [USABILITY_BASICS.md](USABILITY_BASICS.md).

Wave 7 also fixed seven Start page examples: flexspline hobber, machine tending, machine
tending controllers, mill, press brake, robot screwdriver and sheet router. Their
pictures in `app/assets/previews/` were added or retaken. Descriptions of a problem, their line numbers and the "Today" predictions in
section 3 say how the code was at the audit.

Paths are relative to `app/src/`. "Sketch core" means
`cad/src/sketch/edit/`.

**Which code edits a part.** Some similarly named files do not:

| Code | Used for |
|---|---|
| `HxonPartProject`, `HxonSketchDraft`, `PartFeatureDraft` | `.part.hxon` parts: the subject here |
| `CadDocumentSession`, `CadSketchEditSession` | CAD parts inside scene documents |
| `DimensionEdit` | Floor-plan dimensions only (its imports are ArchKit and BimKit) |
| `SketchEditController`, `editor/SketchPanel`, sketch core | Sketching in both kinds of part |

CAD dimension typing is in sketch core `SketchEditor.hx:331-395`.

## Summary

| ID | Problem | Status |
|---|---|---|
| P0-1 | Clicking a failed step erases the error and the edit that caused it | Done |
| P0-2 | With a feature or sketch draft open, choosing Save in the unsaved-changes prompt always fails | Done |
| P0-3 | Enter on a dimension looks like it finishes the edit, but the solid needs a separate Apply | Done |
| P0-4 | Delete in a part sketch switches tool; a constraint cannot be deleted at all | Done |
| P0-5 | A feature cannot be deleted | Done |
| P0-6 | A part cannot be created in the editor | Done |
| P0-7 | A failed sketch Apply shows nothing where the user clicked | Done |
| P1-1 | "Edit sketch" and "Edit feature" open the same sketch in different modes | Done |
| P1-2 | Look at sketch does not work in parts | Done |
| P1-3 | Tool hints are computed but never drawn | Done |
| P1-4 | Sketch status and constraints are hard to read | Done |
| P1-5 | Dimension typing ignores the numeric keypad and cannot take units | Partly done |
| P1-6 | Enter and Escape do nothing in feature forms | Done |
| P1-7 | Pad and Pocket skip the preview every other feature has | Done |
| P1-8 | The timeline shows numbers, not names or reasons | Partly done |
| P1-9 | Refused double-clicks are silent | Done |
| P1-10 | Suppress and move offer actions that will be refused | Partly done |
| P1-11 | Face tools are at the bottom, and enabled for faces they reject | Done |
| P1-12 | Recovery does not say what was lost, and repeats identical picks | Partly done |
| P1-13 | The sketch toolbar lists every tool at once | Done |

Next: the rest of P1-12 (recovery), P1-10 (Suppress), P1-5 (units) and P1-8 (names).

**Journey update (2026-12-31):** Added `cadFirstPartFromScratch` (`CadFirstPartJourney.hx`),
covering Start page → New part → dimensioned Rectangle on XY → P0-4 constraint Delete
(both keyboard and button) + Undo → Apply → Pad → top-face pick → through Hole →
Inspector edit (`Amount`), Rename + Undo/Redo → Save (`.part.hxon`) → close & reopen
round-trip at `1600x1000` and `900x720`. Running it uncovered and fixed two onboarding
camera-framing issues: an empty part's initial XY sketch now frames the plane straight-on
at part scale (`EditorSessionManager.hx`), and gaining the first solid smoothly tilts to a
framed three-quarter view (`ViewportCameraController.hx`).

## 1. P0: broken or confusing basics

### P0-1. Clicking a failed step erases the failure (*trace*)

An Inspector edit that breaks a later feature is refused, but its source is kept
in `failedSource` so that a repair can include it (`HxonPartProject.hx:359-362`,
`901-904`; used at `318`). The timeline marks the step red (`editor/PartTimeline.hx:154-156`)
and the Hierarchy offers the repairs (`editor/HierarchyPanel.hx:151-162`).

The natural next move is to click the red step. That calls `focusStep`, which calls
`clearFailure` (`HxonPartProject.hx:51-60`) and drops the broken picks, the kept
source and the message (`364-370`). Picking a different feature's face does the
same (`41-49`), and so does moving the history slider (`85`).

It then gets worse. With `failedSource` gone, the focused step still offers
**Replace**, now for its intact reference (`292-301`). A repair made there starts
from the old source, so the user's dimension edit is silently missing.

**Fix.** Changing the selection must not clear a failure. Clear it on a successful
edit, an undo, or an explicit **Discard failed edit** button beside the repairs.
Clicking a red step should select it and keep its reason and repairs in view.

**Done when.** After a refused edit, clicking the red step, another step, a face
and empty space all keep the marker, the message and the repair buttons.

**Status: Done.** `focusStep`, `focusPickedFace` and `showStep` in `HxonPartProject.hx`
no longer clear a failure, and its reason is kept in `failureReason`, apart from passing
messages. Opening a draft sets the failure aside (`holdFailure`), and cancelling brings it
back (`restoreFailure`). It ends with a successful edit, an undo, or **Discard failed
edit** beside the repairs (`editor/HierarchyPanel.hx`).

### P0-2. Save cannot succeed while a draft is open

An open feature or sketch draft counts as unsaved (`EditorScene.hx:4050-4051`), but
saving a part refuses while one is open (`ProjectDocumentSession.hx:1641`).

- **Closing.** The prompt offers Save. Choosing it runs `saveThen`, the save throws,
  an error replaces the prompt, and the close is abandoned
  (`SceneDocumentController.hx:206-207`, `243-253`).
- **Save As.** The file dialog opens first. The refusal comes only after the user
  has chosen a name (`SceneDocumentController.hx:254-256`).
- **Nothing changed.** Double-clicking a dimension and pressing Escape leaves the
  sketch open. The part then reads as modified and cannot be saved, although
  nothing was edited.

**Fix.** Check for a draft before showing any dialog. Offer **Apply and save**,
**Discard edit and save** and **Cancel**, naming the feature. Count a draft as
unsaved only if it changed something, and close an unchanged one on save.

**Done when.** Save, Save As and close each finish or cancel in one dialog with a
changed draft, and proceed without comment with an unchanged one.

**Status: Done.** `SceneDocumentController.save` checks for an unfinished edit before
any file dialog. The prompt names the feature and offers **Apply and save**, **Discard
edit and save** and **Cancel**, plus **Don't save** when closing. Only a changed draft
counts (`HxonPartProject.hasDraftChanges`); saving closes an unchanged one
(`ProjectDocumentSession.save`). If applying fails, the reason is shown and the draft stays
open.

### P0-3. Enter does not finish a dimension edit

Double-clicking a dimension opens a whole sketch draft
(`EditorPerspectiveViewport.hx:2866-2867`, `HxonPartProject.hx:584-602`). Enter
sets the number and ends typing, nothing more (sketch core `SketchEditor.hx:370-381`).
The dimension reads 75 while the solid is still 60, until the user finds **Apply**
at the top of the viewport.

The editor also contradicts itself:

- The Console says "press Enter to apply. Escape cancels the edit"
  (`Main.hx:1457-1459`). Neither is true: Escape only stops typing
  (`SketchEditor.hx:366-369`), and the draft stays open.
- The Hierarchy says "Enter to preview · Esc to stop typing"
  (`editor/HierarchyPanel.hx:363-364`).
- The Inspector commits the same dimension at once, as its own undo step
  (`editor/PartInspector.hx:43-49`, `HxonPartProject.hx:634-648`).

**Fix.** When a double-click on a dimension opened the draft and it is the only
edit, Enter should apply and leave, and Escape should cancel and leave. If the user
was already sketching, keep today's behaviour. Correct the Console text either way.

**Done when.** From an idle part, double-click, type, Enter updates the solid as one
undo step, and double-click, Escape leaves no draft.

**Status: Done.** When the double-click opened the draft, `EditorScene.sketchInput` sends
Enter and Escape to `HxonPartProject.finishDimension`, which applies or cancels the whole
draft. A refused number or rebuild keeps it open. In a sketch that was already open, Enter
and Escape work as before. The Console text is now true, and the Hierarchy says "Enter to
apply · Esc to cancel" for this case.

### P0-4. Delete does not delete in a part sketch

In a part sketch, Delete and Backspace switch to **Remove contour**
(`editor/SketchEditController.hx:339`), whatever is selected. The `sketch.delete`
command is disabled, because part drafts do not support "delete"
(`SketchEditController.hx:426-438`), and the panel hides its button
(`editor/SketchPanel.hx:173-177`).

A single curve can be removed with Trim. A constraint has no way out: the list only
selects (`SketchPanel.hx:188-192`), and automatic repair refuses to remove
constraints that were in the file (`editor/SketchDraft.hx:17-21`). A wrong
Horizontal, once applied, can only be undone or edited in source.

Writing deletions back is already supported for plain values
(`cad/src/parametric/HxonSketchPatch.hx:237-251`), and the shared
editor can delete a selection (`SketchEditor.hx:199-210`).

**Fix.** Allow deleting selected constraints first, then curves. Keep Remove contour
as a tool, reached by its button. Report `HxonSketchPatch` refusals as they are.

**Done when.** Selecting a constraint and pressing Delete removes it, sketch Undo
restores it, and Apply writes the change.

**Status: Done.** Delete and Backspace run `sketch.delete` on the selection
(`SketchEditController.hx`), and the Sketch panel shows its **Delete** button for parts.
Selected constraints and geometry go together, along with every constraint that names
deleted geometry (`SketchEditor.deleteSelection`). The solved shape is kept, so deleting a
dimension does not move its geometry. With nothing selected, a message says so. While a
gesture shows number fields, Backspace still corrects the number. **Remove contour** is
now only a tool.

### P0-5. A feature cannot be deleted

The actions for a selected step are Edit feature, Suppress or Restore, Earlier and
Later (`editor/HierarchyPanel.hx:313-339`). `HxonPartProject` has no delete, and
the scene's Delete command is off in part documents (`editor/SceneObjectCommands.hx:190-193`
through `Main.hx:3747-3749`). Once undo history is gone, a mistaken pad can only be
suppressed forever or removed in a text editor. There is no rename either, so
generated names such as "Pad 1" stay (`HxonPartProject.hx:678-682`).

**Fix.** Add **Delete** beside Suppress, using the same dependency check as
`toggleSource` (`DocumentHxon.hx:151-167`) and naming what depends on the step.
Deleting the output feature must also move `output` to its base solid. Add Rename.

**Done when.** Delete removes an unused step in one undo step, and refuses a used
one by naming its dependents.

**Status: Done.** The Hierarchy has **Delete** below Suppress. `HxonPartProject.deleteStep`
publishes it as one undo step, and `DocumentHxon.deleteSource` refuses a used step by name:
"Delete Drill first • it depends on Drill pattern". Suppressed dependents count too.
Deleting the output moves `output` to the solid the step modified; an output written as an
expression is refused.

**Rename: Done** in `f060289d36`. **Rename** beside Suppress opens a name field: Enter or
**Rename** applies it as one undo step, Escape or **Cancel** leaves it. `DocumentHxon.renameSource`
updates formulas that read the name, and points fields that named the feature at its ID. An
empty, duplicate or too similar name is refused with the reason, and the field stays open. A
feature without an ID or a name in the source must get one there first.

### P0-6. A part cannot be created in the editor

**New** creates a scene. The Start page offers an empty scene, a file or a building
(`editor/StartPanel.hx:47-75`), and **Add > Empty part** makes a scene object, not a
`.part.hxon` file. The bundled examples list projects, not parts
(`editor/ExampleCatalog.hx`), so finding the part editor means knowing a path.

Inside a part, the only sketches that can be started are open paths on a plane
(`HxonPartProject.hx:526-543`) and profiles on an existing face (`545-566`). A first
closed profile, and therefore a first solid, cannot be drawn. Opening a part with
no evaluated shape also throws (`HxonPartProject.hx:251`).

**Fix.** Add **New part** to the Start page, allow a closed sketch on XY, XZ or YZ,
and let Pad extrude it into a first body. Until then, start New part from a small
template block. Add two example parts to the Start page.

**Done when.** A user can go from the Start page to a saved part with one solid
without leaving the editor.

**Status: Done.** **New part** (`editor.new-part`) is on the Start page and in **More**. An
empty part has no features (`HxonPartProject.EMPTY_SOURCE`) and opens with a sketch on XY;
**Sketch XY**, **XZ** and **YZ** in the Hierarchy start closed profiles
(`beginProfile`). **Pad** makes the first solid from one, along the plane's normal
(`canPad`); Pocket stays disabled until there is a solid to cut. Save suggests
`Untitled.part.hxon`. Remaining: no example parts were added to the Start page.

### P0-7. A failed sketch Apply is reported elsewhere

Apply sits at the top of the viewport and stays enabled for an unsolved or open
sketch (`EditorScene.hx:2697-2698`). On failure:

- `applySelectedSketchEdit` turns the error into `false` (`EditorScene.hx:2716-2721`),
  and `runSceneEdit` ignores that result and clears the last failure
  (`Main.hx:3536-3540`). The status bar shows nothing.
- The Sketch panel shows the controller's message (`editor/SketchPanel.hx:155-156`),
  not the part's.
- The reason appears only in the Hierarchy, on the far side of the window
  (`editor/HierarchyPanel.hx:419-423`).
- The timeline can show it only when it is visible, which it is not for a new
  sketch or one opened with **Edit sketch** (see P1-1).

**Fix.** Show the reason beside Apply and in the status bar. Select the open ends or
conflicting constraints when they are known.

**Done when.** Applying an open chain shows the reason next to the button that was
pressed, and the draft survives.

**Status: Done.** The reason shows beside Apply and Cancel (`SketchPanel.corner`) and in
the status bar (`onSketchRefused` in `Main.hx`), and the draft stays open. `runSceneEdit` now
clears the last failure before the action, not after. Remaining: Apply does not select
the open ends or conflicting constraints.

## 2. P1: friction and discoverability

### Sketching

**P1-1. Two buttons, two modes for one sketch.** With a sketch step selected, the
Hierarchy shows both **Edit feature** and **Edit sketch**
(`editor/HierarchyPanel.hx:326-330`, `359-362`). Edit feature shows the model at
that step and keeps the timeline. Edit sketch calls `beginSketch` directly, so
`historyStep` stays null, the finished model stays in view, and the timeline
disappears (`HxonPartProject.hx:396-408`, `568-573`; `Main.hx:3285`).
*Fix:* one action, always at the sketch's own step, with the timeline visible but
disabled.

**Status: Done.** A sketch step has only **Edit sketch**, which opens it at its own step
(`HxonPartProject.editActiveSketch`) with the timeline visible but disabled.

**P1-2. No Look at sketch in parts.** The automatic turn to face the sketch is
skipped (`Main.hx:1850`), the button is hidden (`editor/SketchPanel.hx:173-177`), and
the command is disabled, because it uses `canEditObjects`, which is false for any
part (`editor/SketchCommands.hx:86`, `123-125`; `Main.hx:3749`). Slice has the same
fault. Drawing on a side face starts from whatever angle the camera had.
*Fix:* give both commands the `shared` condition used by the tools, show the
buttons, and turn the view when a face sketch starts.

**Status: Done.** Look at and Slice use the `shared` condition and show for parts. Starting a
sketch on a face turns the view to it and keeps the zoom (`Main.hx`).

**P1-3. Hints are computed but not drawn.** Tools set texts such as "click the
opposite corner" (sketch core `RectangleTool.hx:129`) and "click what to dimension,
then empty space to place it" (`DimensionTool.hx:72`). In `app/src` the hint is read
only to detect a change (`editor/SketchEditController.hx:532`). Neither the viewport
nor `SketchAnnotationPainter` draws it.
*Fix:* draw the hint near the cursor or beside the tool name.

**Status: Done.** The hint shows in the viewport corner, after Apply and Cancel
(`SketchPanel.corner`).

**P1-4. Constraint feedback.**
- The viewport label drops the solver status for parts and shows only the tool name
  (`editor/SketchPanel.hx:38-40`).
- Curves have colours for free, constrained, hovered and selected, but not for
  conflicting (`EditorPerspectiveViewport.hx:2373-2391`). The user must press
  **Show**.
- The list shows `distance · 41 = 60`, not the authored name "Reach"
  (`SketchPanel.hx:213-220`).
- It stops at 30 entries with "… n more" and no way to reach them
  (`SketchPanel.hx:29`, `186`, `194-195`).
- A selected dimension has a value field in scene sketches but not in parts
  (`SketchPanel.hx:198`).

*Fix:* show "Fully defined", "3 degrees of freedom" or "Conflict" beside Apply, draw
conflicts in red, use authored names, let the list scroll, and show the field.

**Status: Done.** The status shows beside Apply in words, in red for a conflict. Conflicting
curves and points are drawn red (`EditorPerspectiveViewport.conflictingGeometry`). The list
uses authored names and has no limit. A selected dimension has a value field in parts too,
unless a formula sets it.

**P1-5. Typing a dimension.** `keyName` recognises only main-row digits, `.` and `-`
(`editor/SketchViewportInput.hx:60-78`), so keypad digits do nothing, while the
floor-plan editor handles them (`DimensionEdit.hx:117-137`). `isNumberKey` admits no
letters (`SketchEditor.hx:400-401`), so "2.5 cm" cannot be typed, though the feature
forms accept units. The Inspector always shows millimetres
(`editor/PartInspector.hx:39`) while the viewport uses the part's unit.
*Fix:* map keypad and comma keys, accept text through the same parser as the forms,
and use the part's unit in both places.

**Status: Partly done.** Keypad digits, minus, decimal point and Enter work, and a comma is a
decimal point (`SketchViewportInput.keyName`). Remaining: units cannot be typed over the
sketch, because `SketchEditor.isNumberKey` still admits no letters, and the Inspector still
always shows millimetres.

**P1-13. Too many equal buttons.** The strip over the viewport lists every supported
tool as a text button, in one ungrouped wrapping row
(`editor/SketchPanel.hx:282-294`), and the Sketch panel repeats them all
(`128-139`). Neither shows the shortcut keys, which exist
(sketch core `SketchKeymap.hx:9-40`).
*Fix:* keep Select, Line, Rectangle, Circle, Arc, Trim and Dimension in the strip,
leave the rest to the panel, and add tooltips with the key.

**Status: Done.** The strip has the seven tools above; the panel keeps the full set, in
groups. Both show the name and key on hover (`SketchPanel.toolButton`).

### Features and faces

**P1-6. Enter and Escape in feature forms.** The feature text fields have no submit
handler (`editor/HierarchyPanel.hx:212-215`, `269-272`, `298-301`) and nothing maps
Escape to Cancel, so only the buttons work. Undo is disabled for the whole draft
without saying why (`editor/EditorDocumentCommands.hx:31`).
*Fix:* Enter applies a valid preview, Escape cancels, and the Undo tooltip explains.

**Status: Done.** In a form's text fields, Enter applies and Escape cancels
(`HierarchyPanel.submitField`); a refused value keeps the form open. The Undo and Redo
tooltips name the feature to apply or cancel first (`EditorDocumentCommands.historyBlock`).

**P1-7. Pad and Pocket commit at once.** Every other feature opens a draft with a
preview, Apply and Cancel. Pad and Pocket publish directly from a depth field
(`editor/HierarchyPanel.hx:373-380`, `HxonPartProject.hx:661-685`). The buttons
appear only when the sketch sits on the current output (`HierarchyPanel.hx:366`,
`PartSketch.hx:25-26`), and vanish without a reason otherwise.
*Fix:* open a `PartFeatureDraft` like the others. When unavailable, show the buttons
disabled with the reason.

**Status: Done.** Both open a draft with a preview, starting at 5 mm
(`HxonPartProject.beginExtrusion`). When unavailable they stay visible, disabled, with the
reason on hover (`extrusionBlock`).

**P1-11. Face tools.** **Sketch on face** and **Hole** are the last rows of a
scrolling list, below every other tool and three Path buttons
(`editor/HierarchyPanel.hx:395-415`). They are enabled for any picked face
(`EditorScene.hx:919`), so a cylindrical face enables them, hides the "Select a flat
face" hint, and then fails (rejection covered at
`app/tests/src/app/HxonDocumentSessionTests.hx:1846`).
*Fix:* after a face pick, show the face tools first, and check for a flat face
before enabling them, as scene parts do (`EditorScene.hx:926`).

**Status: Done.** With a flat face picked, **Sketch on face** and **Hole** come before the
solid tools. A curved face leaves them disabled, with "The picked face is not flat"
(`HxonPartProject.flatFacePicked`).

### Timeline

**P1-8. Numbers instead of names.** Steps read 1, 2, 3 with an icon. The name is in
the tooltip, and one caption names the current step
(`editor/PartTimeline.hx:150-167`). The tooltip of a red step does not include the
reason, and nothing explains that a warning triangle means "depends on the failed
step" (`154-157`). Being rolled back is stated only in the Hierarchy
(`editor/HierarchyPanel.hx:340-345`).
*Fix:* show names when there is room, put the reason in the tooltip, and show
"Viewing step 2 of 5 · read only · Return to end" on the viewport.

**Status: Partly done.** A red step's tooltip gives the reason, a warning triangle says
"Depends on the failed feature", and a rolled back timeline says "Viewing *step* • read only"
beside its position and **End** button. Remaining: steps still show numbers, with the name in
the tooltip and caption.

**P1-9. Silent double-clicks.** When rolled back, a second click on a step just
deselects it (`editor/PartTimeline.hx:141-142`). On a suppressed or unsupported
step, `beginFeature` returns false with no message (`HxonPartProject.hx:396-399`). The
viewport double-click ignores both cases too (`EditorPerspectiveViewport.hx:1730`).
*Fix:* say why: "Return to the end to edit", "Restore this feature to edit it".

**Status: Done.** A double-click in the timeline or viewport reports why the step cannot be
edited: return to the end, restore it, or use the Inspector (`HxonPartProject.editingBlock`).

**P1-10. Actions that will be refused.** Suppress, Earlier and Later are enabled
without checking dependencies (`editor/HierarchyPanel.hx:331-338`), and the reason
arrives only after the click. Dragging does it well: it shows every blocked position
and why (`editor/PartTimeline.hx:152`, `170-173`). A chain must be suppressed one
step at a time, last first (`DocumentHxon.hx:158-165`).
*Fix:* reuse `moveTargets` for the buttons and explain the block in a tooltip. Offer
"Suppress with 2 dependents" as one undo step.

**Status: Partly done.** **Earlier** and **Later** are disabled when the move is blocked, with
the reason on hover (`HxonPartProject.moveBlock`). Remaining: Suppress is still refused only
after the click, and there is no "Suppress with dependents".

### Recovery

**P1-12. What broke, and repeated picks.**
- Recovery opens with "Repair named references to restore the part"
  (`HxonPartProject.hx:193-199`). It gives neither the reason nor the missing name.
  `broken` discards each exception
  (`cad/src/parametric/HxonReferenceRepair.hx:107`).
- While picking, the help is "Pick a replacement edge"
  (`editor/HierarchyPanel.hx:179`), without the required curve type or what the edge
  is for.
- In the tube elbow, both sweeps lost the same edge of the same solid, and the user
  must pick it twice.
- With one of two repairs staged, Apply is disabled and the only cue is "Staged •
  choose next repair above" (`HierarchyPanel.hx:185-186`, `307`).
- **Cancel** then discards every staged repair, not just the current one
  (`HxonPartProject.hx:520-524`), without warning.

*Fix:* carry a reason in `HxonPickTarget`, for example "Outer bend lost its path: a
circular edge of Bend guide". Offer the same pick to other references with the same
producer and lost name. Show "1 of 2 repaired", and separate "Undo last pick" from
"Discard all repairs".

**Status: Partly done.** Picking now says what it is for, such as "Pick an edge for Outer bend
• path edge", and a red step's tooltip lists its lost references. Remaining: why a reference
was lost and the curve type needed, reusing one pick for several references, repair progress,
and separating "Undo last pick" from discarding every repair.

## What already works

Keep these while fixing the above:

- Feature edits are trial copies. A failed rebuild leaves the last good model and
  the source untouched.
- A sketch Apply is one undo step, and sketch undo is separate from document undo.
- Dragging a step explains each blocked position before the drop.
- Recovery never saves a partial repair, and undo returns to the recovery view
  (`HxonDocumentSessionTests.recoverElbow`).
- Refused edits show above the scrolling tools, so they stay in sight in the
  Hierarchy (`editor/HierarchyPanel.hx:418-424`).

## 3. Scenarios C1-C6

For `app/tests/usability/src/usability/UsabilitySuite.hx`, one journey each.
Geometry and undo are already covered below the UI by `HxonDocumentSessionTests`.
These journeys check that a person can find the controls and understand the result.

### Harness work needed first

**Partly done in `18d99ddb99`.** `UiDriver.openPart` opens a copy of an example part under
a detached host, which covers items 1 and 2: the toolbar and timeline are laid out, but no
model is drawn. For item 4, `partSource` reads the source. Item 3 is partly done in
`f060289d36`: `clickSketch` clicks a point of the open sketch, but no journey can click a face,
edge or dimension yet. Five journeys use this, each at 1600 x 1000 and 900 x 720:

- `cadPartInspectAndEdit`: Inspector edits, undo, redo and save. Covers C1 step 7.
- `cadPartHistoryAndRecovery`: rollback, a refused Suppress, Suppress and Restore. Covers
  parts of C4.
- `cadPartBrokenReference`: the repairs on offer and the refused save. Covers C5 steps 1
  and 2, without the **(new)** check.
- `cadNewPartAndDeleteFeature` (`9fcec4b622`): New part and its first sketch, then a refused
  Delete, Delete and Undo. Covers P0-5 and the start of P0-6, but draws no profile.
- `cadSketchAndFeatureKeyboard` (`f060289d36`): the sketch tools, status, hints and constraint
  list, then Escape and Enter in a feature form. Covers parts of C3, P1-3, P1-4, P1-6 and P1-13.

At the audit, the suite could not reach these screens:

1. **Open a part.** `UiDriver` starts an empty editor (`UiDriver.hx:36-45`). Add an
   optional file, passed as the `projectPath` constructor argument, which already
   opens HXON files (`Main.hx:1291`, `1330`). Copy fixtures to the journey's
   workspace first, so Save never touches the examples.
2. **Show the viewport.** Without a host, the 3D panel is one line of text
   (`Main.hx:3480-3485`), so the timeline, the tool strip and Apply/Cancel are
   absent. Try `UiHostContext.detached`, as `HeadlessEditorProfile.hx` does. Whether
   it is enough to lay out and pick in this viewport is untested.
3. **Click in the model.** Dimensions, faces and edges are drawn, not controls. Add
   `clickModel(x, y, z)` and `clickSketch(x, y)`, which project a point to the window
   and send ordinary pointer events. Do not call `selectAtRay`: that would skip the
   behaviour under test.
4. **Read the result.** Add read-only access to the part's source, volume and undo
   state, for checks only.

"Today" is a prediction from the code, not a test result. Steps marked **(new)**
need the named fix.

### C1. `cadDimensionEdit`

Fixture: `two-sketch-lug.part.hxon`. Covers P0-2, P0-3, P1-5.

1. Double-click **60**, type `75`, press Enter. Check that the sketch shows 75.
2. Click **Apply**. Check `length = 75mm` in the source, a larger volume, and no
   draft. **(new)** Enter alone does this.
3. Ctrl+Z restores the original source exactly. Ctrl+Shift+Z brings 75 back.
4. Double-click again, type `90`, click **Cancel**. Check that nothing changed.
5. Double-click, then Escape. **(new)** No draft is left and Save works.
6. **(new)** Repeat step 1 with keypad digits.
7. Change Reach in the Inspector. Check that it is one undo step.

Today: 1-4 and 7 should pass; 5 and 6 fail.

### C2. `cadSketchOnFacePadPocket`

Fixture: `two-sketch-lug.part.hxon`. Covers P0-7, P1-2, P1-7, P1-11.

1. Click the top face. Check that **Body** is selected and **Sketch on face** is
   enabled and on screen without scrolling **(new)**.
2. Start the sketch. **(new)** The view faces the plane.
3. Click **Apply** while it is empty. Check that the reason appears, **(new)** beside
   Apply, and that the draft stays open.
4. Draw a circle of radius 3 mm inside the face and Apply. Check one new step and an
   unchanged volume.
5. Set Depth to `5 mm` and choose **Pad**. Check that the volume grows by 45π mm³.
6. Undo, then **Pocket**. Check that it shrinks by 45π mm³.
7. Undo twice. Check that the original source is back.
8. Pick the drilled wall. **(new)** Sketch on face is disabled, with a reason.

Today: the actions should work; the **(new)** checks fail.

### C3. `cadSketchConstraints`

Fixture: `two-sketch-lug.part.hxon`, Outline sketch. Covers P0-4, P1-1, P1-3, P1-4.

1. Select step 1. **(new)** Exactly one button edits the sketch.
2. Open it. Check that the solver status is visible, **(new)** beside Apply.
3. Choose Rectangle. **(new)** The hint "click the opposite corner" shows after the
   first click.
4. Add a constraint that conflicts. Check that the status says so and that **Show**
   selects the culprits.
5. Sketch undo. Check that the conflict clears and the document is unchanged.
6. **(new)** Select a constraint, press Delete, and check that only it is gone. Undo
   restores it.
7. Cancel. Check that the source is unchanged.

Today: 4, 5 and 7 should pass; the rest fail wholly or in part.

### C4. `cadTimeline`

Fixture: `face-sketch-lug.part.hxon`. Covers P0-5, P1-8, P1-9, P1-10.

1. Drag the history marker to step 3. Check "3 / 6", the read-only notice, and that
   the document is not modified.
2. Double-click a step. **(new)** A message says how to resume editing.
3. Choose **End**. Check that editing is available again.
4. Drag **Drill pattern** from 3 to 1. Check the new order, then undo it once.
5. Drag it past **Drill**. Check that the caption gives the reason and that dropping
   changes nothing.
6. Pad **Boss profile** by 5 mm. Suppress the pad: check the pause icon and that the
   volume returns to the start. Restore it.
7. Suppress **Boss profile**. Check the refusal names the pad, **(new)** before the
   click.
8. **(new)** Delete the pad, then undo.

Today: 1 and 3-6 should pass, as should the refusal in 7; the rest fail.

### C5. `cadRecoverTubeElbow`

Fixture: `tube-elbow.part.hxon` with `hxon-b1:side` replaced by `hxon-dead:side`, as in
`HxonDocumentSessionTests.hx:1100`. Covers P1-12.

1. Open it. Check the Recovery heading, "Unresolved picks • 2", and red steps 5 and
   6. **(new)** Each repair says what it lost.
2. Press Ctrl+S. Check that it is refused and the file is unchanged.
3. Choose **Outer bend • path edge**, pick the inner bottom arc of the guide, then
   **Preview replacement**. Check that Apply is disabled and one repair remains.
4. Choose **Inner bend • path edge** and pick the same arc. **(new)** The editor
   offers to reuse the first pick.
5. Apply. Check the hollow elbow, no red steps, and one undo step.
6. Undo returns to Recovery; redo restores the elbow. Save and reopen normally.
7. Separately, Cancel after step 3. Check that both repairs are listed again.
   **(new)** The user is told that staged work will be lost.

Today: the main path should pass; the **(new)** checks fail.

### C6. `cadFailedEditKeepsWork`

Fixture: `stepped-plate.part.hxon`. Covers P0-1, P0-2. The first steps follow
`referenceRepairs` (`HxonDocumentSessionTests.hx:1715-1747`).

1. Pick the top of the boss, choose **Hole**, Apply.
2. Select **Boss** and change **To** from 18 to 9.5 mm in the Inspector. Check that
   the edit is refused, the model is unchanged, and the hole's step is red.
3. **(new)** Click the red step, another step, a face, and empty space. After each,
   the marker, the reason and the repair button are still there.
4. Choose the repair, pick the plate's top face, preview, Apply. Check that both
   `9.5mm` and the new face are in the source, as one undo step.
5. Undo once. Check that the source is as it was after step 1.
6. Double-click the hole's step, change the diameter, and close the document.
   **(new)** The prompt can apply and save, discard, or cancel, and none of them ends
   in an error.

Today: 1, 2, 4 and 5 should pass if step 3 is skipped; 3 and 6 fail.

## Not covered

- Look and feel: contrast, icon legibility, drag feel, and rebuild time while moving
  the history slider. These need the running editor.
- Whether the Inspector keeps a rejected value on screen.
- Loft, patterns, shell and draft beyond the form behaviour they share.
- HXON that cannot be recovered. It still needs a source edit, and the source panel
  exists only for buildings (`ArchKitPanel.hx:1369`).
