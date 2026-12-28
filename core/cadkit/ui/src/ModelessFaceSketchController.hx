package cadkit.ui;

import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.ui.DraftInput;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.HxonFaceSupport;
import cadkit.parametric.ParameterKind;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.FaceWorkplane;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchGeometry;
import cadkit.sketch.SketchRegion;
import cadkit.sketch.SketchRegionPiece;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.HudField;
import cadkit.sketch.edit.SelectTool;
import cadkit.sketch.edit.SketchDraftWriter;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchKeymap;
import cadkit.sketch.edit.SketchPointerEvent;
import cadkit.sketch.edit.SketchPreview;
import cadkit.sketch.edit.SketchSpace;
import cadkit.ui.HxonPartProject.CadPartSceneSurface;
import cadkit.ui.HxonPartSketchSync.RegionExtrude;
import cadkit.ui.SketchViewportInput.SketchViewportPoint;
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

/** The pointer over the 3D view, with what a modeless gesture needs to resolve it. */
struct FacePointer {
  public final camera:PerspectiveCamera;
  public final x:Float;
  public final y:Float;
  public final width:Float;
  public final height:Float;
  public final shift:Bool;
  public final ctrl:Bool;
  /** The viewport's grid step in metres, or 0 while grid snapping is off. */
  public final grid:Float;
}

/** A point outside the part that a drawing can line up with, in the part's own frame (mm). */
struct ExternalSnapPoint {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  /** What the cue calls it, such as `"motor centre"`. */
  public final label:String;
}

/** A flat face of the part's solid that can be drawn on: its persistent name, its plane and its boundary. */
class ModelessFace {
  /** Boundary edges as world polylines (metres). */
  public final outline:Array<Array<Vector>>;
  /** Snap targets on the boundary (world metres), for the first point. */
  public final snaps:Array<SnapFeature>;
  final triangles:Array<Array<Float>>;

  public function new(public final index:Int, public final support:HxonFaceSupport, public final space:SketchSpace,
      face:Shape, mesh:Mesh, metresPerUnit:Float) {
    outline = [];
    snaps = [];
    for (i in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = face.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      final line = edge.curveKind() == CadKit.CurveKind.Line;
      final steps = line ? 1 : 48;
      final points = [for (j in 0...(steps + 1)) Vector.fromNative(edge.positionAt(j / steps)).scale(metresPerUnit)];
      outline.push(points);
      final a = ModelessFaceSketchController.vec(points[0]);
      final b = ModelessFaceSketchController.vec(points[steps]);
      snaps.push(Vertex(a));
      snaps.push(Vertex(b));
      if (line) {
        snaps.push(EdgeMidpoint(a.lerp(b, 0.5), a, b));
        snaps.push(EdgeSegment(a, b));
      } else if (edge.curveKind() == CadKit.CurveKind.Circle) {
        final axis = edge.edgeAxis();
        snaps.push(ArcCenter(ModelessFaceSketchController.vec(Vector.fromNative(axis.get_origin())
          .scale(metresPerUnit)),
          ModelessFaceSketchController.vec(space.worldNormal()), axis.get_radius() * metresPerUnit));
      }
    }
    triangles = [];
    for (range in mesh.faceRanges) {
      if (range.faceIndex != index) continue;
      var at = range.firstIndex;
      while (at < range.endIndex()) {
        final corners:Array<Float> = [];
        for (k in 0...3) {
          final offset = mesh.indices.getInt32((at + k) * 4) * 24;
          final local = support.plane.toLocal(Vector(mesh.vertices.getDouble(offset),
            mesh.vertices.getDouble(offset + 8), mesh.vertices.getDouble(offset + 16)));
          corners.push(local.x);
          corners.push(local.y);
        }
        triangles.push(corners);
        at += 3;
      }
    }
  }

  /** The face's persistent `ElementMap` name. */
  public var name:String {
    get return support.name;
  }

  static function doubleArea(t:Array<Float>):Float
    return (t[2] - t[0]) * (t[5] - t[1]) - (t[3] - t[1]) * (t[4] - t[0]);

  /** Whether the sketch point lies on the face's material rather than in a hole or past its edge. */
  public function contains(x:Float, y:Float):Bool {
    for (t in triangles) {
      final area = doubleArea(t);
      if (area == 0) continue;
      final u = ((x - t[0]) * (t[5] - t[1]) - (y - t[1]) * (t[4] - t[0])) / area;
      final v = ((t[2] - t[0]) * (y - t[1]) - (t[3] - t[1]) * (x - t[0])) / area;
      if (u >= -1e-9 && v >= -1e-9 && u + v <= 1 + 1e-9) return true;
    }
    return false;
  }

  /** A sketch point well inside the face: the middle of its largest triangle. */
  public function interior():Array<Float> {
    var best = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    for (t in triangles) {
      if (Math.abs(doubleArea(t)) > Math.abs(doubleArea(best))) best = t;
    }
    return [(best[0] + best[2] + best[4]) / 3, (best[1] + best[3] + best[5]) / 3];
  }
}

/** One closed area of the face as it is cut now, with its boundary as polylines for picking and highlighting. */
class FaceRegion {
  /** Outer boundary first, then the holes, as x, y pairs in sketch units. */
  public final loops:Array<Array<Float>>;

  public function new(public final region:SketchRegion) {
    loops = [for (loop in region.loops()) {
      final points:Array<Float> = [];
      for (piece in loop) sample(piece, points);
      points;
    }];
  }

  static function sample(piece:SketchRegionPiece, into:Array<Float>):Void {
    into.push(piece.startX);
    into.push(piece.startY);
    if (piece.kind == SketchRegionPiece.LINE) return;
    final circle = piece.kind == SketchRegionPiece.CIRCLE;
    final centre = circle ? [(piece.startX + piece.midX) / 2, (piece.startY + piece.midY) / 2] : arcCentre(piece);
    if (centre == null) return;
    final radius = Math.sqrt((piece.startX - centre[0]) * (piece.startX - centre[0])
      + (piece.startY - centre[1]) * (piece.startY - centre[1]));
    final from = Math.atan2(piece.startY - centre[1], piece.startX - centre[0]);
    var sweep = 2 * Math.PI;
    if (!circle) {
      sweep = Math.atan2(piece.endY - centre[1], piece.endX - centre[0]) - from;
      final ccw = turn(piece) > 0;
      if (ccw && sweep <= 0) sweep += 2 * Math.PI;
      if (!ccw && sweep >= 0) sweep -= 2 * Math.PI;
    }
    for (step in 1...48) {
      final angle = from + sweep * step / 48;
      into.push(centre[0] + radius * Math.cos(angle));
      into.push(centre[1] + radius * Math.sin(angle));
    }
  }

  /** Positive when the piece runs counterclockwise from its start through its middle to its end. */
  public static function turn(p:SketchRegionPiece):Float
    return (p.midX - p.startX) * (p.endY - p.startY) - (p.midY - p.startY) * (p.endX - p.startX);

  static function arcCentre(p:SketchRegionPiece):Null<Array<Float>> {
    final bx = p.midX - p.startX;
    final by = p.midY - p.startY;
    final cx = p.endX - p.startX;
    final cy = p.endY - p.startY;
    final d = 2 * (bx * cy - by * cx);
    if (Math.abs(d) < 1e-15) return null;
    final b = bx * bx + by * by;
    final c = cx * cx + cy * cy;
    return [p.startX + (cy * b - by * c) / d, p.startY + (bx * c - cx * b) / d];
  }

  public function contains(x:Float, y:Float):Bool {
    var inside = false;
    for (points in loops) {
      final count = (points.length / 2).toInt();
      for (i in 0...count) {
        final j = (i + 1) % count;
        final yi = points[2 * i + 1];
        final yj = points[2 * j + 1];
        if ((yi > y) != (yj > y)
          && x < points[2 * i] + (points[2 * j] - points[2 * i]) * (y - yi) / (yj - yi)) {
          inside = !inside;
        }
      }
    }
    return inside;
  }
}

/** Press-drag of one region along the face normal. */
private class RegionPull {
  public var depthMm:Float = 0.0;
  public var moved:Bool = false;

  public function new(public final region:Int, public final origin:Vec3, public final axis:Vec3,
      public final pressX:Float, public final pressY:Float, public final metresPerPixel:Float) {}
}

/**
 * Rewrites a face draft so that its only profile is one region. Strokes that bound the region whole stay as they were
 * drawn; where a stroke or a face edge is only partly used, a new curve runs over that part, held on what it follows.
 * Every other stroke stays as construction geometry, and face edges nothing refers to are dropped.
 */
private class FaceRegionProfile {
  final writer:SketchDraftWriter;
  final entities:Array<SketchEntity>;
  final ends:Array<{id:String, x:Float, y:Float}> = [];
  final tolerance:Float;

  function new(final draft:ConstrainedSketch, final solved:SolvedSketch, final boundary:Array<String>) {
    writer = SketchDraftWriter(draft);
    entities = draft.entities();
    var extent = 1.0;
    for (entity in entities) {
      final ids = switch entity.kind {
        case "line": [entity.first, entity.second];
        case "arc": [entity.second, entity.third];
        default: [];
      };
      for (id in ids) {
        if (id == null) continue;
        final at = solved.viewPoint(id);
        ends.push({id: id, x: at[0], y: at[1]});
        extent = Math.max(extent, Math.max(Math.abs(at[0]), Math.abs(at[1])));
      }
    }
    tolerance = 1e-6 * extent;
  }

  public static function write(draft:ConstrainedSketch, solved:SolvedSketch, region:SketchRegion,
      boundary:Array<String>):Void {
    final profile = FaceRegionProfile(draft, solved, boundary);
    final kept = Map<String, Bool>();
    for (loop in region.loops()) profile.trace(loop, kept);
    for (entity in profile.entities) {
      if (!boundary.contains(entity.id) && !kept.exists(entity.id) && !entity.construction)
        draft.replaceEntity(entity.asConstruction(true));
    }
    for (id in boundary) profile.dropUnused(id);
  }

  function trace(loop:Array<SketchRegionPiece>, kept:Map<String, Bool>):Void {
    for (i in 0...loop.length) {
      final piece = loop[i];
      final entity = entities.find(e -> e.id == piece.entityId) ?? throw Exception("The region lost one of its curves");
      final projected = boundary.contains(entity.id);
      if (piece.kind == SketchRegionPiece.CIRCLE) {
        if (!projected) {
          kept.set(entity.id, true);
          continue;
        }
        final circle = writer.circle(entity.first, solved.radius(entity.id));
        writer.add(SketchConstraint.pointOn(writer.fresh("pointOn"), entity.id + ".r", circle));
        continue;
      }
      if (piece.kind != SketchRegionPiece.LINE && piece.kind != SketchRegionPiece.ARC)
        throw Exception("Only lines, circles and arcs can bound a pulled region");
      final before = loop[(i + loop.length - 1) % loop.length].entityId;
      final after = loop[(i + 1) % loop.length].entityId;
      final start = joint(piece.startX, piece.startY, entity.id, before);
      final end = joint(piece.endX, piece.endY, entity.id, after);
      if (!projected && whole(entity, piece)) {
        kept.set(entity.id, true);
      } else if (piece.kind == SketchRegionPiece.LINE) {
        _ = writer.line(start, end);
      } else {
        _ = writer.arc(entity.first, start, end, FaceRegion.turn(piece) < 0);
      }
    }
  }

  /** The curve end at a corner of the region, or a new point held where the two curves cross. */
  function joint(x:Float, y:Float, first:String, second:String):String {
    final known = ends.find(p -> near(p.x, p.y, x, y));
    if (known != null) return known.id;
    final id = writer.point(x, y);
    writer.add(SketchConstraint.pointOn(writer.fresh("pointOn"), id, first));
    if (second != first) writer.add(SketchConstraint.pointOn(writer.fresh("pointOn"), id, second));
    ends.push({id: id, x: x, y: y});
    return id;
  }

  function near(x0:Float, y0:Float, x1:Float, y1:Float):Bool
    return Math.abs(x0 - x1) <= tolerance && Math.abs(y0 - y1) <= tolerance;

  /**
   * Whether the stroke is the whole piece, drawn from either end.
   */
  function whole(entity:SketchEntity, piece:SketchRegionPiece):Bool {
    final line = entity.kind == "line";
    final from = line ? entity.first : entity.second;
    final to = line ? entity.second : entity.third;
    if (from == null || to == null) return false;
    final a = solved.viewPoint(from);
    final b = solved.viewPoint(to);
    return (near(a[0], a[1], piece.startX, piece.startY) && near(b[0], b[1], piece.endX, piece.endY))
      || (near(b[0], b[1], piece.startX, piece.startY) && near(a[0], a[1], piece.endX, piece.endY));
  }

  function dropUnused(id:String):Void {
    final owned = (ref:Null<String>) -> ref != null && (ref == id || ref.startsWith(id + "."));
    final hidden:Array<String> = [];
    for (c in draft.viewConstraints()) {
      if (!owned(c.first) && !owned(c.second) && !owned(c.third)) continue;
      if (!c.id.startsWith("ext.")) return;
      hidden.push(c.id);
    }
    for (e in draft.viewEntities()) {
      if (e.id != id && e.pointIds().exists(point -> owned(point))) return;
    }
    for (constraint in hidden) draft.removeConstraint(constraint);
    draft.removeEntity(id);
    for (point in draft.points()) {
      if (owned(point.id)) draft.removePoint(point.id);
    }
  }
}

/**
 * Drawing on any flat face without leaving the CAD workbench. The pointer picks the face, the first click binds a
 * transient sketch draft to it with the face's boundary projected in, and every stroke cuts the face into regions that
 * can be pulled into a pad or a pocket. The part document changes only when a region is pulled, in one undoable edit.
 *
 * It adds no sketcher of its own: the strokes are the sketch editor's tools on the same draft the Sketch workbench
 * edits, which is why `promoteToFullSketch` can hand it over as it is.
 */
class ModelessFaceSketchController implements std.Observable implements std.Disposable {
  /** The scene slot of the open part's controller. */
  public static final KEY = ExtensionKey<ModelessFaceSketchController>("cadkit.modeless-face-sketch",
    raw -> raw as? ModelessFaceSketchController);

  /** The quick tools: name, label and key. Each is the sketch tool of the same name. */
  public static function tools():Array<{name:String, label:String, key:UiKey}> return [
    {name: "line", label: "Line", key: UiKey.L},
    {name: "rectangle", label: "Rectangle", key: UiKey.R},
    {name: "circle", label: "Circle", key: UiKey.C},
    {name: "arc", label: "Arc", key: UiKey.A},
    {name: "offset", label: "Offset", key: UiKey.O}
  ];

  /** The shortest pull that makes a feature; anything less is a click. */
  public static inline final MIN_DEPTH_MM:Float = 0.1;
  static inline final PREVIEW_INTERVAL_SECONDS:Float = 0.03;
  static inline final DRAG_PIXELS:Float = 3.0;
  /** How closely the view may run along the pull axis before screen motion, not the ray, sets the depth. */
  static inline final END_ON_COS:Float = 0.97;

  /** The active quick tool, or null while regions are picked instead. */
  public private(set) var tool:Null<String> = null;
  /** The face under the pointer, then the one being drawn on. */
  public private(set) var face:Null<ModelessFace> = null;
  /** `Shift` holds the hovered face's plane, also past its edges. */
  public private(set) var workplaneLocked:Bool = false;
  public private(set) var regions:Array<FaceRegion> = [];
  public private(set) var hoveredRegion:Int = -1;
  public private(set) var inference:Null<InferenceResult> = null;
  /** The number typed for the gesture in progress. */
  public private(set) var typed:String = "";
  /** Why the last action was refused; empty when it was not. */
  public private(set) var message:String = "";
  /** Points of whatever surrounds the part. The pointer snaps to where they project onto the face. */
  @:unobservable public var externalSnapPoints:ReadonlyArray<ExternalSnapPoint> = [];

  var sketch:Null<HxonSketchDraft> = null;
  @:unobservable var boundary:Array<String> = [];
  @:unobservable var measured:Null<ConstrainedSketch> = null;
  @:unobservable var undone:Int = 0;
  @:unobservable var pull:Null<RegionPull> = null;
  @:unobservable var lastPreviewAt:Float = 0.0;
  @:unobservable var bodyRevision:Int = -1;
  @:unobservable var mesh:Null<Mesh> = null;
  @:unobservable var picker:Null<ProjectionFaces> = null;
  @:unobservable var curvesFor:Null<ConstrainedSketch> = null;
  @:unobservable var curveLines:Array<Array<Float>> = [];

  public function new(final part:HxonPartProject) {}

  /** The controller of the scene's open part, made when first needed; null for a scene that shows no part. */
  @:borrowed public static function of(scene:CadPartSceneSurface):Null<ModelessFaceSketchController> {
    final part = scene.activePart();
    if (part == null) return null;
    final existing = scene.extensions.get(KEY);
    if (existing != null && existing.part == part) return existing;
    scene.extensions.set(KEY, ModelessFaceSketchController(part));
    return scene.extensions.get(KEY);
  }

  public static function vec(v:Vector):Vec3 return Vec3(v.x, v.y, v.z);

  /** Whether the part can be drawn on now. */
  public function available():Bool
    return !part.editingFeature && !part.rolledBack && !part.sheetFlatView && part.hasSolid;

  /** Whether the viewport's input belongs to modeless drawing. */
  public var engaged:Bool {
    get return pull != null || (!part.editingFeature && !part.rolledBack && (tool != null || live(sketch)));
  }

  /** Whether a face is bound and can be cut, pulled or promoted. */
  public var drawing:Bool {
    get return live(sketch);
  }

  function live(draft:Null<HxonSketchDraft>):Bool
    return draft != null && draft.draft.active && draft.view.revision == part.revision;

  /** Drops a draft whose part has changed underneath it (a pull was applied, or the document undone). */
  function dropStale():Void {
    if (sketch != null && !live(sketch)) end();
  }

  /** Whether strokes were drawn on the bound face. */
  public function hasStrokes():Bool {
    final editor = sketch?.draft?.editor;
    if (editor == null) return false;
    return editor.peek().viewEntities().exists(e -> !boundary.contains(e.id));
  }

  // --- Tools ---------------------------------------------------------------------------------

  /** Starts a quick tool; the face stays bound when there is one. */
  public function begin(name:String):Bool {
    dropStale();
    if (!available() || !tools().exists(t -> t.name == name)) return false;
    typed = "";
    message = "";
    tool = name;
    armTool();
    return true;
  }

  function armTool():Void {
    final editor = sketch?.draft?.editor;
    if (editor == null) return;
    final name = tool;
    editor.setTool((name == null ? null : SketchKeymap.toolFor("tool:" + name, true)) ?? SelectTool());
    inference = null;
  }

  /** Leaves modeless drawing; strokes that were not pulled are dropped. */
  public function end():Void {
    sketch?.draft?.close();
    forget();
  }

  function forget():Void {
    sketch = null;
    tool = null;
    face = null;
    workplaneLocked = false;
    regions = [];
    hoveredRegion = -1;
    inference = null;
    typed = "";
    boundary = [];
    measured = null;
    undone = 0;
    pull = null;
    curvesFor = null;
    curveLines = [];
  }

  public function dispose():Void {
    end();
    mesh = null;
    picker = null;
  }

  /** One step back: the typed number, the gesture, the tool, then the drawing. False when there was nothing to leave. */
  public function escape():Bool {
    message = "";
    if (pull != null) {
      finishPull(false);
      return true;
    }
    if (typed != "") {
      typed = "";
      sketch?.draft?.editor?.hud?.reset();
      return true;
    }
    final editor = sketch?.draft?.editor;
    if (editor != null && editor.tool().cancel(editor)) {
      editor.hud.reset();
      inference = null;
      return true;
    }
    if (tool == null && sketch == null) return false;
    if (tool == null || !hasStrokes()) {
      end();
    } else {
      tool = null;
      armTool();
    }
    return true;
  }

  public function undo():Bool {
    final editor = sketch?.draft?.editor;
    if (editor == null) return false;
    editor.tool().cancel(editor);
    editor.hud.reset();
    typed = "";
    if (!hasStrokes() || !editor.undo()) return false;
    undone++;
    strokesChanged();
    return true;
  }

  public function redo():Bool {
    final editor = sketch?.draft?.editor;
    if (editor == null || undone == 0 || !editor.redo()) return false;
    undone--;
    strokesChanged();
    return true;
  }

  // --- Faces ---------------------------------------------------------------------------------

  /** Pick on the solid's own mesh, so that indices are those of the part's faces. */
  function bodyPicker():Null<ProjectionFaces> {
    final doc = part.current.partDocument;
    if (doc == null || !part.hasSolid) return null;
    if (bodyRevision != part.revision || picker == null) {
      final body = doc.result().tessellateRelative(0.001);
      mesh = body;
      picker = ProjectionFaces(body, doc.document.metresPerUnit, _ -> []);
      bodyRevision = part.revision;
    }
    return picker;
  }

  /** The flat face `index` of the part's solid as a workplane, or null when it cannot carry a sketch. */
  public function faceAt(index:Int):Null<ModelessFace> {
    final doc = part.current.partDocument;
    if (index < 0 || doc == null || bodyPicker() == null) return null;
    final body = mesh;
    final shape = doc.result();
    if (body == null || index >= shape.subshapeCount(CadKit.ShapeKind.Face)) return null;
    final picked = shape.subshape(CadKit.ShapeKind.Face, index);
    defer picked.close();
    if (picked.surfaceKind() != CadKit.SurfaceKind.Plane) return null;
    try {
      final support = HxonFaceSupport(doc, index, FaceWorkplane.xForNormal);
      final unit = doc.part.length_unit;
      final space = SketchSpace(cadkit.parametric.HxonSketch.worldPlaneMm(support.plane, unit), unit);
      return ModelessFace(index, support, space, picked, body, doc.document.metresPerUnit);
    } catch (problem:Exception) {
      message = problem.message;
      return null;
    }
  }

  function hoverFace(p:FacePointer):Void {
    if (p.shift && face != null) {
      workplaneLocked = true;
    } else {
      workplaneLocked = false;
      final hit = bodyPicker()?.pick(p.x, p.y, v -> p.camera.project(v.x, v.y, v.z, p.width, p.height)) ?? -1;
      if (hit < 0) face = null;
      else if (face?.index != hit) face = faceAt(hit);
    }
    final target = face;
    inference = target == null ? null : resolve(p, target)?.cue;
  }

  /** Binds a fresh draft to `target` and projects its boundary loops in as reference geometry. */
  public function bindFace(target:ModelessFace):Bool {
    dropStale();
    if (sketch != null || !available()) return false;
    try {
      final next = HxonPartSketchSync.draftOnFace(part, target.index);
      final refusal = HxonPartSketchSync.projectSupport(next, target.index, target.interior());
      // A face bounded by free-form curves can still be drawn on; only closed strokes make regions there.
      message = refusal ?? "";
      boundary = [for (entity in next.draft.editor.peek().viewEntities()) entity.id];
      sketch = next;
      face = target;
    } catch (problem:Exception) {
      message = problem.message;
      return false;
    }
    armTool();
    strokesChanged();
    return true;
  }

  // --- Pointer -------------------------------------------------------------------------------

  /**
   * Sketch coordinates for the pointer after 3D inference, or null when the view misses the plane. `exact` is set for a
   * point projected onto the face, which the sketch editor does not know of and must not move to its grid.
   */
  function resolve(p:FacePointer,
      on:ModelessFace):Null<{at:SketchViewportPoint, cue:InferenceResult, exact:Bool}> {
    final raw = SketchViewportInput.toSketch(on.space, p.camera, p.x, p.y, p.width, p.height);
    if (raw == null) return null;
    final ray = p.camera.screenRay(p.x, p.y, Math.max(1.0, p.width), Math.max(1.0, p.height));
    final cue = infer(on, Vec3(ray.originX, ray.originY, ray.originZ),
      Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized(),
      cadkit.sketch.edit.SketchInference.REACH_PIXELS * raw.pixel / on.space.unitsPerMetre(), p.ctrl);
    final local = on.space.toLocal(Vector(cue.point.x, cue.point.y, cue.point.z));
    return {at: SketchViewportPoint(local.x, local.y, raw.pixel), cue: cue, exact: cue.kind == FlushHeight};
  }

  /**
   * The 3D cue for a ray at the face. Exact points win, then projected external points, then the face's own U and V
   * through the last point, then parallels, perpendiculars and edges; whatever the engine finds off the plane is held on it instead.
   */
  function infer(on:ModelessFace, origin:Vec3, dir:Vec3, reach:Float, free:Bool):InferenceResult {
    final at = vec(on.space.toWorld(0, 0));
    final normal = vec(on.space.worldNormal());
    final lock = InferenceLock.OnPlane(at, normal);
    if (free) return SpatialInference3D.resolvePoint(origin, dir, null, lock, [], reach);
    final snaps = sketch == null ? on.snaps.copy() : strokeSnaps(on);
    for (target in PartTapeMeasureTool.targetsOf(part.scene, spatialkit.LengthUnit.METRES_PER_MM)) snaps.push(target);
    final external = externalSnap(at, normal, origin, dir, reach);
    if (sketch == null && workplaneLocked) {
      final held = SpatialInference3D.resolvePoint(origin, dir, null, lock, snaps, reach);
      return held.kind == OnFace ? external ?? held : held;
    }
    final anchor = gestureAnchor(on);
    snaps.push(FacePlane(at, normal, on.name));
    final found = SpatialInference3D.resolvePoint(origin, dir, anchor, None, snaps, reach);
    final onPlane = Math.abs(found.point.sub(at).dot(normal)) <= reach * 1e-3;
    if (onPlane && (found.kind == Vertex || found.kind == Midpoint || found.kind == ArcCenter)) return found;
    if (external != null) return external;
    if (anchor != null) {
      for (axis in [
        {dir: vec(on.space.toWorld(1, 0)).sub(at), tag: "red"},
        {dir: vec(on.space.toWorld(0, 1)).sub(at), tag: "green"}
      ]) {
        final along = SpatialInference3D.resolvePoint(origin, dir, anchor, LocalAxis(anchor, axis.dir, axis.tag), [],
          reach);
        if (SpatialInference3D.distanceToRay(along.point, origin, dir) <= reach) return along;
      }
    }
    if (onPlane && found.kind != Free) return found;
    snaps.pop();
    return SpatialInference3D.resolvePoint(origin, dir, anchor, lock, snaps, reach);
  }

  /** The external point whose projection onto the face passes nearest to the ray, within `reach` (metres). */
  function externalSnap(at:Vec3, normal:Vec3, origin:Vec3, dir:Vec3, reach:Float):Null<InferenceResult> {
    var best:Null<InferenceResult> = null;
    var nearest = reach;
    for (target in externalSnapPoints) {
      final point = Vec3(target.x, target.y, target.z).scale(spatialkit.LengthUnit.METRES_PER_MM);
      final projected = point.sub(normal.scale(point.sub(at).dot(normal)));
      final gap = SpatialInference3D.distanceToRay(projected, origin, dir);
      if (gap > nearest || (best != null && gap > nearest - 1e-9)) continue;
      nearest = gap;
      best = InferenceResult(projected, FlushHeight, projected, point, target.label,
        SpatialInference3D.COLOR_AMBER_FLUSH);
    }
    return best;
  }

  /** Where the gesture in progress is measured from: a line's start, a circle's centre. A rectangle follows no axis. */
  function gestureAnchor(on:ModelessFace):Null<Vec3> {
    if (tool == "rectangle") return null;
    final lines = sketch?.draft?.editor?.preview()?.lines;
    return lines == null || lines.length < 4 ? null : vec(on.space.toWorld(lines[0], lines[1]));
  }

  function strokeSnaps(on:ModelessFace):Array<SnapFeature> {
    final editor = sketch?.draft?.editor;
    final solved = editor?.solution();
    final result:Array<SnapFeature> = [];
    if (editor == null || solved == null) return result;
    final at = (id:String) -> {
      final p = solved.viewPoint(id);
      vec(on.space.toWorld(p[0], p[1]));
    };
    final normal = vec(on.space.worldNormal());
    for (entity in editor.peek().viewEntities()) {
      final second = entity.second;
      final third = entity.third;
      if (entity.kind == "line" && second != null) {
        final a = at(entity.first);
        final b = at(second);
        result.push(Vertex(a));
        result.push(Vertex(b));
        result.push(EdgeMidpoint(a.lerp(b, 0.5), a, b));
        result.push(EdgeSegment(a, b));
      } else if (entity.kind == "circle") {
        result.push(ArcCenter(at(entity.first), normal, solved.radius(entity.id) / on.space.unitsPerMetre()));
      } else if (entity.kind == "arc" && second != null && third != null) {
        final centre = at(entity.first);
        result.push(Vertex(at(second)));
        result.push(Vertex(at(third)));
        result.push(ArcCenter(centre, normal, centre.distanceTo(at(second))));
      }
    }
    return result;
  }

  public function pointerMove(p:FacePointer):Bool {
    if (pull != null) {
      dragPull(p);
      return true;
    }
    dropStale();
    final editor = sketch?.draft?.editor;
    final on = face;
    if (editor == null || on == null) {
      if (tool == null) return false;
      hoverFace(p);
      return true;
    }
    final hit = resolve(p, on);
    if (hit == null) return tool != null;
    hoverRegionAt(hit.at.x, hit.at.y);
    if (tool == null) {
      inference = null;
      return hoveredRegion >= 0;
    }
    editor.gridStep = p.grid * on.space.unitsPerMetre();
    editor.pointerMove(SketchPointerEvent(hit.at.x, hit.at.y, hit.at.pixel, false, p.ctrl || hit.exact));
    inference = hit.cue;
    return true;
  }

  /** A press: a stroke's next point while a tool is active, else the start of a pull. False leaves it to the viewport. */
  public function pointerDown(p:FacePointer, clicks:Int = 1):Bool {
    dropStale();
    message = "";
    if (tool == null) return beginPullAt(p);
    if (sketch == null) {
      hoverFace(p);
      final target = face;
      if (target == null) {
        message = "Point at a flat face to draw on it";
        return true;
      }
      if (!bindFace(target)) return true;
    }
    final editor = sketch?.draft?.editor;
    final on = face;
    if (editor == null || on == null) return true;
    final hit = resolve(p, on);
    if (hit == null) return true;
    editor.gridStep = p.grid * on.space.unitsPerMetre();
    editor.pointerDown(SketchPointerEvent(hit.at.x, hit.at.y, hit.at.pixel, false, p.ctrl || hit.exact, clicks));
    inference = hit.cue;
    typed = "";
    toolSpoke(editor);
    strokesChanged();
    return true;
  }

  public function pointerUp(p:FacePointer, keep:Bool = true):Void {
    if (pull != null) {
      if (keep) dragPull(p);
      finishPull(keep);
      return;
    }
    final editor = sketch?.draft?.editor;
    final on = face;
    if (editor == null || on == null || tool == null) return;
    if (!keep) {
      editor.tool().cancel(editor);
      return;
    }
    final hit = resolve(p, on);
    if (hit != null)
      editor.pointerUp(SketchPointerEvent(hit.at.x, hit.at.y, hit.at.pixel, false, p.ctrl || hit.exact));
    strokesChanged();
  }

  function toolSpoke(editor:SketchEditor):Void {
    final active = editor.tool();
    if (active is cadkit.sketch.edit.SketchOperationTool) {
      final result = active.lastResult;
      if (result != null && !result.ok) message = result.message;
    }
  }

  // --- Typed values --------------------------------------------------------------------------

  /** The fields the gesture is measured by, showing what is being typed. */
  public function hudFields():Array<HudField> {
    final active = pull;
    if (active == null) return sketch?.draft?.editor?.hud?.fields() ?? [];
    final field = HudField("depth", active.depthMm < 0 ? "Pocket" : "Pad", ParameterKind.Length,
      Math.abs(active.depthMm), false);
    field.typed = typed;
    return [field];
  }

  public function hudFocus():Int return pull != null ? 0 : sketch?.draft?.editor?.hud?.focus() ?? 0;

  /** A key while drawing; false for one modeless drawing has no use for, so shortcuts still work. */
  public function key(key:UiKey, modifiers:UiModifier):Bool {
    final name = SketchViewportInput.keyName(key, modifiers);
    if (name == "Escape") return escape();
    final editor = sketch?.draft?.editor;
    if (editor != null) {
      // Taken even with nothing left to undo: the document's own undo would drop the drawing.
      switch name {
        case "ctrl+z":
          _ = undo();
          return true;
        case "ctrl+y" | "ctrl+shift+z":
          _ = redo();
          return true;
        default:
      }
    }
    if (modifiers.contains(UiModifier.Control) || modifiers.contains(UiModifier.Alt)
      || modifiers.contains(UiModifier.Super)) {
      return false;
    }
    if (typed != "" && (name == "Enter" || name == "Tab")) return enterTyped(name == "Tab");
    if (hudFields().length > 0) {
      final next = DraftInput.vcbKey(typed, key, modifiers.contains(UiModifier.Shift));
      if (next != null && (typed != "" || next != "")) {
        typed = next;
        if (pull == null) editor?.hud?.type(next);
        return true;
      }
    }
    if (editor == null || tool == null || name == null) return false;
    // The letters of the quick tools stay theirs; a tool's own keys (Enter ends a chain, F flips, M switches) reach it.
    if (tools().exists(t -> t.key == key) || !editor.tool().key(editor, name)) return false;
    strokesChanged();
    return true;
  }

  /** Takes the typed value: `next` locks it and moves on to the following field, otherwise it finishes the gesture. */
  function enterTyped(next:Bool):Bool {
    final command = DraftInput.parseVcb(typed);
    final active = pull;
    if (active != null) {
      final depth = command == null ? null : DraftInput.vcbMillimetres(command, lengthUnit());
      if (depth == null) {
        message = "Type a depth, such as 12 or 0.5in";
        return true;
      }
      active.depthMm = active.depthMm < 0 ? -depth : depth;
      active.moved = true;
      finishPull(true);
      return true;
    }
    final editor = sketch?.draft?.editor;
    final on = face;
    if (editor == null || on == null) return false;
    final fields = editor.hud.fields();
    if (fields.length == 0) return false;
    var value:Null<Float> = null;
    if (command != null) {
      if (fields[editor.hud.focus()].kind == ParameterKind.Angle) {
        value = switch command {
          case VcbValue(amount, null): amount;
          default: null;
        };
      } else {
        final mm = DraftInput.vcbMillimetres(command, lengthUnit());
        value = mm == null ? null : mm / on.space.millimetresPerUnit;
      }
    }
    if (value == null) {
      message = 'Type one number for ${fields[editor.hud.focus()].label.toLowerCase()}';
      return true;
    }
    editor.hud.type('${value.roundTo(6)}');
    final result = next ? editor.hud.tab() : editor.hud.enter();
    message = result.ok ? "" : result.message;
    typed = "";
    strokesChanged();
    return true;
  }

  function lengthUnit():String return part.current.partDocument?.part?.length_unit ?? "mm";

  // --- Regions -------------------------------------------------------------------------------

  /** Cuts the face again after an edit. */
  function strokesChanged():Void {
    final editor = sketch?.draft?.editor;
    final on = face;
    if (editor == null || on == null) return;
    final now = editor.peek();
    if (measured == now) return;
    measured = now;
    regions = [];
    hoveredRegion = -1;
    final solved = editor.solution();
    if (solved == null || editor.diagnostic()?.converged != true) return;
    // Projected edges are reference geometry in the sketch, and only here do they enclose anything.
    final cut = editor.sketch();
    for (entity in cut.entities()) {
      if (boundary.contains(entity.id)) cut.replaceEntity(entity.asConstruction(false));
    }
    final native = SketchGeometry.build(cut, solved);
    defer native.close();
    // A hole in the face is enclosed too, but there is nothing there to pull until a stroke bounds it.
    regions = [for (region in native.regions())
      if (region.pieces.exists(piece -> !boundary.contains(piece.entityId))
      || on.contains(region.insideX, region.insideY)) FaceRegion(region)];
  }

  function hoverRegionAt(x:Float, y:Float):Void {
    hoveredRegion = regions.findIndex(region -> region.contains(x, y));
  }

  /** The strokes and projected edges as polylines within `deflection`, for the overlay. */
  public function curves(deflection:Float):Array<{points:Array<Float>, projected:Bool}> {
    final editor = sketch?.draft?.editor;
    final solved = editor?.solution();
    if (editor == null || solved == null) return [];
    final now = editor.peek();
    if (curvesFor != now) {
      final native = SketchGeometry.build(now, solved);
      defer native.close();
      curveLines = native.polylines(deflection);
      curvesFor = now;
    }
    final entities = now.viewEntities();
    return [for (i in 0...entities.length)
      {points: curveLines[i], projected: entities[i].construction}];
  }

  public function preview():Null<SketchPreview> return tool == null ? null : sketch?.draft?.editor?.preview();

  // --- Pull and handoff ----------------------------------------------------------------------

  function regionExtrude(index:Int, operation:String):Result<RegionExtrude, String> {
    dropStale();
    final pending = sketch;
    final solved = pending?.draft?.editor?.solution();
    if (pending == null || solved == null || index < 0 || index >= regions.length)
      return Err("Point at a closed region of the face");
    if (part.editingFeature || part.rolledBack) return Err("Finish the current edit before pulling");
    final region = regions[index].region;
    final edges = boundary;
    undone = 0;
    return HxonPartSketchSync.regionExtrude(part, pending, operation,
      draft -> FaceRegionProfile.write(draft, solved, region, edges));
  }

  /** Opens a live pad or pocket of the region, with the usual depth handle. Cancelling it returns to the drawing. */
  public function beginRegionPull(regionIndex:Int, operation:String = "pad"):Bool {
    return switch regionExtrude(regionIndex, operation) {
      case Ok(extrude):
        HxonPartSketchSync.beginRegionDraft(part, extrude);
        inference = null;
        true;
      case Err(reason):
        message = reason;
        false;
    };
  }

  /**
   * Pads (`signedDepthMm` positive) or pockets (negative) the region as one undoable edit: a sketch attached to the
   * face and the extrusion that uses it. A refusal keeps the drawing.
   */
  public function commitRegionExtrude(regionIndex:Int, signedDepthMm:Float):Result<Bool, String> {
    final result = extrudeRegion(regionIndex, signedDepthMm);
    switch result {
      case Ok(_): end();
      case Err(reason): message = reason;
    }
    return result;
  }

  function extrudeRegion(regionIndex:Int, signedDepthMm:Float):Result<Bool, String> {
    if (!Math.isFinite(signedDepthMm) || Math.abs(signedDepthMm) < MIN_DEPTH_MM)
      return Err('Pull at least $MIN_DEPTH_MM mm');
    final extrude = try regionExtrude(regionIndex, signedDepthMm > 0 ? "pad" : "pocket");
    return HxonPartSketchSync.commitRegionExtrude(part, extrude, Math.abs(signedDepthMm));
  }

  function beginPullAt(p:FacePointer):Bool {
    final on = face;
    if (sketch == null || on == null) return false;
    final at = SketchViewportInput.toSketch(on.space, p.camera, p.x, p.y, p.width, p.height);
    if (at == null) return false;
    hoverRegionAt(at.x, at.y);
    if (hoveredRegion < 0) return false;
    typed = "";
    pull = RegionPull(hoveredRegion, vec(on.space.toWorld(at.x, at.y)), vec(on.space.worldNormal()), p.x, p.y,
      at.pixel / on.space.unitsPerMetre());
    return true;
  }

  function dragPull(p:FacePointer):Void {
    final active = pull;
    if (active == null) return;
    final dx = p.x - active.pressX;
    final dy = p.y - active.pressY;
    if (!active.moved && Math.sqrt(dx * dx + dy * dy) < DRAG_PIXELS) return;
    active.moved = true;
    final ray = p.camera.screenRay(p.x, p.y, Math.max(1.0, p.width), Math.max(1.0, p.height));
    final dir = Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized();
    var metres = 0.0;
    if (Math.abs(dir.dot(active.axis)) > END_ON_COS) {
      // Looking straight at the face the ray says nothing about depth: up the screen pulls, down pushes.
      metres = -dy * active.metresPerPixel;
      if (p.grid > 0) metres = Math.fround(metres / p.grid) * p.grid;
      inference = null;
    } else {
      final drag = SpatialInference3D.projectDragAlongAxis(active.origin, active.axis,
        Vec3(ray.originX, ray.originY, ray.originZ), dir, [], 0.0, p.grid);
      metres = drag.value;
      inference = InferenceResult(drag.point, InferenceKind.LocalAxis, active.origin, drag.point, "",
        SpatialInference3D.COLOR_BLUE_Z);
    }
    active.depthMm = (metres * spatialkit.LengthUnit.MM_PER_METRE).roundTo(1);
    final now = haxeon.platform.app.PlatformClock.now();
    if (now - lastPreviewAt < PREVIEW_INTERVAL_SECONDS) return;
    lastPreviewAt = now;
    previewPull(active);
  }

  function previewPull(active:RegionPull):Void {
    if (Math.abs(active.depthMm) < MIN_DEPTH_MM) return;
    final operation = active.depthMm > 0 ? "pad" : "pocket";
    final open = part.lengthDraft;
    if (open != null && open.kind != operation) part.cancelFeature();
    if (part.lengthDraft == null && !beginRegionPull(active.region, operation)) return;
    _ = part.previewLength('${Math.abs(active.depthMm)} mm', false, true);
  }

  /** Ends the drag: a real pull is published, a click opens the region with a depth handle instead. */
  function finishPull(keep:Bool):Void {
    final active = pull;
    pull = null;
    typed = "";
    inference = null;
    if (active == null) return;
    if (part.featureDraft != null) part.cancelFeature();
    if (!keep) return;
    if (!active.moved) _ = beginRegionPull(active.region);
    else if (Math.abs(active.depthMm) >= MIN_DEPTH_MM) _ = commitRegionExtrude(active.region, active.depthMm);
  }

  /** Whether there is a face to open in the sketcher. */
  public function canPromote():Bool return !part.editingFeature && (drawing || (tool != null && face != null));

  /** Continues the drawing in the Sketch workbench, strokes, constraints and undo history included. */
  public function promoteToFullSketch():Bool {
    dropStale();
    final target = face;
    if (!canPromote() || target == null || (sketch == null && !bindFace(target))) return false;
    final pending = sketch;
    if (pending == null) return false;
    pending.draft.editor.setTool(SelectTool());
    forget();
    message = "";
    return HxonPartSketchSync.openFaceDraft(part, pending);
  }
}

/** Routes viewport input to the open part's `ModelessFaceSketchController` while it is drawing. */
class ModelessFaceSketchInput implements ViewportInputHandler {
  public static inline final ID:String = "cadkit.modeless-face-sketch";
  var lastPressTime:Float = -1.0;
  var lastPressX:Float = 0.0;
  var lastPressY:Float = 0.0;
  var dragging:Bool = false;

  public function new() {}

  public function id():String return ID;

  /** Before the sketch handler, which also answers for a part's shown but unedited sketch. */
  public function priority():Int return ViewportInputHandlers.PRIORITY_SKETCH + 10;

  static function controller(host:ViewportInputHost):Null<ModelessFaceSketchController> {
    final scene = host.sceneSurface() as? CadPartSceneSurface;
    final found = scene?.extensions?.get(ModelessFaceSketchController.KEY);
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

  public function isActive(host:ViewportInputHost):Bool return controller(host) != null;

  public function blocksContextMenu(host:ViewportInputHost):Bool return isActive(host);

  public function blocksParameterDrag(host:ViewportInputHost):Bool return isActive(host);

  public function isDragging(_host:ViewportInputHost):Bool return dragging;

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = controller(host);
    if (active == null || event.button != 0 || !host.editingEnabled()) return false;
    final now = std.time.Clock.unixTime();
    final again = now - lastPressTime <= ViewportInputHandlers.DOUBLE_CLICK_SECONDS
      && Math.abs(event.localX - lastPressX) <= ViewportInputHandlers.DOUBLE_CLICK_PIXELS
      && Math.abs(event.localY - lastPressY) <= ViewportInputHandlers.DOUBLE_CLICK_PIXELS;
    lastPressTime = again ? -1.0 : now;
    lastPressX = event.localX;
    lastPressY = event.localY;
    host.updatePointerLocal(event.localX, event.localY);
    if (!active.pointerDown(pointer(host, event), again ? 2 : 1)) return false;
    dragging = true;
    host.capturePointer(ID, event);
    consume(host, event);
    return true;
  }

  public function onPointerMove(host:ViewportInputHost, event:UiEvent):Bool {
    final active = controller(host);
    if (active == null) return false;
    host.updatePointerLocal(event.localX, event.localY);
    final used = active.pointerMove(pointer(host, event));
    host.markInteractionDirty();
    host.requestFrame();
    return used;
  }

  public function onPointerUp(host:ViewportInputHost, event:UiEvent):Bool {
    dragging = false;
    final active = controller(host);
    if (active == null) return false;
    active.pointerUp(pointer(host, event), event.kind == UiEventKind.PointerUp);
    host.markInteractionDirty();
    return true;
  }

  /** The face or region under the pointer is highlighted by the overlay, so the viewport's own hover stays out of it. */
  public function onHover(host:ViewportInputHost, _localX:Float, _localY:Float, inside:Bool):Bool
    return inside && controller(host)?.tool != null;

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = controller(host);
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
    final active = controller(host);
    if (active == null) return false;
    _ = active.escape();
    host.markInteractionDirty();
    return true;
  }
}
