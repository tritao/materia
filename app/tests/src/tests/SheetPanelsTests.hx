package tests;

import app.EditorApp;
import app.core.editor.ProjectBrowserTypes.ProjectBrowserItem;
import app.core.testing.UiQuery;
import app.core.workbench.DocumentDomain.WorkbenchDomains;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.MaterialPanel;
import materia.drawing.ui.SheetToolController.SheetAnnotationTool;
import materia.sheet.SheetInventory;
import std.fs.Files;

/** The cutting plan panel and the drawing sheet form, driven through the editor's own retained Inspector. */
@:access(app.project.ProjectDocumentSession) @:access(materia.bim.ui.MaterialPanel) class SheetPanelsTests {
  static final PLAN = "station-default-sheet-1";

  // Tall enough to show the whole Inspector without scrolling.
  static final frame = LayoutFrame(1600, 12000);

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function main():Int {
    try {
      cuttingPlan();
      newCuttingPlan();
      drawingSheets();
      materialForm();
      println("Sheet panels: retained updates, confirmation, undo, results and pending form edits passed");
      return 0;
    } catch (failure:Exception) {
      println('Sheet panels failed: $failure');
      return 1;
    }
  }

  static function createEditor(folder:String):EditorApp {
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    Files.createDirectory(folder).unwrap();
    return EditorApp(fonts, folder + "/workspace.json", null, {demo: true});
  }

  static function showInspector(editor:EditorApp):Void {
    _ = editor.workspace.open("inspector");
    editor.workspace.activate("inspector");
  }

  static function button(editor:EditorApp, label:String):RenderNode
    return UiQuery.require(editor.submit(frame), label, AccessibilityRole.Button);

  static function press(editor:EditorApp, label:String):Void UiQuery.click(editor.ui, button(editor, label));

  /** A button of the drawing sheet form. Other panels have buttons with the same names. */
  static function formButton(editor:EditorApp, label:String):RenderNode {
    final title = UiQuery.require(editor.submit(frame), "Sheet title", AccessibilityRole.TextField);
    return UiQuery.near(title, AccessibilityRole.Button, label) ?? throw 'No $label button in the sheet form';
  }

  /** Fails unless the next frame shows a text that contains `part`. */
  static function shows(editor:EditorApp, part:String):Bool {
    final labels = UiQuery.labels(editor.submit(frame));
    if (!labels.contains(part)) throw 'No text with "$part" among: $labels';
    return true;
  }

  static function cuttingPlan():Void {
    final folder = TestPaths.of("build/sheet-panels-" + std.random.Random.fromEntropy().int(100000000));
    final editor = createEditor(folder);
    // The shipped example, under the name the panel looks for beside its project.
    final shipped = TestPaths.of("app/tests/fixtures/cutting-plan/materia.project.hxon.sheet.json");
    final project = folder + "/materia.project.hxon";
    final path = project + ".sheet.json";
    Files.writeText(path, Files.readText(shipped).unwrap()).unwrap();
    editor.session.projectReference = project;
    showInspector(editor);
    function saved():SheetInventory return SheetInventory.open(path);

    check(shows(editor, "Changes are saved immediately."), "the panel says when it saves");
    check(!UiQuery.labels(editor.submit(frame)).contains("Select an object to edit its properties."),
      "an Inspector that shows the plan does not say it is empty");
    final actions = UiQuery.near(UiQuery.require(editor.submit(frame), "Cut planning"), AccessibilityRole.Button,
      "Refresh references");
    check(actions != null && UiQuery.find(actions.parent ?? actions, "Save", AccessibilityRole.Button) == null,
      "no Save button among the plan's actions suggests that changes wait");
    press(editor, "Show operations");
    final registered = saved().record.stockPieces.length;
    press(editor, "Register sheet…");
    check(saved().record.stockPieces.length == registered, "registering asks for the measured size first");
    press(editor, "Add sheet");
    check(saved().record.stockPieces.length == registered + 1, "the measured sheet is added");
    final piece = saved().record.stockPieces[saved().record.stockPieces.length - 1].id;
    check(!button(editor, "Release").enabled && !button(editor, "Confirm completed cutting…").enabled,
      "an unallocated sheet cannot be released or cut");
    press(editor, "Allocate");
    check(button(editor, "Release").enabled && button(editor, "Confirm completed cutting…").enabled,
      "allocating updates the panel in the next frame");
    check(shows(editor, "Allocated " + piece + " to " + PLAN), "a result shows in the panel");

    press(editor, "Confirm completed cutting…");
    check(saved().record.executions.length == 0, "one click records nothing");
    check(shows(editor, "Stock sheet to consume: " + piece) && shows(editor, "Remnants ("),
      "the confirmation names what changes");
    press(editor, "Cancel");
    check(button(editor, "Confirm completed cutting…").enabled && saved().record.executions.length == 0,
      "cancelling returns to the action and records nothing");
    press(editor, "Confirm completed cutting…");
    press(editor, "Record cut");
    check(saved().piece(piece).state == "consumed", "the second step records the cut");
    press(editor, "Revert last cut");
    check(saved().piece(piece).state == "allocated" && saved().record.executions.length == 0,
      "the last cut can be reverted");
    check(button(editor, "Confirm completed cutting…").enabled, "the reverted sheet can be cut again");

    final order = [for (cut in saved().plan(PLAN).cuts) cut.id].join(" ");
    press(editor, "Move " + saved().plan(PLAN).cuts[0].id + " down");
    check([for (cut in saved().plan(PLAN).cuts) cut.id].join(" ") != order, "moving a cut is saved at once");
    check(shows(editor, "Plan invalid"), "the validation line follows the edit in the next frame");
    press(editor, "Export CSV…");
    check(shows(editor, "Fix the plan before exporting"), "a refused action gives its reason in the panel");
    press(editor, "Undo: Edit " + PLAN);
    check([for (cut in saved().plan(PLAN).cuts) cut.id].join(" ") == order, "Undo restores and saves the edit");
    check(shows(editor, "Plan valid"), "undoing an edit updates the panel");
    check(button(editor, "Redo: Edit " + PLAN).enabled, "an undone edit can be repeated");
  }

  /** Every document finds the feature: an unsaved one is told to save, and a saved one gets a plan it can open. */
  static function newCuttingPlan():Void {
    final folder = TestPaths.of("build/sheet-panels-" + std.random.Random.fromEntropy().int(100000000));
    final editor = createEditor(folder);
    check(editor.commands.execute("workspace.show.cutting-plan") && editor.workspace.isOpen("cutting-plan"),
      "the panel opens by command");
    check(shows(editor, "Save the project first") && button(editor, "Save project…").enabled,
      "an unsaved document says what is missing");
    _ = editor.commands.execute("sheet.create-plan");
    check(shows(editor, "Save the project first"), "creating without a file only explains");

    final project = folder + "/materia.project.hxon";
    final path = project + ".sheet.json";
    editor.session.projectReference = project;
    press(editor, "Create cutting plan");
    final made = SheetInventory.open(path);
    check(made.record.plans.length == 1 && made.preview(made.record.plans[0].id).valid, "the new plan is valid");
    check(shows(editor, "Plan valid") && shows(editor, "This plan has no parts yet."),
      "the panel shows the new plan in the next frame");
    final written = Files.readText(path).unwrap();
    _ = editor.commands.execute("sheet.create-plan");
    check(Files.readText(path).unwrap() == written, "creating again keeps the plan");

    // The example's parts, written to the file by hand.
    Files.writeText(path,
      Files.readText(TestPaths.of("app/tests/fixtures/cutting-plan/materia.project.hxon.sheet.json"))
      .unwrap()).unwrap();
    press(editor, "Reload plan file");
    check(shows(editor, "operator-bench/worktop"), "reloading reads the edited file");
    editor.dispose();
  }

  static function drawingSheets():Void {
    final folder = TestPaths.of("build/sheet-panels-" + std.random.Random.fromEntropy().int(100000000));
    final editor = createEditor(folder);
    final copy = folder + "/house.hxon";
    Files.writeText(copy, Files.readText(TestPaths.of("aec/arch/examples/house.hxon")).unwrap()).unwrap();
    editor.documents.requestOpenPath(copy);
    final editing:ArchitectureSession = editor.session.extensions.get(ArchitectureSession.DOC_KEY)
      ?? throw "No building";
    final sheets = editing.sheets;
    editing.setTool("Sheet");
    if (editing.plan.binding.value.sheet.length == 0) sheets.add(editing, false);
    final first = sheets.active;
    sheets.add(editing, false);
    final second = sheets.active;
    showInspector(editor);
    function number(id:String):String {
      final sheet = editing.plan.binding.value.sheet.find(s -> s.header.id == id);
      return sheet?.number ?? "";
    }
    check(second != first && !formButton(editor, "Apply sheet changes").enabled,
      "an unchanged form has nothing to apply");

    sheets.number = "B7";
    sheets.title = "Typed title";
    check(formButton(editor, "Apply sheet changes").enabled && shows(editor, "Not applied yet."),
      "a changed form says so");
    editing.setTool("Sheet");
    check(sheets.number == "B7", "choosing the sheet tool again keeps the form");
    check(sheets.show(editing, first) && sheets.active == first, "another sheet opens");
    check(number(second) == "B7", "switching applies the typed number first");
    check(sheets.show(editing, second) && sheets.title == "Typed title", "the typed title was kept");

    // The project browser takes the same path.
    sheets.number = "B8";
    var target:Null<ProjectBrowserItem> = null;
    final sections = WorkbenchDomains.active(editor.session.workbenches(), editor.session)
      ?.projectSections(editor.session, _ -> {}) ?? [];
    for (section in sections) {
      for (item in section.items) {
        if (item.id == "sheet-" + first) target = item;
      }
    }
    if (target == null) throw "No sheet in the project browser";
    target.onSelect();
    check(sheets.active == first && number(second) == "B8", "the project browser applies the form too");

    // A refused form keeps the sheet and the typed value.
    final refusals = sheets.refusals;
    sheets.number = number(second);
    check(!sheets.show(editing, second) && sheets.active == first && sheets.number == "B8" && editing.message != "",
      "a refused form stays open with its reason");
    check(sheets.refusals == refusals + 1, "the sheet list is mounted again to name the open sheet");
    UiQuery.click(editor.ui, formButton(editor, "Revert sheet changes"));
    check(sheets.number == number(first) && !sheets.edited(editing.plan), "Revert restores the accepted values");
    sheets.paper = sheets.paper == "A1" ? "A2" : "A1";
    check(sheets.settle(editing) && !sheets.edited(editing.plan)
      && sheets.current(editing.plan)?.paper == sheets.paper,
      "settling before an export makes the plan match the form");

    // SheetInspector exposes Section cut drafting tool and both Fast IFC4 and Export IFC buttons.
    check(button(editor, "Section cut").enabled, "Section cut button is enabled on a sheet with viewports");
    check(button(editor, "Fast IFC4").enabled && button(editor, "Export IFC").enabled,
      "Fast IFC4 and Export IFC export buttons are both available in SheetInspector");
    press(editor, "Section cut");
    check(sheets.tool == SheetAnnotationTool.SectionCut && sheets.pendingStart == null,
      "clicking Section cut activates the SectionCut drafting tool");
    sheets.pendingStart = {x: 40.0, y: 50.0};
    sheets.resetTool();
    check(sheets.tool == SheetAnnotationTool.Select && sheets.pendingStart == null,
      "resetTool clears pendingStart and returns to Select");
  }

  /** The form outlives edits of the building, and asks before it loses typed values. */
  static function materialForm():Void {
    final folder = TestPaths.of("build/sheet-panels-" + std.random.Random.fromEntropy().int(100000000));
    final editor = createEditor(folder);
    final copy = folder + "/house.hxon";
    Files.writeText(copy, Files.readText(TestPaths.of("aec/arch/examples/house.hxon")).unwrap()).unwrap();
    editor.documents.requestOpenPath(copy);
    final editing:ArchitectureSession = editor.session.extensions.get(ArchitectureSession.DOC_KEY)
      ?? throw "No building";
    final panel = MaterialPanel();
    final count = editing.plan.binding.value.material.length;
    panel.show("", "");
    panel.start("", "", "#", "");
    check(!panel.unsaved(), "an untouched form has nothing to lose");
    panel.name = "Test brick";
    panel.leave(() -> panel.open = false);
    check(panel.open && panel.form && panel.leaving != null, "leaving a changed form asks first");
    panel.leaving = null;
    editing.sheets.add(editing, false);
    check(panel.form && panel.name == "Test brick", "another edit of the building keeps the form");
    panel.save(editing);
    check(panel.form && editing.plan.binding.value.material.length == count, "incomplete values are not saved");
    panel.color = "#B75E42";
    panel.density = "1800,5";
    panel.save(editing);
    check(!panel.form && editing.plan.binding.value.material.length == count + 1, "a complete form saves");
    panel.start(panel.selected, "Test brick", "#B75E42", "1800.5");
    panel.name = "Renamed";
    panel.show("", "");
    check(panel.name == "Renamed" && panel.leaving != null, "showing the library again keeps a changed form");
    panel.close();
    check(!panel.form, "Cancel ends the form");
  }
}
