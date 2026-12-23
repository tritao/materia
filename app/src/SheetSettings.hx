package app;

import archkit.BuildingInput.SheetInput;
import archkit.Plan;
import archkit.SheetEdit;
import std.Observable;

/** Session-only selection and form drafts. A committed edit always goes through ArchitectureSession. */
class SheetSettings implements Observable {
  public var active = "";
  public var selected = "";
  public var number = "";
  public var title = "";
  public var paper = "A3";
  public var portrait = false;
  public var target = "";
  public var scale = "100";
  public var snap = true;
  public var exported = "";

  public function new() {}

  public function current(plan:Plan):Null<SheetInput>
    return plan.binding.value.sheet.find(s -> s.header.id == active);

  public function open(plan:Plan, id:String):Void {
    exported = "";
    active = id;
    final pages = plan.binding.value.sheet;
    final sheet = pages.length == 0 ? null : current(plan) ?? pages[0];
    selected = "";
    if (sheet == null) {
      active = "";
      return;
    }
    active = sheet.header.id ?? "";
    number = sheet.number;
    title = sheet.header.labels[0];
    paper = sheet.paper;
    portrait = sheet.portrait;
  }

  public function select(plan:Plan, id:String):Void {
    selected = id;
    final view = current(plan)?.viewport?.find(v -> v.header.id == id);
    if (view != null && archkit.Schedules.find(plan, view.view) == null) scale = '${view.scale}';
  }

  public function reconcile(old:Plan, next:Plan):Void {
    exported = "";
    final before = current(old), after = current(next);
    if (after == null || before == null || before.number != after.number || before.paper != after.paper
      || before.portrait != after.portrait || before.header.labels[0] != after.header.labels[0]) {
      open(next, active);
      return;
    }
    final v = after.viewport.find(v -> v.header.id == selected);
    if (v == null) selected = "";
    else if (before.viewport.find(p -> p.header.id == selected)?.scale != v.scale) scale = '${v.scale}';
  }

  public function add(editor:ArchitectureSession, duplicate:Bool):Void {
    if (!editor.create(SheetEdit.create(editor.plan, duplicate ? active : null))) return;
    final sheets = editor.plan.binding.value.sheet;
    open(editor.plan, sheets[sheets.length - 1].header.id ?? "");
    editor.sheetCamera.fit();
  }

  public function apply(editor:ArchitectureSession):Void {
    if (editor.create(SheetEdit.update(editor.plan, active, number, title, paper, portrait))) {
      open(editor.plan, active);
      editor.sheetCamera.fit();
    }
  }

  public function size(editor:ArchitectureSession, place:Bool, source:String):Void {
    final paper = place && archkit.Schedules.find(editor.plan, source) != null;
    final denominator = paper ? "1" : scale.trim();
    final value = (switch Int.parse(denominator) {
      case Ok(n): n;
      case Err(_): null;
    });
    if (value == null || value < 1 || '${value}' != denominator) {
      editor.reportSheetStatus("Enter a positive whole scale denominator");
      return;
    }
    if (!place) {
      editor.create(SheetEdit.rescale(editor.plan, selected, value));
      return;
    }
    if (!editor.create(SheetEdit.place(editor.plan, active, source, value))) return;
    final sheet = current(editor.plan);
    if (sheet != null) select(editor.plan, sheet.viewport[sheet.viewport.length - 1].header.id ?? "");
  }
}
