package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.editor.viewport.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.DraftInput;
import app.core.ui.PerspectiveCamera;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.parametric.ShapeSnapIndex.SnapReference;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.ModelessFaceSketchController.FacePointer;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import materia.cad.ui.PartMoveCopyDraft.CopyArray;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** What the protractor waits for next. */
enum ProtractorStage {
  PickPivot;
  PickArm;
  Sweep;
  Placed;
}

/** A dashed angled guide ray in part millimetres. It lives in the session and is not saved with the part. */
class AngleGuide {
  public final end:Vec3;

  public function new(public final id:Int, public final pivot:Vec3, public final direction:Vec3,
      public final angleDeg:Float, reachMm:Float) {
    end = pivot.add(direction.scale(reachMm));
  }
}

/**
 * The protractor. A click places its pivot on a face, a second one its 0° arm, and the pointer then sweeps an angle that
 * can be typed in degrees or as a slope. A sweep drops an angled guide, or with Control held copies the solid round the
 * pivot. The angle can also be written as a tilted datum plane. All coordinates are the part's own, in millimetres.
 */
class PartProtractorTool implements std.Observable implements std.Disposable {
  /** The scene slot of the open part's protractor. */
  public static final KEY = ExtensionKey<PartProtractorTool>("materia.cad.protractor",
    raw -> raw as? PartProtractorTool);

  static inline final DRAG_PIXELS:Float = 3.0;
  static inline final REACH_PIXELS:Float = 10.0;
  static inline final SNAP_STEP_DEG:Float = 15.0;
  static inline final SNAP_WITHIN_DEG:Float = 1.0;

  public private(set) var active:Bool = false;
  public private(set) var stage:ProtractorStage = PickPivot;
  public private(set) var pivot:Null<Vec3> = null;
  public private(set) var normal:Vec3 = Vec3.unitZ();
  /** The unit direction of 0°. */
  public private(set) var arm:Null<Vec3> = null;
  public private(set) var angleDeg:Float = 0.0;
  /** Control was held, so a count copies the solid instead of repeating guides. */
  public private(set) var copying:Bool = false;
  public private(set) var guides:ReadonlyArray<AngleGuide> = [];
  public private(set) var inference:Null<InferenceResult> = null;
  public private(set) var typed:String = "";
  /** Why the last action was refused; empty when it was not. */
  public private(set) var message:String = "";
  /** Counts what the overlay shows. */
  public private(set) var visualRevision:Int = 0;

  /** The world axis (0 = X, 1 = Y, 2 = Z) the normal is held to, or -1 to follow the faces. */
  @:unobservable var axisLock:Int = -1;
  @:unobservable var hoverPoint:Null<Vec3> = null;
  /** The face under the pointer. A measured angle keeps its plane until the click that starts the next one. */
  @:unobservable var hoverFace:Int = -1;
  @:unobservable var pressed:Bool = false;
  @:unobservable var pressX:Float = 0.0;
  @:unobservable var pressY:Float = 0.0;
  @:unobservable var nextGuide:Int = 1;
  /** The guides of the angle on show, replaced when it is typed again. */
  @:unobservable var current:Array<Int> = [];
  @:unobservable final geometry:PartSnapGeometry;

  public function new(public final part:HxonPartProject) {
    geometry = PartSnapGeometry(part);
  }

  /** The protractor of the scene's open part, made when first needed; null for a scene that shows no part. */
  @:borrowed public static function of(scene:CadPartSceneSurface):Null<PartProtractorTool> {
    final part = scene.activePart();
    if (part == null) return null;
    if (existing(scene) != null) return existing(scene);
    scene.extensions.set(KEY, PartProtractorTool(part));
    return scene.extensions.get(KEY);
  }

  /** The open part's protractor if it was ever used. Reading it makes none. */
  @:borrowed public static function existing(scene:CadPartSceneSurface):Null<PartProtractorTool> {
    final found = scene.extensions.get(KEY);
    return found != null && found.part == scene.activePart() ? found : null;
  }

  public function available():Bool
    return !part.editingFeature && !part.rolledBack && !part.sheetFlatView && part.hasSolid;

  /** Whether the viewport's input belongs to the protractor. */
  public var engaged:Bool {
    get return active && available();
  }

  public function begin():Bool {
    if (!available()) return false;
    reset();
    active = true;
    return true;
  }

  /** Puts the protractor away. Guides stay until they are cleared. */
  public function end():Void {
    reset();
    active = false;
  }

  function reset():Void {
    stage = PickPivot;
    pivot = null;
    arm = null;
    angleDeg = 0.0;
    copying = false;
    inference = null;
    hoverPoint = null;
    typed = "";
    message = "";
    axisLock = -1;
    pressed = false;
    current = [];
    visualRevision++;
  }

  public function dispose():Void {
    end();
    guides = [];
  }

  // --- Angles ----------------------------------------------------------------------------------

  /** Degrees from `30`, `-15.5`, `45deg`, or a slope `rise:run` such as `1:2`; null for anything else. */
  public static function parseAngle(text:String):Null<Float> {
    var entry = text.trim().toLowerCase();
    if (entry.contains(":")) {
      final sides = entry.split(":");
      if (sides.length != 2) return null;
      final rise = plain(sides[0]);
      final run = plain(sides[1]);
      if (rise == null || run == null || (rise == 0.0 && run == 0.0)) return null;
      return Math.atan2(rise, run) * 180.0 / Math.PI;
    }
    entry = entry.removeSuffix("°").removeSuffix("deg").trim();
    return plain(entry);
  }

  static function plain(text:String):Null<Float> return switch DraftInput.parseVcb(text.trim()) {
    case VcbValue(amount, unit): unit == null ? amount : null;
    default: null;
  };

  /** `30.0° · 1:1.73`; flat, square and 45° angles read as degrees alone. */
  public static function format(degrees:Float):String {
    final shown = PartDraftFields.fixed(degrees, 1) + "°";
    final size = Math.abs(degrees);
    if (size < 0.05 || size > 89.95 || Math.abs(size - 45.0) < 0.05) return shown;
    return '$shown · 1:${PartDraftFields.fixed(1.0 / Math.tan(size * Math.PI / 180.0), 2)}';
  }

  /** The angles a count makes: `*N` repeats the swept angle N times, `/N` divides it; both include 0°. */
  public static function arrayAngles(command:VcbCommand, sweptDeg:Float):Array<Float> {
    final copies = CopyArray.of(command, sweptDeg);
    return [for (index in 0...copies.count) index * copies.step];
  }

  /** The unit direction `degrees` round the normal from the arm. */
  public function directionAt(degrees:Float):Vec3 {
    final from = arm ?? anyPerpendicular(normal);
    final turn = degrees * Math.PI / 180.0;
    return from.scale(Math.cos(turn)).add(normal.cross(from).scale(Math.sin(turn))).normalized();
  }

  static function anyPerpendicular(direction:Vec3):Vec3 {
    final away = Math.abs(direction.z) < 0.9 ? Vec3.unitZ() : Vec3.unitX();
    return away.cross(direction).normalized();
  }

  /** The line the HUD shows. */
  public function readout():String {
    if (typed != "") return typed;
    return stage.match(Sweep | Placed) ? format(angleDeg) : "";
  }

  // --- Stages ----------------------------------------------------------------------------------

  /** Holds the protractor's normal to a world axis. The arm, if any, has to be picked again. */
  public function lockAxis(index:Int):Bool {
    axisLock = index;
    normal = SpatialInference3D.worldAxis(index);
    if (pivot != null) {
      arm = null;
      stage = PickArm;
      current = [];
    }
    visualRevision++;
    return true;
  }

  /** Takes the normal of the hovered face, unless an axis or the current plane is held. */
  public function hoverPlane(faceIndex:Int, hold:Bool = false):Void {
    if (axisLock >= 0 || hold) return;
    final found = geometry.index()?.face(faceIndex)?.plane?.normal;
    if (found != null) normal = found.normalized();
  }

  public function placePivot(at:Vec3):Void {
    pivot = at;
    arm = null;
    angleDeg = 0.0;
    copying = false;
    typed = "";
    message = "";
    current = [];
    stage = PickArm;
    visualRevision++;
  }

  /** Sets 0° towards `towards`, a direction from the pivot, laid into the protractor's plane. */
  public function setArm(towards:Vec3):Bool {
    if (pivot == null) return false;
    final flat = towards.sub(normal.scale(towards.dot(normal)));
    if (flat.length() < 1e-6) {
      message = "Point away from the pivot, in the protractor's plane";
      return false;
    }
    arm = flat.normalized();
    angleDeg = 0.0;
    message = "";
    stage = Sweep;
    visualRevision++;
    return true;
  }

  /** The signed angle from the arm to a point, laid into the protractor's plane. */
  public function angleTo(point:Vec3):Null<Float> {
    final at = pivot;
    final from = arm;
    if (at == null || from == null) return null;
    final offset = point.sub(at);
    final along = offset.dot(from);
    final across = offset.dot(normal.cross(from));
    return Math.abs(along) + Math.abs(across) < 1e-6 ? null : Math.atan2(across, along) * 180.0 / Math.PI;
  }

  public function setAngle(degrees:Float):Bool {
    if (arm == null || !Math.isFinite(degrees)) return false;
    angleDeg = degrees;
    visualRevision++;
    return true;
  }

  /** Ends the sweep: drops its guide, or with Control held waits for a count. */
  public function place():Bool {
    if (arm == null || Math.abs(angleDeg) < 1e-6) return false;
    stage = Placed;
    if (copying) {
      message = "Type *N or /N to copy round the pivot";
    } else {
      replaceGuides([angleDeg]);
    }
    visualRevision++;
    return true;
  }

  function reachMm():Float return Math.max(100.0, (geometry.index()?.size() ?? 0.0) * 1.5);

  function replaceGuides(angles:ReadonlyArray<Float>):Void {
    final at = pivot;
    if (at == null) return;
    final kept = guides.filter(guide -> !current.contains(guide.id));
    current = [];
    final reach = reachMm();
    final made = [for (angle in angles) AngleGuide(nextGuide++, at, directionAt(angle), angle, reach)];
    for (guide in made) current.push(guide.id);
    guides = kept.concat(made);
    visualRevision++;
  }

  /**
   * Takes a typed angle, slope or count. An angle goes the way of the sweep and a minus sign turns it round; a count
   * repeats or divides it, as guides or, when copying, as a circular pattern.
   */
  public function typeValue(text:String):Bool {
    if (arm == null) {
      message = "Pick the 0° arm first";
      return false;
    }
    final command = DraftInput.parseVcb(text);
    if (command != null && CopyArray.isCount(command)) {
      if (Math.abs(angleDeg) < 1e-6) {
        message = "Sweep or type an angle first";
        return false;
      }
      if (copying) return commitPattern(command).isOk();
      message = "";
      replaceGuides(arrayAngles(command, angleDeg).slice(1));
      stage = Placed;
      return true;
    }
    final degrees = parseAngle(text);
    if (degrees == null || Math.abs(degrees) > 360.0) {
      message = "Type an angle such as 30, a slope such as 1:2, or a count such as *5";
      return false;
    }
    message = "";
    _ = setAngle(angleDeg < 0.0 ? -degrees : degrees);
    _ = place();
    return true;
  }

  // --- Authoring -------------------------------------------------------------------------------

  public function canCommitDatumPlane():Bool
    return available() && pivot != null && arm != null && stage.match(Sweep | Placed);

  /** Writes the plane through the pivot, the measured ray and the normal as a `datumPlane`, in one undoable edit. */
  public function commitDatumPlane():Result<Bool, String> {
    final at = pivot;
    if (at == null || !canCommitDatumPlane()) return Err("Measure an angle first");
    final result = HxonPartAuthoring.addAngleDatumPlane(part, at, directionAt(angleDeg), normal);
    switch result {
      case Ok(_):
        finishEdit();
      case Err(reason):
        message = reason;
    }
    return result;
  }

  public function canCommitPattern():Bool
    return available() && pivot != null && arm != null && stage.match(Sweep | Placed) && Math.abs(angleDeg) >= 1e-6;

  /** Copies the part's solid round the pivot by the swept angle as a `circularPattern`, in one undoable edit. */
  public function commitPattern(command:VcbCommand):Result<Bool, String> {
    final at = pivot;
    if (at == null || !canCommitPattern()) return Err("Sweep an angle first");
    final pattern = switch PartMoveCopyDraft.circular(command, angleDeg, 1.0) {
      case Ok(value): value;
      case Err(reason):
        message = reason;
        return Err(reason);
    };
    final result = switch pattern {
      case CircularCopies(count, _, _, spanDeg):
        HxonPartAuthoring.addPivotPattern(part, at, normal, count, spanDeg);
      case LinearCopies(_, _, _):
        Err("A protractor copies round its pivot");
    };
    switch result {
      case Ok(_):
        finishEdit();
      case Err(reason):
        message = reason;
    }
    return result;
  }

  /** The edit is written: the guides of the angle are used up, and the protractor waits for a new pivot. */
  function finishEdit():Void {
    guides = guides.filter(guide -> !current.contains(guide.id));
    reset();
  }

  public function clearGuides():Void {
    guides = [];
    current = [];
    visualRevision++;
  }

  // --- Snapping --------------------------------------------------------------------------------

  /**
   * What other tools snap to: each guide as an edge, its pivot, and where it crosses other guides, the tape's guides or
   * the part's straight edges. `unitsPerMm` converts to the caller's world units, such as 0.001 for metres.
   */
  public function guideInferenceTargets(unitsPerMm:Float = 1.0):Array<SnapFeature> {
    if (guides.length == 0) return [];
    final others:Array<{start:Vec3, end:Vec3}> = [];
    for (edge in geometry.index()?.edges() ?? []) {
      if (edge.straight) others.push({start: edge.start, end: edge.end});
    }
    for (line in PartTapeMeasureTool.existing(part.scene)?.guides ?? []) {
      others.push({start: line.start, end: line.end});
    }
    final points:Array<Vec3> = [];
    function add(at:Null<Vec3>):Void {
      if (at != null && !points.exists(other -> other.distanceTo(at) < 1e-6)) points.push(at);
    }
    for (i in 0...guides.length) {
      final guide = guides[i];
      add(guide.pivot);
      for (other in others) add(PartTapeMeasureTool.crossing(guide.pivot, guide.end, other.start, other.end));
      for (j in 0...i) add(PartTapeMeasureTool.crossing(guide.pivot, guide.end, guides[j].pivot, guides[j].end));
    }
    final result:Array<SnapFeature> = [for (point in points) Vertex(point.scale(unitsPerMm))];
    for (guide in guides) result.push(EdgeSegment(guide.pivot.scale(unitsPerMm), guide.end.scale(unitsPerMm)));
    return result;
  }

  /** The snap targets of the angled guides on `scene`'s part; empty when it has none. */
  public static function targetsOf(scene:CadPartSceneSurface, unitsPerMm:Float = 1.0):Array<SnapFeature>
    return existing(scene)?.guideInferenceTargets(unitsPerMm) ?? [];

  /** The corner, edge, bore or face a ray points at; null when it points at nothing. */
  public function resolve(rayOrigin:Vec3, rayDir:Vec3, faceIndex:Int, tolMm:Float):Null<SnapReference> {
    final extra = guideInferenceTargets();
    for (target in PartTapeMeasureTool.existing(part.scene)?.guideInferenceTargets() ?? []) extra.push(target);
    final found = geometry.index()?.pickReference(rayOrigin, rayDir, tolMm, {faceIndex: faceIndex, extra: extra});
    inference = found?.cue;
    return found?.reference;
  }

  /** Where a ray meets the protractor's plane, or null when it runs along it. */
  public function onPlane(rayOrigin:Vec3, rayDir:Vec3):Null<Vec3> {
    final at = pivot;
    final facing = rayDir.dot(normal);
    if (at == null || Math.abs(facing) < 1e-6) return null;
    final distance = at.sub(rayOrigin).dot(normal) / facing;
    return distance < 0.0 ? null : rayOrigin.add(rayDir.scale(distance));
  }

  // --- Viewport input --------------------------------------------------------------------------

  function hover(p:FacePointer):Void {
    final ray = p.camera.screenRay(p.x, p.y, Math.max(1.0, p.width), Math.max(1.0, p.height));
    final origin = Vec3(ray.originX, ray.originY, ray.originZ).scale(1000.0);
    final dir = Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized();
    final face = geometry.pick(p.camera, p.x, p.y, p.width, p.height);
    final edges = geometry.index()?.edges() ?? [];
    final near = pivot ?? edges[0]?.start ?? Vec3.zero();
    final reach = REACH_PIXELS * p.camera.pixelSizeAt(Math.max(1.0, near.sub(origin).dot(dir)), p.height);
    final found = resolve(origin, dir, face, reach);
    final exact = found != null && found.target != Face ? found : null;
    hoverFace = face;
    if (stage.match(PickPivot | Placed)) {
      if (stage.match(PickPivot)) hoverPlane(face, p.shift);
      hoverPoint = found?.point;
    } else {
      // A corner or a bore's middle counts where it is; an edge gives its own direction.
      final flat = onPlane(origin, dir);
      final at = pivot;
      final along = exact != null && exact.target == Edge ? exact.direction : null;
      if (along != null && flat != null && at != null && stage.match(PickArm)) {
        hoverPoint = at.add(along.scale(flat.sub(at).dot(along) < 0.0 ? -1.0 : 1.0));
      } else {
        hoverPoint = exact != null && exact.target != Edge ? exact.point : flat;
      }
    }
    visualRevision++;
  }

  public function pointerMove(p:FacePointer):Void {
    if (p.ctrl && stage.match(PickArm | Sweep)) copying = true;
    hover(p);
    final point = hoverPoint;
    if (stage.match(Sweep) && typed == "" && point != null) {
      final swept = angleTo(point);
      if (swept == null) return;
      final snapped = Math.round(swept / SNAP_STEP_DEG) * SNAP_STEP_DEG;
      _ = setAngle(Math.abs(swept - snapped) < SNAP_WITHIN_DEG ? snapped : swept.roundTo(1));
    }
  }

  public function pointerDown(p:FacePointer):Void {
    pointerMove(p);
    pressed = true;
    pressX = p.x;
    pressY = p.y;
    if (stage.match(Placed)) hoverPlane(hoverFace, p.shift);
    advance();
  }

  /** A release away from the press is the next click of a drag. */
  public function pointerUp(p:Null<FacePointer>):Void {
    final dragged = pressed && p != null
      && Math.sqrt((p.x - pressX) * (p.x - pressX) + (p.y - pressY) * (p.y - pressY)) >= DRAG_PIXELS;
    pressed = false;
    if (dragged && p != null) {
      pointerMove(p);
      advance();
    }
  }

  /** What a click does at the point under the pointer. */
  function advance():Void {
    final point = hoverPoint;
    if (point == null) {
      message = "Point at a face, a corner or an edge";
      return;
    }
    switch stage {
      case PickPivot | Placed:
        placePivot(point);
      case PickArm:
        final at = pivot;
        if (at != null) _ = setArm(point.sub(at));
      case Sweep:
        _ = place();
    }
  }

  /** One step back: the typed value, the arm, the pivot, then the tool. */
  public function escape():Bool {
    if (!active) return false;
    message = "";
    visualRevision++;
    if (typed != "") {
      typed = "";
    } else if (stage.match(Sweep)) {
      arm = null;
      stage = PickArm;
    } else if (pivot != null) {
      pivot = null;
      arm = null;
      current = [];
      stage = PickPivot;
    } else {
      end();
    }
    return true;
  }

  /** A key while the protractor is out; false for one it has no use for, so shortcuts still work. */
  public function key(key:UiKey, modifiers:UiModifier):Bool {
    if (modifiers.contains(UiModifier.Control) || modifiers.contains(UiModifier.Alt)
      || modifiers.contains(UiModifier.Super)) {
      return false;
    }
    if (key == UiKey.Escape) return escape();
    switch key {
      case UiKey.Right:
        return lockAxis(0);
      case UiKey.Left:
        return lockAxis(1);
      case UiKey.Up:
        return lockAxis(2);
      case UiKey.Enter | UiKey.KpEnter:
        return enter();
      default:
    }
    if (arm == null) return false;
    final next = typedKey(key, modifiers.contains(UiModifier.Shift));
    if (next == null) return false;
    typed = next;
    visualRevision++;
    return true;
  }

  /** The entry after `key`, or null when the key is not part of one. Only a digit, sign or operator can begin one. */
  function typedKey(key:UiKey, shift:Bool):Null<String> {
    if (key == UiKey.Semicolon) return typed == "" || typed.contains(":") ? null : typed + ":";
    final slope = typed.splitOnceLast(":");
    if (slope != null) {
      final run = DraftInput.decimal(slope.after, key);
      if (run != null) return slope.before + ":" + run;
      return key == UiKey.Backspace ? slope.before : null;
    }
    // `deg` is typed after a number; its letters are not part of a length or a count.
    if (typed != "") {
      if (key == UiKey.D) return typed + "d";
      if (key == UiKey.E && typed.endsWith("d")) return typed + "e";
      if (key == UiKey.G && typed.endsWith("de")) return typed + "g";
    }
    final next = DraftInput.vcbKey(typed, key, shift);
    final starts = next != null && (parseAngle(next) != null || next == "-" || next == "." || next == "*"
      || next == "/");
    return typed == "" && !starts ? null : next;
  }

  /** Takes the typed value, or with nothing typed writes the datum plane. */
  function enter():Bool {
    if (typed != "") {
      final entry = typed;
      if (typeValue(entry)) typed = "";
      return true;
    }
    if (!canCommitDatumPlane()) return false;
    _ = commitDatumPlane();
    return true;
  }
}

/** Paints the angled guides and the protractor over the 3D view. */
class PartProtractorOverlayLayer implements ViewportOverlayLayer {
  static inline final METRES_PER_MM:Float = 0.001;
  static inline final RADIUS_PIXELS:Float = 70.0;
  static inline final SEGMENTS:Int = 72;
  final surface = DrawingSurface();

  public function new(final scene:CadPartSceneSurface) {}

  public function key():String {
    final tool = PartProtractorTool.existing(scene);
    return tool == null ? "protractor:none" : 'protractor:${tool.active}:${tool.visualRevision}';
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final tool = PartProtractorTool.existing(scene);
    if (tool == null || (!tool.active && tool.guides.length == 0)) return;
    surface.beginPaint();
    final dashes = PathBuilder();
    for (guide in tool.guides) line(dashes, camera, {from: guide.pivot, to: guide.end, dashed: true}, width, height);
    canvas.strokeTransient(dashes.build(), ViewportInferenceOverlay.color(SpatialInference3D.COLOR_MAGENTA, 0.85), 1.4);
    final at = tool.pivot;
    if (!tool.active || at == null) return;
    final depth = camera.project(at.x * METRES_PER_MM, at.y * METRES_PER_MM, at.z * METRES_PER_MM, width, height);
    if (depth == null) return;
    final eye = camera.eyePosition();
    final distance = Vec3(eye[0], eye[1], eye[2]).scale(1.0 / METRES_PER_MM).distanceTo(at);
    final pixel = camera.pixelSizeAt(Math.max(1.0, distance), height);
    final radius = RADIUS_PIXELS * pixel;
    final ring = PathBuilder();
    for (i in 0...SEGMENTS) {
      final from = at.add(tool.directionAt(i * 360.0 / SEGMENTS).scale(radius));
      final to = at.add(tool.directionAt((i + 1) * 360.0 / SEGMENTS).scale(radius));
      line(ring, camera, {from: from, to: to, dashed: false}, width, height);
    }
    for (i in 0...24) {
      final direction = tool.directionAt(i * 15.0);
      final inner = i % 3 == 0 ? 0.8 : 0.9;
      line(ring, camera,
        {from: at.add(direction.scale(radius * inner)), to: at.add(direction.scale(radius)), dashed: false}, width,
        height);
    }
    canvas.strokeTransient(ring.build(), ViewportInferenceOverlay.color(SpatialInference3D.COLOR_CYAN, 0.8), 1.2);
    if (tool.arm == null) return;
    final arms = PathBuilder();
    line(arms, camera, {from: at, to: at.add(tool.directionAt(0.0).scale(radius * 1.4)), dashed: false}, width, height);
    line(arms, camera, {from: at, to: at.add(tool.directionAt(tool.angleDeg).scale(radius * 1.4)), dashed: false},
      width, height);
    final steps = Math.ceil(Math.max(1.0, Math.abs(tool.angleDeg) / 5.0));
    for (i in 0...steps) {
      final from = at.add(tool.directionAt(tool.angleDeg * i / steps).scale(radius * 0.5));
      final to = at.add(tool.directionAt(tool.angleDeg * (i + 1) / steps).scale(radius * 0.5));
      line(arms, camera, {from: from, to: to, dashed: false}, width, height);
    }
    canvas.strokeTransient(arms.build(), Color.rgba(1.0, 0.82, 0.25, 0.95), 1.8);
    final text = tool.readout();
    if (text == "") return;
    ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
      cx: depth.x,
      cy: depth.y + 28.0,
      viewportWidth: width,
      viewportHeight: height,
      text: text,
      bgColor: Color.rgba(0.06, 0.08, 0.12, 0.92),
      borderColor: ViewportInferenceOverlay.color(SpatialInference3D.COLOR_CYAN)
    });
  }

  static function line(path:PathBuilder, camera:PerspectiveCamera, segment:{from:Vec3, to:Vec3, dashed:Bool},
      width:Float, height:Float):Void {
    final a = segment.from.scale(METRES_PER_MM);
    final b = segment.to.scale(METRES_PER_MM);
    final clipped = camera.projectSegment({
      x0: a.x,
      y0: a.y,
      z0: a.z,
      x1: b.x,
      y1: b.y,
      z1: b.z
    }, width, height);
    if (clipped == null) return;
    if (!segment.dashed) {
      path.moveTo(clipped[0].x, clipped[0].y).lineTo(clipped[1].x, clipped[1].y);
      return;
    }
    final runs = ViewportInferenceOverlay.dashes(clipped[0].x, clipped[0].y, clipped[1].x, clipped[1].y);
    var i = 0;
    while (i + 3 < runs.length) {
      path.moveTo(runs[i], runs[i + 1]).lineTo(runs[i + 2], runs[i + 3]);
      i += 4;
    }
  }
}

/** Routes viewport input to the open part's protractor while it is out. */
class PartProtractorInput implements ViewportInputHandler {
  public static inline final ID:String = "materia.cad.protractor";
  var dragging:Bool = false;

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_SKETCH + 20;

  @:borrowed static function tool(host:ViewportInputHost):Null<PartProtractorTool> {
    final scene = CadSceneSurfaces.of(host.sceneSurface());
    final found = scene == null ? null : PartProtractorTool.existing(scene);
    return found?.engaged == true ? found : null;
  }

  static function pointer(host:ViewportInputHost, event:UiEvent):FacePointer
    return FacePointer(camera: host.camera(),
      x: event.localX,
      y: event.localY,
      width: host.width(),
      height: host.height(),
      shift: event.modifiers.contains(UiModifier.Shift),
      ctrl: event.modifiers.contains(UiModifier.Control),
      grid: host.gridSnapEnabled() ? host.gridStep() : 0.0);

  static function consume(host:ViewportInputHost, event:UiEvent):Void {
    host.markInteractionDirty();
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
  }

  public function isActive(host:ViewportInputHost):Bool return tool(host) != null;

  public function blocksContextMenu(host:ViewportInputHost):Bool return isActive(host);

  public function blocksParameterDrag(host:ViewportInputHost):Bool return isActive(host);

  public function isDragging(_host:ViewportInputHost):Bool return dragging;

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null || event.button != 0 || !host.editingEnabled()) return false;
    host.updatePointerLocal(event.localX, event.localY);
    active.pointerDown(pointer(host, event));
    dragging = true;
    host.capturePointer(ID, event);
    consume(host, event);
    return true;
  }

  public function onPointerMove(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null) return false;
    host.updatePointerLocal(event.localX, event.localY);
    active.pointerMove(pointer(host, event));
    host.markInteractionDirty();
    host.requestFrame();
    return true;
  }

  public function onPointerUp(host:ViewportInputHost, event:UiEvent):Bool {
    dragging = false;
    final active = tool(host);
    if (active == null) return false;
    active.pointerUp(event.kind == UiEventKind.PointerUp ? pointer(host, event) : null);
    host.markInteractionDirty();
    return true;
  }

  public function onHover(host:ViewportInputHost, _localX:Float, _localY:Float, inside:Bool):Bool
    return inside && isActive(host);

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null || !host.editingEnabled() || !active.key(event.key, event.modifiers)) return false;
    // Escape and Enter can end the drag that holds the pointer.
    if (dragging && (event.key == UiKey.Escape || event.key == UiKey.Enter || event.key == UiKey.KpEnter)) {
      dragging = false;
      host.clearHandlerCapture();
      event.releasePointer();
    }
    consume(host, event);
    return true;
  }

  public function onCancel(host:ViewportInputHost, _commit:Bool):Bool {
    if (!dragging) return false;
    dragging = false;
    tool(host)?.pointerUp(null);
    return true;
  }
}
