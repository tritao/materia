package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.PatternError;
import materia.cad.sketch.SketchCheck;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchIssue;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchSession;
import materia.cad.sketch.SolveDiagnostic;
import materia.cad.sketch.SolvedSketch;
import std.collections.ReadonlyArray;

/**
  The editing state of one sketch draft, with no window or renderer in it: the
  draft and its solution, the selection, the active tool, and an undo history of its own. Applying the draft to
  the document stays one undoable step there; undo here only walks the draft's own edits. Events go in
  (`pointerDown`, `keyDown`, …), edits and a preview come out.
 */
class SketchEditor implements std.Disposable {
  public final selection:SketchSelection = SketchSelection();
  /** What the last copy took (see `SketchTransforms.copy`); a paste puts it down again. */
  public var clipboard:Null<SketchClip> = null;
  /** How far each paste lands from the one before, in sketch units; each paste of the same clip steps further. */
  public var pasteStep:Float = 5;
  private var pastes:Int = 0;
  /** The heads-up display's flow: typed numbers, locks, Tab and Enter (see `SketchHud`). */
  public final hud:SketchHud;
  /** Grid spacing in sketch units for snapping to it; 0 for none. */
  public var gridStep:Float = 0;
  /** Snapping on or off (Ctrl on a pointer event turns it off for that event). */
  public var snapping:Bool = true;
  public var dragOnSelect:Bool = true;
  /** Use authored coordinates when the document reproduces edits without a prior solution. */
  public var solveFromAuthored:Bool = false;
  /** The draft's session (replaced when an undo or redo restores an earlier draft, so do not keep it). */
  public private(set) var session:SketchSession;
  private var undoStack:Array<SketchHistoryEntry> = [];
  private var redoStack:Array<SketchHistoryEntry> = [];
  private var activeTool:SketchTool;
  private var dragStart:Null<ConstrainedSketch> = null;
  private var cachedGeometry:Null<SketchGeometry> = null;
  private var cachedFor:Null<SolvedSketch> = null;
  /** The draft as of the last change, kept so queries made on every pointer move do not copy it each time. */
  private var cachedSketch:Null<ConstrainedSketch> = null;

  public function new(sketch:ConstrainedSketch) {
    session = SketchSession(sketch);
    activeTool = SelectTool();
    hud = SketchHud(this);
  }

  /** Frees the native geometry the picker holds. */
  public function close():Void
    dropGeometry();

  public function dispose():Void {
    close();
  }

  // ---- The draft ------------------------------------------------------------------------------------------

  /** An isolated copy of the draft. */
  public function sketch():ConstrainedSketch
    return current().copy();

  /**
    The draft itself, for reading without a copy (tools do this on every pointer move). It is a snapshot of the draft as it is
    now and never changes: after an edit, `peek()` returns a new one. Do not change what it returns.
   */
  public function peek():ConstrainedSketch
    return current();

  private function current():ConstrainedSketch {
    if (cachedSketch == null)
      cachedSketch = session.snapshot();
    return cachedSketch;
  }

  /** The latest solution that solved (the draft may be in conflict after an edit: this is then the one before). */
  public function solution():Null<SolvedSketch>
    return session.solution ?? session.lastValidSolution;

  /** After an edit that does not solve: where the solve stopped, the healthy parts solved and the failing one named. */
  public function partialSolution():Null<SolvedSketch>
    return session.partialSolution;

  /** What is wrong with the draft for a feature that needs closed profiles (see `SketchCheck`); empty when nothing is, or the draft does not solve. */
  public function check():Array<SketchIssue> {
    final solved = solution();
    return solved == null ? [] : SketchCheck.run(current(), solved);
  }

  /** Applies a gap's fix (its two ends made one point) as one undoable edit. */
  public function closeGap(issue:SketchIssue):SketchActionResult {
    final fix = issue.fix;
    if (fix == null)
      return SketchActionResult.failure("that problem has no fix");
    final constraint:SketchConstraint = fix;
    return apply("Close gap", function(draft:ConstrainedSketch):Void draft.addConstraint(constraint));
  }

  public function diagnostic():Null<SolveDiagnostic>
    return session.diagnostic;

  /**
    Applies one undoable edit to the draft and solves it. A malformed edit throws and changes nothing; a draft
    that no longer solves keeps the edit (so it can be repaired) and returns false. Edits with the same `key` in a
    row make one undo step.
   */
  public function edit(label:String, change:(ConstrainedSketch) -> Void, ?key:String, reseed:Bool = false):Bool {
    final before = current();
    final solved = session.edit(change, reseed || solveFromAuthored);
    cachedSketch = null;
    record(label, before, key);
    redoStack = [];
    selection.keepOnly(current());
    return solved;
  }

  /**
    An undoable edit that is refused if it leaves the draft unsolvable: it is then taken back and the result says
    which constraints disagree. An edit that leaves constraints redundant is kept, with a warning naming them.
    `reseed`: solve from the draft's own coordinates rather than the last solution (for edits that move points).
   */
  public function apply(label:String, change:(ConstrainedSketch) -> Void, reseed:Bool = false):SketchActionResult {
    var solved:Bool;
    try {
      solved = edit(label, change, null, reseed);
    } catch (problem:PatternError) {
      return SketchActionResult.failure(problem.message);
    }
    if (!solved) {
      final ids = session.diagnostic == null ? [] : session.diagnostic.constraintIds;
      undo();
      return SketchActionResult.failure("that conflicts with "
        + (ids.length == 0 ? "the existing constraints" : ids.join(", ")));
    }
    final diagnostic = session.diagnostic;
    if (diagnostic != null && diagnostic.status == "redundant")
      return SketchActionResult.success("redundant with " + diagnostic.constraintIds.join(", "));
    return SketchActionResult.success();
  }

  private function record(label:String, before:ConstrainedSketch, key:Null<String>):Void {
    final top = undoStack.length == 0 ? null : undoStack[undoStack.length - 1];
    if (key != null && top != null && top.key == key)
      return;
    undoStack.push(SketchHistoryEntry(label, before, key));
  }

  public function canUndo():Bool return undoStack.length > 0;
  public function canRedo():Bool return redoStack.length > 0;
  public function undoLabel():Null<String> return undoStack.length == 0 ? null : undoStack[undoStack.length - 1].label;

  public function undo():Bool {
    final entry = undoStack.pop();
    if (entry == null)
      return false;
    redoStack.push(SketchHistoryEntry(entry.label, current(), null));
    session = SketchSession(entry.sketch);
    cachedSketch = null;
    selection.keepOnly(entry.sketch);
    return true;
  }

  public function redo():Bool {
    final entry = redoStack.pop();
    if (entry == null)
      return false;
    undoStack.push(SketchHistoryEntry(entry.label, current(), null));
    session = SketchSession(entry.sketch);
    cachedSketch = null;
    selection.keepOnly(entry.sketch);
    return true;
  }

  /** `count` ids starting with `prefix` that nothing in the draft uses (p3, p4, …). */
  public function freshIds(prefix:String, count:Int):Array<String> {
    final taken = Map<String, Bool>();
    final draft = current();
    for (point in draft.viewPoints()) taken.set(point.id, true);
    for (entity in draft.viewEntities()) taken.set(entity.id, true);
    for (constraint in draft.viewConstraints()) taken.set(constraint.id, true);
    final result:Array<String> = [];
    var number = 0;
    while (result.length < count) {
      final id = prefix + number++;
      if (!taken.exists(id))
        result.push(id);
    }
    return result;
  }

  /**
    Deletes the selected constraints, entities and points, with what depends on them: an entity that uses a deleted
    point, and every constraint that names a deleted entity or point. A point that no entity or constraint uses
    any more, and that a deleted entity used, goes too.
   */
  public function deleteSelected():Bool return deleteSelection().ok;

  /** `deleteSelected`, saying why when it deletes nothing. */
  public function deleteSelection():SketchActionResult {
    if (selection.isEmpty())
      return SketchActionResult.failure("Select geometry or a constraint to delete");
    final points = selection.points();
    final entities = selection.entities();
    final constraints = selection.constraints();
    final pose = solveFromAuthored ? session.solution : null;
    try {
      edit("Delete", draft -> {
        final held = pose;
        if (held != null) holdPose(draft, held);
        deleteItems(draft, points, entities, constraints);
      });
    } catch (problem:PatternError) {
      return SketchActionResult.failure(problem.message);
    }
    selection.clear();
    return SketchActionResult.success();
  }

  /** Authored coordinates may predate a dimension edit. Without this, deleting that dimension would move its geometry. */
  private static function holdPose(draft:ConstrainedSketch, pose:SolvedSketch):Void {
    for (point in draft.points()) {
      final x = pose.x(point.id);
      final y = pose.y(point.id);
      if (Math.abs(x - point.x) > 1e-9 || Math.abs(y - point.y) > 1e-9)
        draft.replacePoint(SketchPoint(point.id, x, y));
    }
    for (entity in draft.entities()) {
      if (entity.kind == "circle" && Math.abs(pose.radius(entity.id) - entity.radius) > 1e-9)
        draft.replaceEntity(entity.withRadius(pose.radius(entity.id)));
    }
  }

  private static function deleteItems(draft:ConstrainedSketch, points:ReadonlyArray<String>,
      entities:ReadonlyArray<String>,
      constraints:ReadonlyArray<String>):Void {
    final doomedEntities = entities.copy();
    for (entity in draft.entities()) {
      if (!doomedEntities.contains(entity.id)) {
        for (id in entity.pointIds()) {
          if (points.contains(id) && !doomedEntities.contains(entity.id))
            doomedEntities.push(entity.id);
        }
      }
    }
    final candidates = points.copy();
    for (entity in draft.entities()) {
      if (doomedEntities.contains(entity.id)) {
        for (id in entity.pointIds()) {
          if (!candidates.contains(id))
            candidates.push(id);
        }
      }
    }
    for (constraint in draft.constraints()) {
      var doomed = constraints.contains(constraint.id);
      for (id in [constraint.first, constraint.second, constraint.third]) {
        if (id != null && (doomedEntities.contains(id) || points.contains(id)))
          doomed = true;
      }
      if (doomed)
        draft.removeConstraint(constraint.id);
    }
    for (id in doomedEntities)
      draft.removeEntity(id);
    for (id in candidates) {
      if (!used(draft, id))
        draft.removePoint(id);
    }
  }

  private static function used(draft:ConstrainedSketch, pointId:String):Bool {
    for (entity in draft.entities()) {
      if (entity.hasPoint(pointId))
        return true;
    }
    for (constraint in draft.constraints()) {
      if (constraint.first == pointId || constraint.second == pointId || constraint.third == pointId)
        return true;
    }
    return false;
  }

  // ---- Dragging -------------------------------------------------------------------------------------------

  public function beginDrag():Void {
    if (dragStart == null)
      dragStart = current();
  }

  /** One step of a drag: the points pulled toward `targets` as far as the constraints allow. */
  public function dragTo(targets:Map<String, Array<Float>>):Bool {
    beginDrag();
    return session.dragPreview(targets);
  }

  /** Ends a drag; the points stay where they were pulled, as one undo step. */
  public function endDrag():Void {
    final start = dragStart;
    dragStart = null;
    if (start == null)
      return;
    session.commitDrag();
    cachedSketch = null;
    record("Move", start, null);
    redoStack = [];
  }

  public function cancelDrag():Void {
    dragStart = null;
    session.cancelDrag();
  }

  public function isDragging():Bool return dragStart != null;

  // ---- Picking --------------------------------------------------------------------------------------------

  /** A picker over the current solution, or null when the draft has none. */
  public function picker():Null<SketchPicker> {
    final solved = solution();
    if (solved == null)
      return null;
    var geometry = cachedGeometry;
    if (cachedFor != solved || geometry == null) {
      dropGeometry();
      geometry = SketchGeometry.build(current(), solved);
      cachedGeometry = geometry;
      cachedFor = solved;
    }
    return SketchPicker(current(), solved, geometry);
  }

  private function dropGeometry():Void {
    cachedGeometry?.close();
    cachedGeometry = null;
    cachedFor = null;
  }

  /**
    Where a tool's point lands for the pointer at (x, y): see `SketchInference`. `exclude` names points that must not be
    snapped to (the ones the tool is drawing); `ctrl` turns snapping off for this call.
   */
  public function snap(x:Float, y:Float, pixel:Float, ?exclude:Array<String>, ctrl:Bool = false):SketchSnap
    return SketchInference.snap(current(), solution(), picker(), x, y, pixel, {
      gridStep: gridStep,
      exclude: exclude,
      enabled: snapping && !ctrl
    });

  // ---- Tools and events -----------------------------------------------------------------------------------

  public function tool():SketchTool return activeTool;

  public function setTool(tool:SketchTool):Void {
    activeTool.cancel(this);
    hud.reset();
    activeTool = tool;
  }

  public function pointerDown(event:SketchPointerEvent):Void activeTool.pointerDown(this, event);
  public function pointerMove(event:SketchPointerEvent):Void activeTool.pointerMove(this, event);
  public function pointerUp(event:SketchPointerEvent):Void activeTool.pointerUp(this, event);

  // ---- Typing into a dimension in place ------------------------------------------------------------------

  /** The dimension whose value is being typed over on the canvas, or null. */
  public private(set) var editingDimension:Null<String> = null;
  /** What has been typed for it so far. */
  public private(set) var dimensionText:String = "";
  /** Why the last Enter did not take, or empty. */
  public private(set) var dimensionError:String = "";
  /** The text is as it was when the edit began: the first key replaces it instead of adding to it. */
  private var dimensionFresh:Bool = false;

  /** Starts typing over a dimension's value (a double click on its label); false when `id` is not a dimension of the draft. */
  public function beginDimensionEdit(id:String):Bool {
    var found:Null<SketchConstraint> = null;
    for (constraint in current().viewConstraints()) {
      if (constraint.id == id)
        found = constraint;
    }
    final matched = found;
    if (matched == null || matched.reference || !SketchConstraint.isDimension(matched.kind))
      return false;
    final constraint:SketchConstraint = matched;
    editingDimension = id;
    dimensionError = "";
    final value = constraint.value;
    final shown = constraint.kind == "angle" ? value * 180.0 / Math.PI : value;
    dimensionText = '${shown.roundTo(3)}';
    dimensionFresh = true;
    return true;
  }

  public function endDimensionEdit():Void {
    editingDimension = null;
    dimensionText = "";
    dimensionError = "";
  }

  /** A key while a dimension is being typed over: digits, `.` and `-` type, Backspace deletes, Enter sets it, Escape drops it. */
  private function dimensionKey(key:String):Bool {
    if (key == "Escape") {
      endDimensionEdit();
      return true;
    }
    if (key == "Enter") {
      final dimId = editingDimension;
      if (dimId == null) {
        endDimensionEdit();
        return true;
      }
      final result = SketchDimensions.setValue(this, dimId, dimensionText, hud.resolve);
      if (result.ok)
        endDimensionEdit();
      else
        dimensionError = result.message;
      return true;
    }
    if (key == "Backspace") {
      dimensionText = dimensionFresh || dimensionText == ""
        ? "" : dimensionText.slice(dimensionText.startIndex(), dimensionText.indexBefore(dimensionText.endIndex()));
      dimensionFresh = false;
      dimensionError = "";
      return true;
    }
    if (isNumberKey(key)) {
      dimensionText = dimensionFresh ? key : dimensionText + key;
      dimensionFresh = false;
      dimensionError = "";
      return true;
    }
    // Anything else is swallowed: tool letters must not fire while a number is being typed.
    return true;
  }

  /** The keys that type a number: digits, the decimal point, a minus. */
  public static function isNumberKey(key:String):Bool {
    final bytes = key.utf8Bytes();
    if (bytes.length != 1) return false;
    final c = bytes.get(0);
    return c == ".".code || c == "-".code || (c >= 48 && c <= 57);
  }

  public function keyDown(key:String):Bool {
    if (editingDimension != null)
      return dimensionKey(key);
    // While a gesture shows heads-up fields, numbers type into the focused one.
    if (isNumberKey(key) || key == "Backspace") {
      final shown = hud.fields();
      if (shown.length > 0) {
        final typed = shown[hud.focus()].typed;
        final next = if (key == "Backspace")(if (typed == "") "" else typed.slice(typed.startIndex(),
          typed.indexBefore(typed.endIndex()))) else typed + key;
        hud.type(next);
        return true;
      }
    }
    if (key == "Escape")
      return cancel();
    // With a number typed or locked, Tab and Enter belong to the heads-up display.
    if (key == "Tab" && hud.fields().length > 0)
      return hud.tab().ok || true;
    if (key == "Enter" && hud.hasInput())
      return hud.enter().ok || true;
    if (activeTool.key(this, key))
      return true;
    final action = SketchKeymap.actionFor(key);
    if (action == null)
      return false;
    switch action {
      case "construction": return toggleConstruction();
      case "delete": return deleteSelected();
      case "undo": return undo();
      case "redo": return redo();
      case "copy":
        final clip = SketchTransforms.copy(this);
        if (clip == null || clip.points.length == 0)
          return false;
        clipboard = clip;
        pastes = 0;
        return true;
      case "paste":
        final clip = clipboard;
        if (clip == null)
          return false;
        final offset = pasteStep * (pastes + 1);
        if (!SketchTransforms.paste(this, clip, offset, offset).ok) return false;
        pastes++;
        return true;
      default:
        final tool = SketchKeymap.toolFor(action);
        if (tool == null)
          return false;
        setTool(tool);
        return true;
    }
  }

  /** Makes the selected entities construction geometry, or ordinary again when they all are already. */
  public function toggleConstruction():Bool {
    final ids = selection.entities();
    if (ids.length == 0)
      return false;
    final current = session.snapshot();
    for (p in current.patterns()) {
      if (p.helpers.length == 3 && ids.contains(p.helpers[0])) return false;
    }
    var allConstruction = true;
    for (entity in current.entities()) {
      if (ids.contains(entity.id) && !entity.construction)
        allConstruction = false;
    }
    edit("Construction", function(draft:ConstrainedSketch):Void {
      for (entity in draft.entities()) {
        if (ids.contains(entity.id))
          draft.replaceEntity(entity.asConstruction(!allConstruction));
      }
    });
    return true;
  }

  public function preview():SketchPreview {
    final result = activeTool.preview();
    if (activeTool is PatternTool) result.pattern = activeTool.placements(this);
    return result;
  }

  /**
    Escape, one step at a time (it never leaves the sketch): first the gesture in progress, then the tool (back to
    select), then the selection. False when there was nothing left to step back from.
   */
  public function cancel():Bool {
    if (editingDimension != null) {
      endDimensionEdit();
      return true;
    }
    if (activeTool.cancel(this)) {
      hud.reset();
      return true;
    }
    if (!(activeTool is SelectTool)) {
      activeTool = SelectTool();
      return true;
    }
    if (!selection.isEmpty()) {
      selection.clear();
      return true;
    }
    return false;
  }
}
