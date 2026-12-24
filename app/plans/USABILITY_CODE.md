# Usability: Code, project browser, materials, catalogs and sheets

Scope: the **Code** panel and HXON sessions, document tabs, the project browser, project
variants, the extrusion library and Motedis catalog, the material library, drawing sheets, and
the sheet cutting plan. General basics are in [USABILITY_BASICS.md](USABILITY_BASICS.md), the
building plan in [USABILITY_BIM.md](USABILITY_BIM.md), and running variants and CNC jobs in
[USABILITY_MACHINE.md](USABILITY_MACHINE.md).

**Method.** Audited by reading the code at `7b97c6f8f1` on 2026-12-23. Nothing was built, and
neither the editor nor any test was run. Findings marked *trace* depend on a sequence of calls,
or on layout, so reproduce them before fixing. Paths are relative to `app/src/` unless they
start with another top-level directory.

**Status updated 2026-12-23**, after waves 14 (`a016a9ea03`) and 15 (`bedf80a0c6`). Of the P0 items, 5
is **Partly done** and the rest are **Done**. Of the P1 items, 2, 3, 4 and 6 are **Partly done** and
the rest are **Done**. What is open is in the table and under each unfinished item. The fixes were
read in the code, not tried in the editor. The scenarios in section 4 are not written as journeys.
The P2 items are still open. Descriptions, line numbers and "Today" predictions say how the code was
at the audit.

**Two different things are called a sheet:**

| Panel | What it edits | Where it is stored |
|---|---|---|
| `SheetInspector` | Drawing sheets of a building | The `.hxon` text, with undo |
| `SheetWorkflowPanel` | Stock sheets and cutting plans | A `.sheet.json` file beside the project; since wave 14 with its own undo |

## Summary

| ID | Problem | Area | Status |
|---|---|---|---|
| P0-1 | The cutting plan panel does not update after most of its own actions | Cutting plan | Done |
| P0-2 | One click records a finished cut, with no confirmation or undo | Cutting plan | Done |
| P0-3 | Cutting plan edits go straight to disk, and **Save** suggests otherwise | Cutting plan | Done |
| P0-4 | Cutting plan errors and results appear only in the Console | Cutting plan | Done |
| P0-5 | The shipped cutting plan never opens, and nothing says the feature exists | Cutting plan | Done |
| P0-6 | Drawing sheet edits are lost on switching sheets, and missing from the PDF | Drawing sheets | Done |
| P0-7 | After a cancelled or failed load, the variant list names the wrong variant | Variants | Done |
| P1-1 | Valid restored text is reported as "Draft has errors" | Code | Done |
| P1-2 | Code has almost no keyboard support, and errors do not lead to the line | Code | Partly done (click-to-error, highlight, Ctrl+Enter, separate hover line; find/F12/auto-indent open) |
| P1-3 | Parts and assemblies have no Code panel, but messages send users to HXON | Code | Partly done (messages name the file; read-only Code panel still open) |
| P1-4 | Tabs do not tell files with the same name apart, and can overflow | Tabs | Partly done (parent folders, unsaved name/tooltip, 200 px cap; overflow menu open) |
| P1-5 | The last document cannot be closed | Tabs | Done |
| P1-6 | During a simulation, Documents ignores clicks and tabs stop the run | Browser, tabs | Done |
| P1-7 | The project browser is titled BIM, and shows no open or unsaved state | Browser | Done (heading "Documents" + Open/Unsaved state; dock tab title left "BIM") |
| P1-8 | The extrusion library gives the wrong reason for being locked | Extrusions | Done |
| P1-9 | An extrusion preview error can disappear, and typing rebuilds geometry | Extrusions | Done |
| P1-10 | The extrusion library does not scroll, and every action looks primary | Extrusions | Done |
| P1-11 | **Create new frame project** replaces the open document | Extrusions | Done |
| P1-12 | Catalog errors are far from the action, and disabled buttons say nothing | Motedis | Done |
| P1-13 | Material forms are dropped without asking and ignore the keyboard | Materials | Done |
| P1-14 | The cutting plan's drawing, labels and exports are hard to use | Cutting plan | Done |

## 1. P0: broken or confusing basics

### P0-1. The cutting plan panel does not update after its own actions (*trace*)

- **Now:** the Inspector is rebuilt only when an observable field it read changes
  (`Main.hx:2951`). `SheetInventory` is not `Observable`
  (`manufacturing/manufacturingkit/haxe/src/materia/sheet/SheetInventory.hx:10`), and its
  `commit` only replaces `record` (`247-251`). The panel's explicit refresh calls were removed
  in `a2f22325c7`; `button` now runs the action and stops (`editor/SheetWorkflowPanel.hx:390-399`).
- **Effect:** **Allocate** (`112-116`) succeeds, but **Release** and **Confirm completed
  cutting** stay disabled. Moving a cut or refreshing references leaves the old order and "Plan
  invalid" text. The panel catches up only when something else changes, such as the selection.
  **Register sheet** does update, because it also sets an observable field (`111`).
- **Fix:** add an observable revision to the app, increment it after every successful inventory
  change, and read it in `build`. Include edits from the property fields (`459-490`, `523-554`).
- **Done when:** each action changes the panel in the next frame.

### P0-2. One click records a finished cut

- **Now:** **Confirm completed cutting** calls `inventory.execute(..., true)` directly
  (`editor/SheetWorkflowPanel.hx:168-175`). The `true` answers the inventory's own check, "Cut
  completion needs explicit confirmation" (`SheetInventory.hx:169-170`).
- **Effect:** the stock sheet is marked consumed, remnants are created and the file is written
  (`189-243`). No undo or "revert cut" exists. **Copy finished BOM to log** is the next button in
  the same row (`175-182`).
- **Fix:** open a dialog naming the plan, sheet, blanks and remnants, with **Record cut** and
  **Cancel**. Offer a way to reverse the most recent execution.
- **Done when:** a single stray click cannot consume stock.

### P0-3. Edits go straight to disk, and Save suggests otherwise

- **Now:** every edit goes through `commit`, which writes the file (`SheetInventory.hx:247-251`).
  The property fields turn history off (`editor/SheetWorkflowPanel.hx:229`, `311`, `471`, `533`).
- **Effect:** users may try a kerf or quantity expecting to discard it, but the old value is
  already gone. Ctrl+Z does not restore it, and may undo an unrelated document edit. The tab
  shows no unsaved mark, and **Save** (`142-143`) rewrites the same data.
- **Fix:** keep edits in memory with their own undo steps, mark the document as changed, and
  write on Save. If immediate writing is kept, remove **Save**, say "Changes are saved
  immediately", and still provide Undo.
- **Done when:** Undo restores a changed field, and the panel is honest about when it saves.

### P0-4. Cutting plan errors and results appear only in the Console

- **Now:** all button failures go to `app.log` (`editor/SheetWorkflowPanel.hx:392-396`), not to
  `reportFailure`, which also uses the status bar (`Main.hx:4138-4144`). **Validate** (`137-141`),
  **Export** (`165`) and the cut record (`172-174`) report the same way. A validation exception
  is discarded, leaving "Plan could not be validated." (`123-126`).
- **Effect:** with the Console closed, a refused action looks like a dead button.
- **Fix:** show the last result or error beside the action, use `reportFailure` for errors, and
  include the exception's reason in the validation line.
- **Done when:** every action has a visible result with the Console closed.

### P0-5. The shipped cutting plan never opens

- **Now:** the panel looks for the project path plus `.sheet.json`
  (`editor/SheetWorkflowPanel.hx:36`). For the picking station that is
  `materia.project.hxon.sheet.json`, the name its README also uses. The tracked file is still
  `materia.project.json.sheet.json`. When the file is missing, the panel returns nothing (`37`).
- **Effect:** the only sheet example in the repository shows no panel. Other projects show no
  sign that the feature exists, and there is no command to create a plan. When present, the
  panel sits at the bottom of the Inspector, below the selected object's properties
  (`editor/InspectorPanel.hx:384-388`).
- **Fix:** rename the example file. Give the cutting plan its own dock panel and command, with
  an empty state that offers **Create cutting plan**.
- **Done when:** the example shows its plan, and the palette finds the feature in any project.
- **Status: Partly done.** The example file is renamed, so the picking station shows its plan in the
  Inspector. Open: a dock panel, a command and **Create cutting plan**.

### P0-6. Drawing sheet edits are lost, and missing from the PDF

- **Now:** title, number, paper and orientation are form values until **Apply**
  (`SheetInspector.hx:73-86`). Nothing shows that they differ from the sheet.
  - Choosing another sheet calls `open`, which overwrites them (`SheetSettings.hx:26-41`,
    `ArchKitPanel.hx:724-725`, `editor/ArchitectureDomain.hx:171-176`). So does **Duplicate**
    (`SheetSettings.hx:62-67`).
  - PDF export uses the accepted plan and checks only for unapplied Code text
    (`SheetInspector.hx:28-41`).
- **Effect:** a typed title disappears without a prompt. A user who types a new number and
  presses **Sheet PDF** gets the old number on paper, with "Saved …" as confirmation.
- **Fix:** apply each field on Enter or on leaving it, as one undo step. If **Apply** stays,
  enable it only when something changed, and apply or ask before switching or exporting.
- **Done when:** the PDF always matches the form, and switching never drops a typed value.

### P0-7. The variant list can name a variant that is not loaded (*trace*)

- **Now:** a `Select` keeps the user's last choice until its caller passes a *different* value
  (`haxeon/packages/ui/src/core/ChosenValue.hx:21-26`). The variant view always passes the
  installed variant (`editor/ProjectVariantView.hx:41-44`). That value does not change when the
  unsaved-changes prompt is cancelled, the load is cancelled, or it fails
  (`ProjectVariantController.hx:112-130`, `156-159`).
- **Effect:** the list says "Variant B" over Variant A's scene and summary. Picking B again does
  nothing, because the list thinks it is already chosen. "Choose configuration…" sticks too.
- **Fix:** let `Select` accept a refused choice and return to the caller's value, or remount it
  after each attempt. Make the placeholder unselectable (MACHINE P1-10). Add **Try again**
  beside the error (`ProjectVariantView.hx:68`).
- **Done when:** the list always names the installed variant once loading ends.

## 2. P1: friction and discoverability

**P1-1. Restored text is called an error.** Text brought back by Undo or Redo is checked but not
applied. If valid, its message is "choose Apply to use the restored text"
(`ArchitectureSession.hx:707-712`), stored as `draftError`. The toolbar says "Draft has errors"
for any unapplied text (`HxonCodePanel.hx:152`), and the message adds "Fix it in Code"
(`ArchitectureSession.hx:32-33`). *Fix:* a separate "Restored, not applied" state, and errors in
the danger colour (the message has no colour now, `HxonCodePanel.hx:163-165`).

**P1-2. Code editing and keyboard.**
- Errors start with a line and column, but are not links and leave no mark in the text
  (`HxonCodePanel.hx:162-165`; BIM P1-11).
- No find, replace or go to line was found in the panel or its text field.
- Following a reference needs Ctrl-click (`173-189`). There is no key for it.
- Tab moves focus instead of indenting: `TextField` does not handle it, so the dispatcher moves
  on (`haxeon/packages/ui/src/core/EventDispatcher.hx:426-428`). Enter does not keep the
  indentation (`haxeon/packages/ui/src/widgets/text/TextField.hx:930`).
- Hover text replaces the status (`HxonCodePanel.hx:155`), hiding "Checking changes…".

*Fix:* a clickable error with a mark in the gutter, Ctrl+F, F12 for references, automatic
indentation, and a separate line for hover text. If Tab indents, keep a documented way out for
keyboard users. Add Ctrl+Enter for **Apply**, and name both shortcuts in tooltips.
*Partly done:* the error is a link and its line is highlighted, Ctrl+Enter applies, and hover text
has its own line. Open: find, F12 and automatic indentation.

**P1-3. No Code for parts and assemblies.** `HxonDocumentSession` holds text for all three kinds
(`HxonDocumentSession.hx:101-111`), but only the building domain registers a Code panel
(`editor/ArchitectureDomain.hx:24-27`). Dimension errors say "Use HXON to author named
dimensions" and "Edit the driving expression instead" (`HxonDocumentSession.hx:527`, `531`),
which the editor gives no place to do. *Fix:* start with a read-only Code panel for parts and
assemblies that follows the selection. Until then, name the file to edit in the message.
*Partly done:* the messages name the file. Open: the Code panel.

**P1-4. Tab labels and overflow.**
- The title is only the file name (`editor/DocumentTabBar.hx:59`), so two `frame.part.hxon` files
  look the same until hovered.
- The unsaved mark is a 6 px dot with no name or tooltip (`77-80`). The tab's accessible name is
  its path, without the state (`74`).
- Tabs have no maximum width, scrolling or overflow list (`44-48`, `134`), so several long names
  can push **+** and **More** out of view (*trace*). The 600 px journey uses one tab.

*Fix:* add the parent folder to duplicate names, add "unsaved" to the accessible name and
tooltip, shorten long names, and list hidden tabs in a menu. *Partly done:* all but the menu.

**P1-5. The last document cannot be closed.** With one document the strip becomes a path with no
close button (`editor/DocumentTabBar.hx:51-52`), and Ctrl+W is disabled (`Main.hx:3723-3724`).
*Fix:* keep the tab, and let Close leave the Start page after the usual prompt.

**P1-6. Documents during a simulation.** Clicking a document returns without a message
(`Main.hx:1000`), while clicking a tab stops the run and discards it, saying so only in the
Console (`1039-1047`; BASICS P1-9). *Fix:* one rule for both. Prefer asking "Stop simulation and
switch?", and disable browser rows with that reason until then. *Partly done:* the rows are disabled
with a reason. Open: tabs still stop the run, and only the Console says so.

**P1-7. Project browser.** For a building, the plans, sheets, library and source are in a panel
titled **BIM** (`Main.hx:2909`, `2937-2940`); linked files are in another, **Documents**
(`2906`). Documents highlights the current file but not which others are open or unsaved
(`editor/ProjectBrowserPanel.hx:59-65`). **3D Model** and **Code** are never highlighted
(`editor/ArchitectureDomain.hx:139`, `217`). Long names are not shortened
(`ProjectBrowserPanel.hx:107-109`), and there is no search. With no sheets, the section offers no
way to add one (`ArchitectureDomain.hx:161-187`). *Fix:* title it **Project** for buildings, mark
open and unsaved documents, shorten names with a tooltip, and add **New sheet** to the section.
*Done* for the heading (**Documents**) and the open and unsaved states. Leftovers: the dock tab still
says BIM, **3D Model** and **Code** are never highlighted, and there is no search or **New sheet**.

**P1-8. Wrong lock reason.** Inserting needs `canEditObjects()`, which is false for buildings,
parts and scripted scenes (`Main.hx:3836-3840`). Outside a simulation the panel always says
"Finish the current operation to insert parts." (`editor/ExtrusionLibraryPanel.hx:154-156`), but
there is no operation to finish. *Fix:* say "Extrusions can be added to scene documents" and
offer **New scene**. Keep the current text for a real pending operation.

**P1-9. Extrusion preview.** The cache key is stored before the geometry is built
(`editor/ExtrusionBrowser.hx:372-384`). If building fails, the next rebuild finds the key and
returns no mesh and no error, so the message vanishes while **Insert part** stays enabled. Each
keystroke in the length field also builds geometry while the panel is being built
(`ExtrusionLibraryPanel.hx:121`, `129-133`): `1`, `10`, `100`, `1000`. *Fix:* cache the failure
with the key, and wait for a short pause in typing. Accept units and Enter to insert.

**P1-10. Extrusion layout.** The main view is a plain column. Only the results scroll
(`ExtrusionLibraryPanel.hx:112-113`, `166`), between about ten fixed rows and a 130 px preview
(`546`). In a short dock the results shrink first and **Insert part** can be cut off (*trace*).
The local `actionButton` defaults to Primary (`35-40`), so the catalog, frame, cut list, "Back"
and "Cancel" buttons all look as important as **Insert part**. *Fix:* scroll the panel, pin the
insert row, and use Primary once per view. Say what **Repeat last** will insert.

**P1-11. New frame project.** The button prompts for unsaved changes, then installs the frame in
the current session (`ExtrusionLibraryPanel.hx:347-369`). New and Open add a tab instead
(`Main.hx:911-915`, `966-975`). *Fix:* open the generated frame in a new tab.

**P1-12. Motedis catalog.** Chooser errors go to the bottom, below the notes
(`editor/MotedisCatalogPanel.hx:134-137`), in the normal text colour. Later successes do not clear
them, and **Back to extrusion library** carries them along (`35-38`, `104`, `122`). Insert and
import buttons give no reason when disabled (`95-97`, `112`, `130`). Links ignore the result of
opening the browser (`83-90`). *Fix:* put errors under the action in the danger colour, clear
them on the next action, and add reasons.

**P1-13. Material forms.** **Assemblies** closes a half-filled form without asking
(`MaterialPanel.hx:119-122`), and any accepted building edit or Undo hides it, because the form
belongs to one plan snapshot (`135`). No field handles Enter or Escape (`138-143`). A mistyped
colour only makes the swatch disappear (`102-110`). Fields are fixed at 255 px in a view that
scrolls only vertically (`84-89`, `192-195`), so a narrow dock can clip them (*trace*);
`SheetInspector.hx:51-70` does the same at 260 px. A shared material must be picked from one long
list (`153-156`). **Delete** is disabled without saying that layers use it (`170-171`). *Fix:*
keep the form across unrelated edits, ask before dropping it, support Enter and Escape, validate
beside each field, and let fields fill the width.

**P1-14. Cutting plan presentation.**
- The layout is drawn with letters and dashes (`editor/SheetWorkflowPanel.hx:401-441`) in an
  ordinary `Text` with no monospaced font (`130-132`), so columns can misalign and lines wrap.
- Both lists lack a label and an accessible name (`73-91`).
- Every cut has the same **↑** and **↓** names, and they stay enabled at the ends, where they do
  nothing (`262-270`, `577-583`).
- **Allocate** is disabled for the default "Nominal stock" without saying to register a sheet
  first (`78-82`, `101-116`). **Register sheet** adds one at nominal size, with no measured size
  or way to remove it (`107-112`).
- **Export CSV + SVG** overwrites files beside the project without asking where (`144-165`).
- **Copy finished BOM to log** does not copy to the clipboard (`175-182`).

*Fix:* draw the layout on a canvas, label the lists and arrows, ask for measurements when
registering, use the file chooser, and copy the BOM to the clipboard.

## 3. P2: polish

- **Prompt text.** `session.label()` includes " *" (`ProjectDocumentSession.hx:1688-1691`), so the
  prompt reads "Save changes to house.hxon * before continuing?" (`Main.hx:3902`). An "Untitled 2"
  tab is just "Untitled" there.
- **Stock planner.** Offcuts are typed as `profile:length:quantity; …`
  (`ExtrusionLibraryPanel.hx:228`), and errors do not say which entry is wrong
  (`ExtrusionBrowser.hx:151-172`). Use a small table. Settings are not saved with the project.
- **Mount picking.** "Esc cancels" (`ExtrusionLibraryPanel.hx:407`) works only while the 3D view
  has focus (`EditorPerspectiveViewport.hx:3170`), but the user has just clicked in the dock
  (*trace*). Focus the viewport, or handle Escape in the panel as well.
- **Drawing sheets.** "Set PDF" can be read as a command; use "Export all sheets". Both exports
  suggest fixed names, not the sheet number (`SheetInspector.hx:34`, `142-143`).
- **Program errors.** `ProgramErrorMessage` matches any "contact" as a clearance problem
  (`ProgramErrorMessage.hx:21-24`), which would also catch a lost connection. A failed guard stop
  (`"Guard stop: …"` in `HobbingProgramPlayer.hx`) matches no case and says "Review the program"
  (`30-31`). Use error codes, and add a guard case that names the enclosure.

## 4. Scenarios C1-C6

One journey each for `app/tests/usability/src/usability/UsabilitySuite.hx`. "Today" is a
prediction from the code, not a test result.

**Harness work first:** `UiDriver.openBuilding`, as BIM section 3 asks; an `openProject` that
copies a project and its companion files; a fake file chooser that records and answers requests;
and a way to read the copied `.sheet.json`.

### C1. `cuttingPlanLifecycle`

Fixture: a copy of `picking-station`, with the companion file renamed. Keep the Console closed.

1. Open the project. Expect the cutting plan in the Inspector.
2. Show operations and press **Register sheet**, then **Allocate**. Expect **Release** enabled.
3. Change the kerf, then Undo. Expect the original kerf in the panel and on disk.
4. Make the plan invalid and press **Export**. Expect a visible reason.
5. Restore it and press **Confirm completed cutting**. Expect a dialog; **Cancel** changes nothing.
6. Confirm. Expect the sheet consumed and its remnants listed.

**Today:** without the rename, step 1 fails (P0-5). Steps 2 to 5 fail (P0-1, P0-3, P0-4, P0-2).

### C2. `drawingSheetEdits`

1. Open a building, choose **Views → Sheets**, and add two sheets.
2. Type a new title on the first, choose the second, and go back. Expect the title kept, or a prompt.
3. Type a new number and press **Sheet PDF**. Expect the export to use it.
4. Undo. Expect one step per change. Repeat at an Inspector width of 260 px with nothing clipped.

**Today:** steps 2 and 3 fail (P0-6). Step 4 is untested at that width (P1-13).

### C3. `codeEditAndRecover`

Extends BIM scenario B3, which covers invalid text and saving.

1. In Code, type an invalid change and wait. Expect the reason; click it. Expect the caret there.
2. Press Undo, then Redo, in the toolbar. Expect the text back, still marked as an error.
3. Type a valid change, and press Undo then Redo in the toolbar before it is applied. Expect "Restored, not applied".
4. Press Ctrl+Enter **(new)**. Expect "In sync" and one undo step.
5. Press Ctrl+F **(new)**, find a room, and press F12 on a reference. Expect its definition.

**Today:** steps 1, 3, 4 and 5 fail (P1-1, P1-2).

### C4. `tabsAndDocuments`

1. Open two files with the same name from different folders. Expect labels that differ.
2. Edit one. Expect "unsaved" in its accessible name.
3. Open six documents at 900 and 600 px. Expect **+**, **More** and every tab reachable.
4. Press Play, then choose another document in the strip and in **Documents**. Expect the same
   explained result from both.
5. Close every tab with Ctrl+W. Expect the Start page.

**Today:** steps 1, 2, 4 and 5 fail (P1-4 to P1-6). Step 3 is untested.

### C5. `extrusionLibrary`

1. Open the library over a scene. Search, pick a profile, type a length, and insert it.
2. Repeat at a dock height of 500 px. Expect **Insert part** and three results visible.
3. Open a building. Expect a reason that names the document type.
4. Return to the unsaved scene and create a new frame. Expect it in a new tab.
5. In the Motedis catalog, make an import fail. Expect the error beside the button, and gone after
   the next success.

**Today:** steps 3, 4 and 5 fail (P1-8, P1-11, P1-12). Step 2 is untested (P1-10).

### C6. `variantCancel`

Fixture: `app/tests/fixtures/project-variants`. Extends MACHINE scenario M6, step 1.

1. Choose another configuration and cancel the load. Expect the list to show the installed one.
2. Choose the same configuration again. Expect it to start loading.
3. Edit the scene, choose another, and cancel the prompt. Expect the installed name again.

**Today:** all three fail if P0-7 is confirmed. M6 predicts that step 1 passes; it did not
consider the list's own state.

## Suggested order

The P0 items and most of the P1 items are done. Next:

1. **Finish P0-5**, then encode C1.
2. **Documents:** the rest of P1-6 and P1-4, with C4.
3. **Code:** the rest of P1-2 with C3, then P1-3.
4. **Tests for finished work:** C2, C5 and C6.
5. **Polish:** the P2 items.

## Not covered

- How text wraps, clips or contrasts; this needs the running editor.
- The Assemblies and Opening types forms, except where they contain the material library.
- The browser build, where loading variants from source is not supported
  (`ProjectLoadJob.hx:31`).
