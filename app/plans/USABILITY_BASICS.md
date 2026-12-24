# Usability basics: the first 15 minutes

Scope: launching, opening, adding, selecting, moving, undoing, saving and
pressing Play. CAD, robot and machining depth is out of scope.

**Method.** Audited by reading the code at `e461e12cb` on 2026-12-23. The editor
was not run, and no tests were run. Findings marked *trace* follow a call chain
and should be reproduced in the editor before being fixed. Paths are relative to
`app/src/` unless they start with another top-level directory. "UI library"
means `haxeon/packages/ui/src/`.

**Line numbers refer to commit `e461e12cb`** (for example,
`git show e461e12cb:app/src/Main.hx`). Descriptions of a problem say how the code
was at that commit.

## The six usability plans

| Plan | Covers | Audited at | Still open, as of wave 16 |
|---|---|---|---|
| This one | Launching, documents, selecting, moving, Play | `e461e12cb` | Leftovers of P0-6, P1-1, P1-3 and P1-10; F-4 |
| [CAD](USABILITY_CAD.md) | Authoring parts and sketches | `241cc5e44` | P1-5, P1-8, P1-10 and P1-12, each partly done |
| [Machine](USABILITY_MACHINE.md) | Machine, Mission, CNC, preview, variants | `9fcec4b622` | P1-2 and P1-3 partly done |
| [BIM](USABILITY_BIM.md) | Building plan, BIM panel, Code | `9fcec4b622` | P1-2, P1-4, P1-5, P1-6, P1-10 and P1-11, each partly done |
| [Code](USABILITY_CODE.md) | Code, tabs, Documents, catalogs, sheets | `7b97c6f8f1` | P1-2, P1-3 and P1-4 partly done; P2 |
| [Print and vision](USABILITY_PRINT_VISION.md) | Real printer, sensors, cameras, displays | `7b97c6f8f1` | P1-10 partly done; P2 |

All **50 P0s** across all six plans are Done. In all six, problem descriptions,
line numbers and "Today" predictions say how the code was at the audit, and **Done** means
that the fix was implemented and verified in code/tests.

## Status of this plan

**Status updated 2026-12-23**, after improvement waves 1 to 4 and the Start page
pictures, and checked again after wave 15. Waves 1 to 3 are in `241cc5e44`; wave 4 and the pictures are in `44179b120`.
**Done** means the fix was read in the code. The "Done when" checks were not all
gone through; see [Not verified](#not-verified).

**UsabilitySuite** passed 12/12 after wave 4, and 19/19 with `--strict` in wave 11. It has
since gained the `editorSettingsAndShortcuts` (wave 12) and `machineControlAndCnc`
(wave 13) journeys. It was not run for this update.

## Summary

| ID | Problem | Status |
|---|---|---|
| P0-1 | New, Open, Close, tab switches and Save silently drop an open sketch | Done; tests cover only part |
| P0-2 | "Empty scene" on the Start page appears to do nothing | Done |
| P0-3 | The simulation hint names a button that does not unlock editing | Done |
| P0-4 | Delete does not delete | Done |
| P0-5 | The viewport context menu is built but can never open | Done |
| P0-6 | A closed panel can only come back by resetting the whole layout | Done; Project panel still unreachable, Mission not in the Panels menu |
| P0-7 | New replaces the document, while Open adds a tab | Done |
| P1-1 | Errors go only to the Console | Done; a few messages left |
| P1-2 | Deleting a profile with accessories throws outside the handled errors | Done |
| P1-3 | Menus and the palette hide shortcuts | Done; two menus left |
| P1-4 | Icon-only toolbar buttons have no tooltip | Done |
| P1-5 | Different actions share an icon | Done |
| P1-6 | Global settings hide behind a grid-spacing button | Done |
| P1-7 | A new object can be invisible or overlap the last one | Done |
| P1-8 | The two Play commands have separate bindings | Done |
| P1-9 | Switching tabs discards a running simulation without saying so | Partly: logged to the Console only |
| P1-10 | Opening a manifest through Open blocks the window | Done; saved project documents still block |
| P1-11 | Long load failures are cut off | Done |
| P1-12 | Save suggests an extension the docs do not use | Done |

Also done, though not in the audit: the Inspector now starts with **Object**
(Name), then Transform, Geometry, Rendering and Physics; Save is the filled
button only while there are unsaved changes; and a Hierarchy search says when
nothing matches. In wave 4 the Machine tab got its own gear icon, and the Sensors
panel stopped repeating the toolbar's Undo, Redo and transport buttons, except for
scripted setups. Its Apply or Rebuild button is filled only while an active
simulation has pending changes.

The follow-up F-1 (example card pictures) and the documentation contradictions are
also done.

Suggested order: run the scenarios in section 4 against the finished items, then
the leftovers in P1-10, P1-9 and F-4.

## 1. P0: broken or contradictory basics

### P0-1. Document actions silently drop an open sketch (*trace*)

Applies to sketches in scene documents, not `.part.hxon` parts.

- `cancelActiveDrag` does more than cancel a drag: it calls
  `scene.cancelSelectedSketchEdit()` (`Main.hx:3537-3543`), which closes the
  sketch (`EditorScene.hx:2703-2713`).
- **New, Open and window close.** `interrupt` cancels the pending edit *before*
  `protect` checks `isDirty()` (`SceneDocumentController.hx:183-187`, `165-167`).
  `isDirty` counts unsaved sketch changes (`ProjectDocumentSession.hx:1656`), but
  the sketch is already gone. If it was the only change, there is no prompt. If
  there is a prompt, Cancel does not bring the sketch back.
- **Save.** `documentChanged` also calls `cancelActiveDrag` (`Main.hx:3441`) and
  is the controller's `changed` callback (`Main.hx:1253`, `1269`).
  - Untitled document: `choose` calls `changed()` before the dialog opens
    (`SceneDocumentController.hx:205-207`), so the sketch is dropped before the
    file is written, even if the user cancels the dialog.
  - Existing file: the file is written first, then the sketch closes
    (`SceneDocumentController.hx:191-196`). The document can then read as
    modified, because `hasUnsavedSketchDraftChanges` compares against the saved
    draft (`EditorScene.hx:4045-4049`).
- **Tab switch or new tab.** `activateTab` calls it too (`Main.hx:922`).

**Status: Done.** `cancelActiveDrag` leaves an open sketch alone, and the
unsaved-changes check runs before any cancellation. In a sketch, Undo and Redo
step through the sketch's own history. The `sketchPreservation` journey covers a tab
switch and the sketch's Undo and Redo. Remaining: tests for New, Open, close, Save,
Save As and a cancelled Save dialog.

**Fix.** Separate "cancel the pointer gesture" from "discard the sketch". Only
an explicit Cancel, or Discard in the prompt, may discard a sketch. Run the
dirty check before any cancellation.

**Done when.** Tests cover New, Open, close, Save, Save As, a cancelled Save
dialog and a tab switch, each with a changed sketch open. In every case the
sketch survives or the user chose Discard.

### P0-2. "Empty scene" on the Start page appears to do nothing (*trace*)

The card runs `editor.new` (`editor/StartPanel.hx:49-54`), which only calls
`requestNew` (`editor/EditorDocumentCommands.hx:41-45`). `documentChanged` brings
the 3D view forward only for parts (`Main.hx:3481-3485`). The Start page opens as
a tab over the 3D view (`Main.hx:1968-1972`), so it stays in front of an already
empty scene. Examples do bring the model forward
(`editor/ExampleCatalog.hx:460-466`), and new buildings close the Start page
(`editor/StartPanel.hx:69-72`). Opening a plain scene file has the same gap.

**Status: Done.** A successful New or Open brings the document forward
(`showDocument` in `Main.hx`) and keeps the panel its domain chose.

**Fix.** After any successful New or Open, activate `perspective`, unless the
document's domain chose another panel. Leave Start open if the action is
cancelled or fails.

**Done when.** Empty scene, Open file, a recent file and an example all end with
the document in front.

### P0-3. The simulation hint names the wrong button

The hint says "Simulation active. Press Design to edit."
(`editor/HierarchyPanel.hx:26`), and also appears in the Inspector
(`editor/InspectorPanel.hx:157-161`) and the Extrusions panel
(`editor/ExtrusionLibraryPanel.hx:155`). Pressing Design only switches layout
(`Main.hx:3684-3709`), while `canEditObjects` requires no active simulation
(`Main.hx:3518-3522`). The user ends up in Design with everything still locked.
The comment at `Main.hx:3711` also says Design restores the earlier mode.

**Fix.** Use "Simulation active. Press Stop to edit." and put a **Stop** button
beside the hint, running `sim.stop`. Keep Design as a layout switch, so a paused
simulation can still be inspected there.

**Status: Done.** The Hierarchy, Inspector and Extrusions panels say "Press Stop
to edit." with a Stop button beside it (`HierarchyPanel.simulationLockHint`).

**Done when.** Following the hint literally unlocks editing from either mode.

### P0-4. Delete does not delete

`scene.delete` has no shortcut (`editor/SceneObjectCommands.hx:188-190`), while
Duplicate beside it has Ctrl+D (line 186). In a sketch, Delete does work
(`core/cadkit/haxe/src/cadkit/sketch/edit/SketchKeymap.hx:34`).

**Fix.** Bind Delete to `scene.delete`, and disable it while a sketch is open, so
that Delete with nothing selected in the sketch cannot remove the whole object.
Verify that Delete stays with a focused text field.

**Status: Done.** Delete is bound, and disabled while a sketch is open.

**Done when.** Delete removes the selected object from the viewport and from the
Hierarchy, Ctrl+Z restores it, and Delete in a text field edits only the text.

### P0-5. The viewport context menu can never open

`view()` builds an 18-command menu when `contextMenuVisible` is true
(`Main.hx:1486-1511`). The field starts false (`Main.hx:1089`), and every
assignment at that commit sets it to false. The right button starts flying
(`EditorPerspectiveViewport.hx:2722-2740`). `app/README.md:13` still promises
right-click actions. The four mate commands are therefore palette-only.

**Fix.** Open the menu on right-button release when the pointer did not move
(`pointerMoved` is already tracked) and no fly key was used. Select the object
under the pointer first. Cut the list to actions on that object: Frame,
Show/hide, Isolate, Duplicate, Delete and mates. Drop grid spacing and Reset
workspace.

**Status: Done.** A right click that neither drags nor flies selects the object and
opens the menu; in a part document it leaves the selection alone. The list is now
Frame, Fit all, Show / hide, Isolate, Show all, Duplicate, Delete, Add hole on
selected face, the four mates and Make the mates a joint. Adding objects, grid,
snapping, overlays and Reset workspace are gone from it.

**Done when.** Right-click opens the menu, right-drag still flies, and Escape
closes the menu.

### P0-6. A closed panel cannot be reopened on its own

Console, Telemetry, Machine, Project, Mission and CNC are closable
(`Main.hx:2635-2643`). There is no Panels menu: More offers only Reset workspace
(`Main.hx:1540-1558`), and the dock library registers only close and reset
(UI library `docking/DockWorkspaceModel.hx:397-418`). No code in `app/src`
reopens Console or Telemetry by itself. Closing Console matters most, because
most errors go only there (P1-1). The Project panel is in neither default layout
(`EditorWorkspaceLayout.hx:36-65`), and nothing opens it.

**Status: Done.** `workspace.show.` commands exist for Hierarchy, Inspector,
Sensors, Machine, CNC (since wave 13), Console and Telemetry, and are listed under
**Panels** in More with check marks. Remaining:

- The Project panel is still registered, and nothing opens it.
- Mission is not in the list. A closed Mission panel returns through **Show steps** or
  **Show mission** on the scene card, or Reset workspace.

Closable dock tabs now have a close button, and a middle-click closes them too.

**Fix.** Register a `workspace.show.<panel>` command for each general panel, with
a check mark when open, and list them under **Panels** in More. Remove the
Project panel, since the viewport card already shows the same view
(`Main.hx:3035-3036`).

**Done when.** Any closed panel returns in two clicks or through the palette,
and the rest of the layout does not move.

### P0-7. New replaces the document, while Open adds a tab

- Open uses a new tab unless the current one is empty and untitled
  (`Main.hx:885-910`).
- New (Ctrl+N) replaces the current document
  (`editor/EditorDocumentCommands.hx:41-45`). Ctrl+T makes a tab
  (`Main.hx:3405-3406`).
- An example also replaces the current document (`Main.hx:1986-1996`).

**Status: Done.** New, Open, recent files, examples and new buildings reuse an
empty untitled tab and otherwise add one. An example gets its tab only once it is
ready, so cancelling leaves the tabs as they were. Ctrl+T remains a separate
command. Open does the same: its tab is added only once the document has loaded, so a
declined prompt, a cancelled build or a failed file leaves no empty tab.

**Done when.** No New, Open or example action replaces a document that has
content.

## 2. P1: friction and discoverability gaps

**P1-1. Errors go only to the Console.** Failed edits are logged and nothing else
happens (`Main.hx:3319-3331`). The same is true of STEP import and export
(`editor/SceneObjectCommands.hx:146-183`), a rejected Play
(`editor/SimulationCommands.hx:25-31`) and an Open chooser failure
(`Main.hx:891-896`). *Fix:* show the last failure in the status bar in the danger
colour, with a click that opens the Console. *Done* for edits, rename, STEP and
flat-pattern files, refused Play, Preview and Step, failed builds and the Open
chooser. Still Console-only: a refused mate conversion
(`editor/AssemblyCommands.hx`), backend overrides in the Sensors panel, and a
failed workspace save.

**P1-2. Deleting a profile with mounted accessories throws outside the handled
errors.** `deleteSelected` throws a plain string (`EditorScene.hx:1755-1760`),
but `runSceneEdit` catches only three CAD error types (`Main.hx:3323-3329`), and
a plain command action has no catch (UI library `core/Command.hx:114-121`). What
the user sees was not checked. *Fix:* catch all exceptions in `runSceneEdit` and
report them through P1-1. *Done.*

**P1-3. Menus and the palette hide shortcuts.** `CommandMenu` passes neither the
shortcut nor the checked state to its items (UI library
`widgets/commands/CommandMenu.hx:59-69`), although `MenuItem` has a shortcut
field (`widgets/overlays/Menu.hx:336`). So the viewport options menu does not
show which spacing or lighting is active. Palette rows show the label and check
only (`widgets/commands/CommandPalette.hx:175-177`). *Fix:* show both, using the
user's current bindings. *Done* for More, the viewport options and context menus,
and the palette. The Hierarchy row menu (`Main.hx`) and the Add menu
(`editor/SceneAddMenu.hx`) build their own items and still omit them.

**P1-4. Icon-only toolbar buttons have no tooltip.** In compact density, New,
Open, Save, Undo, Redo, mode and Frame lose their labels (`Main.hx:2614-2621`),
and `CommandButton` adds only an accessibility name (UI library
`widgets/commands/CommandButton.hx:79-86`). The Hierarchy's Duplicate and Delete
buttons are icon-only at every width (`editor/HierarchyPanel.hx:377-378`). *Fix:*
add a tooltip with name and shortcut in the shared helpers. *Done* in the app's
toolbar helpers and the Hierarchy; `CommandButton` itself is unchanged.

**P1-5. Different actions share an icon.** Frame, Fit, Camera and Visibility all
use `Inspect`; Reset, Ortho and the edge display all use `Cube`
(`Main.hx:2858-2863`, `2935`, `2951`, `2969`). In compact density the labels
disappear. *Fix:* one distinct icon per action. *Done.*

**P1-6. Global settings hide behind a grid-spacing button.** The button labelled
"0.2 m" also holds lighting, anti-aliasing, collisions and overlays
(`Main.hx:1648-1670`, `2912-2926`). *Fix:* label it **View options**, and group
its items under headings. *Done:* the button reads "View · 0.2 m" ("View" when
narrow), and the menu has check marks and the headings Grid, Lighting and Display.

**P1-7. A new object can be invisible or overlap the last one.** The basic kinds
are created at the origin (`editor/ObjectKindRegistry.hx:96-120`). A rectangle is
1.6 m wide and a mounting plate 0.08 m (lines 79 and 86), so a plate can sit
inside the rectangle. Creation selects the object but does not frame it
(`model/SceneModel.hx:43-49`). *Fix:* place new objects at the view centre on the
ground, offset until clear, and frame them when they are tiny or off screen. *Done*, except
that placement starts at the origin, not at the view centre. A new object moves
right along X until its box is clear of the others with a 5 cm gap
(`model/SceneModel.hx`, `clearX`), and is framed when it is partly outside the view
or would look smaller than 48 pixels (`Main.hx`, `revealCreated`).

**P1-8. The two Play commands have separate bindings.** The toolbar runs
`sim.play` and `sim.pause`; F5 belongs to `sim.toggle`
(`editor/SimulationCommands.hx:72-87`). Rebinding "Simulation: Play" leaves F5
unchanged, and the tooltips hard-code "F5" (`Main.hx:2421`, `2426`). Stop has no
shortcut (`editor/SimulationCommands.hx:122-126`). *Fix:* have the toolbar run
`sim.toggle`, build tooltips from bindings, and give Stop a shortcut. *Done:*
the toolbar's one Play / Pause button runs `sim.toggle`, tooltips follow the
bindings, and Stop is F8. `sim.play` and `sim.pause` stay registered for the
palette and the scripted Sensors controls.

**P1-9. Switching tabs discards a running simulation without saying so.**
`activateTab` calls `simulation.clear()` (`Main.hx:921`) but does not leave
Simulate mode or log anything. *Fix:* report "Simulation stopped" and return to
the earlier mode. *Partly:* it returns to Design and logs "Simulation stopped",
but only in the Console. Since wave 15 the rows of the Documents panel are disabled
during a simulation instead (Code P1-6).

**P1-10. Opening a manifest through Open blocks the window (*trace*).** After the
trust prompt, a `.toml` project loads synchronously
(`SceneDocumentController.hx:81-91`, `121-133`), with no progress or Cancel.
Examples and `.mtrg` files load in the background with both (`Main.hx:870`,
`1946-1955`). *Fix:* use the background path after trust is granted. *Done*
for manifests: once trusted, a `.project.hxon` builds in the background with
progress and Cancel, and the reviewed manifest is checked again before its code
runs. Remaining: a saved `.materia` document that belongs to a source project still
loads in place (`SceneDocumentController.openAccepted`).

**P1-11. Long load failures are cut off.** The alert row shortens the message to
at most 100 characters and has no tooltip (`Main.hx:2333-2340`). The status bar
says only "Project could not be opened" (`Main.hx:2581`). *Fix:* add **Details**,
which opens the Console at the full message, and **Copy**. *Done:* the banner has
both, beside the close icon.

**P1-12. Save suggests an extension the docs do not use.** Save suggests
`Untitled.materia.json` (`SceneFileDialogs.hx:55`), while examples and concept
pages use `.materia` (`docs/manual/start-and-projects.md`, Open questions).
*Fix:* choose one; `.materia` is recommended. Change `BrowserFiles.hx:29` too. *Done:*
both use `.materia`.

### Documentation that contradicts the code

**Status: Done.** The `docs/manual/` and `app/README.md` contradictions were fixed on
2026-12-23. The table records what `app/README.md` said at `e461e12cb`, with that
commit's line numbers.

| Document | Said | Code | Status |
|---|---|---|---|
| `app/README.md:796-799` | A click selects the outer group, then descends | A click selects the hit part (`EditorScene.hx:2788-2797`); README lines 20-22 agree with the code | Done: paragraph removed |
| `app/README.md:838` | Shift locks a drag to one axis | `PerspectiveSceneDrag.hx` has no axis lock | Done: claim removed |
| `app/README.md:14` | Workspace reset has a shortcut | None is registered (UI library `docking/DockWorkspaceModel.hx:415-418`) | Done: claim removed |
| `app/README.md:1072`, `1078` | Diagnostics appear in a Simulation panel | No such panel is registered (`Main.hx:2627-2646`) | Done: names the status bar and Console, and the Sensors panel |

Example links in `app/README.md` use `../core/cadkit/examples/`, and all of them resolve.
The README also now matches P0-3 (Stop, not Design, ends a simulation) and the part
editor's current Enter, Escape and Save behaviour.

In `docs/manual/`, the manual now says that Open accepts a project manifest, drops the
settled question about `preferences.json`, and lists the tab commands,
`sim.preview` and `scene.toggle-orthographic`.

## 3. Remaining visual and UX follow-ups

Seen in the storyboard captures of 2026-12-23 (`app/build/usability-storyboard/`,
a build output that is not in the repository) and in the code. None of these
blocks the first 15 minutes.

**F-1. Example cards look alike.** `editor/StartExamplePreview.hx` draws one line
sketch per category, with a few exceptions by family. Under Robotics & handling,
Picking station, Six-axis robot arm and the reference arms all show the same arm,
so only the title tells them apart. *Fix:* give each example its own picture,
such as a small image rendered ahead of time, and keep the line sketch as the
fallback. The page must still not compile or load models. *Done when:* no two
cards visible together at 1600 px have the same picture, unless they are variants
of one machine. **Status: Done.**

- 20 of the 28 example families ship a 3D screenshot of the model in
  `app/assets/previews/`, taken by `app/tools/capture-example-previews.py`.
- All 28 families have their own line drawing in `StartExamplePreview.hx`, used when
  there is no screenshot. Eight rely on it today: reference arms, arm comparison,
  tending controllers, machine tending, robot screwdriving, flexspline hobber, mill
  and two robots.
- `editor/DocumentThumbnails.hx` captures the 3D view on every successful save. **Recent
  files** cards show that picture, as does the card of an example project the user has
  saved. Pictures are kept in the user's cache directory, not beside the document. A
  file that has not been saved with the 3D view drawn keeps a plain card.

Variants of one family share its picture. The 1600 px check was not made in the running
editor.

**F-2. In a part document, modelling tools crowd out the Hierarchy.** The left
panel starts with the active sketch, Edit sketch and up to nine modelling
buttons, and the tree comes last. In the `lug.part.hxon` capture at 1600 × 1000
the tools take about 360 px above a one-row tree, which leaves little room for it
in a small window. *Fix:* move the modelling tools to their own place, such as a
toolbar over the 3D view or a collapsible section, and keep the tree at the top of
the panel.
*Done when:* the tree is the first thing in the Hierarchy in every document type,
and every modelling tool is still one click away. **Status: Done.** The tree comes
first and keeps at least three rows. The tools follow under **PART TOOLS**, and
scroll when the panel is too short for both.

**F-3. Tree rows are announced by their internal ID.** `TreeView` uses the item's
key as its accessible name (UI library `widgets/collections/TreeView.hx`,
`Semantics(AccessibilityRole.TreeItem, itemKey, ...)`), so a screen reader says an
ID such as `rectangle-1` instead of "Rectangle". *Fix:* let the tree model supply
a readable name, with the key as the fallback, and use it in the Hierarchy, BIM
and Visibility trees. *Done when:* the `basicSceneEditing` journey in
`app/tests/usability` no longer reports this observation. **Status: Done**
for all three trees, through `TreeViewModel.accessibleLabel`; the Visibility tree
followed in wave 13. The arrows are named after their rows too, such as "Collapse
Usability mill", so the journeys no longer exempt repeated names.

**F-4. Leftovers of finished items.** **Status: Partly.** Done: the viewport context
menu is shorter (P0-5), dock tabs have close buttons (P0-6), and a cancelled Open
leaves no empty tab (P0-7). Open:

- Remove the Project panel, which is still registered and which nothing opens
  (P0-6).
- Show current shortcuts in the Hierarchy row menu and the Add menu (P1-3). The row
  menu writes "(Space)" and "(F2)" into its labels and shows none for Duplicate,
  Delete and Frame.

## 4. Canonical scenarios

Use these as acceptance scripts for the fixes above. Start each with a clean
settings directory, unless it says otherwise.

**Checks that apply to every scenario**

- **Widths:** run at 1600, 900 and 600 px wide. These give the Full, Compact and
  Minimal toolbars from a fresh launch (`EditorToolbarLayout.hx:12-20`). No
  needed action may disappear without another visible route.
- **Keyboard:** every step has a keyboard route, focus is visible, and Escape
  closes the topmost menu or dialog only.
- **Feedback:** every action changes something visible, or says why it did not,
  without the Console being open.

### S1. Launch and start an empty scene

1. Launch the editor with no arguments.
2. On the Start page, click **Empty scene**.
3. Click **Add** in the Hierarchy and choose **Rectangle**.

| Aspect | Accept when |
|---|---|
| Discoverability | The Start page offers Empty scene, Open file and examples without scrolling at 1600 px |
| Feedback | The 3D view comes forward after step 2; the rectangle is visible, selected and named in the Inspector after step 3 |
| Keyboard | Ctrl+N gives the same result as step 2; Add can be opened and used with the keyboard |
| Responsive | At 600 px, Add and the 3D view are both reachable |
| Recovery | Show Start page in More brings the page back; Ctrl+Z removes the rectangle |

Covers P0-2, P0-7, P1-7.

### S2. Open an example, a file and a failing project

1. On the Start page, search for an example and open it.
2. While it loads, click **Cancel**, then open it again.
3. Press Ctrl+O and choose a saved scene.
4. Press Ctrl+O and choose a `.project.toml` that does not compile.

| Aspect | Accept when |
|---|---|
| Discoverability | The trust prompt names the project and explains that its code will run |
| Feedback | Every load shows a phase, elapsed time and Cancel; the window keeps responding |
| Keyboard | Ctrl+O, Enter and Escape are enough for steps 3 and 4 |
| Responsive | At 600 px the failure is identifiable and its full text is one action away |
| Recovery | Cancel and failure both leave earlier documents open and unchanged |

Covers P0-2, P0-7, P1-10, P1-11.

### S3. Look around and select

1. Open an example with several parts.
2. Orbit, pan and zoom; then hold the right button and fly.
3. Click a part in the 3D view, then another in the Hierarchy.
4. Press F, then Home.
5. Right-click a part without moving, and choose **Isolate**. Then show all.

| Aspect | Accept when |
|---|---|
| Discoverability | Navigation controls can be found from the viewport; each toolbar icon is distinct and has a tooltip |
| Feedback | Selection matches in the 3D view, Hierarchy, Inspector and status bar |
| Keyboard | F, Home and Space work with the viewport focused; the Menu key opens the row menu |
| Responsive | At 600 px, Frame, Fit and View options remain available |
| Recovery | Home finds the model from any camera position; Show all undoes Isolate |

Covers P0-5, P1-4, P1-5, P1-6.

### S4. Add, move, rename, duplicate and delete

1. In an empty scene, add a rectangle and then a mounting plate.
2. Drag the plate, and press Escape before releasing. Drag it again and release.
3. Nudge it with the arrow keys.
4. Press F2 in the Hierarchy and rename it.
5. Press Ctrl+D, then Delete.
6. Press Ctrl+Z until the scene is empty, then redo everything.

| Aspect | Accept when |
|---|---|
| Discoverability | Menus show the shortcuts for Rename, Duplicate and Delete |
| Feedback | Each new object is visible and does not overlap the last; a refused edit gives its reason |
| Keyboard | Steps 3 to 6 need no pointer; Delete in the rename field edits text only |
| Responsive | Rename and the Add menu fit on screen at 600 px |
| Recovery | Escape restores the start position; each action is one undo step |

Covers P0-4, P1-1, P1-2, P1-3, P1-7.

### S5. Save, close and reopen without losing work

1. Add an object and press Ctrl+S. Cancel the dialog, then save.
2. Start a sketch, draw a line, and press Ctrl+S.
3. With the sketch still changed, try Ctrl+N, a tab switch and closing the window.
   Choose Cancel in any prompt.
4. Save, quit, relaunch, and open the file from **Recent files**.

| Aspect | Accept when |
|---|---|
| Discoverability | Unsaved state is visible with one tab and with several |
| Feedback | Saving clears the unsaved mark and does not close the sketch |
| Keyboard | Save, Don't Save and Cancel are reachable without the pointer |
| Responsive | Unsaved state and Save remain visible at 600 px with three tabs open |
| Recovery | Cancel always leaves the document and sketch as they were; a failed save keeps the document modified |

Covers P0-1, P0-7, P1-12.

### S6. Play, inspect, stop and edit again

1. Open an example that simulates, and press F5.
2. Press F5 to pause, F10 to step and Shift+F5 to reset.
3. Try to rename a part, and follow the hint exactly as written.
4. Edit the scene, press Play again, and switch document tab.

| Aspect | Accept when |
|---|---|
| Discoverability | Play, Pause and Stop explain themselves and show their current shortcuts |
| Feedback | Building, running, paused and stopped look different; a rejected Play says why in the status bar |
| Keyboard | Play, pause, step, reset and stop all have shortcuts; rebinding Play changes the toolbar's key too |
| Responsive | The simulation state is still readable at 900 px, where the state chip is hidden (`Main.hx:2457`) |
| Recovery | The hint unlocks editing in one action; a tab switch reports that the simulation stopped |

Covers P0-3, P1-1, P1-8, P1-9.

### S7. Rearrange the workspace and recover

1. Drag a panel to a new place, then close **Console** and **Telemetry**.
2. Cause an error, for example by importing an invalid STEP file.
3. Reopen Console by itself.
4. Switch to Simulate and back, then restart the editor.
5. Choose **Reset workspace**.

| Aspect | Accept when |
|---|---|
| Discoverability | More has a Panels section that shows which panels are open |
| Feedback | The error is visible while Console is closed |
| Keyboard | Every panel can be opened from the palette |
| Responsive | A panel reopened at 600 px is usable, not a sliver |
| Recovery | Reopening one panel leaves the others in place; the Design layout survives the restart; Reset restores the default |

Covers P0-6, P1-1.

## Not verified

- The scenarios in section 4 were not gone through by hand. Run S1, S4, S5, S6 and
  S7 first, and add the missing P0-1 sketch tests.
- `app/tests/usability` drives the real editor code without a window, so it does not
  check rendering, native dialogs or focus between windows. It has no journey for
  the trust prompt, a background build and its Cancel, the failure banner's Details
  and Copy, middle-clicking a tab, or the viewport context menu.
- The `minimalWidth600` journey covers the toolbar, Add, undo and Play at 600 px.
  The other scenarios were not checked at that width.
- The storyboard captures are from before wave 4 and the Start page pictures, and need
  to be taken again.
- Capturing a picture on save, and its card under Recent files, have no test and were not
  tried in the editor.
- Screen reader behaviour and the browser build were not checked.
