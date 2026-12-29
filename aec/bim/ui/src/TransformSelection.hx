package materia.bim.ui;

import app.core.ui.DraftInput;
import materia.arch.PlanTransform;
import materia.bim.core.Storey;

/** Temporary selection and transform. Nothing is written until Apply. */
class TransformSelection implements std.Observable {
  public var ids:Array<String> = [];
  public var dx = "0";
  public var dy = "0";
  public var mirror = "";
  public var copy = false;
  public var array = false;
  public var quantity = "3";

  public function mode(editor:ArchitectureSession, value:String):Void {
    final level = editor.plan.levels[editor.floorIndex];
    if (array && ids.exists(id -> PlanTransform.feature(editor.plan, level, id))) ids = [];
    array = value == "array";
    copy = value != "move";
    if (array) {
      mirror = "";
      turns = 0;
      alignment = "";
    }
  }

  public function total():Int {
    if (!array) return 0;
    final n = offset(quantity);
    return n != null && n >= 2 && n <= PlanTransform.MAX_TOTAL ? n : -1;
  }
  public var turns = 0;
  public var alignment = "";

  var input = "";
  var direction:Null<materia.arch.DraftVector>;
  var snapped:Null<materia.arch.TransformSnap.TransformOffset>;

  public function new() {}

  public function resetDistance():Void {
    input = "";
    direction = null;
    snapped = null;
  }

  public function drag(v:materia.arch.DraftVector, pick:materia.arch.TransformSnap.TransformOffset):Void {
    direction = v;
    snapped = pick;
    refreshDistance();
  }

  function typedOffset():Null<{x:Int, y:Int}> {
    if (input.contains(",")) return materia.arch.DraftDistance.pair(input);
    final v = direction;
    return v == null ? null : materia.arch.DraftDistance.project(v.x, v.y, materia.arch.DraftDistance.parse(input));
  }

  function refreshDistance():Void {
    final pick = snapped;
    if (pick == null) return;
    final at = typedOffset();
    dx = '${at?.x ?? pick.dx}';
    dy = '${at?.y ?? pick.dy}';
  }

  public function typeDistance(key:haxeon.ui.core.UiKey):Bool {
    if (ids.length == 0) return false;
    final text = DraftInput.type(input, key);
    if (text == null) return false;
    if (snapped == null) snapped = materia.arch.TransformSnap.TransformOffset(offset(dx) ?? 0, offset(dy) ?? 0);
    input = text;
    refreshDistance();
    return true;
  }

  public function typedPreview():Null<materia.arch.TransformSnap.TransformOffset> {
    if (input == "") return null;
    final label = if (typedOffset() != null) "Enter to apply" else if (input.contains(",")
      || direction == null) "Enter X,Y offsets" else "Use whole mm or metres like 2.5m";
    return materia.arch.TransformSnap.TransformOffset(offset(dx) ?? 0, offset(dy) ?? 0, null, null,
      input + " · " + label);
  }

  public function toggle(id:String):Void {
    alignment = "";
    ids = ids.contains(id) ? ids.filter(other -> other != id) : ids.concat([id]);
  }

  static function offset(text:String):Null<Int> {
    final s = text.trim();
    final value = (switch Int.parse(s) {
      case Ok(n): n;
      case Err(_): null;
    });
    return value != null && '${value}' == s ? value : null;
  }

  public function preview(level:Storey, plan:materia.arch.Plan):Null<PlanTransform> {
    final x = offset(dx);
    final y = offset(dy);
    if (x == null || y == null || ids.length == 0) return null;
    final n = total();
    return n < 0 ? null : PlanTransform(level, ids, x, y, copy, mirror, {
      turns: turns,
      alignment: alignment,
      total: n,
      plan: plan
    });
  }

  public static function paste(editor:ArchitectureSession, width:Float, height:Float):Void {
    final clip = editor.planClipboard;
    final level = editor.plan.levels[editor.floorIndex];
    if (clip == null || clip.level != level.id) {
      editor.reportPreviewError("Copy rooms or standalone walls on this storey first");
      return;
    }
    editor.setTool("Transform");
    final group = editor.groupEdit;
    group.ids = clip.ids.copy();
    group.copy = true;
    final shape = PlanTransform(level, group.ids, 0, 0, true, "");
    var left = Math.POSITIVE_INFINITY;
    var right = Math.NEGATIVE_INFINITY;
    for (path in shape.paths) {
      for (p in path) {
        left = Math.min(left, p.x);
        right = Math.max(right, p.x);
      }
    }
    // Keep the new footprint clear of the entire storey, including earlier pastes.
    final extent = materia.arch.PlanDrawing.bounds([level], editor.plan.building.columns);
    final offset = Math.round(extent.east - left) + 500;
    group.dx = '${offset}';
    editor.fit();
    final frame = FloorPlanEdit.PlanFrame(level, width, height, {
      camera: editor.camera,
      basis: editor.basis,
      reference: editor.referenceFloor(),
      columns: editor.plan.building.columns
    });
    final span = frame.x(right + offset) - frame.x(extent.west);
    if (frame.x(right + offset) > width - 24) {
      final factor = Math.min(1, Math.max(1, width - 108) / span);
      final centre = (frame.x(extent.west) + frame.x(right + offset)) / 2;
      editor.camera.zoomAt(0, 0, factor);
      editor.camera.pan((width / 2 - centre) * factor, 0);
    }
    editor.reportPreviewError("");
  }

  public function apply(editor:ArchitectureSession):Void {
    if (editor.tool != "Transform" || editor.groupEdit != this) return;
    if (input != "" && typedOffset() == null) return;
    if (total() < 0) {
      editor.reportPreviewError("Enter 2 to " + PlanTransform.MAX_TOTAL + " items including the original");
      return;
    }
    final edit = preview(editor.plan.levels[editor.floorIndex], editor.plan);
    if (edit == null) {
      editor.reportPreviewError(ids.length == 0
        ? "Select rooms or standalone walls" : "Enter whole millimetres for X and Y");
      return;
    }
    final clip = editor.planClipboard;
    if (editor.create(edit.apply(editor.plan))) {
      // Copy leaves the source objects intact, so another paste is safe.
      if (edit.copy) editor.planClipboard = clip;
      editor.setTool("Select");
      editor.fit();
    }
  }
}
