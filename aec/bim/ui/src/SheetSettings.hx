package materia.bim.ui;

import app.core.project.BackgroundExport;
import app.core.project.SceneFileDialogs;
import materia.arch.BuildingSheetInput.SheetInput;
import materia.arch.DrawingSet;
import materia.arch.Plan;
import materia.arch.SheetEdit;
import materia.arch.SheetExport.SheetReview;
import materia.arch.SheetExport;
import materia.arch.Sheets;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.ui.SheetAnnotationDrag.SheetAnnotationHandle;
import materia.drawing.ui.SheetAnnotationDrag.SheetAnnotationKind;
import materia.drawing.ui.SheetToolController.SheetAnnotationTool;
import std.Observable;
import std.time.DateTime;

/** An annotation held by the pointer, which went down at the start point and is now at the current one. */
struct SheetAnnotationGesture {
  public final handle:SheetAnnotationHandle;
  public final startX:Float;
  public final startY:Float;
  public final paperX:Float;
  public final paperY:Float;
  /** Whether the position is kept as it is, rather than rounded to whole paper millimetres. */
  public final free:Bool = false;

  /** A press that hardly moves only selects. */
  public function moved():Bool return Math.abs(paperX - startX) > 0.25 || Math.abs(paperY - startY) > 0.25;
}

/** Session-only selection and form drafts. A committed edit always goes through ArchitectureSession. */
class SheetSettings implements Observable {
  public var active = "";
  public var selected = "";
  public var number = "";
  public var title = "";
  public var paper = "A3";
  public var portrait = false;
  public var drawnBy = "";
  public var checkedBy = "";
  public var status = "";
  public var revCode = "";
  public var revDate = "";
  public var revDescription = "";
  public var batchSelected:Array<String> = [];
  public var target = "";
  public var scale = "100";
  public var snap = true;
  public var tool:SheetAnnotationTool = SheetAnnotationTool.Select;
  public var pendingStart:Null<{x:Float, y:Float}> = null;

  /** Text for the next balloon. Blank takes the next free number. */
  public var balloonItem = "";

  public private(set) var selectedAnnotationId:Null<String> = null;
  public private(set) var selectedAnnotationKind:Null<SheetAnnotationKind> = null;
  public var hoveredAnnotation:Null<SheetAnnotationHandle> = null;
  public var annotationDrag:Null<SheetAnnotationGesture> = null;
  public var exported = "";

  /** Whether the next IFC file has the building's steel framing, which can take minutes to model. */
  public var steelFraming = false;

  /** The export of this building that is running. There is one at a time, whichever panel started it. */
  public final exports = BackgroundExport();

  /** What to show while a file of this building is exported, and "" otherwise. */
  public var exportLabel:String {
    get return exports.label;
  }

  /** Whether an export of this building is running. */
  public var exporting:Bool {
    get return exports.running;
  }

  /** Counts refused sheet changes, so a list of sheets can go back to the active one. */
  public private(set) var refusals = 0;

  public function new() {}

  /** Runs `work` on a worker thread and then `done` on the UI thread (`BackgroundExport.runOn`). */
  public function export(files:SceneFileDialogs, label:String, escaping work:() -> Result<Void, String>,
      escaping done:(Result<Void, String>) -> Void):Void
    exports.runOn(files.host.scheduler, label, work, done);

  public function current(plan:Plan):Null<SheetInput>
    return plan.binding.value.sheet.find(s -> s.header.id == active);

  /** Whether the form holds values that the active sheet does not have yet. */
  public function edited(plan:Plan):Bool {
    final sheet = current(plan);
    return sheet != null && (differs(number, sheet.number) || differs(title, sheet.header.labels[0])
      || paper != sheet.paper || portrait != sheet.portrait || differs(drawnBy, sheet.drawnBy)
      || differs(checkedBy, sheet.checkedBy) || differs(status, sheet.status));
  }

  // Applying trims text, so spaces around it are not a change.
  static function differs(typed:String, accepted:String):Bool
    return typed != accepted && typed.trim() != accepted;

  /** Applies pending form values. False when they were refused, and the reason is then in the session's status. */
  public function settle(editor:ArchitectureSession):Bool return !edited(editor.plan) || apply(editor);

  /** Applies the form and then shows the sheet `id`. A refused form keeps the current sheet and its typed values. */
  public function show(editor:ArchitectureSession, id:String):Bool {
    if (id == active) return true;
    if (!settle(editor)) {
      refusals++;
      return false;
    }
    load(editor.plan, id);
    editor.reportSheetStatus("");
    editor.sheetCamera.fit();
    return true;
  }

  /** Discards the form's pending values. */
  public function revert(editor:ArchitectureSession):Void {
    load(editor.plan, active);
    editor.reportSheetStatus("");
  }

  /** Opens the sheet `id`, or the first one. Pending values of the sheet already open are kept. */
  public function open(plan:Plan, id:String):Void {
    if (id != active || !edited(plan)) load(plan, id);
  }

  public function setTool(next:SheetAnnotationTool):Void {
    tool = next;
    pendingStart = null;
    clearAnnotation();
  }

  public function resetTool():Void setTool(SheetAnnotationTool.Select);

  /** Selects an annotation in place of a viewport. */
  public function selectAnnotation(handle:SheetAnnotationHandle):Void {
    selected = "";
    selectedAnnotationId = handle.id;
    selectedAnnotationKind = handle.kind;
  }

  public function clearAnnotation():Void {
    selectedAnnotationId = null;
    selectedAnnotationKind = null;
    hoveredAnnotation = null;
    annotationDrag = null;
  }

  /** Deletes the selected annotation as one edit. False when none is selected. */
  public function removeSelectedAnnotation(editor:ArchitectureSession):Bool {
    final id = selectedAnnotationId;
    if (id == null) return false;
    _ = editor.create(SheetEdit.removeAnnotation(editor.plan, active, id));
    return true;
  }

  /** The floor plans that Auto-tag covers: the selected one, or else all of them on the active sheet. */
  public function tagViews(plan:Plan):Array<String> {
    final plans = [for (v in current(plan)?.viewport ?? []) if (plan.levels.exists(l -> l.id == v.view)) v.header.id
      ?? ""];
    return plans.contains(selected) ? [selected] : plans;
  }

  /** Adds the missing door, window and cabinet balloons to `tagViews` as one edit. */
  public function autoTag(editor:ArchitectureSession):Void {
    final views = tagViews(editor.plan);
    if (views.length == 0) {
      editor.reportSheetStatus("Place a floor plan on this sheet to tag its openings and cabinets");
      return;
    }
    var next = editor.plan;
    var problem = "";
    for (view in views) {
      switch SheetEdit.autoBalloonOpeningsAndCabinets(next, active, view) {
        case Ok(tagged): next = tagged;
        case Err(reason): problem = reason;
      }
    }
    if (next == editor.plan)
      editor.reportSheetStatus(problem == "" ? "Every door, window and cabinet here already has a balloon" : problem);
    else if (editor.create(Ok(next)) && problem != "") editor.reportSheetStatus(problem);
  }

  function load(plan:Plan, id:String):Void {
    exported = "";
    resetTool();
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
    drawnBy = sheet.drawnBy;
    checkedBy = sheet.checkedBy;
    status = sheet.status;
    if (revDate == "") revDate = todayIso();
  }

  static function todayIso():String {
    final iso = DateTime.now().toIso();
    return iso.splitOnce("T")?.before ?? iso;
  }

  public function select(plan:Plan, id:String):Void {
    clearAnnotation();
    selected = id;
    final view = current(plan)?.viewport?.find(v -> v.header.id == id);
    if (view != null && !Sheets.isTable(plan, view.view)) scale = '${view.scale}';
  }

  public function reconcile(old:Plan, next:Plan):Void {
    exported = "";
    pendingStart = null;
    hoveredAnnotation = null;
    annotationDrag = null;
    final before = current(old);
    final after = current(next);
    if (after == null || before == null) {
      load(next, active);
      return;
    }
    final annotation = selectedAnnotationId;
    if (annotation != null && next.binding.document.byId(annotation) == null) clearAnnotation();
    // A field follows its own change only, so an edit elsewhere keeps the other typed values.
    if (before.number != after.number) number = after.number;
    if (before.header.labels[0] != after.header.labels[0]) title = after.header.labels[0];
    if (before.paper != after.paper) paper = after.paper;
    if (before.portrait != after.portrait) portrait = after.portrait;
    if (before.drawnBy != after.drawnBy) drawnBy = after.drawnBy;
    if (before.checkedBy != after.checkedBy) checkedBy = after.checkedBy;
    if (before.status != after.status) status = after.status;
    final v = after.viewport.find(v -> v.header.id == selected);
    if (v == null) selected = "";
    else if (before.viewport.find(p -> p.header.id == selected)?.scale != v.scale) scale = '${v.scale}';
  }

  public function add(editor:ArchitectureSession, duplicate:Bool):Void {
    if (!settle(editor)) return;
    if (!editor.create(SheetEdit.create(editor.plan, duplicate ? active : null))) return;
    final sheets = editor.plan.binding.value.sheet;
    load(editor.plan, sheets[sheets.length - 1].header.id ?? "");
    editor.sheetCamera.fit();
  }

  /** Adds the standard sheets of the building as one edit and opens the first of them. */
  public function addSet(editor:ArchitectureSession):Void {
    if (!settle(editor)) return;
    final before = [for (s in editor.plan.binding.value.sheet) s.header.id];
    if (!editor.create(DrawingSet.create(editor.plan))) return;
    final first = editor.plan.binding.value.sheet.find(s -> !before.contains(s.header.id));
    if (first != null) load(editor.plan, first.header.id ?? "");
    editor.sheetCamera.fit();
  }

  public function apply(editor:ArchitectureSession):Bool {
    final details = SheetDetails(drawnBy, checkedBy, status);
    if (!editor.create(SheetEdit.update(editor.plan, active, number, title, paper, portrait, details))) return false;
    load(editor.plan, active);
    editor.sheetCamera.fit();
    return true;
  }

  /** Stamp a revision entry onto the active sheet using `SheetEdit.revise`. */
  public function stampRevision(editor:ArchitectureSession):Bool {
    if (!settle(editor)) return false;
    final date = revDate.trim() == "" ? todayIso() : revDate.trim();
    if (!editor.create(SheetEdit.revise(editor.plan, active, revCode, date, revDescription))) return false;
    revCode = "";
    revDate = todayIso();
    revDescription = "";
    return true;
  }

  /** Place the live drawing register table onto the active sheet. */
  public function placeDrawingRegister(editor:ArchitectureSession):Bool {
    if (!settle(editor)) return false;
    if (!editor.create(SheetEdit.place(editor.plan, active, Sheets.registerView, 1))) return false;
    final sheet = current(editor.plan);
    if (sheet != null && sheet.viewport.length > 0)
      select(editor.plan, sheet.viewport[sheet.viewport.length - 1].header.id ?? "");
    return true;
  }

  /** Pre-export review of the active sheet, full drawing set, or explicit batch selection. */
  public function review(plan:Plan, all:Bool = false, ?selection:Array<String>):SheetReview {
    if (selection != null) return SheetExport.review(plan, null, selection);
    return SheetExport.review(plan, all ? null : active);
  }

  /** Sheet IDs included in a batch PDF ZIP export (explicit selection or all sheets when empty). */
  public function batchSheetIds(plan:Plan):Array<String> {
    final existing = [for (s in plan.binding.value.sheet) s.header.id ?? ""];
    if (batchSelected.length == 0) return existing;
    final picked = [for (id in batchSelected) if (existing.contains(id)) id];
    return picked.length == 0 ? existing : picked;
  }

  public function size(editor:ArchitectureSession, place:Bool, source:String):Void {
    final paper = place && Sheets.isTable(editor.plan, source);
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
    // The view must fit the paper the form shows.
    if (!settle(editor)) return;
    if (!editor.create(SheetEdit.place(editor.plan, active, source, value))) return;
    final sheet = current(editor.plan);
    if (sheet != null) select(editor.plan, sheet.viewport[sheet.viewport.length - 1].header.id ?? "");
  }
}
