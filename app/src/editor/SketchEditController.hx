package app.editor;

import cadkit.modeling.Plane;
import cadkit.parametric.ParameterKind;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchGeometry;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.ContourTool;
import cadkit.sketch.edit.DimensionInput;
import cadkit.sketch.edit.DimensionTool;
import cadkit.sketch.edit.HudField;
import cadkit.sketch.edit.MoveTool;
import cadkit.sketch.edit.SketchActionResult;
import cadkit.sketch.edit.SketchAnnotation;
import cadkit.sketch.edit.SketchAnnotations;
import cadkit.sketch.edit.SketchArrays;
import cadkit.sketch.edit.SketchConstrainer;
import cadkit.sketch.edit.SketchDiagnosisTools;
import cadkit.sketch.edit.SketchDimensions;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchFullyDefine;
import cadkit.sketch.edit.SketchKeymap;
import cadkit.sketch.edit.SketchOperationTool;
import cadkit.sketch.edit.SketchPatternActions;
import cadkit.sketch.edit.SketchPointerEvent;
import cadkit.sketch.edit.SketchPreview;
import cadkit.sketch.edit.SketchSpace;
import std.Observable;
import std.collections.ReadonlyArray;

/** Shared sketch interaction. The document owner supplies placement and publishes accepted edits. */
class SketchEditController implements Observable {
  var draft:Null<SketchDraft>;
  var locate:Null<Void->SketchSpace>;
  final refresh:Void->Void;
  public private(set) var sketchDraftRevision:Int = 0;

  /** What the last sketch command said (an error, or a warning on success); empty when it said nothing. */
  public var message:String = "";

  /** Whether `message` says why the last command was refused, and is not a tool's advice or a warning on success. */
  public var refused:Bool {
    get return message != "" && message == refusal;
  }
  var refusal:String = "";

  /** Bumped when the tool's preview (rubber band, snap marker) changes; the viewport repaints for it, nothing else rebuilds. */
  public var previewRevision:Int = 0;
  @:unobservable var fieldPreview:Null<cadkit.sketch.edit.PatternPreview> = null;
  @:unobservable var fieldOwner:String = "";
  @:unobservable var lastPreview:String = "";

  /** What the pointer is over (a point or an entity id), for the highlight; null when nothing. */
  public var hoverId:Null<String> = null;
  @:unobservable var overlayRevision:Int = -1;
  @:unobservable var overlayDeflection:Float = -1;
  @:unobservable var overlayCurves:Array<SketchOverlayCurve> = [];

  /** How far the user has dragged each dimension's label from where it is laid out, in sketch units (a view setting: not part of the document). */
  final labelOffsets:Map<String, Array<Float>> = new Map();

  public function new(refresh:Void->Void) {
    this.refresh = refresh;
  }

  /** Resolve placement on demand so the overlay follows the owning object's current transform. */
  public function open(next:SketchDraft, locate:Void->SketchSpace):Void {
    if (draft != null || !next.active) throw new Exception("Expected a fresh sketch draft");
    this.locate = locate;
    draft = next;
    sketchDraftRevision++;
  }

  public function close():Void {
    final current = draft;
    if (current == null) return;
    current.close();
    draft = null;
    locate = null;
    hoverId = null;
    message = "";
    fieldPreview = null;
    fieldOwner = "";
    lastPreview = "";
    labelOffsets.clear();
    overlayRevision = -1;
    overlayCurves = [];
    sketchDraftRevision++;
  }

  public function edit(change:ConstrainedSketch->Void):Void {
    final current = draft ?? throw new Exception("Sketch draft is no longer active");
    current.edit(change);
    changed();
  }

  public static function starterSketch(side:Float = 20):ConstrainedSketch {
    var sketch = new ConstrainedSketch(Plane.XY(), "mm");
    var halfSide = side / 2;
    sketch.addPoint(new SketchPoint("p0", -halfSide, -halfSide));
    sketch.addPoint(new SketchPoint("p1", halfSide, -halfSide));
    sketch.addPoint(new SketchPoint("p2", halfSide, halfSide));
    sketch.addPoint(new SketchPoint("p3", -halfSide, halfSide));
    sketch.addEntity(SketchEntity.line("bottom", "p0", "p1"));
    sketch.addEntity(SketchEntity.line("right", "p1", "p2"));
    sketch.addEntity(SketchEntity.line("top", "p2", "p3"));
    sketch.addEntity(SketchEntity.line("left", "p3", "p0"));
    sketch.addConstraint(SketchConstraint.fixed("anchor", "p0"));
    sketch.addConstraint(SketchConstraint.horizontal("bottom-horizontal", "bottom"));
    sketch.addConstraint(SketchConstraint.vertical("right-vertical", "right"));
    sketch.addConstraint(SketchConstraint.horizontal("top-horizontal", "top"));
    sketch.addConstraint(SketchConstraint.vertical("left-vertical", "left"));
    sketch.addConstraint(SketchConstraint.distance("width", "p0", "p1", side));
    sketch.addConstraint(SketchConstraint.distance("height", "p1", "p2", side));
    return sketch;
  }

  public function canAddRectangle():Bool {
    if (draft == null) return false;
    var sketch = draft.sketch.snapshot();
    return sketch.points().length == 0 && sketch.entities().length == 0 && sketch.constraints().length == 0;
  }

  /** Add a fully constrained 20 mm starter rectangle to an otherwise empty draft. */
  public function addRectangle():Bool {
    if (!canAddRectangle()) return false;
    var template = starterSketch();
    edit(sketch -> {
      for (point in template.points()) sketch.addPoint(point);
      for (entity in template.entities()) sketch.addEntity(entity);
      for (constraint in template.constraints()) sketch.addConstraint(constraint);
    });
    return true;
  }

  /** Add a fully constrained rectangle in the current sketch plane. */
  public function addRectangleBetween(startX:Float, startY:Float, endX:Float, endY:Float):Bool {
    if (draft == null || !Math.isFinite(startX) || !Math.isFinite(startY) || !Math.isFinite(endX)
      || !Math.isFinite(endY)) return false;
    var minX = Math.min(startX, endX), maxX = Math.max(startX, endX);
    var minY = Math.min(startY, endY), maxY = Math.max(startY, endY);
    if (maxX - minX < 0.000001 || maxY - minY < 0.000001 || Math.max(Math.max(Math.abs(minX), Math.abs(maxX)),
      Math.max(Math.abs(minY), Math.abs(maxY))) > 1000000.0) return false;
    var sketch = draft.sketch.snapshot();
    var prefixIndex = 1;
    var prefix = "rect" + prefixIndex;
    while (sketchHasPrefix(sketch, prefix)) {
      prefixIndex++;
      prefix = "rect" + prefixIndex;
    }
    var p0 = prefix + ".p0", p1 = prefix + ".p1", p2 = prefix + ".p2", p3 = prefix + ".p3";
    edit(value -> {
      value.addPoint(new SketchPoint(p0, minX, minY));
      value.addPoint(new SketchPoint(p1, maxX, minY));
      value.addPoint(new SketchPoint(p2, maxX, maxY));
      value.addPoint(new SketchPoint(p3, minX, maxY));
      value.addEntity(SketchEntity.line(prefix + ".bottom", p0, p1));
      value.addEntity(SketchEntity.line(prefix + ".right", p1, p2));
      value.addEntity(SketchEntity.line(prefix + ".top", p2, p3));
      value.addEntity(SketchEntity.line(prefix + ".left", p3, p0));
      value.addConstraint(SketchConstraint.fixed(prefix + ".anchor", p0));
      value.addConstraint(SketchConstraint.horizontal(prefix + ".bottom-horizontal", prefix + ".bottom"));
      value.addConstraint(SketchConstraint.vertical(prefix + ".right-vertical", prefix + ".right"));
      value.addConstraint(SketchConstraint.horizontal(prefix + ".top-horizontal", prefix + ".top"));
      value.addConstraint(SketchConstraint.vertical(prefix + ".left-vertical", prefix + ".left"));
      value.addConstraint(SketchConstraint.distance(prefix + ".width", p0, p1, maxX - minX));
      value.addConstraint(SketchConstraint.distance(prefix + ".height", p1, p2, maxY - minY));
    });
    return true;
  }

  function sketchHasPrefix(sketch:ConstrainedSketch, prefix:String):Bool {
    var start = prefix + ".";
    for (point in sketch.points()) if (point.id.startsWith(start)) return true;
    for (entity in sketch.entities()) if (entity.id.startsWith(start)) return true;
    for (constraint in sketch.constraints()) if (constraint.id.startsWith(start)) return true;
    return false;
  }

  public function canClearDraft():Bool {
    if (draft == null) return false;
    var snapshot = draft.sketch.snapshot();
    return snapshot.points().length > 0 || snapshot.entities().length > 0 || snapshot.constraints().length > 0;
  }

  /** Clear all points, entities, and constraints from the active draft without leaving sketch mode. */
  public function clearDraft():Bool {
    if (draft == null) return false;
    var snapshot = draft.sketch.snapshot();
    edit(sketch -> {
      for (pattern in snapshot.patterns()) sketch.removePattern(pattern.id);
      for (constraint in snapshot.constraints()) sketch.removeConstraint(constraint.id);
      for (entity in snapshot.entities()) sketch.removeEntity(entity.id);
      for (point in snapshot.points()) sketch.removePoint(point.id);
    });
    return true;
  }

  /** The headless editor over the active draft (tools, selection, undo), or null outside sketch edit. */
  @:borrowed public function editor():Null<SketchEditor> {
    return draft == null ? null : draft.editor;
  }

  /** The name of the active sketch tool ("select", "line", ...), or null outside sketch edit. */
  public function toolName():Null<String> {
    var current = editor();
    return current == null ? null : current.tool().name();
  }

  public function projectionTool():Null<ProjectGeometryTool> {
    final tool = editor()?.tool();
    return tool as? ProjectGeometryTool;
  }

  public function supportsTool(name:String):Bool {
    if (name == "project-edge" || name == "project-face") return draft?.projectGeometry != null;
    if (draft?.profilesOnly != true) return true;
    return [
      "select",
      "line",
      "arc",
      "circle",
      "rectangle",
      "dimension",
      "guide",
      "move",
      "contour",
      "trim",
      "extend",
      "fillet",
      "chamfer",
      "mirror",
      "offset",
      "split",
      "linear-pattern",
      "circular-pattern"
    ].contains(name);
  }

  public function removal():Null<cadkit.sketch.edit.ContourRemoval> {
    final tool = editor()?.tool();
    if (tool is ContourTool) return tool.removal;
    return null;
  }

  function toolMessage(current:SketchEditor):Void {
    final tool = current.tool();
    if (tool is ProjectGeometryTool) message = tool.message;
    if (tool is ContourTool) message = tool.message;
    if (tool is SketchOperationTool) message = tool.lastResult?.message ?? "";
    if (tool is DimensionTool) message = tool.message;
    if (tool is MoveTool) message = tool.message;
  }

  /** Makes the tool of a keymap action ("tool:line") active; false for an action that is not a tool or outside sketch edit. */
  public function setTool(action:String):Bool {
    var current = editor();
    if (current == null) return false;
    if (!action.startsWith("tool:") || !supportsTool(action.removePrefix("tool:"))) return false;
    final project = draft?.projectGeometry;
    var tool:Null<cadkit.sketch.edit.SketchTool>;
    try {
      tool = (action == "tool:project-edge" || action == "tool:project-face") && project != null
        ? project(action == "tool:project-face") : SketchKeymap.toolFor(action, draft?.profilesOnly == true);
    } catch (problem:Exception) {
      message = problem.message;
      changed();
      return false;
    }
    if (tool == null) return false;
    current.endDimensionEdit();
    current.setTool(tool);
    message = "";
    toolMessage(current);
    changed();
    return true;
  }

  /** Feeds a pointer event in sketch coordinates to the active tool: phase 0 down, 1 move, 2 up. `pixel` is sketch units per screen pixel. */
  public function pointer(phase:Int, x:Float, y:Float, pixel:Float, shift:Bool = false,
      ctrl:Bool = false, clicks:Int = 1):Bool {
    var current = editor();
    if (current == null || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(pixel) || !(pixel > 0))
      return false;
    var event = new SketchPointerEvent(x, y, pixel, shift, ctrl, clicks);
    if (phase == 1) {
      // A move changes what the viewport draws (the rubber band and the snap marker follow the cursor), not the draft: it must not
      // rebuild the overlay's geometry or the inspector, which a drag of the camera over a sketch would otherwise do on every event.
      var picker = current.picker();
      var hit = picker == null ? null : picker.pick(x, y, pixel);
      var next = hit == null ? null : hit.id;
      var hoverChanged = next != hoverId;
      if (hoverChanged) {
        hoverId = next;
        overlayRevision = -1;
        sketchDraftRevision = sketchDraftRevision + 1;
      }
      final previous = solution();
      current.pointerMove(event);
      if (previous != solution()) {
        overlayRevision = -1;
        previewRevision++;
      }
      var signature = previewSignature(current.preview());
      if (signature != lastPreview || hoverChanged) {
        lastPreview = signature;
        previewRevision = previewRevision + 1;
      }
      return true;
    }
    final projecting = projectionTool();
    if (phase == 0) current.pointerDown(event);
    else current.pointerUp(event);
    if (projecting != null) message = projecting.message;
    else toolMessage(current);
    changed();
    return true;
  }

  /** A key by name ("l", "Escape", "Enter", "ctrl+z", ...) for the sketch scope; true when it was used. */
  public function key(name:String):Bool {
    var current = editor();
    if (current == null) return false;
    if (name == "Escape" && fieldPreview != null) {
      fieldPreview = null;
      fieldOwner = "";
      previewRevision++;
      return true;
    }
    if (draft?.profilesOnly == true && current.editingDimension == null) {
      final action = SketchKeymap.actionFor(name);
      if (action != null && action.startsWith("tool:")) {
        // An active chain or arc gets its mode shortcuts before the global tool bindings.
        if (current.tool().key(current, name)) {
          changed();
          return true;
        }
        return setTool(action);
      }
      if (action != null && (action == "copy" || action == "paste" || action == "construction")) return command(action);
      if (action == "undo") return undo();
      if (action == "redo") return redo();
      // While a gesture shows number fields, Backspace corrects the typed number instead.
      if (action == "delete" && current.hud.fields().length == 0) {
        command("delete");
        return true;
      }
      if (name != "Escape" && name != "Enter" && name != "Tab" && name != "Backspace"
        && !SketchEditor.isNumberKey(name)) return false;
    }
    var used = current.keyDown(name);
    if (used) toolMessage(current);
    if (used) changed();
    return used;
  }

  /** Starts typing over a dimension's value in place (a double click on its label); false when `id` is not a dimension. */
  public function beginDimensionEdit(id:String):Bool {
    var current = editor();
    if (current == null || !current.beginDimensionEdit(id)) return false;
    current.tool().cancel(current);
    message = "";
    changed();
    return true;
  }

  public function editingDimension():Null<String> {
    // Typing changes the editor in place. Subscribe views to the controller revision.
    var _ = sketchDraftRevision;
    var current = editor();
    return current == null ? null : current.editingDimension;
  }

  public function dimensionText():String {
    var current = editor();
    return current == null ? "" : current.dimensionText;
  }

  public function dimensionError():String {
    var current = editor();
    return current == null ? "" : current.dimensionError;
  }

  /** The heads-up fields of the gesture in progress (what the tool is measuring), with typed text and focus; empty when none. */
  public function hudFields():Array<HudField> {
    var current = editor();
    return current == null ? [] : current.hud.fields();
  }

  public function hudFocus():Int {
    var current = editor();
    return current == null ? 0 : current.hud.focus();
  }

  public function previewPattern(group:String, command:String, key:String, text:Null<String>):Void {
    var current = editor();
    var owner = group + "/" + command + "/" + key;
    if (current == null || (text == null && owner != fieldOwner)) return;
    fieldOwner = text == null ? "" : owner;
    fieldPreview = text == null ? null : cadkit.sketch.edit.PatternPreview.field(current, group, command, key, text);
    previewRevision++;
  }

  public function preview():Null<SketchPreview> {
    var current = editor();
    if (current == null) return null;
    if (fieldPreview == null) return current.preview();
    var ghost = new SketchPreview();
    ghost.pattern = fieldPreview;
    return ghost;
  }

  public function undo():Bool return stepHistory(false);
  public function redo():Bool return stepHistory(true);

  function stepHistory(forward:Bool):Bool {
    final current = editor();
    if (current == null) return false;
    current.endDimensionEdit();
    current.tool().cancel(current);
    current.hud.reset();
    message = "";
    final applied = forward ? current.redo() : current.undo();
    // Even an empty history can dismiss a preview or a pending removal.
    changed();
    return applied;
  }

  /**
   * Runs a sketch command by name on the active draft and remembers what it said: "constrain" (argument: the kind), "fully-define",
   * "select-culprits", "resolve" (the best resolution set), "remove-redundant", "delete", "construction", "dimension" (argument: id and
   * text, as "id=text"). True when it did something.
   */
  public function supportsCommand(name:String, argument:String = ""):Bool {
    final active = draft;
    if (active == null) return false;
    if (!active.profilesOnly) return true;
    return switch name {
      case "constrain": active.supportsConstraint(argument);
      case "pattern-count", "pattern-angle", "pattern-center", "pattern-inspect", "pattern-select", "pattern-delete",
        "pattern-dissolve": true;
      case "fully-define", "select-culprits", "resolve", "remove-redundant", "dimension", "construction", "copy",
        "paste", "delete": true;
      default: false;
    }
  }

  public function command(name:String, argument:String = ""):Bool {
    var current = editor();
    final active = draft;
    if (current == null || active == null || !supportsCommand(name, argument)) return false;
    if (active.profilesOnly && (current.editingDimension != null || removal() != null)) return false;
    var result:SketchActionResult = switch name {
      case "pattern-inspect":
        var hit = current.peek().viewConstraints().find(c -> c.id == argument);
        if (hit != null) {
          current.selection.selectConstraint(hit.id);
          for (ref in [hit.first, hit.second, hit.third]) if (ref != null) {
            if (current.peek().viewEntities().find(e -> e.id == ref) != null) current.selection.addEntity(ref);
            else current.selection.addPoint(ref);
          }
          SketchActionResult.success();
        } else if (current.peek().viewEntities().find(e -> e.id == argument) != null) {
          current.selection.selectEntity(argument);
          SketchActionResult.success();
        } else SketchActionResult.failure("Missing pattern dependency");
      case "pattern-select": SketchPatternActions.select(current, argument);
      case "pattern-delete": SketchPatternActions.deletePattern(current, argument);
      case "pattern-dissolve": SketchPatternActions.dissolve(current, argument);
      case "pattern-center":
        final points = current.selection.points();
        final pattern = current.peek().patterns().find(p -> p.id == argument);
        if (pattern == null || points.length != 1) SketchActionResult.failure("Select one point to use as the center");
        else SketchArrays.setStep(current, argument, pattern.first(current.peek()).value, points[0]);
      case "pattern-count", "pattern-angle":
        final split = argument.find("=");
        final id = split == null ? "" : argument.slice(argument.startIndex(), split);
        final count = name == "pattern-count";
        final input = DimensionInput.parse(split == null ? argument : argument.slice(argument.indexAfter(split)),
          count ? ParameterKind.Count : ParameterKind.Angle,
          current.peek().units);
        if (split == null || split.equals(argument.startIndex()) || !input.ok)
          SketchActionResult.failure(input.error ?? "Enter a pattern value");
        else if (!count) SketchArrays.setStep(current, id, input.canonical);
        else if (input.canonical > 256) SketchActionResult.failure("Choose a total between 2 and 256");
        else SketchArrays.resize(current, id, input.canonical.toInt());
      case "constrain": SketchConstrainer.apply(current, argument);
      case "fully-define": SketchFullyDefine.run(current);
      case "select-culprits":
        SketchDiagnosisTools.selectCulprits(current) ? SketchActionResult.success()
          : SketchActionResult.failure("nothing is in conflict");
      case "resolve":
        final owner:SketchDraft = active;
        final repair = SketchDiagnosisTools.resolutionSets(current).find(set -> set.restores
          && owner.canRepair(set.constraintIds));
        repair == null ? SketchActionResult.failure("No safe repair available. Review the highlighted constraints.")
          : SketchDiagnosisTools.resolve(current, repair);
      case "remove-redundant":
        active.canRepair(current.diagnostic()?.report?.suggestedRemovals ?? [])
          ? SketchDiagnosisTools.removeRedundant(current)
          : SketchActionResult.failure("Automatic repair would remove existing constraints. Try Resolve or undo the edit.");
      case "delete": current.deleteSelection();
      case "copy", "paste":
        current.keyDown(name == "copy" ? "ctrl+c" : "ctrl+v") ? SketchActionResult.success()
          : SketchActionResult.failure(name == "copy" ? "Select geometry to copy" : "No geometry to paste");
      case "construction":
        current.toggleConstruction() ? SketchActionResult.success()
          : SketchActionResult.failure("select curves to make construction");
      case "dimension":
        var split = argument.find("=");
        split == null ? SketchActionResult.failure("a dimension edit is id=value")
          : SketchDimensions.setValue(current, argument.slice(argument.startIndex(), split),
          argument.slice(argument.indexAfter(split)));
      default: SketchActionResult.failure("unknown sketch command: " + name);
    };
    message = sentence(result.message);
    refusal = result.ok ? "" : message;
    changed();
    return result.ok;
  }

  /** The sketch tools word their results as parts of a sentence; on screen one starts with a capital. */
  static function sentence(text:String):String {
    if (text == "") return "";
    final next = text.indexAfter(text.startIndex());
    return text.slice(text.startIndex(), next).toUpperCase() + text.slice(next);
  }

  /** The draft changed: the viewport and the selection-dependent UI refresh. */
  public function changed():Void {
    fieldPreview = null;
    fieldOwner = "";
    sketchDraftRevision = sketchDraftRevision + 1;
    refresh();
  }

  public function space():Null<SketchSpace> {
    final resolve = locate;
    return resolve == null ? null : resolve();
  }

  static function previewSignature(preview:SketchPreview):String {
    var snap = preview.snap;
    return (preview.pattern?.signature ?? "") + "|" + preview.lines.join(",") + "|" + preview.circles.join(",") + "|"
      + preview.arcs.join(",") + "|"
      + preview.ellipses.join(",") + "|" + preview.guides.join(",") + "|"
      + (preview.box == null ? "" : preview.box.join(",")) + "|"
      + (snap == null ? "" : snap.x + "," + snap.y + "," + snap.kind) + "|" + preview.hint;
  }

  /**
   * The draft's curves as display polylines within `deflection` sketch units (the native tessellation), with the free/constrained
   * and selected state each is drawn by. Cached until the draft changes.
   */
  public function overlay(deflection:Float):Array<SketchOverlayCurve> {
    var current = editor(), solved = solution(), sketch = snapshot();
    if (current == null || solved == null || sketch == null) return [];
    if (overlayRevision == sketchDraftRevision
      && Math.abs(overlayDeflection - deflection) <= 1e-12 * Math.max(1.0, deflection)) return overlayCurves;
    var related = new Map<String, Bool>();
    for (p in SketchPatternActions.related(current)) for (id in p.members) related.set(id, true);
    var curves:Array<SketchOverlayCurve> = [];
    var native = SketchGeometry.build(sketch, solved);
    {
      defer native.close();
      var lines = native.polylines(deflection);
      var index = 0;
      for (entity in sketch.entities()) {
        curves.push(new SketchOverlayCurve(entity.id, lines[index], entity.construction,
          solved.freeEntities.indexOf(entity.id) >= 0, current.selection.hasEntity(entity.id),
          hoverId == entity.id || related.exists(entity.id)));
        index++;
      }
    }
    overlayRevision = sketchDraftRevision;
    overlayDeflection = deflection;
    overlayCurves = curves;
    return curves;
  }

  /** The constraints of the draft laid out for display (glyphs and dimensions); `pixel` is sketch units per screen pixel. */
  public function annotations(pixel:Float):Array<SketchAnnotation> {
    var solved = solution(), sketch = snapshot();
    if (solved == null || sketch == null) return [];
    return SketchAnnotations.compute(sketch, solved, pixel, labelOffsets);
  }

  public function labelOffset(id:String):Array<Float> {
    var found = labelOffsets.get(id);
    return found == null ? [0.0, 0.0] : found.copy();
  }

  public function setLabelOffset(id:String, x:Float, y:Float):Void {
    if (!Math.isFinite(x) || !Math.isFinite(y)) return;
    labelOffsets.set(id, [x, y]);
    refresh();
    sketchDraftRevision = sketchDraftRevision + 1;
  }

  /** Selects a constraint (from clicking its glyph or label); `additive` toggles it within the selection. */
  public function selectConstraint(id:String, additive:Bool):Bool {
    var current = editor();
    if (current == null) return false;
    current.selection.selectConstraint(id, additive);
    changed();
    return true;
  }

  public function selectedConstraints():ReadonlyArray<String> {
    var current = editor();
    return current == null ? [] : current.selection.constraints();
  }

  /** The grid spacing for snapping, in sketch units, from the viewport's grid (metres in the scene) and the sketch's own unit; 0 turns grid snapping off. */
  public function setGrid(enabled:Bool, metres:Float):Void {
    var current = editor(), at = space();
    if (current == null || at == null) return;
    current.gridStep = enabled && metres > 0 ? metres * at.unitsPerMetre() : 0;
  }

  public function plane():Null<Plane> return space()?.plane;

  public function snapshot():Null<ConstrainedSketch> {
    return draft == null ? null : draft.sketch.snapshot();
  }

  public function solution():Null<SolvedSketch> {
    if (draft == null) return null;
    final current = draft.editor;
    final tool = current.tool();
    if (tool is MoveTool) return tool.pose() ?? current.solution();
    return current.solution();
  }

  public function canApply():Bool {
    final session = draft?.sketch;
    if (session == null || !session.isSolved) return false;
    try {
      var profile = session.buildProfile();
      profile.close();
      return true;
    } catch (_:Exception) return false;
  }

  public function summary():Null<String> {
    final session = draft?.sketch;
    if (session == null) return null;
    if (session.snapshot().entities().length == 0)
      return "Sketch is empty · drag on the workplane to draw a rectangle";
    var diagnostic = session.diagnostic;
    if (diagnostic == null) return "Sketch draft has not been solved";
    return diagnostic.message + " · " + session.degreesOfFreedom + " degrees of freedom"
      + (diagnostic.constraintIds.length == 0 ? "" : " · constraints: " + diagnostic.constraintIds.join(", "))
      + " · drag to add a rectangle";
  }
}
