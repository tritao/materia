# Usability: BIM, floor plan and Code

Scope: editing `.hxon` buildings in **2D Plan**, **Code**, the Inspector and 3D, and the
**BIM** panel. General editor basics are in [USABILITY_BASICS.md](USABILITY_BASICS.md),
CAD parts in [USABILITY_CAD.md](USABILITY_CAD.md).

**Method.** Audited by reading the code on 2026-12-23 at `9fcec4b622`. The editor was not
run, nothing was built and no tests were run. Line numbers refer to that commit.
Findings marked *trace* depend on a sequence of calls or on layout, so reproduce them
before fixing. Paths are relative to `app/src/` unless they start with `haxeon/` or `aec/`.

**Status updated 2026-12-23**, after wave 15 in `bedf80a0c6`. All P0 items are **Done** (wave 10 in
`620eff8ca2`, then wave 11A for P0-3 and P0-5). Of the P1 items, 1, 3, 7, 8, 9, 12, 13 and 14 are
**Done**, and 2, 4, 5, 6, 10 and 11 are **Partly done**. The fixes were read in the code, not tried in
the editor. Wave 10 also made the `BimModelEditor` toolbar wrap and its tree and inspector
stretch to a narrow pane. The new `bimAndTelemetryBasics` journey covers the Spatial and Types
trees and Telemetry. The wave 11 run of UsabilitySuite passed 19/19 with `--strict`: 0 findings
across 123 frames. No journey covered the plan or Code then; the BIM usability suite below now does.
Wave 15 did the click-to-error half of P1-11; the rest of Code is in
[USABILITY_CODE.md](USABILITY_CODE.md). Descriptions, line numbers and "Today" predictions say how the
code was at the audit.

**Beginner BIM Phase 1 & 2: completed 2026-12-24.** A first building no longer needs the advanced tools:

- **Start:** NEW BUILDING opens an untitled **Empty**, **House** or **Apartment** without a save dialog. It starts
  with the simple tools; **All tools** shows the rest.
- **Rooms:** the Room tool has Living, Bedroom, Kitchen, Bath and Hall presets. A click places the preset's size and
  a drag draws any other.
- **Checks:** the toolbar counts the building's warnings. Its list goes to each element, and **Add door** opens the
  Door tool at a room without a way out.
- **Levels:** Stair offers **Duplicate level above**, and a new level is first shown over an underlay of the one below.
- **Sheets:** an empty sheet offers **Place active plan** and **Create drawing set** (floor plans, elevations and a
  section).
- **Inspector:** Foundations start closed. With nothing selected, so do the levels that are not on the plan.

The `bimBeginnerWorkflow` journey goes through all of this from the Start page and audits every step at 1600x1000 and
900x720. It stops at the Door tool and does not place the door, so B1 is still only partly covered.

**BIM usability suite: updated 2026-12-24.** Nine journeys in `UsabilitySuite` cover BIM: the panel basics and eight
building scenarios. They audit their steps at 1600x1000 and 900x720.

| Journey | What it covers |
|---|---|
| `bimAndTelemetryBasics` | The demo's Spatial and Types trees, a window's own and type values, and Telemetry |
| `bimBeginnerWorkflow` | A first building from the Start page: a preset room, its warning, a second level and a drawing set |
| `bimOpeningsJourney` | Doors and windows, a swing conflict turned from the warnings, and a shared door type |
| `bimStructureWorkflow` | Columns and a beam, an upper level, its roof, a stair and the foundations |
| `bimLgsJourney` | Light-gauge steel framing: studs, fasteners, schedules and a previewed automatic layout |
| `bimRenovationJourney` | Split, merge, extend, move and copy rooms; a polygon room; walls that become a room |
| `bimTerrainJourney` | Placing on a slope, grading, platforms, a retaining wall and drainage |
| `bimCabinetryJourney` | A run of base cabinets: its panels, a refused length, its place and side, and the schedules |
| `bimDeliverablesJourney` | Schedules, sheets, and Code broken, mended and edited |

File import and export are in none of them, because the suite has no system dialogs.

The renovation journey's three observations are now fixed and checked:

- **Escape** leaves a plan tool while a ribbon button or a toolbar field has the focus. An open popover or list, and a
  typed dimension, still take the key first.
- **Copies** of a room are named after it: "Room 1 copy", then "Room 1 copy 2".
- **Partition** and **Extend** say that they work on rectangular rooms when the level has only polygon rooms.

Enter in Transform's ΔX and ΔY fields now applies the transform too.

**Backlog:**

- **Cabinetry BOQ quantities.** Quantities counts the wall that carries a cabinet run but not its cabinets. List the
  cabinets and their panels, with sizes, materials and counts, in the schedules and the CSV export.
- **Undo can change the level on the plan.** When Undo removes the selected element, the selection falls back to the
  scene's first object (`EditorScene.reconcileRecords`), and the plan follows it to that object's level. The next
  drawing then lands on the wrong level. The renovation journey chooses its level again to get past this.

**Two different things are called BIM:**

| Open document | What the BIM panel shows | Source of truth |
|---|---|---|
| `.hxon` building | Project browser: floor plans, views, sheets, library, source (`Main.hx:2885`, `editor/ArchitectureDomain.hx:109-229`) | HXON text, through `ArchitectureSession` |
| Scene document | `BimModelEditor`: Spatial and Types trees with an inspector (`Main.hx:2890`) | `session.bim` |
| `.part.hxon` | One line: "BIM editing is available in scene documents." (`Main.hx:2889`) | None |

Since wave 15 the building's list is headed **Documents**, although its dock tab still says BIM.

The Spatial and Types trees are therefore never shown for an HXON building, although the
building's live model is a `BimDocument` (`ProjectDocumentSession.hx:237`).

## Summary

| ID | Problem | Status |
|---|---|---|
| P0-1 | Undo or redo outside Code silently destroys an unapplied draft | Done |
| P0-2 | Clicking in the plan replaces or erases the Code error | Done |
| P0-3 | Invalid code cannot be saved, and the prompt offers a Save that must fail | Done |
| P0-4 | Ctrl+Z in Code and Ctrl+Z elsewhere are two histories that work against each other | Done |
| P0-5 | Delete does nothing to a selected building element | Done |
| P0-6 | A typed plan dimension is lost on click-away, and `m` breaks it | Done |
| P0-7 | The BIM inspector lets the user type over `bim.class`, which can empty the tree | Done |
| P1-1 | BIM trees have no empty state and no way to create anything | Done |
| P1-2 | BIM selection is isolated from 3D, and switching trees loses it | Partly done |
| P1-3 | BIM Undo and Redo are mislabelled and always look enabled | Done |
| P1-4 | BIM properties show raw schema; types cannot be renamed; overrides cannot be reset | Partly done |
| P1-5 | Four plan inputs parse numbers in different ways | Partly done |
| P1-6 | The 100 mm snap button turns off all snapping, and most snaps say "Align" | Partly done |
| P1-7 | Tools do not say when they cannot work | Done |
| P1-8 | Room size fields stay set and affect later drags | Done |
| P1-9 | Section, Elevation, Sheet and Quantities hide the plan's navigation | Done |
| P1-10 | Toolbars and split panes are tight at narrow widths | Partly done |
| P1-11 | Code errors are plain text, and every edit is called "Edit HXON" | Partly done |
| P1-12 | Library panels and the Display popover stay open over the user's work | Done |
| P1-13 | Levels cannot be renamed outside Code | Done |
| P1-14 | `ARCHKIT.md` names controls that no longer exist | Done |

## 1. P0: broken or confusing basics

### P0-1. Undo or redo destroys an unapplied draft

- **Now:** Undo is enabled whenever the document has history. It does not check for a
  draft (`editor/EditorDocumentCommands.hx:18-33`; redo is the same, `34-45`). Both replay
  `install`, which ends with `draft = accepted` (`ArchitectureSession.hx:580-622`, at `620`).
- **Effect:** make one edit, type a long but invalid change in Code, then press Undo in the
  toolbar or Ctrl+Z with the plan focused. The typed text disappears and an older, unrelated
  edit is undone too. Redo restores that edit, not the draft. The field cannot restore it
  either: external text clears its history (`haxeon/packages/ui/src/widgets/text/TextEditorState.hx:285-297`).
- **Fix:** while `draft != accepted`, the first Undo should only revert the draft, and keep it
  for Redo. At minimum, block document undo and explain why.
- **Done when:** no document-level command can discard draft text without a way back.

**Status: Done.** Unapplied text is one entry in the document history
(`ArchitectureSession.input`). The first Undo reverts only the draft, and Redo brings it back.
Restored text is checked, but waits for **Apply**.

### P0-2. Clicking in the plan replaces or erases the Code error

- **Now:** parse errors, tool errors and status all share `ArchitectureSession.message` (`:18`).
  - With an invalid draft, `create()` overwrites it with "Resolve or revert the HXON draft
    first." (`:344-348`). Clicking with most drawing tools gets there
    (`FloorPlanView.hx:546-548`).
  - Polygon clicks call `reportPreviewError("")`, which erases it (`FloorPlanView.hx:391-394`,
    `ArchitectureSession.hx:567`). `beginSurveyPath` clears it as well (`:197`).
- **Effect:** Code says "Draft has errors" (`HxonCodePanel.hx:152`) but shows no reason, or
  shows advice instead of the error. Only Apply or more typing brings the reason back.
- **Fix:** store `draftError` separately. Code always shows it; tool messages never touch it.
- **Done when:** the original error stays in Code until the draft changes.

**Status: Done.** `draftError` is separate from the tools' `status`, and Code shows it first. It
clears only when the draft changes.

### P0-3. Invalid code cannot be saved, and Save is offered anyway

- **Now:** `save` submits the draft and throws if it is invalid
  (`ProjectDocumentSession.hx:1657-1662`). The unsaved-changes prompt adds its extra choices
  only for part drafts: `unfinishedEdit()` checks `scene.part` alone
  (`SceneDocumentController.hx:211-214`).
- **Effect:** closing with an invalid draft offers Save, Discard and Cancel. Save always fails
  with a "Scene document error" dialog (`Main.hx:3859-3862`) and the close is abandoned.
  Discard also loses valid edits accepted since the last save.
- **Fix:** treat an invalid HXON draft as an unfinished edit, with **Go to error**, **Save last
  valid version** and **Discard**. The second must say that the draft text will be dropped.
- **Done when:** every choice offered can succeed, and valid work can be kept.

**Status: Done.** Since wave 11A, Save and closing with an invalid draft open "Code has an error",
which gives the reason (`SceneDocumentController.invalidCode`). It offers **Save last valid
version**, **Don't save** when closing, and **Cancel**. Saving writes the accepted building, and the
text stays in Code if the document stays open. Code has its own **Save last valid version** too.
Leftover: the prompt has no **Go to error**, although the error in Code itself is now a link (P1-11).

### P0-4. Code has a second undo history (*trace*)

- **Now:** the Code field handles Ctrl+Z itself (`haxeon/packages/ui/src/widgets/text/TextField.hx:904-912`),
  and `HxonCodePanel.hx:204-225` does not set `historyManagedExternally`. The undone text goes
  back through `state.input` and, 0.4 s later, is committed as a new document edit
  (`ArchitectureSession.hx:536-558`, `625-632`).
- **Effect:** Ctrl+Z in Code adds an "Edit HXON" entry instead of removing one, and clears the
  document's redo entries. Undo in the toolbar can then bring back what the user just undid.
  After a plan edit, the field has no history, so Ctrl+Z in Code does nothing.
- **Fix:** let the field undo only within an unapplied draft. When the draft matches the
  accepted source, pass Ctrl+Z to the document.
- **Done when:** the same number of undos gives the same building from either panel.

**Status: Done.** Code undoes its own typing only while the draft is unapplied. Otherwise
Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y act on the document (`ArchKitPanel.codeKeys`).

### P0-5. Delete does nothing to a selected element

- **Now:** the Delete command requires `canEditObjects()` (`editor/SceneObjectCommands.hx:191-192`),
  which is false for buildings (`Main.hx:3782-3783`, `editor/ArchitectureDomain.hx:54-56`).
  The plan's key handler has no Delete case (`FloorPlanView.hx:863-1010`).
- **Effect:** select a wall or door, press Delete, and nothing happens or explains why. The only
  general route is **Modify → Remove**, a mode in which the next click deletes whatever is under
  it (`PlanCreation.hx:328-340`), ignoring the selection.
- **Fix:** for a selected HXON element, Delete calls `Authoring.remove` through `create`. Add
  Delete to the Inspector and context menu. Report refusals in the plan.
- **Done when:** select, Delete, Undo works in the plan, 3D and Hierarchy.

**Status: Done.** Delete works in the plan, and the Inspector has a **Delete selected
element** button (`ArchitectureSession.deleteSelected`). It is one undo step, and refusals give
a reason: a level, a generated part, or a wall that belongs to a room. Since wave 11A
`scene.delete` is on for a selected building element, so the key, the toolbar button and the
context menus' **Delete** work from 3D and the Hierarchy. A refusal there also goes to the status
bar, as the plan may be closed.

### P0-6. A typed plan dimension is lost on click-away, and `m` breaks it

- **Now:** any press in the plan sets `state.dimension = null` without applying
  (`FloorPlanView.hx:288`), as does losing focus (`850-862`). Only Enter applies (`981-985`).
- In offset dimensions, `M` means "midpoint": it clears the input and centres the opening
  (`DimensionEdit.hx:119-123`). Elsewhere in the plan `m` means metres (`DraftInput.hx:14`).
- **Effect:** typing `4500` and clicking away silently keeps the old size. Typing `2.5m` for a
  door offset, then Enter, centres the door.
- **Fix:** apply a valid value on click-away and keep an invalid one open with its reason.
  Accept `mm` and `m` as units, and move centring to a labelled button or another key.
- **Done when:** no typed value disappears silently, and `2.5m` means 2500 mm everywhere.

**Status: Done.** Clicking away or losing focus applies a valid value and keeps an invalid one
open with its reason (`ArchitectureSession.settleDimension`); Escape drops it. After a number,
`m` and `mm` are units. `M` centres an opening only when nothing is typed.

### P0-7. The BIM inspector lets the user type over `bim.class`

- **Now:** every token property is an editable text field
  (`BimInspectorDescriptors.hx:240-241`, `255-256`), including `bim.class`. The value is stored
  without checking its domain (`:264-300`).
- **Effect:** the Spatial tree finds its roots by that class (`BimSpatialTree.hx:84-89`).
  Mistyping it on the project empties the whole tree, on a type removes it from Types
  (`BimTypeTree.hx:86-95`). Undo recovers it, but nothing suggests that.
- **Fix:** make `bim.*` class tokens read-only. Give other known domains a list of choices.
- **Done when:** no single text edit in this inspector can hide an element from both trees.

**Status: Done.** `bim.class` and the other tokens that classify an object are read-only, with
the reason (`BimInspectorDescriptors.classifies`). Leftover: other token fields are still free
text.

## 2. P1: friction and discoverability

**P1-1. No empty state or creation.** A new scene has an empty `BimDocument`
(`ProjectDocumentSession.hx:183`, `207`); the sample appears only with `--demo`
(`Main.hx:201`, `1338`). Both trees are then blank beside "Select a BIM object or type."
(`BimModelEditor.hx:166`), with nothing to select. The panel has only Spatial, Types, Undo and
Redo (`:103-109`). *Fix:* explain what the panel is for and offer **New building** and **Open
HXON**. In the empty 2D Plan ("Open an HXON building to view a plan.", `ArchKitPanel.hx:585`),
offer the same buttons.

**Status: Done.** With nothing to list, the panel says what it is for and offers **Go to Start page**
and **Open building**. 2D Plan and Code offer the same when no building is open.

**P1-2. BIM selection is isolated.** Selecting a row sets only private fields
(`BimModelEditor.hx:116-127`); it never selects or frames anything in 3D. Switching to Types
clears the selected element (`:71-74`), so a window picked in Spatial cannot be followed to its
type. Neither tree has search. *Fix:* keep the element across modes, add **Go to type** and
**Show instances**, add search, and say when an element has no 3D object.

**Status: Partly done.** The selected element is kept across Spatial and Types. An instance has **Go to
type**, and **Show in Spatial** from Types. Open: selecting or framing in 3D, search, **Show
instances**, and saying when an element has no 3D object.

**P1-3. Misleading BIM history buttons.** "Undo BIM" undoes the last edit of the whole
project (`BimModelEditor.hx:79-86`), which may not be a BIM edit. The buttons take no enabled
state, so they look usable with no history. *Fix:* remove them and use the main toolbar.

**Status: Done.** Both buttons are gone; the main toolbar's Undo and Redo cover BIM edits.

**P1-4. Raw BIM properties.** ID and "Core kind" come first, and schema names are the labels
(`BimInspectorDescriptors.hx:23-26`, `226-227`). A type has no Name field at all (`:30-37`).
Instance values do not show whether they are inherited, and an override can only be cleared by
Undo (`:105-117`). *Fix:* put Name first and IDs under Advanced, use readable labels, allow type
renaming, and add an "Overridden" mark with **Reset to type**.

**Status: Partly done.** IDs, kind and recipe come last, under Advanced, and a type shows its name. An
overridden input is marked as modified, gives the type's value, and can be reset to it. Open: the
type name is read-only, and inputs and properties still use schema names as labels.

**P1-5. Number entry differs by gesture.**

| Input | `2.5` | `2.5m` | `,` |
|---|---|---|---|
| Wall drawing (`DraftInput.hx:9-22`) | Accepted as text | Metres | Separates X and Y |
| Click a dimension (`DimensionEdit.hx:115-143`) | Decimal | Centres, or ignored | Decimal point |
| Drag, then type (`FloorPlanEdit.hx:324-334`) | `.` ignored, giving `25` | `.` and `m` ignored | Ignored |
| Room, stair, column fields (`PlanCreation.hx:65-73`) | Rejected | Rejected | Rejected |

Polygon corner drags accept no typing at all (`FloorPlanEdit.hx:293-297`). *Fix:* one parser for
all four, with the parsed value echoed in mm.

**Status: Partly done.** Clicked dimensions take `m` and `mm` (P0-6). Since wave 12 the size fields for
rooms, walls, stairs, columns and beams do too, with a decimal point or comma, and show the size in mm
(`SizeInput`). Open: typing during an ordinary drag still takes whole millimetres only, polygon corner
drags take nothing, and a comma still separates X and Y in wall drawing.

**P1-6. Snapping says one thing and does another.** The tooltip says "Disable 100 mm snap"
(`ArchKitPanel.hx:737`), but turning it off also removes endpoint, midpoint, wall and guide
snapping (`FloorPlanEdit.hx:234`, `PlanCreation.hx:98-101`). Alt bypasses snapping only in
Transform (`FloorPlanView.hx:699`). While drawing, endpoint, centreline and face guides are all
captioned "Align" (`FloorPlanRenderer.hx:1296-1298`), although `DrawingSnap.hx:21-29` has their
names. *Fix:* separate Grid and Object snap, use the existing names, and support Alt everywhere.

**Status: Partly done.** The button's tooltip now says that it turns off all snapping: grid, points,
walls and guides. Open: separate Grid and Object snap, the snap names while drawing, and Alt outside
Transform.

**P1-7. Tools do not say when they cannot work.** Ribbon items have no disabled state
(`ArchKitPanel.hx:189-201`). Polygon is refused on a level with rooms or walls only after a click
(`FloorPlanView.hx:379-383`); Stair asks for a storey above only during a drag
(`PlanCreation.hx:146-149`). Unrelated tools share icons: Room, Polygon, Bearing, Terrace, Terrain
and Guides are all Grid (`ArchKitPanel.hx:211-255`). *Fix:* disable with a reason, offer **Add
level above** from Stair, and give each tool its own icon.

**Status: Done.** A tool that cannot work on the level says why in its tooltip and in a bar above the
plan (`ArchKitPanel.missing`). The bar offers **Add level above** for Stair and **Add empty level**
for Polygon. The tools stay clickable, so that the bar can explain. Leftover: unrelated tools still
share icons.

**P1-8. Sticky room sizes.** `roomWidth` and `roomDepth` survive placement and tool changes
(`ArchitectureSession.hx:302-334`), unlike wall length (`:532`), and Extend uses the same fields
(`ArchKitPanel.hx:1253-1258`). A later drag is silently forced to the old size
(`PlanCreation.hx:222-223`). *Fix:* clear them after placement, or show a visible size lock.

**Status: Done.** The sizes clear after a room is placed or extended, and when the tool changes.

**P1-9. Document views hide navigation.** Section, Elevation and Sheet return before the ribbon
and level picker are built (`ArchKitPanel.hx:602-723`); Quantities replaces the panel (`:588`).
Those three show a view switcher that the plan itself lacks (`:134-141`, `728-741`), so the way
in (**Views** tab) differs from the way back. *Fix:* the same view switcher in every view,
including Plan and Quantities.

**Status: Done.** Plan, Section, Elevation, Sheet and Quantities all start with the same view
switcher. The ribbon and level picker are still only in Plan.

**P1-10. Narrow widths** (*trace*). The primary bar is a fixed 38 px row with no wrapping or
overflow menu (`ArchKitPanel.hx:97-107`), while Section puts up to ten items in it (`:675-697`).
Ribbon and context rows do wrap (`editor/RibbonBar.hx:148`, `ArchKitPanel.hx:113`), but Transform
and Terrain can then take height from the drawing. Below 620 px the BIM inspector is fixed at
220 px (`BimModelEditor.hx:49`, `132`), leaving little for the tree in a short dock. Check at 360,
480 and 620 px. *Fix:* an overflow menu, a height cap for context rows, and a movable divider.

**Status: Partly done.** The BIM toolbar wraps, and below 620 px the tree and inspector fill the
width, with narrower labels and one scroll area. Since wave 12 the primary bar of the plan and of the
other drawing views wraps too. Open: the BIM inspector is still 220 px high in a narrow pane, and
context rows have no height cap.

**P1-11. Code feedback.** The error is plain text with no click-to-locate
(`HxonCodePanel.hx:162-165`) and no mark in the source. Every change, from any panel, is recorded
as "Edit HXON" (`ArchitectureSession.hx:628`), and each 0.4 s pause in typing valid code adds one.
*Fix:* underline the error and jump to it, name edits ("Move wall", "Edit code"), and merge
consecutive Code edits.

**Status: Partly done.** Adding or deleting an element is named, such as "Add door"; typing in Code is
"Edit code", and consecutive Code edits merge until they are applied. Since wave 15 the
line with the error is highlighted, and clicking the message goes to it. Open: other changes, such as
moving a wall, are all named "Edit building" (`ArchitectureSession.editLabel`).

**P1-12. Panels that stay open.** With Opening types or Assemblies open, the Inspector ignores
the selection, so clicking a wall shows nothing about it (`ArchKitPanel.hx:1370-1371`). The
Display popover closes only from its own button or a ribbon tool (`:138`, `197`, `740`), not by
clicking outside or pressing Escape. *Fix:* return to properties on a new selection unless a
form has changes; close the popover on Escape or an outside click.

**Status: Done.** A new selection closes the libraries, unless a form in them is still being filled
in. The Display popover closes on Escape or a click in the plan.

**P1-13. Renaming.** The Inspector lists schema fields and uses labels only as headings
(`ArchitectureInspector.hx:71`, `255-259`). A room can be renamed under Quantities
(`QuantityPanel.hx:463`); no control was found for a level. *Fix:* Name as the first field for
rooms, levels and elements.

**Status: Done.** The Inspector starts with **Name** for elements, **Room name** for a room and
**Level name** when nothing is selected. An unapplied draft makes it read-only.

**P1-14. Out-of-date guide.** `ARCHKIT.md:376-388` refers to **BIM → 2D Plan**, **BIM → Code**,
**Underlay off** and **Snap 100**. The panel now lists levels under Floor Plans and the source as
"*file* (Code)" (`editor/ArchitectureDomain.hx:118-220`), Underlay is inside **Display**
(`ArchKitPanel.hx:336-348`), and snap is a magnet icon.

**Status: Done.** `ARCHKIT.md` now describes the BIM panel's sections, the ribbon, the **Document
view** list, **Display → Underlay** and the magnet button.

**Cleanup.** Done: the unused `PLAN_TOOLS`, `QUICK_TOOLS` and `floatingToolPalette` are deleted.

## 3. Scenarios B1-B5

One journey each for `app/tests/usability/src/usability/UsabilitySuite.hx`. "Today" is a
prediction from the code, not a test result.

### Harness work needed first

1. **Open a building.** Add `UiDriver.openBuilding`, like `openPart` (`UiDriver.hx:63`), which
   copies the example first. Use `aec/archkit/examples/house.hxon` and `empty.hxon`.
2. **Point at the plan.** Add `clickPlan(x, y)` and `dragPlan(x0, y0, x1, y1)` in model mm,
   converted with the plan's own `PlanFrame`. They must send ordinary pointer events and never
   call `ArchitectureSession` directly.
3. **Read the result.** Add read-only `buildingSource()`, `draftSource()` and `undoDepth()`.
4. **Open the BIM sample.** Done in `620eff8ca2`: `UiDriver` takes the app's `demo` flag.
5. **Read painted text.** Plan captions are drawn on the canvas, not exposed as controls. Expose
   the caption to accessibility, which screen readers need too.

Run B1 to B4 at 1600 x 1000 and 900 x 720. Audit each marked step with `step(name)`.

`bimAndTelemetryBasics` already covers part of B5: it finds **North Window 01** in the Spatial
tree and **Standard Window** in Types, and reads their values, at both sizes.

### B1. `bimNewBuilding`: draw a first room and door

1. On Start, click **Empty** under NEW BUILDING. Expect 2D Plan active with **Room** on.
2. `dragPlan(0, 0, 5000, 4000)`. Expect one `space` in the source, 5 m by 4 m.
3. Choose **Door** and click the south wall. Expect one `door`.
4. Choose **Select**, select the door, and press Delete. Expect no `door`.
5. Undo once. Expect the door back.

**Today:** steps 1 to 3 should pass. Step 4 fails (P0-5).

### B2. `bimDimensionTyping`: set an exact size

1. Open `house.hxon` and select **Living** in the plan.
2. Click its width dimension, type `6500`, press Enter. Expect `width` = 6500 mm and one undo step.
3. Click it again, type `6000`, then click empty space. Expect 6000 mm.
4. Select the **Front** door, click its offset, type `1.2m`, press Enter. Expect `along` = 1200 mm.
5. Undo three times. Expect the original source exactly.

**Today:** step 3 loses the value and step 4 centres the door (P0-6).

### B3. `bimCodeRecovery`: break the code and recover

1. Open `house.hxon`. Change Living's width in the Inspector so that history exists.
2. In Code, delete a closing brace and wait for the check. Expect "Draft has errors" with a reason.
3. In 2D Plan, choose **Room** and click. Expect Code to show the same reason.
4. Press Undo in the toolbar. Expect the step 1 edit kept and the draft recoverable.
5. With the draft invalid, press Save. Expect the file on disk unchanged and a choice that can
   save the last valid version.
6. Click **Revert**. Expect "In sync" and the step 1 edit still present.

**Today:** steps 3, 4 and 5 fail (P0-2, P0-1, P0-3).

### B4. `bimSyncAndViews`: one selection and history across panels

1. Open `house.hxon`. Select the **Front** door in Hierarchy. Expect the Inspector to show it and
   Code to reveal its block.
2. Change its width in the Inspector. Expect the source to match.
3. Undo with Code focused, then redo from the toolbar. Expect the old width, then the new one.
4. Open Section, Elevation, Sheet and Quantities, returning to Plan from each by the same control.
5. Open **Opening types**, then click a wall in the plan. Expect that wall's properties.
6. Resize the plan pane to 480 px. Expect every toolbar action visible or in an overflow menu.

**Today:** steps 3, 4 and 5 fail (P0-4, P1-9, P1-12). Step 6 is untested (P1-10).

### B5. `bimTrees`: Spatial and Types

1. Open an empty scene and show BIM. Expect an explanation and a way to start.
2. Open the BIM sample. Expect Spatial expanded to **North Exterior Wall** and its two windows.
3. Select **North Window 01**, then switch to Types. Expect it still selected under
   **Standard Window**.
4. Override its width, then use **Reset to type** **(new)**. Expect the type's 1200 mm.
5. Select **Studio Project**. Expect `bim.class` to be read-only.
6. Repeat step 2 with the BIM pane at 360 x 500. Expect at least five tree rows visible.

**Today:** steps 1, 3 and 5 fail (P1-1, P1-2, P0-7). Step 4 needs the P1-4 fix. Step 6 is
untested (P1-10).

## Suggested order

Waves 10 and 11A did the P0 items, and wave 12 most of the P1 items. Next: encode B3 and B1, then
finish P1-5, P1-2, P1-4, P1-6 and P1-10, and name the remaining edits (P1-11).

1. **Protect work:** P0-1, P0-2, P0-3 and P0-4 together, since all four concern the draft and its
   history. Encode B3 first.
2. **Direct editing:** P0-5, P0-6, P1-5 and P1-8, with B1 and B2.
3. **Navigation and feedback:** P1-6, P1-7 and P1-9 to P1-14, with B4.
4. **BIM panel:** P0-7 and P1-1 to P1-4, with B5. P0-7 is small and can land at any time.
