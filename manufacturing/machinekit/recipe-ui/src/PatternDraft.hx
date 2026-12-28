package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import cadkit.parametric.PlacementFrames;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import machinekit.authoring.OccurrencePattern;
import machinekit.authoring.PatternEdit;
import machinekit.authoring.PatternEdit.PatternSpec;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyFrames;

/**
 * An unapplied pattern edit, bound to the revision and selection it started on. It never changes the document or
 * the scene, so cancelling is just dropping it.
 */
class PatternDraft {
  public final base:RecipeDocument;
  /** Evaluated values of the fields that formulas drive. */
  public final locked:Map<String, String>;
  public private(set) var preview:Result<OccurrencePattern, String>;
  /** Why the last Apply was refused. */
  public private(set) var error:Null<String>;
  /** Changes whenever the preview does. */
  public private(set) var revision:Int = 0;
  // Set while the inspector builds, where observable state cannot be written.
  @:unobservable var cancelled = false;

  function new(public final project:RecipeProject, public final spec:PatternSpec, locked:Map<String, String>,
      public final selectedId:String,
      public final treeKey:String) {
    base = project.current.source;
    this.locked = locked;
    preview = PatternEdit.preview(base, spec);
  }

  public static function edit(session:RecipeSessionSurface, id:String, treeKey:String):PatternDraft {
    final project = session.mechanical ?? throw Exception("No assembly");
    final state = PatternEdit.read(project.current.source, id);
    return PatternDraft(project, state.spec, state.locked, session.recipeScene.selectedId, treeKey);
  }

  public static function create(session:RecipeSessionSurface, kind:String, seed:String, treeKey:String):PatternDraft {
    final project = session.mechanical ?? throw Exception("No assembly");
    final space = PatternEdit.requiresSeedSpace(project.current.source, seed) ? "seed" : "world";
    final fields:Map<String, String> = kind == OccurrencePattern.LINEAR
      ? ["space" => space, "count" => "3", "dx" => "50", "dy" => "0", "dz" => "0"]
      : ["space" => space, "count" => "4", "angle" => "90", "axis" => "z"];
    if (kind == OccurrencePattern.CIRCULAR) {
      for (key => value in defaultCentre(project, seed, space)) fields.set(key, value);
    }
    return PatternDraft(project, {id: null, kind: kind, seed: seed, fields: fields, suppressed: []}, [],
      session.recipeScene.selectedId, treeKey);
  }

  /** A centre beside the seed, so that the first ring is visibly a ring. */
  static function defaultCentre(project:RecipeProject, seed:String, space:String):Map<String, String> {
    final origin = space == "seed" ? [0.0, 0.0, 0.0] : project.current.placementOrigin(seed);
    function rounded(value:Float):String return "" + value.roundTo(3);
    return ["centerX" => rounded(origin[0]), "centerY" => rounded(origin[1] + 60), "centerZ" => rounded(origin[2])];
  }

  /** A cancelled draft stays dead, even if undo later restores its revision. */
  public function cancel():Void cancelled = true;

  /** False once cancelled, or once the revision, document or selection moved on. */
  public function live(session:RecipeSessionSurface):Bool
    return !cancelled && session.patternDraft == this && session.mechanical == project && !project.current.isClosed()
      && project.current.source == base
      && session.canSaveAssembly() && session.recipeScene.selectedId == selectedId;

  public function set(key:String, text:String):Void {
    if (!spec.fields.exists(key) || spec.fields.get(key) == text) return;
    // A new ring's untouched centre follows the space its coordinates are read in.
    if (key == "space" && spec.id == null && spec.kind == OccurrencePattern.CIRCULAR) {
      final previous = defaultCentre(project, spec.seed, spec.fields.get(key) ?? "world");
      var untouched = true;
      for (name => value in previous) {
        if (spec.fields.get(name) != value) untouched = false;
      }
      if (untouched) {
        for (name => value in defaultCentre(project, spec.seed, text)) spec.fields.set(name, value);
      }
    }
    spec.fields.set(key, text);
    refresh();
  }

  public function toggle(slot:Int):Void {
    final suppressed = spec.suppressed;
    if (suppressed == null) return;
    if (!suppressed.remove(slot)) suppressed.push(slot);
    refresh();
  }

  function refresh():Void {
    preview = PatternEdit.preview(base, spec);
    error = null;
    revision++;
  }

  /** Commit as one undoable source edit. False leaves the draft open with `error` set. */
  public function apply(session:RecipeSessionSurface):Bool {
    if (!live(session)) return false;
    switch project.apply(base, PatternEdit.propose(base, spec)) {
      case Ok(_): return true;
      case Err(reason):
        error = reason;
        revision++;
        return false;
    }
  }
}

/** Viewport outlines of where an unapplied pattern would put its copies: the seed's bounding box in each slot. */
class PatternGhosts {
  /** World millimetre corners of the copy in every active slot, bit 0 choosing x, bit 1 y and bit 2 z. */
  public static function corners(draft:PatternDraft):Array<Array<Array<Float>>> {
    final pattern = switch draft.preview {
      case Ok(value): value;
      case Err(_): return [];
    };
    final seed = PlacementFrames.toAssemblyFrame(draft.project.current.placementPose(pattern.seed));
    final inverse = AssemblyFrames.inverse(seed);
    final bounds = draft.project.current.occurrenceInstance(draft.spec.seed).shape().bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    return [for (slot in pattern.slots) {
      final step = AssemblyFrames.compose(pattern.pose(slot, seed), inverse);
      [for (corner in 0...8) {
        final p = AssemblyFrames.transformPoint(step, (corner & 1) == 0 ? low.get_x() : high.get_x(),
          (corner & 2) == 0 ? low.get_y() : high.get_y(), (corner & 4) == 0 ? low.get_z() : high.get_z());
        [p.x, p.y, p.z];
      }];
    }];
  }

  public static function paint(canvas:Canvas, session:RecipeSessionSurface, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final draft = session.patternDraft;
    if (draft == null || !draft.live(session)) return;
    paintBoxes(canvas, camera, width, height, corners(draft));
  }

  public static function paintBoxes(canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float,
      boxes:Array<Array<Array<Float>>>):Void {
    final matrix = camera.viewProjection(width / Math.max(1, height));
    function point(mm:Array<Float>):Null<PerspectiveScreenPoint>
      return camera.projectWithMatrix(matrix, mm[0] / 1000, mm[1] / 1000, mm[2] / 1000, width, height);
    final color = Color.rgba(0.93, 0.52, 0.05, 1);
    for (box in boxes) {
      final path = PathBuilder();
      var empty = true;
      for (from in 0...8) {
        for (bit in [1, 2, 4]) {
          if ((from & bit) == 0) {
            final a = point(box[from]);
            final b = point(box[from | bit]);
            if (a == null || b == null) continue;
            path.moveTo(a.x, a.y);
            path.lineTo(b.x, b.y);
            empty = false;
          }
        }
      }
      if (!empty) canvas.strokeTransient(path.build(), color, 2);
    }
  }
}
