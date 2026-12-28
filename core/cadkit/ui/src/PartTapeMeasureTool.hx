package cadkit.ui;

import app.core.drawing.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.DraftInput;
import app.core.ui.PerspectiveCamera;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import cadkit.ui.HxonPartProject.CadPartSceneSurface;
import cadkit.ui.ModelessFaceSketchController.FacePointer;
import cadkit.ui.PartFeatureDraft.PartDraftFields;
import cadkit.ui.PartSnapGeometry.PartSnapCircle;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import spatialkit.SpatialInference3D;
import spatialkit.SpatialInference3D.InferenceKind;
import spatialkit.SpatialInference3D.InferenceLock;
import spatialkit.SpatialInference3D.InferenceResult;
import spatialkit.SpatialInference3D.SnapFeature;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** What a caliper jaw rests on. */
enum TapeTarget {
  /** A corner, an edge midpoint or a guide intersection. */
  Point;
  /** A straight edge or guide; `direction` runs along it. */
  Edge;
  /** A flat face; `direction` is its normal. */
  Face;
  /** A round face or circular edge; the point is its centre and `direction` its axis. */
  Round;
}

/** One picked reference in part millimetres. */
struct TapeReference {
  public final target:TapeTarget;
  public final point:Vec3;
  /** Unit direction, or null for a bare point. */
  public final direction:Null<Vec3>;
  public final radiusMm:Null<Float>;
  public final faceIndex:Int;
}

/** What the caliper reads between two references, or of a single round one. */
struct TapeMeasurement {
  public final from:Vec3;
  public final to:Vec3;
  public final distanceMm:Float;
  public final dxMm:Float;
  public final dyMm:Float;
  public final dzMm:Float;
  /** The acute angle between two faces or edges, or null when a reference has no direction. */
  public final angleDeg:Null<Float>;
  public final diameterMm:Null<Float>;
  public final radiusMm:Null<Float>;
}

/** A dashed construction guide in part millimetres. It lives in the session and is not saved with the part. */
class ConstructionGuideLine {
  public final start:Vec3;
  public final end:Vec3;

  public function new(public final id:Int, public final origin:Vec3, public final direction:Vec3,
      public final offsetMm:Float, reachMm:Float) {
    start = origin.sub(direction.scale(reachMm));
    end = origin.add(direction.scale(reachMm));
  }
}

/** The edge or face a guide is dragged off, and how far it has come. */
private class GuideDrag {
  public var offsetMm:Float = 0.0;
  public var axisLabel:String = "";
  /** The guide made from this drag, once it was dropped. */
  public var guideId:Int = -1;

  public function new(public final reference:TapeReference, public final direction:Vec3, public var axis:Vec3,
      public final revision:Int) {}
}

/**
 * The tape measure. Two clicks measure like a caliper; dragging off an edge or a flat face lays an offset guide that
 * the caliper, push/pull and drawing on a face snap to. A guide laid off a face can become a datum plane instead.
 * All coordinates are the part's own, in millimetres.
 */
class PartTapeMeasureTool implements std.Observable implements std.Disposable {
  /** The scene slot of the open part's tape measure. */
  public static final KEY = ExtensionKey<PartTapeMeasureTool>("cadkit.tape-measure",
    raw -> raw as? PartTapeMeasureTool);

  static inline final MIN_OFFSET_MM:Float = 1e-3;
  static inline final PARALLEL_COS:Float = 1.0 - 1e-9;
  static inline final DRAG_PIXELS:Float = 3.0;
  static inline final REACH_PIXELS:Float = 10.0;

  public private(set) var active:Bool = false;
  public private(set) var first:Null<TapeReference> = null;
  public private(set) var second:Null<TapeReference> = null;
  /** The reference under the pointer. */
  public private(set) var hovered:Null<TapeReference> = null;
  public private(set) var inference:Null<InferenceResult> = null;
  public private(set) var guides:ReadonlyArray<ConstructionGuideLine> = [];
  /** The distance typed for the current or last guide. */
  public private(set) var typed:String = "";
  /** Why the last action was refused; empty when it was not. */
  public private(set) var message:String = "";
  /** Counts what the overlay shows. */
  public private(set) var visualRevision:Int = 0;

  var guide:Null<GuideDrag> = null;
  var guiding:Bool = false;
  @:unobservable var pressed:Bool = false;
  @:unobservable var pressX:Float = 0.0;
  @:unobservable var pressY:Float = 0.0;
  @:unobservable var nextGuide:Int = 1;
  @:unobservable var crossings:Null<Array<Vec3>> = null;
  @:unobservable var crossingsRevision:Int = -1;
  @:unobservable final geometry:PartSnapGeometry;

  public function new(final part:HxonPartProject) {
    geometry = PartSnapGeometry(part);
  }

  /** The tape measure of the scene's open part, made when first needed; null for a scene that shows no part. */
  @:borrowed public static function of(scene:CadPartSceneSurface):Null<PartTapeMeasureTool> {
    final part = scene.activePart();
    if (part == null) return null;
    if (existing(scene) != null) return existing(scene);
    scene.extensions.set(KEY, PartTapeMeasureTool(part));
    return scene.extensions.get(KEY);
  }

  /** The open part's tape measure if it was ever used. Reading it makes none. */
  @:borrowed public static function existing(scene:CadPartSceneSurface):Null<PartTapeMeasureTool> {
    final found = scene.extensions.get(KEY);
    return found != null && found.part == scene.activePart() ? found : null;
  }

  public function available():Bool
    return !part.editingFeature && !part.rolledBack && !part.sheetFlatView && part.hasSolid;

  /** Whether the viewport's input belongs to the tape measure. */
  public var engaged:Bool {
    get return active && available();
  }

  public function begin():Bool {
    if (!available()) return false;
    reset();
    active = true;
    return true;
  }

  /** Puts the tape away. Guides stay until they are cleared. */
  public function end():Void {
    reset();
    active = false;
  }

  function reset():Void {
    first = null;
    second = null;
    hovered = null;
    inference = null;
    typed = "";
    message = "";
    guide = null;
    guiding = false;
    pressed = false;
    visualRevision++;
  }

  public function dispose():Void {
    end();
    guides = [];
  }

  // --- References ------------------------------------------------------------------------------

  /**
   * What a ray points at, given the face it hits (-1 for none): exact points first, then circular rims, straight edges
   * and guides, then the face itself. Null when it points at nothing that can be measured.
   */
  public function resolve(rayOrigin:Vec3, rayDir:Vec3, faceIndex:Int, tolMm:Float):Null<TapeReference> {
    final dir = rayDir.normalized();
    final snaps = geometry.snaps(faceIndex);
    for (target in guideInferenceTargets()) snaps.push(target);
    final hit = SpatialInference3D.resolvePoint(rayOrigin, dir, null, InferenceLock.None, snaps, tolMm);
    inference = hit;
    switch hit.kind {
      case Vertex:
        return TapeReference(Point, hit.point, null, null, faceIndex);
      case Midpoint:
        return TapeReference(Point, hit.point, directionAt(snaps, hit.point), null, faceIndex);
      case ArcCenter:
        for (snap in snaps) {
          if (snap is ArcCenter(center, axis, radius)) {
            if (center.distanceTo(hit.point) > 1e-9) continue;
            return TapeReference(Round, center, axis, radius, faceIndex);
          }
        }
      default:
    }
    final rim = rimAt(faceIndex, rayOrigin, dir, tolMm);
    if (rim != null) {
      inference = cue(rim.center, ArcCenter);
      return TapeReference(Round, rim.center, rim.axis, rim.radius, faceIndex);
    }
    if (hit.kind == OnEdge) return TapeReference(Edge, hit.point, directionAt(snaps, hit.point), null, faceIndex);
    final face = geometry.face(faceIndex);
    final cylinder = face?.cylinder;
    if (cylinder != null) {
      inference = cue(cylinder.center, ArcCenter);
      return TapeReference(Round, cylinder.center, cylinder.axis, cylinder.radius, faceIndex);
    }
    final plane = face?.plane;
    if (plane != null && hit.kind == OnFace) return TapeReference(Face, hit.point, plane.normal, null, faceIndex);
    inference = null;
    return null;
  }

  static function cue(at:Vec3, kind:InferenceKind):InferenceResult
    return InferenceResult(at, kind, null, null, SpatialInference3D.labelFor(kind), SpatialInference3D.colorFor(kind));

  static function directionAt(snaps:ReadonlyArray<SnapFeature>, at:Vec3):Null<Vec3> {
    for (snap in snaps) {
      if (snap is EdgeSegment(a, b)) {
        final along = b.sub(a);
        final length = along.length();
        if (length < 1e-9) continue;
        final unit = along.scale(1.0 / length);
        final t = at.sub(a).dot(unit);
        if (t > -1e-6 && t < length + 1e-6 && a.add(unit.scale(t)).distanceTo(at) < 1e-6) return unit;
      }
    }
    return null;
  }

  function rimAt(faceIndex:Int, rayOrigin:Vec3, dir:Vec3, tolMm:Float):Null<PartSnapCircle> {
    var best = tolMm;
    var found:Null<PartSnapCircle> = null;
    for (edge in geometry.edgesNear(faceIndex)) {
      if (edge.circle == null) continue;
      final distance = PartSnapGeometry.distanceToEdge(edge, rayOrigin, dir);
      if (distance > best) continue;
      best = distance;
      found = edge.circle;
    }
    return found;
  }

  // --- Caliper ---------------------------------------------------------------------------------

  /**
   * The reading between two references. Two parallel faces read their gap, whichever points were picked on them; any
   * other pair reads from point to point. Without `to`, only a round reference measures anything.
   */
  public static function measure(from:TapeReference, ?to:TapeReference):TapeMeasurement {
    if (to == null) {
      final radius = from.radiusMm;
      return TapeMeasurement(from.point, from.point, 0.0, 0.0, 0.0, 0.0, null, radius == null ? null : radius * 2.0,
        radius);
    }
    final angle = angleBetween(from, to);
    var end = to.point;
    final normal = from.direction;
    if (from.target == Face && to.target == Face && normal != null && angle != null && angle < 1e-4)
      end = from.point.add(normal.scale(to.point.sub(from.point).dot(normal)));
    final delta = end.sub(from.point);
    final radius = to.radiusMm;
    return TapeMeasurement(from.point, end, delta.length(), delta.x, delta.y, delta.z, angle,
      radius == null ? null : radius * 2.0, radius);
  }

  static function angleBetween(from:TapeReference, to:TapeReference):Null<Float> {
    final a = from.direction;
    final b = to.direction;
    if (a == null || b == null) return null;
    final acute = Math.acos(Math.min(1.0, Math.abs(a.dot(b)))) * 180.0 / Math.PI;
    // A face is given by its normal and an edge by its own direction.
    return (from.target == Face) == (to.target == Face) ? acute : 90.0 - acute;
  }

  /** The reading on show: between the clicks, or from the first click to the pointer. */
  public function measurement():Null<TapeMeasurement> {
    final from = first;
    if (from != null) {
      final to = second ?? hovered;
      return to == null && from.radiusMm == null ? null : measure(from, to);
    }
    final under = hovered;
    return under == null || under.radiusMm == null ? null : measure(under);
  }

  /** The reading as text: `42.50 mm  (ΔX 30.0  ΔY 30.0  ΔZ 0.0)`, `Ø 10.00 mm`, `45.0°`, or several of them. */
  public static function format(reading:TapeMeasurement):String {
    final parts:Array<String> = [];
    final angle = reading.angleDeg;
    if (angle != null && angle > 0.05) parts.push(PartDraftFields.fixed(angle, 1) + "°");
    final diameter = reading.diameterMm;
    if (diameter != null) parts.push("Ø " + PartDraftFields.fixed(diameter, 2) + " mm");
    if (reading.distanceMm > 1e-6 || parts.length == 0) {
      parts.push('${PartDraftFields.fixed(reading.distanceMm, 2)} mm  (ΔX ${PartDraftFields.fixed(reading.dxMm, 1)}  '
        + 'ΔY ${PartDraftFields.fixed(reading.dyMm, 1)}  ΔZ ${PartDraftFields.fixed(reading.dzMm, 1)})');
    }
    return parts.join("  •  ");
  }

  /** The line the HUD shows. */
  public function readout():String {
    final live = guide;
    if (live != null) {
      final value = typed == "" ? PartDraftFields.fixed(live.offsetMm, 2) + " mm" : typed;
      return (live.reference.target == Face ? "Plane guide " : "Guide ") + value
        + (live.axisLabel == "" ? "" : ' (${live.axisLabel})');
    }
    final reading = measurement();
    return reading == null ? "" : format(reading);
  }

  /** What a press and release in one place picks. */
  public function pick(reference:TapeReference):Void {
    guide = null;
    typed = "";
    message = "";
    if (first == null || second != null) {
      first = reference;
      second = null;
    } else {
      second = reference;
    }
    visualRevision++;
  }

  // --- Guides ----------------------------------------------------------------------------------

  /** Starts a guide parallel to a straight edge, or over a flat face. */
  public function beginGuide(reference:TapeReference):Bool {
    final along = reference.direction;
    message = "";
    if (along == null || (reference.target != Edge && reference.target != Face)) return false;
    var direction = along;
    var axis = along;
    if (reference.target == Face) {
      direction = longestEdge(reference.faceIndex) ?? anyPerpendicular(along);
    } else {
      final normal = geometry.face(reference.faceIndex)?.plane?.normal;
      axis = normal == null || Math.abs(normal.dot(along)) > 1e-6
        ? anyPerpendicular(along) : normal.cross(along).normalized();
    }
    first = null;
    second = null;
    typed = "";
    guide = GuideDrag(reference, direction, axis, part.revision);
    guiding = true;
    visualRevision++;
    return true;
  }

  function longestEdge(faceIndex:Int):Null<Vec3> {
    var best = 0.0;
    var found:Null<Vec3> = null;
    for (edge in geometry.edgesNear(faceIndex)) {
      final span = edge.end.sub(edge.start);
      if (!edge.straight || span.length() <= best + 1e-9) continue;
      best = span.length();
      found = span.normalized();
    }
    return found;
  }

  static function anyPerpendicular(direction:Vec3):Vec3 {
    final away = Math.abs(direction.z) < 0.9 ? Vec3.unitZ() : Vec3.unitX();
    return away.cross(direction).normalized();
  }

  /** Holds an edge's guide to a world axis (0 = X, 1 = Y, 2 = Z). A face's guide always follows its normal. */
  public function lockAxis(index:Int):Bool {
    final live = guide;
    if (live == null || live.reference.target != Edge) return false;
    final along = live.direction;
    final wanted = SpatialInference3D.worldAxis(index);
    final across = wanted.sub(along.scale(wanted.dot(along)));
    if (across.length() < 1e-3) {
      message = "The guide runs along that axis";
      return false;
    }
    live.axis = across.normalized();
    live.axisLabel = ["X", "Y", "Z"][index];
    message = "";
    return setGuideOffset(live.offsetMm);
  }

  /** Follows a ray with the guide; hovered geometry and other guides stop it flush. */
  public function dragGuide(rayOrigin:Vec3, rayDir:Vec3, faceIndex:Int, tolMm:Float, gridStepMm:Float = 0.0):Bool {
    final live = guide;
    if (live == null || !guiding || typed != "") return false;
    final targets = geometry.snaps(faceIndex);
    for (target in guideInferenceTargets()) targets.push(target);
    final origin = live.reference.point;
    final drag = SpatialInference3D.projectDragAlongAxis(origin, live.axis, rayOrigin, rayDir,
      PartSnapGeometry.flush(targets, origin, live.axis), tolMm, gridStepMm);
    inference = ViewportInferenceOverlay.fromDrag(drag);
    live.offsetMm = drag.kind == FlushHeight ? drag.value : drag.value.roundTo(gridStepMm > 0.0 ? 6 : 1);
    visualRevision++;
    return true;
  }

  /** Sets the exact distance of the guide being dragged, or of the one just dropped. */
  public function setGuideOffset(offsetMm:Float):Bool {
    final live = guide;
    if (live == null || !Math.isFinite(offsetMm)) return false;
    live.offsetMm = offsetMm;
    if (live.guideId >= 0) place(live);
    visualRevision++;
    return true;
  }

  /** Takes a typed distance such as `15mm` or `15`. It goes the way of the drag; a minus sign turns it round. */
  public function typeGuideDistance(text:String):Bool {
    final live = guide;
    final command = DraftInput.parseVcb(text);
    final distance = command == null ? null
      : DraftInput.vcbMillimetres(command, part.current.partDocument?.part?.length_unit ?? "mm");
    if (live == null || distance == null) {
      message = "Type a distance, such as 15mm";
      return false;
    }
    message = "";
    return setGuideOffset(live.offsetMm < 0.0 ? -distance : distance);
  }

  function place(live:GuideDrag):ConstructionGuideLine {
    if (live.guideId < 0) live.guideId = nextGuide++;
    final made = ConstructionGuideLine(live.guideId, live.reference.point.add(live.axis.scale(live.offsetMm)),
      live.direction, live.offsetMm, Math.max(100.0, geometry.size() * 1.5));
    guides = guides.filter(item -> item.id != made.id).concat([made]);
    crossings = null;
    return made;
  }

  /** Drops the guide where it is, or gives it up. Returns the guide, or null when there is none. */
  public function finishGuide(keep:Bool = true):Null<ConstructionGuideLine> {
    final live = guide;
    guiding = false;
    inference = null;
    visualRevision++;
    if (live == null) return null;
    if (!keep || Math.abs(live.offsetMm) < MIN_OFFSET_MM) {
      guide = null;
      return null;
    }
    return place(live);
  }

  /** Whether the current or last guide was laid off a flat face and can become a datum plane. */
  public function canCommitDatumPlane():Bool {
    final live = guide;
    return live != null && live.reference.target == Face && live.revision == part.revision && available()
      && Math.abs(live.offsetMm) >= MIN_OFFSET_MM;
  }

  /** Writes the plane guide into the part as an offset `datumPlane`, in one undoable edit. The guide is used up. */
  public function commitGuideDatumPlane():Result<Bool, String> {
    final live = guide;
    if (live == null || !canCommitDatumPlane()) return Err("Drag a guide off a flat face first");
    final result = part.addFaceDatumPlane(live.reference.faceIndex, live.offsetMm.roundTo(6));
    if (result is Err(reason)) {
      message = reason;
      return result;
    }
    guides = guides.filter(item -> item.id != live.guideId);
    crossings = null;
    reset();
    return result;
  }

  public function clearGuides():Void {
    guides = [];
    crossings = null;
    guide = null;
    guiding = false;
    typed = "";
    visualRevision++;
  }

  /**
   * What other tools snap to: each guide as an edge, and where guides cross each other or the part's straight edges as
   * vertices. `unitsPerMm` converts to the caller's world units, such as 0.001 for metres.
   */
  public function guideInferenceTargets(unitsPerMm:Float = 1.0):Array<SnapFeature> {
    if (guides.length == 0) return [];
    final result:Array<SnapFeature> = [];
    for (point in intersections()) result.push(Vertex(point.scale(unitsPerMm)));
    for (line in guides) result.push(EdgeSegment(line.start.scale(unitsPerMm), line.end.scale(unitsPerMm)));
    return result;
  }

  /** The snap targets of the guides on `scene`'s part; empty when it has none. */
  public static function targetsOf(scene:CadPartSceneSurface, unitsPerMm:Float = 1.0):Array<SnapFeature>
    return existing(scene)?.guideInferenceTargets(unitsPerMm) ?? [];

  function intersections():Array<Vec3> {
    final known = crossings;
    if (known != null && crossingsRevision == part.revision) return known;
    final found:Array<Vec3> = [];
    function add(at:Null<Vec3>):Void {
      if (at != null && !found.exists(other -> other.distanceTo(at) < 1e-6)) found.push(at);
    }
    for (i in 0...guides.length) {
      for (j in 0...i) add(crossing(guides[i].start, guides[i].end, guides[j].start, guides[j].end));
      for (edge in geometry.edges()) {
        if (edge.straight) add(crossing(guides[i].start, guides[i].end, edge.start, edge.end));
      }
    }
    crossings = found;
    crossingsRevision = part.revision;
    return found;
  }

  /** Where two segments meet, or null when they are parallel or pass each other by. */
  static function crossing(a0:Vec3, a1:Vec3, b0:Vec3, b1:Vec3):Null<Vec3> {
    final a = a1.sub(a0);
    final b = b1.sub(b0);
    final lengthA = a.length();
    final lengthB = b.length();
    if (lengthA < 1e-9 || lengthB < 1e-9) return null;
    final u = a.scale(1.0 / lengthA);
    final v = b.scale(1.0 / lengthB);
    final cos = u.dot(v);
    if (Math.abs(cos) > PARALLEL_COS) return null;
    final between = a0.sub(b0);
    final denominator = 1.0 - cos * cos;
    final s = (cos * v.dot(between) - u.dot(between)) / denominator;
    final t = (v.dot(between) - cos * u.dot(between)) / denominator;
    if (s < -1e-6 || s > lengthA + 1e-6 || t < -1e-6 || t > lengthB + 1e-6) return null;
    final onA = a0.add(u.scale(s));
    final onB = b0.add(v.scale(t));
    return onA.distanceTo(onB) < 1e-5 ? onA.lerp(onB, 0.5) : null;
  }

  // --- Viewport input --------------------------------------------------------------------------

  static function toolRay(p:FacePointer):{origin:Vec3, dir:Vec3} {
    final ray = p.camera.screenRay(p.x, p.y, Math.max(1.0, p.width), Math.max(1.0, p.height));
    return {
      origin: Vec3(ray.originX, ray.originY, ray.originZ).scale(1000.0),
      dir: Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized()
    };
  }

  /** The pointer's reach in millimetres at the part's depth. */
  function reach(p:FacePointer, origin:Vec3, dir:Vec3):Float {
    final target = first?.point ?? guide?.reference?.point ?? geometry.edges()[0]?.start ?? Vec3.zero();
    final depth = Math.max(1.0, target.sub(origin).dot(dir));
    return REACH_PIXELS * p.camera.pixelSizeAt(depth, p.height);
  }

  function hover(p:FacePointer):Void {
    final ray = toolRay(p);
    final face = geometry.pick(p.camera, p.x, p.y, p.width, p.height);
    hovered = resolve(ray.origin, ray.dir, face, reach(p, ray.origin, ray.dir));
    visualRevision++;
  }

  public function pointerMove(p:FacePointer):Void {
    if (pressed && !guiding) {
      final dx = p.x - pressX;
      final dy = p.y - pressY;
      if (Math.sqrt(dx * dx + dy * dy) < DRAG_PIXELS) return;
      final start = hovered;
      pressed = false;
      if (start != null) _ = beginGuide(start);
    }
    if (!guiding) {
      hover(p);
      return;
    }
    final ray = toolRay(p);
    final face = p.ctrl ? -1 : geometry.pick(p.camera, p.x, p.y, p.width, p.height);
    // Control lets go of every snap.
    _ = dragGuide(ray.origin, ray.dir, face, p.ctrl ? 0.0 : reach(p, ray.origin, ray.dir), p.grid * 1000.0);
  }

  public function pointerDown(p:FacePointer):Void {
    hover(p);
    pressed = true;
    pressX = p.x;
    pressY = p.y;
    message = hovered == null ? "Point at a corner, edge, face or bore" : "";
  }

  public function pointerUp(keep:Bool = true):Void {
    final clicked = pressed;
    pressed = false;
    if (guiding) {
      if (typed != "" && keep) _ = typeGuideDistance(typed);
      typed = "";
      _ = finishGuide(keep);
      return;
    }
    final reference = hovered;
    if (clicked && keep && reference != null) pick(reference);
  }

  /** One step back: the typed number, the guide being dragged, the measurement, then the tool. */
  public function escape():Bool {
    if (!active) return false;
    message = "";
    visualRevision++;
    if (typed != "") {
      typed = "";
    } else if (guiding) {
      _ = finishGuide(false);
    } else if (guide != null) {
      guide = null;
    } else if (first != null) {
      first = null;
      second = null;
    } else {
      end();
    }
    return true;
  }

  /** A key while the tape is out; false for one it has no use for, so shortcuts still work. */
  public function key(key:UiKey, modifiers:UiModifier):Bool {
    if (modifiers.contains(UiModifier.Control) || modifiers.contains(UiModifier.Alt)
      || modifiers.contains(UiModifier.Super)) {
      return false;
    }
    if (key == UiKey.Escape) return escape();
    if (guide == null) return false;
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
    final next = DraftInput.vcbKey(typed, key, modifiers.contains(UiModifier.Shift));
    if (next == null || (typed == "" && !startsNumber(key))) return false;
    typed = next;
    visualRevision++;
    return true;
  }

  /** Whether `key` can begin a distance. A unit's letter cannot, so tool shortcuts still work after a guide. */
  static function startsNumber(key:UiKey):Bool {
    final code = key.rawValue;
    return (code >= UiKey.Value0.rawValue && code <= UiKey.Value9.rawValue)
      || (code >= UiKey.Kp0.rawValue && code <= UiKey.Kp9.rawValue)
      || key == UiKey.Minus || key == UiKey.KpSubtract || key == UiKey.Period || key == UiKey.KpDecimal;
  }

  /** Takes the typed distance, or with nothing typed writes the plane guide as a datum plane. */
  function enter():Bool {
    if (typed != "") {
      if (!typeGuideDistance(typed)) return true;
      typed = "";
      if (guiding) _ = finishGuide(true);
      return true;
    }
    if (guiding || !canCommitDatumPlane()) return false;
    _ = commitGuideDatumPlane();
    return true;
  }

  /** The guide being dragged as a segment, before it is dropped. */
  internal function draggedGuide():Null<{start:Vec3, end:Vec3, foot:Vec3, tip:Vec3}> {
    final live = guide;
    if (live == null) return null;
    final foot = live.reference.point;
    final tip = foot.add(live.axis.scale(live.offsetMm));
    final reachMm = Math.max(100.0, geometry.size() * 1.5);
    return {
      start: tip.sub(live.direction.scale(reachMm)),
      end: tip.add(live.direction.scale(reachMm)),
      foot: foot,
      tip: tip
    };
  }
}

/** Paints the guides and the caliper over the 3D view. */
class PartTapeOverlayLayer implements ViewportOverlayLayer {
  static inline final METRES_PER_MM:Float = 0.001;
  final surface = DrawingSurface();

  public function new(final scene:CadPartSceneSurface) {}

  public function key():String {
    final tool = PartTapeMeasureTool.existing(scene);
    return tool == null ? "tape:none" : 'tape:${tool.active}:${tool.visualRevision}';
  }

  static function dashed(path:PathBuilder, camera:PerspectiveCamera, a:Vec3, b:Vec3, width:Float,
      height:Float):Void {
    final clipped = camera.projectSegment({
      x0: a.x * METRES_PER_MM,
      y0: a.y * METRES_PER_MM,
      z0: a.z * METRES_PER_MM,
      x1: b.x * METRES_PER_MM,
      y1: b.y * METRES_PER_MM,
      z1: b.z * METRES_PER_MM
    }, width, height);
    if (clipped == null) return;
    final runs = ViewportInferenceOverlay.dashes(clipped[0].x, clipped[0].y, clipped[1].x, clipped[1].y);
    var i = 0;
    while (i + 3 < runs.length) {
      path.moveTo(runs[i], runs[i + 1]).lineTo(runs[i + 2], runs[i + 3]);
      i += 4;
    }
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final tool = PartTapeMeasureTool.existing(scene);
    if (tool == null || (!tool.active && tool.guides.length == 0)) return;
    surface.beginPaint();
    final lines = PathBuilder();
    for (line in tool.guides) dashed(lines, camera, line.start, line.end, width, height);
    final live = tool.draggedGuide();
    if (live != null) dashed(lines, camera, live.start, live.end, width, height);
    canvas.strokeTransient(lines.build(), ViewportInferenceOverlay.color(SpatialInference3D.COLOR_MAGENTA, 0.85), 1.4);
    if (!tool.active) return;
    final reading = tool.measurement();
    if (live != null) caliper(canvas, camera, live.foot, live.tip, width, height);
    else if (reading != null) caliper(canvas, camera, reading.from, reading.to, width, height);
    final hint = tool.inference;
    if (hint != null) {
      ViewportInferenceOverlay.paint(canvas, surface, fonts, camera, width, height,
        InferenceResult(hint.point.scale(METRES_PER_MM), hint.kind, hint.guideStart?.scale(METRES_PER_MM),
        hint.guideEnd?.scale(METRES_PER_MM), hint.label, hint.colorHex));
    }
    final text = tool.readout();
    var at:Null<Vec3> = null;
    if (live != null) at = live.foot.lerp(live.tip, 0.5);
    else if (reading != null) at = reading.from.lerp(reading.to, 0.5);
    if (text == "" || at == null) return;
    final shown = camera.project(at.x * METRES_PER_MM, at.y * METRES_PER_MM, at.z * METRES_PER_MM, width, height);
    if (shown == null) return;
    ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
      cx: shown.x,
      cy: shown.y + 24.0,
      viewportWidth: width,
      viewportHeight: height,
      text: text,
      bgColor: Color.rgba(0.06, 0.08, 0.12, 0.92),
      borderColor: ViewportInferenceOverlay.color(SpatialInference3D.COLOR_CYAN)
    });
  }

  static function caliper(canvas:Canvas, camera:PerspectiveCamera, from:Vec3, to:Vec3, width:Float,
      height:Float):Void {
    if (from.distanceTo(to) < 1e-6) return;
    final segment = camera.projectSegment({
      x0: from.x * METRES_PER_MM,
      y0: from.y * METRES_PER_MM,
      z0: from.z * METRES_PER_MM,
      x1: to.x * METRES_PER_MM,
      y1: to.y * METRES_PER_MM,
      z1: to.z * METRES_PER_MM
    }, width, height);
    if (segment == null) return;
    final path = PathBuilder().moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y).build();
    canvas.strokeTransient(path, Color.rgba(0.04, 0.06, 0.09, 0.55), 4.0);
    canvas.strokeTransient(path, ViewportInferenceOverlay.color(SpatialInference3D.COLOR_CYAN), 1.8);
  }
}

/** Routes viewport input to the open part's tape measure while it is out. */
class PartTapeMeasureInput implements ViewportInputHandler {
  public static inline final ID:String = "cadkit.tape-measure";
  var dragging:Bool = false;

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_SKETCH + 20;

  static function tool(host:ViewportInputHost):Null<PartTapeMeasureTool> {
    final scene = host.sceneSurface() as? CadPartSceneSurface;
    final found = scene == null ? null : PartTapeMeasureTool.existing(scene);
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
    active.pointerUp(event.kind == UiEventKind.PointerUp);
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
    tool(host)?.pointerUp(false);
    return true;
  }
}
