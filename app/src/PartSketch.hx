package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.HxdProfileDelete;
import cadkit.sketch.edit.SketchSnap;
import cadkit.sketch.edit.SketchPreview;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchAnnotation;
import cadkit.sketch.edit.SketchAnnotations;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchSpace;

/** Transient input for a solved HXD sketch. Only confirmed edits enter project history. */
class PartSketch implements std.Observable {
  public final id:String;
  public final space:SketchSpace;
  public final editor:SketchEditor;
  public var error(default, null):String = "";
  public final entities:Array<cadkit.sketch.SketchEntity>;
  public final hasGuides:Bool;
  public final pointIds:Array<String>;
  public final fixedIds:Array<String>;
  public var movement(default, null):Null<cadkit.parametric.HxdSketchMove>;
  public var removal(default, null):Null<HxdProfileDelete>;
  public var snapHint(default, null):String = "";
  var anchor:Null<SketchSnap>;
  var guidePreview:SketchPreview = new SketchPreview();
  final revision:Int;
  final sketch:ConstrainedSketch;
  final solved:SolvedSketch;

  public function new(id:String, feature:ConstrainedSketchFeature, units:String, revision:Int) {
    this.id = id;
    this.revision = revision;
    sketch = feature.sketch();
    entities = sketch.entities();
    pointIds = [for (p in sketch.points()) p.id];
    fixedIds = [for (c in sketch.constraints()) if (c.kind == "fixed") c.first];
    hasGuides = entities.filter(e -> e.construction).length > 0;
    solved = feature.solvedSketch() ?? throw new Exception("Unsolved sketch");
    final plane = sketch.plane;
    final mm = spatialkit.LengthUnit.millimetresPerUnit(units);
    space = new SketchSpace(new cadkit.modeling.Plane(plane.origin.scale(mm), plane.xDirection, plane.normal), units);
    editor = new SketchEditor(sketch);
  }

  public var tool(default, null):String = "select";
  public var started(default, null):Bool = false;

  public function choose(name:String):Void {
    cancelMove();
    editor.endDimensionEdit();
    switch name {
      case "circle": editor.setTool(new cadkit.sketch.edit.CircleTool());
      case "rectangle": editor.setTool(new cadkit.sketch.edit.RectangleTool());
      default: editor.setTool(new cadkit.sketch.edit.SelectTool());
    }
    tool = name == "guide" || name == "delete" || name == "move" ? name : editor.tool().name();
    started = false;
    error = "";
    snapHint = "";
    removal = null;
    anchor = null;
    guidePreview = new SketchPreview();
  }

  public function pose():SolvedSketch return movement?.pose ?? solved;

  public function beginMove(part:HxdPartProject, x:Float, y:Float, pixel:Float, shift:Bool):Bool {
    if (tool != "move" || part.activeSketch != this || revision != part.revision) return false;
    cancelMove();
    error = "";
    final hit = editor.picker()?.pick(x, y, pixel);
    if (hit == null) return false;
    var ids = [hit.id];
    if (hit.kind != "point") {
      final edge = entities.find(e -> e.id == hit.id);
      if (edge == null || !edge.construction) {
        error = "Pick a point or a dashed guide";
        return false;
      }
      ids = edge.pointIds();
    }
    try {
      movement = new cadkit.parametric.HxdSketchMove(sketch, solved, ids, x, y, shift);
      return true;
    } catch (failure:Exception) {
      error = failure.message;
      return false;
    }
  }

  public function updateMove(x:Float, y:Float):Void {
    final move = movement;
    if (move == null) return;
    curves = null;
    error = "";
    try {
      move.update(x, y);
    } catch (failure:Exception) {
      error = failure.message;
    }
  }

  public function cancelMove():Void {
    movement = null;
    curves = null;
  }

  public function finishMove(part:HxdPartProject):Void {
    final move = movement;
    if (move != null && move.pose != null && part.activeSketch == this && revision == part.revision) {
      switch part.moveSketch(this, move) {
        case Ok(_):
        case Err(reason): error = reason;
      }
    }
    cancelMove();
  }

  public function preview():SketchPreview return tool == "guide" ? guidePreview : editor.preview();

  function selectRemoval(part:HxdPartProject, x:Float, y:Float, pixel:Float):Void {
    removal = null;
    error = "";
    final document = part.current.partDocument;
    if (document == null) return;
    final geometry = cadkit.sketch.SketchGeometry.build(sketch, solved);
    defer geometry.close();
    final hit = geometry.nearest(x, y, pixel * 8);
    if (hit == null) return;
    switch HxdProfileDelete.plan(document, id, sketch, hit.entity) {
      case Ok(plan): removal = plan;
      case Err(reason): error = reason;
    }
  }

  public function confirm(part:HxdPartProject):Void {
    final plan = removal;
    if (plan == null) return;
    switch part.deleteProfile(this, plan) {
      case Ok(_): return;
      case Err(reason): error = reason;
    }
  }

  function guide(part:HxdPartProject, snap:SketchSnap, move:Bool):Void {
    final first = anchor;
    guidePreview = new SketchPreview();
    guidePreview.snap = snap;
    for (value in snap.guides) guidePreview.guides.push(value);
    if (first != null) guidePreview.line(first.x, first.y, snap.x, snap.y);
    snapHint = snap.hint();
    if (move) return;
    if (first == null) {
      anchor = snap;
      started = true;
      return;
    }
    if (first.x == snap.x && first.y == snap.y) throw new Exception("Choose two distinct points");
    final draft = sketch.copy();
    final writer = new cadkit.sketch.edit.SketchDraftWriter(draft);
    writer.line(writer.snapped(first), writer.snapped(snap), true);
    switch part.insertProfile(this, sketch, draft) {
      case Ok(_): return;
      case Err(reason): throw new Exception(reason);
    }
  }

  public function point(part:HxdPartProject, x:Float, y:Float, pixel:Float, move:Bool, ctrl:Bool = false):Void {
    if (part.activeSketch != this || tool == "select" || tool == "move") return;
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(pixel) || pixel <= 0) return;
    final event = new cadkit.sketch.edit.SketchPointerEvent(x, y, pixel, false, ctrl);
    try {
      if (tool == "delete") {
        if (!move) selectRemoval(part, x, y, pixel);
        return;
      }
      if (tool == "guide") {
        guide(part, editor.snap(x, y, pixel, null, ctrl), move);
        return;
      }
      if (move) {
        editor.pointerMove(event);
        snapHint = editor.preview().snap?.hint() ?? "";
        return;
      }
      editor.pointerDown(event);
      editor.pointerUp(event);
      if (!started) {
        started = true;
        return;
      }
      if (!editor.canUndo()) throw new Exception("Choose two distinct points for a complete profile");
      switch part.insertProfile(this, sketch, editor.sketch()) {
        case Ok(_): return;
        case Err(reason): throw new Exception(reason);
      }
    } catch (failure:Exception) {
      if (editor.canUndo()) editor.undo();
      choose("select");
      error = failure.message;
    }
  }

  @:unobservable var curves:Null<Array<Array<Float>>>;

  /** The source plane can be behind the solid. Show its solved boundary while placing new profiles. */
  public function outline():Array<Array<Float>> {
    if (curves == null) {
      final geometry = cadkit.sketch.SketchGeometry.build(sketch, pose());
      defer geometry.close();
      curves = geometry.polylines(0.02 / space.millimetresPerUnit);
    }
    return curves;
  }

  public function close():Void {
    cancelMove();
    editor.close();
  }

  public function annotations(pixel:Float):Array<SketchAnnotation>
    return SketchAnnotations.compute(sketch, pose(), pixel).filter(a -> a.dimension);

  public function begin(part:HxdPartProject, constraint:String):Bool {
    if (tool != "select" || part.activeSketch != this || revision != part.revision || part.current.inspectorRow(constraint, "length")?.isEditableLiteral != true)
      return false;
    error = "";
    return editor.beginDimensionEdit(constraint);
  }

  public function key(part:HxdPartProject, name:String):Bool {
    if (part.activeSketch != this) return false;
    if (name == "Escape" && tool != "select") {
      choose("select");
      return true;
    }
    final constraint = editor.editingDimension;
    if (constraint == null) return false;
    error = "";
    if (name != "Enter") return editor.keyDown(name);
    switch part.editDimension(id, constraint, editor.dimensionText, revision) {
      case Ok(_): editor.endDimensionEdit();
      case Err(reason): error = reason;
    }
    return true;
  }
}
