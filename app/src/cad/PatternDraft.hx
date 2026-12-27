package app.cad;

import app.blueprint.RecipeProject;
import app.project.ProjectDocumentSession;
import machinekit.authoring.OccurrencePattern;
import machinekit.authoring.PatternEdit;
import machinekit.authoring.PatternEdit.PatternSpec;
import machinekit.authoring.RecipeDocument;

/**
 * An unapplied pattern edit, bound to the revision and selection it started on. It never changes the document or
 * the scene, so cancelling is just dropping it.
 */
class PatternDraft {
  public final project:RecipeProject;
  public final base:RecipeDocument;
  public final spec:PatternSpec;
  /** Evaluated values of the fields that formulas drive. */
  public final locked:Map<String, String>;
  public final selectedId:String;
  public final treeKey:String;
  public private(set) var preview:Result<OccurrencePattern, String>;
  /** Why the last Apply was refused. */
  public private(set) var error:Null<String>;
  /** Changes whenever the preview does. */
  public private(set) var revision:Int = 0;
  // Set while the inspector builds, where observable state cannot be written.
  @:unobservable var cancelled = false;

  function new(project:RecipeProject, spec:PatternSpec, locked:Map<String, String>, selectedId:String,
      treeKey:String) {
    this.project = project;
    base = project.current.source;
    this.spec = spec;
    this.locked = locked;
    this.selectedId = selectedId;
    this.treeKey = treeKey;
    preview = PatternEdit.preview(base, spec);
  }

  public static function edit(session:ProjectDocumentSession, id:String, treeKey:String):PatternDraft {
    final project = session.mechanical ?? throw new Exception("No assembly");
    final state = PatternEdit.read(project.current.source, id);
    return new PatternDraft(project, state.spec, state.locked, session.scene.selectedId, treeKey);
  }

  public static function create(session:ProjectDocumentSession, kind:String, seed:String, treeKey:String):PatternDraft {
    final project = session.mechanical ?? throw new Exception("No assembly");
    final space = PatternEdit.requiresSeedSpace(project.current.source, seed) ? "seed" : "world";
    final fields:Map<String, String> = kind == OccurrencePattern.LINEAR
      ? ["space" => space, "count" => "3", "dx" => "50", "dy" => "0", "dz" => "0"]
      : ["space" => space, "count" => "4", "angle" => "90", "axis" => "z"];
    if (kind == OccurrencePattern.CIRCULAR) {
      for (key => value in defaultCentre(project, seed, space)) fields.set(key, value);
    }
    return new PatternDraft(project, {id: null, kind: kind, seed: seed, fields: fields, suppressed: []}, [],
      session.scene.selectedId, treeKey);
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
  public function live(session:ProjectDocumentSession):Bool
    return !cancelled && session.patternDraft == this && session.mechanical == project && !project.current.isClosed()
      && project.current.source == base
      && session.canSaveAssembly() && session.scene.selectedId == selectedId;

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
  public function apply(session:ProjectDocumentSession):Bool {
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
