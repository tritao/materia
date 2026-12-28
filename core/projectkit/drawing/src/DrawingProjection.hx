package projectkit.drawing;

import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.ThreadRenderData;
import materia.project.ThreadRenderData.ThreadRenderDataValues;
import materia.project.ThreadSpecData.ThreadProfile;
import projectkit.drawing.DrawingAnnotationGenerator.DrawingViewAnnotations;
import projectkit.drawing.HoleCalloutExtractor.DrawingFeatureMetadata;

/** Orthographic view inputs use the part's model units; direction points toward the viewer. */
typedef DrawingViewSpec = {
  var id:String;
  var direction:Array<Float>;
  var up:Array<Float>;
  @:optional var showHiddenLines:Bool;
  @:optional var section:DrawingSectionSpec;
}

/** A section keeps the selected half-space of the source part and hatches the cut face. */
struct DrawingSectionSpec {
  public final origin:Array<Float>;
  public final normal:Array<Float>;
  public final keepPositive:Bool;
  public final hatchAngleDeg:Float = 45.0;
  public final hatchSpacingMm:Float = 3.0;
}

/** Projected 2D anchor point (model mm, +Y up) for one assembly component occurrence. */
struct DrawingComponentAnchor {
  public final componentId:String;
  public final x:Float;
  public final y:Float;
}

/** Projected drawing primitives are in millimetres, with +Y upward. */
typedef DrawingLine = {
  var x1:Float;
  var y1:Float;
  var x2:Float;
  var y2:Float;
  var style:String;
  @:optional var faceName:String;
}

/** Projected circular arc or full circle in millimetres, +Y upward, angles CCW in degrees from +X. */
typedef DrawingArc = {
  var cx:Float;
  var cy:Float;
  var radius:Float;
  var startDeg:Float;
  var sweepDeg:Float;
  var style:String;
  @:optional var faceName:String;
}

/** Exact 3D circular B-Rep curve in the part's model units, linked to `SceneArtifactPart.edgeIds`. */
typedef DrawingAnalyticalCircle = {
  var edgeId:Int;
  var cx:Float;
  var cy:Float;
  var cz:Float;
  var nx:Float;
  var ny:Float;
  var nz:Float;
  var radius:Float;
  var full:Bool;
  @:optional var sx:Float;
  @:optional var sy:Float;
  @:optional var sz:Float;
  @:optional var mx:Float;
  @:optional var my:Float;
  @:optional var mz:Float;
  @:optional var ex:Float;
  @:optional var ey:Float;
  @:optional var ez:Float;
}

struct DrawingCallout {
  public final x:Float;
  public final y:Float;
  public final leaderX:Float;
  public final leaderY:Float;
  public final text:String;
  public final faceName:String;
}

struct DrawingBounds {
  public final minX:Float;
  public final minY:Float;
  public final maxX:Float;
  public final maxY:Float;
}

typedef ProjectedDrawingView = {
  var partId:String;
  var viewId:String;
  var lengthUnit:String;
  var lines:Array<DrawingLine>;
  @:optional var arcs:Array<DrawingArc>;
  var callouts:Array<DrawingCallout>;
  var bounds:DrawingBounds;
  @:optional var annotations:DrawingViewAnnotations;
  @:optional var componentAnchors:Array<DrawingComponentAnchor>;
}

private typedef Point3 = {
  var x:Float;
  var y:Float;
  var z:Float;
}
private typedef Point2 = {
  var x:Float;
  var y:Float;
  var depth:Float;
}
private typedef Segment3 = {
  var a:Point3;
  var b:Point3;
}
private typedef HatchFrame = {
  var axisX:Float;
  var axisY:Float;
  var normalX:Float;
  var normalY:Float;
}

private class ProjectedTriangle {
  public final x0:Float;
  public final y0:Float;
  public final d0:Float;
  public final x1:Float;
  public final y1:Float;
  public final d1:Float;
  public final x2:Float;
  public final y2:Float;
  public final d2:Float;
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final centreX:Float;
  public final centreY:Float;

  public function new(a:Point2, b:Point2, c:Point2) {
    x0 = a.x;
    y0 = a.y;
    d0 = a.depth;
    x1 = b.x;
    y1 = b.y;
    d1 = b.depth;
    x2 = c.x;
    y2 = c.y;
    d2 = c.depth;
    minX = Math.min(x0, Math.min(x1, x2));
    maxX = Math.max(x0, Math.max(x1, x2));
    minY = Math.min(y0, Math.min(y1, y2));
    maxY = Math.max(y0, Math.max(y1, y2));
    centreX = (x0 + x1 + x2) / 3;
    centreY = (y0 + y1 + y2) / 3;
  }

  public function depthAt(x:Float, y:Float):Null<Float> {
    final denominator = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2);
    if (Math.abs(denominator) < 1e-14) return null;
    final a = ((y1 - y2) * (x - x2) + (x2 - x1) * (y - y2)) / denominator;
    final b = ((y2 - y0) * (x - x2) + (x0 - x2) * (y - y2)) / denominator;
    final c = 1 - a - b;
    if (a < -1e-8 || b < -1e-8 || c < -1e-8) return null;
    return a * d0 + b * d1 + c * d2;
  }
}

private class DrawingOcclusionNode {
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final triangles:Null<Array<ProjectedTriangle>>;
  public final left:Null<DrawingOcclusionNode>;
  public final right:Null<DrawingOcclusionNode>;

  public function new(values:Array<ProjectedTriangle>) {
    var loX = Math.POSITIVE_INFINITY;
    var hiX = Math.NEGATIVE_INFINITY;
    var loY = Math.POSITIVE_INFINITY;
    var hiY = Math.NEGATIVE_INFINITY;
    for (triangle in values) {
      loX = Math.min(loX, triangle.minX);
      hiX = Math.max(hiX, triangle.maxX);
      loY = Math.min(loY, triangle.minY);
      hiY = Math.max(hiY, triangle.maxY);
    }
    minX = loX;
    maxX = hiX;
    minY = loY;
    maxY = hiY;
    if (values.length <= 8) {
      triangles = values;
      left = null;
      right = null;
    } else {
      triangles = null;
      final splitX = hiX - loX >= hiY - loY;
      values.sort((a, b) -> {
        final first = splitX ? a.centreX : a.centreY, second = splitX ? b.centreX : b.centreY;
        return if (first < second) -1 else if (first > second) 1 else 0;
      });
      final middle = (values.length / 2).toInt();
      left = DrawingOcclusionNode(values.slice(0, middle));
      right = DrawingOcclusionNode(values.slice(middle));
    }
  }

  public function collectCandidates(minX:Float,
      maxX:Float, minY:Float, maxY:Float, output:Array<ProjectedTriangle>):Void {
    if (maxX < this.minX || minX > this.maxX || maxY < this.minY || minY > this.maxY) return;
    final leaf = triangles;
    if (leaf != null) {
      for (triangle in leaf) {
        if (!(maxX < triangle.minX
          || minX > triangle.maxX || maxY < triangle.minY || minY > triangle.maxY)) {
          output.push(triangle);
        }
      }
      return;
    }
    final first = left;
    final second = right;
    first?.collectCandidates(minX, maxX, minY, maxY, output);
    second?.collectCandidates(minX, maxX, minY, maxY, output);
  }
}

/** Optional view selection, section plane, and hidden-line flags for `DrawingProjection.standardViewSpecs`. */
typedef StandardViewOptions = {
  ?includeFront:Bool,
  ?includeTop:Bool,
  ?includeRight:Bool,
  ?includeIso:Bool,
  ?includeSection:Bool,
  ?sectionAxis:Int,
  ?showHiddenLines:Bool
}

/** Builds vector orthographic views from the portable CAD mesh and its named thread packets. */
class DrawingProjection {
  static inline final MAX_EDGE_SEGMENTS:Int = 2000000;
  static inline final THREAD_CIRCLE_SEGMENTS:Int = 64;
  static inline final SECTION_HATCH_SPACING_MM:Float = 3.0;
  static inline final MAX_SECTION_HATCH_LINES:Int = 20000;

  /**
   * Builds standard mechanical engineering drawing view specs (Front, Top, Right, Isometric,
   * and an optional center-plane Section A-A along X=0, Y=1, or Z=2).
   */
  public static function standardViewSpecs(?center:Array<Float>,
      ?options:StandardViewOptions):Array<DrawingViewSpec> {
    final includeFront = options?.includeFront ?? true;
    final includeTop = options?.includeTop ?? true;
    final includeRight = options?.includeRight ?? true;
    final includeIso = options?.includeIso ?? true;
    final includeSection = options?.includeSection ?? false;
    final sectionAxis = options?.sectionAxis ?? 1;
    final showHiddenLines = options?.showHiddenLines ?? true;
    final specs:Array<DrawingViewSpec> = [];
    if (includeFront) {
      specs.push({
        id: "Front",
        direction: [0.0, -1.0, 0.0],
        up: [0.0, 0.0, 1.0],
        showHiddenLines: showHiddenLines
      });
    }
    if (includeTop) {
      specs.push({
        id: "Top",
        direction: [0.0, 0.0, 1.0],
        up: [0.0, 1.0, 0.0],
        showHiddenLines: showHiddenLines
      });
    }
    if (includeRight) {
      specs.push({
        id: "Right",
        direction: [1.0, 0.0, 0.0],
        up: [0.0, 0.0, 1.0],
        showHiddenLines: showHiddenLines
      });
    }
    if (includeIso) {
      final inv3 = 1.0 / Math.sqrt(3.0);
      final inv6 = 1.0 / Math.sqrt(6.0);
      specs.push({
        id: "Isometric",
        direction: [inv3, -inv3, inv3],
        up: [-inv6, inv6, 2.0 * inv6],
        showHiddenLines: false
      });
    }
    if (includeSection) {
      final axis = if (sectionAxis < 0) 0 else if (sectionAxis > 2) 2 else sectionAxis;
      final normal = if (axis == 0) [1.0, 0.0, 0.0] else if (axis == 1) [0.0, -1.0, 0.0] else [0.0, 0.0, 1.0];
      specs.push(sectionViewSpec("Section A-A", center ?? [0.0, 0.0, 0.0], normal));
    }
    return specs;
  }

  /**
   * A section view of the plane through `origin` (model units), seen along `toViewer`, which may point any way; the
   * half behind the plane stays. Model +Z is up on paper, or +Y when looking straight along Z.
   */
  public static function sectionViewSpec(id:String, origin:Array<Float>, toViewer:Array<Float>):DrawingViewSpec {
    // An authored normal such as [0.7071, 0, 0.7071] is only nearly unit, so it is normalized here.
    final direction = normalized(point(toViewer, 'Drawing view "$id" section normal'),
      'Drawing view "$id" section normal');
    final reference:Point3 = Math.abs(direction.z) < 1.0 - 1e-9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 0.0, y: 1.0, z: 0.0};
    final up = normalized(add(reference, scale(direction, -dot(reference, direction))), 'Drawing view "$id" up');
    final normal = [direction.x, direction.y, direction.z];
    return {
      id: id,
      direction: normal,
      up: [up.x, up.y, up.z],
      showHiddenLines: false,
      section: DrawingSectionSpec(origin, normal, false)
    };
  }

  /** Project a single 3D model-space point `(wx, wy, wz)` into view millimetres (+Y up). */
  public static function projectWorldPoint(view:DrawingViewSpec, metresPerUnit:Float,
      wx:Float, wy:Float, wz:Float):{
        x:Float,
        y:Float
      } {
    final direction = unit(view.direction, 'Drawing view "${view.id}" direction');
    final up = unit(view.up, 'Drawing view "${view.id}" up');
    final right = unitPoint(cross(up, direction), 'Drawing view "${view.id}" horizontal axis');
    final unitScale = metresPerUnit * 1000.0;
    final p:Point3 = {x: wx, y: wy, z: wz};
    return {
      x: dot(p, right) * unitScale,
      y: dot(p, up) * unitScale
    };
  }

  public static function project(part:SceneArtifactPart,
      metresPerUnit:Float, view:DrawingViewSpec,
      ?analyticalCircles:Array<DrawingAnalyticalCircle>,
      ?features:DrawingFeatureMetadata):ProjectedDrawingView {
    if (part == null || view == null
      || part.id == null || part.id == "") {
      throw "Drawing projection needs a named CAD part and view";
    }
    if (!Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0) {
      throw 'Drawing part "${part.id}" needs a positive finite unit scale';
    }
    if (view.id == null || view.id == "") throw "Drawing view needs an ID";
    final direction = unit(view.direction, 'Drawing view "${view.id}" direction');
    final up = unit(view.up, 'Drawing view "${view.id}" up');
    if (Math.abs(dot(direction, up)) > 1e-6) throw 'Drawing view "${view.id}" axes must be perpendicular';
    final right = unitPoint(cross(up, direction), 'Drawing view "${view.id}" horizontal axis');
    var section:Null<{origin:Point3, normal:Point3, sign:Float}> = null;
    final sectionSpec = view.section;
    if (sectionSpec != null) {
      section = {
        origin: point(sectionSpec.origin, 'Drawing view "${view.id}" section origin'),
        normal: unit(sectionSpec.normal, 'Drawing view "${view.id}" section normal'),
        sign: sectionSpec.keepPositive ? 1.0 : -1.0
      };
    }
    if (part.vertices == null || part.indices == null || part.vertexCount <= 0 || part.indexCount <= 0
      || part.vertices.length != part.vertexCount * 24 || part.indices.length != part.indexCount * 4
      || part.indexCount % 3 != 0) {
      throw 'Drawing part "${part.id}" has invalid mesh streams';
    }
    final edges = part.edgeSegments;
    if (edges == null || edges.length == 0 || edges.length % 48 != 0 || edges.length / 48
      > MAX_EDGE_SEGMENTS) {
      throw 'Drawing part "${part.id}" needs tessellated CAD edges for projection';
    }
    final unitScale = metresPerUnit * 1000.0;
    final projectPoint = function(p:Point3):Point2 return {
      x: dot(p, right) * unitScale,
      y: dot(p, up) * unitScale,
      depth: dot(p, direction) * unitScale
    };
    final vertices:Array<Point3> = [];
    for (index in 0...part.vertexCount) {
      vertices.push({
        x: part.vertices.getDouble(index * 24),
        y: part.vertices.getDouble(index * 24 + 8),
        z: part.vertices.getDouble(index * 24 + 16)
      });
    }
    final occlusionTriangles:Array<ProjectedTriangle> = [];
    final sectionLines:Array<Segment3> = [];
    final sectionKeys = Map<String, Bool>();
    final sectionCoplanarTriangles:Array<Array<Point2>> = [];
    final sectionFaceEdges = Map<String, Segment3>();
    final sectionFaceEdgeCounts = Map<String, Int>();
    for (offset in 0...(part.indexCount / 3).toInt()) {
      final base = offset * 12;
      final ia = part.indices.getInt32(base);
      final ib = part.indices.getInt32(base + 4);
      final ic = part.indices.getInt32(base + 8);
      if (ia < 0 || ib < 0 || ic < 0 || ia >= vertices.length || ib >= vertices.length
        || ic >= vertices.length) {
        throw 'Drawing part "${part.id}" has a triangle index outside its vertex stream';
      }
      final a = vertices[ia];
      final b = vertices[ib];
      final c = vertices[ic];
      final sectionValue = section;
      if (sectionValue != null) {
        final onPlaneA = Math.abs(signedSection(a, sectionValue)) <= 1e-10;
        final onPlaneB = Math.abs(signedSection(b, sectionValue)) <= 1e-10;
        final onPlaneC = Math.abs(signedSection(c, sectionValue)) <= 1e-10;
        if (onPlaneA && onPlaneB && onPlaneC) {
          sectionCoplanarTriangles.push([projectPoint(a), projectPoint(b), projectPoint(c)]);
          for (edge in [{a: a, b: b}, {a: b, b: c}, {a: c, b: a}]) {
            final key = segmentKey(edge);
            sectionFaceEdges.set(key, edge);
            sectionFaceEdgeCounts.set(key, sectionFaceEdgeCounts.exists(key) ? sectionFaceEdgeCounts.get(key) + 1 : 1);
          }
        } else {
          final cut = triangleSection(a, b, c, sectionValue);
          if (cut != null) {
            final key = segmentKey(cut);
            if (!sectionKeys.exists(key)) {
              sectionKeys.set(key, true);
              sectionLines.push(cut);
            }
          }
        }
      }
      final sectionForClip = section;
      final polygon = sectionForClip == null ? [a, b, c] : clipTriangle(a, b, c, sectionForClip);
      if (polygon.length >= 3) {
        final first = projectPoint(polygon[0]);
        for (index in 1...polygon.length - 1) {
          final second = projectPoint(polygon[index]);
          final third = projectPoint(polygon[index + 1]);
          final area = (second.x - first.x) * (third.y - first.y) - (second.y - first.y) * (third.x - first.x);
          if (Math.abs(area) > 1e-12) occlusionTriangles.push(ProjectedTriangle(first, second, third));
        }
      }
    }
    for (key => count in sectionFaceEdgeCounts) {
      final edge = sectionFaceEdges.get(key);
      if (count % 2 == 1 && !sectionKeys.exists(key) && edge != null) {
        sectionKeys.set(key, true);
        sectionLines.push(edge);
      }
    }
    final occlusion = occlusionTriangles.length == 0 ? null : DrawingOcclusionNode(occlusionTriangles);
    final edgeLines:Array<DrawingLine> = [];
    final edgeCount = (edges.length / 48).toInt();
    final depthEpsilon = Math.max(1e-7, unitScale * 1e-8);

    // Pre-select exact B-Rep circular edges that are parallel to the view plane (end-on) and not split by a section.
    final handledAnalyticalEdgeIds = Map<Int, Bool>();
    final activeAnalyticalCircles:Array<DrawingAnalyticalCircle> = [];
    if (analyticalCircles != null && analyticalCircles.length > 0) {
      for (circle in analyticalCircles) {
        if (!Math.isFinite(circle.cx) || !Math.isFinite(circle.cy) || !Math.isFinite(circle.cz)
          || !Math.isFinite(circle.nx) || !Math.isFinite(circle.ny) || !Math.isFinite(circle.nz)
          || !Math.isFinite(circle.radius) || circle.radius <= 1e-6) {
          continue;
        }
        final nLen = Math.sqrt(circle.nx * circle.nx + circle.ny * circle.ny + circle.nz * circle.nz);
        if (!Math.isFinite(nLen) || nLen <= 1e-9) continue;
        final cNormal:Point3 = {x: circle.nx / nLen, y: circle.ny / nLen, z: circle.nz / nLen};
        if (Math.abs(dot(cNormal, direction)) < 0.9995) continue;
        final sectionForCircle = section;
        if (sectionForCircle != null) {
          final signedCenter = signedSection({x: circle.cx, y: circle.cy, z: circle.cz}, sectionForCircle);
          if (signedCenter + circle.radius < -1e-6) {
            if (circle.edgeId >= 0) handledAnalyticalEdgeIds.set(circle.edgeId, true);
            continue;
          }
          // Let section-intersected circles clip cleanly via tessellated segments.
          if (signedCenter - circle.radius <= 1e-6) continue;
        }
        if (circle.edgeId >= 0) handledAnalyticalEdgeIds.set(circle.edgeId, true);
        activeAnalyticalCircles.push(circle);
      }
    }

    final projectionCtx:ProjectionContext = {
      project: projectPoint,
      section: section,
      occlusion: occlusion,
      showHidden: view.showHiddenLines == true,
      epsilon: depthEpsilon,
      unitScale: unitScale
    };

    final edgeIds = part.edgeIds;
    final hasHandledAnalytical = handledAnalyticalEdgeIds.keys().hasNext();
    for (index in 0...edgeCount) {
      if (hasHandledAnalytical && edgeIds != null && (index + 1) * 4 <= edgeIds.length) {
        if (handledAnalyticalEdgeIds.exists(edgeIds.getInt32(index * 4))) continue;
      }
      final offset = index * 48;
      final a:Point3 = {x: edges.getDouble(offset), y: edges.getDouble(offset + 8), z: edges.getDouble(offset + 16)};
      final b:Point3 = {
        x: edges.getDouble(offset + 24),
        y: edges.getDouble(offset + 32),
        z: edges.getDouble(offset + 40)
      };
      final sectionForEdge = section;
      final clipped = sectionForEdge == null ? {
        a: a, b: b
      }
        : clipEdge(a, b, sectionForEdge);
      if (clipped == null) continue;
      appendClassifiedEdge(edgeLines, clipped, projectionCtx, "visible", null);
    }
    final lines:Array<DrawingLine> = [];
    final arcs:Array<DrawingArc> = [];
    if (section != null) {
      final hAngle = sectionSpec != null && Math.isFinite(sectionSpec.hatchAngleDeg)
        ? sectionSpec.hatchAngleDeg : 45.0;
      final hSpace = (sectionSpec != null && Math.isFinite(sectionSpec.hatchSpacingMm)
        && sectionSpec.hatchSpacingMm > 0.2) ? sectionSpec.hatchSpacingMm : SECTION_HATCH_SPACING_MM;
      appendSectionHatches(lines, sectionLines, sectionCoplanarTriangles, projectPoint, hAngle, hSpace);
    }
    for (cut in sectionLines) appendLine(lines, cut, projectPoint, "section", null, section);
    for (line in edgeLines) lines.push(line);
    if (activeAnalyticalCircles.length > 0) {
      final analyticalEps = Math.max(depthEpsilon, 1e-3);
      for (circle in activeAnalyticalCircles) {
        appendAnalyticalCircle(arcs, circle, projectPoint, occlusion, view.showHiddenLines == true, analyticalEps,
          unitScale);
      }
    }
    final callouts:Array<DrawingCallout> = [];
    final threads = part.threads;
    if (threads != null) {
      for (thread in threads) {
        ThreadRenderDataValues.validate(thread);
        appendThread(lines, arcs, callouts, thread, direction, projectionCtx);
      }
    }
    final consolidatedLines = consolidateCircularArcs(lines, arcs);
    final finalArcs = deduplicateArcs(arcs);
    if (consolidatedLines.length == 0 && finalArcs.length == 0) {
      throw 'Drawing view "${view.id}" projected no CAD edges or thread symbols from part "${part.id}"';
    }
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (line in consolidatedLines) {
      minX = Math.min(minX, Math.min(line.x1, line.x2));
      minY = Math.min(minY, Math.min(line.y1, line.y2));
      maxX = Math.max(maxX, Math.max(line.x1, line.x2));
      maxY = Math.max(maxY, Math.max(line.y1, line.y2));
    }
    for (arc in finalArcs) {
      final ab = arcBounds(arc);
      minX = Math.min(minX, ab.minX);
      minY = Math.min(minY, ab.minY);
      maxX = Math.max(maxX, ab.maxX);
      maxY = Math.max(maxY, ab.maxY);
    }
    final geomBounds = DrawingBounds(minX:, minY:, maxX:, maxY:);
    final viewAnnotations = DrawingAnnotationGenerator.generate(view.id, finalArcs, callouts, geomBounds, {
      dirX: direction.x,
      dirY: direction.y,
      dirZ: direction.z,
      rightX: right.x,
      rightY: right.y,
      rightZ: right.z,
      upX: up.x,
      upY: up.y,
      upZ: up.z,
      unitScale: unitScale
    }, features);
    final notes = groupCallouts(callouts);
    layoutCallouts(notes, maxX, minY, maxY);
    for (callout in notes) {
      minX = Math.min(minX, callout.x);
      minY = Math.min(minY, callout.y - 1.5);
      maxX = Math.max(maxX, callout.x + callout.text.codePointCount() * 1.35);
      maxY = Math.max(maxY, callout.y + 1.5);
    }
    return {
      partId: part.id,
      viewId: view.id,
      lengthUnit: "mm",
      lines: consolidatedLines,
      arcs: finalArcs,
      callouts: notes,
      bounds: DrawingBounds(minX:, minY:, maxX:, maxY:),
      annotations: viewAnnotations
    };
  }

  /** Compute exact axis-aligned model-space bounds of a `DrawingArc` or full circle. */
  internal static function arcBounds(arc:DrawingArc):DrawingBounds {
    final cx = arc.cx;
    final cy = arc.cy;
    final r = arc.radius;
    if (Math.abs(arc.sweepDeg) >= 359.999) {
      return DrawingBounds(minX: cx - r, minY: cy - r, maxX: cx + r, maxY: cy + r);
    }
    final a0 = arc.startDeg * Math.PI / 180.0;
    final a1 = (arc.startDeg + arc.sweepDeg) * Math.PI / 180.0;
    final x0 = cx + Math.cos(a0) * r;
    final y0 = cy + Math.sin(a0) * r;
    final x1 = cx + Math.cos(a1) * r;
    final y1 = cy + Math.sin(a1) * r;
    var minX = Math.min(x0, x1);
    var maxX = Math.max(x0, x1);
    var minY = Math.min(y0, y1);
    var maxY = Math.max(y0, y1);
    final lo = arc.sweepDeg >= 0.0 ? arc.startDeg : arc.startDeg + arc.sweepDeg;
    final hi = arc.sweepDeg >= 0.0 ? arc.startDeg + arc.sweepDeg : arc.startDeg;
    for (cardinal in [0.0, 90.0, 180.0, 270.0]) {
      var deg = cardinal;
      while (deg < lo) deg += 360.0;
      while (deg - 360.0 >= lo) deg -= 360.0;
      if (deg >= lo && deg <= hi) {
        final rad = cardinal * Math.PI / 180.0;
        final px = cx + Math.cos(rad) * r;
        final py = cy + Math.sin(rad) * r;
        minX = Math.min(minX, px);
        maxX = Math.max(maxX, px);
        minY = Math.min(minY, py);
        maxY = Math.max(maxY, py);
      }
    }
    return DrawingBounds(minX:, minY:, maxX:, maxY:);
  }

  /** Hatches the section's actual coplanar material mesh or its closed cut loops. */
  static function appendSectionHatches(output:Array<DrawingLine>,
      boundaries:Array<Segment3>,
      coplanarTriangles:Array<Array<Point2>>,
      project:(Point3) -> Point2,
      hatchAngleDeg:Float,
      hatchSpacingMm:Float):Void {
    if (boundaries.length == 0 && coplanarTriangles.length == 0) return;
    final rad = hatchAngleDeg * Math.PI / 180.0;
    final frame:HatchFrame = {
      axisX: Math.cos(rad),
      axisY: Math.sin(rad),
      normalX: -Math.sin(rad),
      normalY: Math.cos(rad)
    };
    final projectedBoundaries:Array<{a:Point2, b:Point2}> = [];
    var minimum = Math.POSITIVE_INFINITY;
    var maximum = Math.NEGATIVE_INFINITY;
    if (coplanarTriangles.length > 0) {
      for (triangle in coplanarTriangles) {
        for (point in triangle) {
          final offset = point.x * frame.normalX + point.y * frame.normalY;
          minimum = Math.min(minimum, offset);
          maximum = Math.max(maximum, offset);
        }
      }
    } else {
      for (boundary in boundaries) {
        final a = project(boundary.a);
        final b = project(boundary.b);
        final da = a.x * frame.normalX + a.y * frame.normalY;
        final db = b.x * frame.normalX + b.y * frame.normalY;
        projectedBoundaries.push({a: a, b: b});
        minimum = Math.min(minimum, Math.min(da, db));
        maximum = Math.max(maximum, Math.max(da, db));
      }
    }
    var spacing = Math.max(0.25, hatchSpacingMm);
    final span = maximum - minimum;
    if (span > 0.0 && Math.floor(span / spacing) + 1 > MAX_SECTION_HATCH_LINES) {
      spacing = span / (MAX_SECTION_HATCH_LINES - 2);
    }
    final first = Math.fceil(minimum / spacing) * spacing;
    final count = Math.floor((maximum - first) / spacing) + 1;
    for (lineIndex in 0...count) {
      final offset = first + lineIndex * spacing;
      final intervals:Array<{start:Float, end:Float}> = [];
      if (coplanarTriangles.length > 0) {
        for (triangle in coplanarTriangles) {
          appendHatchIntervals(intervals, lineHits(triangle, offset, frame), offset);
        }
      } else {
        var hits = boundaryHits(projectedBoundaries, offset, frame);
        if (hits.length % 2 != 0) hits = boundaryHits(projectedBoundaries, offset + 1e-5, frame);
        appendHatchIntervals(intervals, hits, offset);
      }
      intervals.sort((a, b) -> std.Comparison.compare(a.start, b.start));
      var start:Null<Float> = null;
      var end = 0.0;
      for (interval in intervals) {
        if (start == null) {
          start = interval.start;
          end = interval.end;
        } else if (interval.start <= end + 1e-7) {
          end = Math.max(end, interval.end);
        }
        else {
          appendHatch(output, start, end, offset, frame);
          start = interval.start;
          end = interval.end;
        }
      }
      final finalStart = start;
      if (finalStart != null) appendHatch(output, finalStart, end, offset, frame);
    }
  }

  static function boundaryHits(boundaries:Array<{a:Point2, b:Point2}>, offset:Float,
      frame:HatchFrame):Array<Float> {
    final intersections:Array<Float> = [];
    for (boundary in boundaries) {
      appendSegmentHit(intersections, boundary.a, boundary.b, offset, frame);
    }
    return parityHits(intersections);
  }

  static function lineHits(points:Array<Point2>, offset:Float, frame:HatchFrame):Array<Float> {
    final intersections:Array<Float> = [];
    for (index in 0...points.length) {
      appendSegmentHit(intersections, points[index], points[(index + 1) % points.length], offset, frame);
    }
    return parityHits(intersections);
  }

  static function appendSegmentHit(intersections:Array<Float>, a:Point2, b:Point2, offset:Float,
      frame:HatchFrame):Void {
    final aNormal = a.x * frame.normalX + a.y * frame.normalY;
    final bNormal = b.x * frame.normalX + b.y * frame.normalY;
    // Half-open crossing avoids counting a shared vertex twice.
    if ((aNormal <= offset && offset < bNormal) || (bNormal <= offset && offset < aNormal)) {
      final fraction = (offset - aNormal) / (bNormal - aNormal);
      final x = a.x + (b.x - a.x) * fraction;
      final y = a.y + (b.y - a.y) * fraction;
      intersections.push(x * frame.axisX + y * frame.axisY);
    }
  }

  static function parityHits(intersections:Array<Float>):Array<Float> {
    intersections.sort((a, b) -> std.Comparison.compare(a, b));
    final unique:Array<Float> = [];
    var groupStart = 0;
    while (groupStart < intersections.length) {
      var groupEnd = groupStart + 1;
      while (groupEnd < intersections.length
        && Math.abs(intersections[groupEnd] - intersections[groupStart]) <= 1e-7) {
        groupEnd++;
      }
      // Tangencies contribute two coincident hits and do not change parity.
      if ((groupEnd - groupStart) % 2 == 1) unique.push(intersections[groupStart]);
      groupStart = groupEnd;
    }
    return unique;
  }

  static function appendHatchIntervals(intervals:Array<{start:Float,
    end:Float}>, hits:Array<Float>, offset:Float):Void {
    if (hits.length % 2
      != 0) {
      throw 'Section boundary is open or ambiguous at hatch offset ${offset} mm (${hits.join(", ")})';
    }
    for (index in 0...(hits.length / 2).toInt()) {
      if (hits[index * 2 + 1] - hits[index * 2] > 1e-7) {
        intervals.push({
          start: hits[index * 2],
          end: hits[index * 2 + 1]
        });
      }
    }
  }

  static function appendHatch(output:Array<DrawingLine>, start:Float, end:Float, offset:Float,
      frame:HatchFrame):Void {
    output.push({
      x1: start * frame.axisX + offset * frame.normalX,
      y1: start * frame.axisY + offset * frame.normalY,
      x2: end * frame.axisX + offset * frame.normalX,
      y2: end * frame.axisY + offset * frame.normalY,
      style: "section-hatch"
    });
  }

  static function appendClassifiedEdge(output:Array<DrawingLine>,
      segment:Segment3,
      ctx:ProjectionContext,
      visibleStyle:String,
      faceName:Null<String>):Void {
    final occlusion = ctx.occlusion;
    final showHidden = ctx.showHidden;
    final epsilon = ctx.epsilon;
    final a = ctx.project(segment.a);
    final b = ctx.project(segment.b);
    final hidden:Array<{start:Float, end:Float}> = [];
    if (occlusion != null) {
      final candidates:Array<ProjectedTriangle> = [];
      occlusion.collectCandidates(Math.min(a.x, b.x),
        Math.max(a.x, b.x),
        Math.min(a.y, b.y),
        Math.max(a.y, b.y),
        candidates);
      for (triangle in candidates) {
        final overlap = segmentTriangleInterval(a, b, triangle);
        if (overlap == null) continue;
        final interval = overlap;
        final first = pointAlong(a, b, interval.start);
        final last = pointAlong(a, b, interval.end);
        final firstTriangleDepth = triangle.depthAt(first.x, first.y);
        final lastTriangleDepth = triangle.depthAt(last.x,
          last.y);
        if (firstTriangleDepth == null || lastTriangleDepth == null) continue;
        final firstDifference = firstTriangleDepth - first.depth - epsilon;
        final lastDifference = lastTriangleDepth - last.depth - epsilon;
        if (firstDifference > 0 && lastDifference > 0) hidden.push(interval);
        else if (firstDifference > 0) {
          final crossing = interval.start
            + (interval.end - interval.start) * firstDifference / (firstDifference - lastDifference);
          hidden.push({start: interval.start, end: crossing});
        } else if (lastDifference > 0) {
          final crossing = interval.start
            + (interval.end - interval.start) * firstDifference / (firstDifference - lastDifference);
          hidden.push({start: crossing, end: interval.end});
        }
      }
    }
    hidden.sort((left, right) -> std.Comparison.compare(left.start, right.start));
    var cursor = 0.0;
    var activeStart:Null<Float> = null;
    var activeEnd = 0.0;
    for (interval in hidden) {
      if (interval.end <= cursor + 1e-12) continue;
      if (activeStart == null) {
        activeStart = interval.start;
        activeEnd = interval.end;
      } else if (interval.start <= activeEnd + 1e-12) {
        activeEnd = Math.max(activeEnd, interval.end);
      }
      else {
        final spanStart:Float = activeStart;
        appendEdgeRange(output, a, b, cursor, spanStart, visibleStyle, faceName);
        if (showHidden) appendEdgeRange(output, a, b, spanStart, activeEnd, "hidden", faceName);
        cursor = activeEnd;
        activeStart = interval.start;
        activeEnd = interval.end;
      }
    }
    final finalActiveStart = activeStart;
    if (finalActiveStart != null) {
      appendEdgeRange(output, a, b, cursor, finalActiveStart, visibleStyle, faceName);
      if (showHidden) appendEdgeRange(output, a, b, finalActiveStart, activeEnd, "hidden", faceName);
      cursor = activeEnd;
    }
    appendEdgeRange(output, a, b, cursor, 1.0, visibleStyle, faceName);
  }

  static function segmentTriangleInterval(a:Point2,
      b:Point2, triangle:ProjectedTriangle):Null<{start:Float, end:Float}> {
    final area = (triangle.x1
      - triangle.x0) * (triangle.y2 - triangle.y0) - (triangle.y1 - triangle.y0) * (triangle.x2 - triangle.x0);
    if (Math.abs(area) < 1e-14) return null;
    var orientation = area > 0 ? 1.0 : -1.0, lower = 0.0, upper = 1.0;
    for (edge in [
      {x0: triangle.x0, y0: triangle.y0, x1: triangle.x1, y1: triangle.y1},
      {x0: triangle.x1, y0: triangle.y1, x1: triangle.x2, y1: triangle.y2},
      {x0: triangle.x2, y0: triangle.y2, x1: triangle.x0, y1: triangle.y0}
    ]) {
      final dx = edge.x1 - edge.x0, dy = edge.y1 - edge.y0;
      final first = orientation * (dx * (a.y - edge.y0) - dy * (a.x - edge.x0));
      final last = orientation * (dx * (b.y - edge.y0) - dy * (b.x - edge.x0));
      if (first < -1e-10 && last < -1e-10) return null;
      if (first < -1e-10) lower = Math.max(lower, first / (first - last));
      else if (last < -1e-10) upper = Math.min(upper, first / (first - last));
      if (lower > upper) return null;
    }
    return upper - lower <= 1e-12 ? null : {start: lower, end: upper};
  }

  static function pointAlong(a:Point2, b:Point2, amount:Float):Point2 return {
    x: a.x + (b.x - a.x) * amount,
    y: a.y + (b.y - a.y) * amount,
    depth: a.depth + (b.depth - a.depth) * amount
  };

  static function appendEdgeRange(output:Array<DrawingLine>,
      a:Point2,
      b:Point2,
      start:Float,
      end:Float,
      style:String,
      faceName:Null<String>):Void {
    if (end - start <= 1e-12) return;
    appendProjectedLine(output, pointAlong(a, b, start), pointAlong(a, b, end), style, faceName);
  }

  static function appendLine(output:Array<DrawingLine>,
      segment:Segment3,
      project:(Point3) -> Point2,
      style:String,
      faceName:Null<String>,
      section:Null<{origin:Point3, normal:Point3, sign:Float}>):Void {
    final clipped = section == null ? segment : clipEdge(segment.a, segment.b, section);
    if (clipped != null) appendProjectedLine(output, project(clipped.a), project(clipped.b), style, faceName);
  }

  static function appendThreadLine(output:Array<DrawingLine>,
      segment:Segment3,
      ctx:ProjectionContext,
      style:String,
      faceName:String):Void {
    final section = ctx.section;
    final clipped = section == null ? segment : clipEdge(segment.a, segment.b, section);
    if (clipped != null) {
      appendClassifiedEdge(output, clipped, ctx, style, faceName);
    }
  }

  static function appendProjectedLine(output:Array<DrawingLine>,
      a:Point2,
      b:Point2,
      style:String,
      faceName:Null<String>):Void {
    if (Math.abs(a.x - b.x) + Math.abs(a.y - b.y) < 1e-9) return;
    if (faceName != null) output.push({x1: a.x, y1: a.y, x2: b.x, y2: b.y, style: style, faceName: faceName});
    else output.push({x1: a.x, y1: a.y, x2: b.x, y2: b.y, style: style});
  }

  static function appendThread(lines:Array<DrawingLine>,
      arcs:Array<DrawingArc>,
      callouts:Array<DrawingCallout>,
      thread:ThreadRenderData,
      direction:Point3,
      ctx:ProjectionContext):Void {
    // Ball-race packets are semantic intervals, not screw-thread profiles.
    if (thread.spec.profile == ThreadProfile.Ball) return;
    final unitScale = ctx.unitScale;
    final project = ctx.project;
    final start = point(thread.origin, 'Thread "${thread.faceName}" origin');
    final axis = unit(thread.direction, 'Thread "${thread.faceName}" axis');
    final end = add(start, scale(axis, thread.length));
    final radial = unit(thread.xDirection, 'Thread "${thread.faceName}" radial axis');
    final transverse = unitPoint(cross(axis, radial), 'Thread "${thread.faceName}" transverse axis');
    final major = thread.spec.majorDiameter / 2.0 / unitScale;
    final minorDiameter = minorDiameterMm(thread);
    final minor = minorDiameter / 2.0 / unitScale;
    final axisView = Math.abs(dot(axis, direction));
    final majorStyle = thread.spec.internal ? "thread-minor" : "thread-major";
    final minorStyle = thread.spec.internal ? "thread-major" : "thread-minor";
    final face = thread.faceName;
    if (axisView >= 0.92) {
      final visibleEnd = dot(axis, direction) >= 0 ? end : start;
      final projectedCentre = project(visibleEnd);
      final visibleRing = dot(axis, direction) >= 0 ? thread.ringAtEnd : thread.ringAtStart;
      if (visibleRing) {
        // ISO conventional end views use a full major-diameter circle outside
        // the part, but a 3/4 circle for internal threads; the minor diameter
        // uses the complementary convention.
        appendThreadCircle(lines, arcs, {
          centre: visibleEnd,
          axisX: radial,
          axisY: transverse,
          radius: major,
          full: !thread.spec.internal,
          style: majorStyle,
          faceName: face
        }, ctx);
        appendThreadCircle(lines, arcs, {
          centre: visibleEnd,
          axisX: radial,
          axisY: transverse,
          radius: minor,
          full: thread.spec.internal,
          style: minorStyle,
          faceName: face
        }, ctx);
      }
      final callout:DrawingCallout = DrawingCallout(x: 0,
        y: 0,
        leaderX: projectedCentre.x,
        leaderY: projectedCentre.y,
        text: threadCallout(thread, unitScale),
        faceName: face);
      callouts.push(callout);
      return;
    }
    final side = unitPoint(cross(direction, axis), 'Thread "${thread.faceName}" projected radial axis');
    for (entry in [{radius: major, style: majorStyle}, {radius: minor, style: minorStyle}]) {
      for (sign in [-1.0, 1.0]) {
        final offset = scale(side, entry.radius * sign);
        appendThreadLine(lines, {a: add(start, offset), b: add(end, offset)}, ctx, entry.style, face);
      }
    }
    if (thread.ringAtStart) {
      appendThreadLine(lines, {a: add(start, scale(side, -major)), b: add(start, scale(side, major))}, ctx,
        majorStyle, face);
    }
    if (thread.ringAtEnd) {
      appendThreadLine(lines, {a: add(end, scale(side, -major)), b: add(end, scale(side, major))}, ctx,
        majorStyle, face);
    }
    final midpoint = project(scale(add(start, end), 0.5));
    callouts.push(DrawingCallout(x: 0,
      y: 0,
      leaderX: midpoint.x,
      leaderY: midpoint.y,
      text: threadCallout(thread, unitScale),
      faceName: face));
  }

  /** Identical thread notes become one `4× …` note, led from the rightmost feature. */
  static function groupCallouts(callouts:Array<DrawingCallout>):Array<DrawingCallout> {
    final groups:Array<{anchor:DrawingCallout, count:Int}> = [];
    for (callout in callouts) {
      final group = groups.find(entry -> entry.anchor.text == callout.text);
      if (group == null) {
        groups.push({anchor: callout, count: 1});
      } else {
        group.count++;
        if (callout.leaderX > group.anchor.leaderX) group.anchor = callout;
      }
    }
    return [
      for (group in groups)
        group.count == 1 ? group.anchor : DrawingCallout(group.anchor.x, group.anchor.y, group.anchor.leaderX,
        group.anchor.leaderY, '${group.count}× ${group.anchor.text}', group.anchor.faceName)
    ];
  }

  static function layoutCallouts(callouts:Array<DrawingCallout>, right:Float, bottom:Float, top:Float):Void {
    if (callouts.length == 0) return;
    callouts.sort((a, b) -> std.Comparison.compare(a.faceName, b.faceName));
    final centre = (bottom + top) / 2;
    final spacing = Math.max(4.0, (top - bottom) / (callouts.length + 1));
    for (index in 0...callouts.length) {
      final callout = callouts[index];
      callouts[index] = DrawingCallout(x: right + 7.0,
        y: centre + (index - (callouts.length - 1) / 2) * spacing,
        leaderX: callout.leaderX,
        leaderY: callout.leaderY,
        text: callout.text,
        faceName: callout.faceName);
    }
  }

  static function isPointOccluded(p:Point2, occlusion:Null<DrawingOcclusionNode>, epsilon:Float):Bool {
    if (occlusion == null) return false;
    final candidates:Array<ProjectedTriangle> = [];
    occlusion.collectCandidates(p.x, p.x, p.y, p.y, candidates);
    for (tri in candidates) {
      final triDepth = tri.depthAt(p.x, p.y);
      if (triDepth != null && triDepth - p.depth - epsilon > 0.0) return true;
    }
    return false;
  }

  static function positiveMod(value:Float, period:Float):Float {
    var r = value % period;
    if (r < 0.0) r += period;
    return r;
  }

  /**
   * Projects an exact end-on 3D B-Rep circular edge into native visible/hidden `DrawingArc`
   * primitives, splitting partially occluded circles/arcs cleanly along the BVH occlusion boundary.
   */
  static function appendAnalyticalCircle(arcs:Array<DrawingArc>,
      circle:DrawingAnalyticalCircle,
      project:(Point3) -> Point2,
      occlusion:Null<DrawingOcclusionNode>,
      showHidden:Bool,
      epsilon:Float,
      unitScale:Float):Void {
    final c2 = project({x: circle.cx, y: circle.cy, z: circle.cz});
    final rMm = circle.radius * unitScale;
    if (!Math.isFinite(c2.x) || !Math.isFinite(c2.y) || !Math.isFinite(rMm) || rMm < 1e-4) return;

    var startRad = 0.0;
    var sweepRad = 2.0 * Math.PI;
    if (!circle.full) {
      final sx = circle.sx;
      final sy = circle.sy;
      final sz = circle.sz;
      final mx = circle.mx;
      final my = circle.my;
      final mz = circle.mz;
      final ex = circle.ex;
      final ey = circle.ey;
      final ez = circle.ez;
      if (sx == null || sy == null || sz == null || mx == null || my == null || mz == null
        || ex == null || ey == null || ez == null) {
        return;
      }
      final s2 = project({x: sx, y: sy, z: sz});
      final m2 = project({x: mx, y: my, z: mz});
      final e2 = project({x: ex, y: ey, z: ez});
      final aStart = Math.atan2(s2.y - c2.y, s2.x - c2.x);
      final aMid = Math.atan2(m2.y - c2.y, m2.x - c2.x);
      final aEnd = Math.atan2(e2.y - c2.y, e2.x - c2.x);
      final twoPi = 2.0 * Math.PI;
      final ccwEnd = positiveMod(aEnd - aStart, twoPi);
      if (ccwEnd < 1e-5 || twoPi - ccwEnd < 1e-5) return;
      final ccwMid = positiveMod(aMid - aStart, twoPi);
      startRad = aStart;
      sweepRad = ccwMid < ccwEnd ? ccwEnd : -(twoPi - ccwEnd);
    }

    final absSweepDeg = Math.abs(sweepRad) * 180.0 / Math.PI;
    if (absSweepDeg < 0.5) return;

    function occludedAtParam(t:Float):Bool {
      final theta = startRad + sweepRad * t;
      return isPointOccluded({
        x: c2.x + rMm * Math.cos(theta),
        y: c2.y + rMm * Math.sin(theta),
        depth: c2.depth
      }, occlusion, epsilon);
    }

    final sampleCount = circle.full ? 72 : Math.max(16, Math.ceil(absSweepDeg / 5.0)).toInt();
    final occluded = [for (i in 0...sampleCount) occludedAtParam((i + 0.5) / sampleCount)];
    var occludedTotal = 0;
    for (flag in occluded) {
      if (flag) occludedTotal++;
    }

    if (occludedTotal == 0) {
      arcs.push({
        cx: c2.x,
        cy: c2.y,
        radius: rMm,
        startDeg: circle.full ? 0.0 : startRad * 180.0 / Math.PI,
        sweepDeg: circle.full ? 360.0 : sweepRad * 180.0 / Math.PI,
        style: "visible"
      });
      return;
    }
    if (occludedTotal == sampleCount) {
      if (showHidden) {
        arcs.push({
          cx: c2.x,
          cy: c2.y,
          radius: rMm,
          startDeg: circle.full ? 0.0 : startRad * 180.0 / Math.PI,
          sweepDeg: circle.full ? 360.0 : sweepRad * 180.0 / Math.PI,
          style: "hidden"
        });
      }
      return;
    }

    function refineTransition(tA:Float, occA:Bool, tB:Float):Float {
      var lo = tA;
      var hi = tB;
      for (_ in 0...8) {
        final mid = (lo + hi) * 0.5;
        if (occludedAtParam(mid) == occA) lo = mid;
        else hi = mid;
      }
      return (lo + hi) * 0.5;
    }

    // Build contiguous runs of uniform visibility along [0, 1].
    final runs:Array<{startIdx:Int, endIdx:Int, hidden:Bool}> = [];
    var runStart = 0;
    for (i in 1...sampleCount) {
      if (occluded[i] != occluded[runStart]) {
        runs.push({startIdx: runStart, endIdx: i - 1, hidden: occluded[runStart]});
        runStart = i;
      }
    }
    runs.push({startIdx: runStart, endIdx: sampleCount - 1, hidden: occluded[runStart]});

    final wraps = circle.full && runs.length > 1 && runs[0].hidden == runs[runs.length - 1].hidden;
    final runCount = wraps ? runs.length - 1 : runs.length;

    for (rIdx in 0...runCount) {
      final run = runs[rIdx];
      if (run.hidden && !showHidden) continue;

      final t0 = if (rIdx == 0) {
        if (wraps) {
          final lastRun = runs[runs.length - 1];
          final prevIdx = lastRun.startIdx - 1;
          refineTransition((prevIdx + 0.5) / sampleCount, occluded[prevIdx],
            (lastRun.startIdx + 0.5) / sampleCount) - 1.0;
        } else if (circle.full) {
          refineTransition((-0.5) / sampleCount, occluded[sampleCount - 1], 0.5 / sampleCount);
        } else {
          0.0;
        }
      } else {
        refineTransition((run.startIdx - 0.5) / sampleCount, occluded[run.startIdx - 1],
          (run.startIdx + 0.5) / sampleCount);
      };

      final t1 = if (rIdx == runCount - 1 && !wraps) {
        if (circle.full) {
          refineTransition((sampleCount - 0.5) / sampleCount, occluded[sampleCount - 1],
            (sampleCount + 0.5) / sampleCount);
        } else {
          1.0;
        }
      } else {
        refineTransition((run.endIdx + 0.5) / sampleCount, occluded[run.endIdx],
          (run.endIdx + 1.5) / sampleCount);
      };

      final spanSweepDeg = (t1 - t0) * sweepRad * 180.0 / Math.PI;
      if (Math.abs(spanSweepDeg) < 0.5) continue;
      final spanStartDeg = (startRad + sweepRad * t0) * 180.0 / Math.PI;
      arcs.push({
        cx: c2.x,
        cy: c2.y,
        radius: rMm,
        startDeg: spanStartDeg,
        sweepDeg: spanSweepDeg,
        style: run.hidden ? "hidden" : "visible"
      });
    }
  }

  /** Drops exact duplicate arcs and hidden arcs directly behind identical visible full circles. */
  static function deduplicateArcs(arcs:Array<DrawingArc>):Array<DrawingArc> {
    if (arcs.length <= 1) return arcs;
    final visibleFullCircles = Map<String, Bool>();
    for (arc in arcs) {
      if (arc.style == "visible" && arc.faceName == null && Math.abs(arc.sweepDeg) >= 359.999) {
        final ck = '${Math.fround(arc.cx * 100.0)},${Math.fround(arc.cy * 100.0)},${Math.fround(arc.radius * 100.0)}';
        visibleFullCircles.set(ck, true);
      }
    }
    final seen = Map<String, Bool>();
    final out:Array<DrawingArc> = [];
    for (arc in arcs) {
      final ck = '${Math.fround(arc.cx * 100.0)},${Math.fround(arc.cy * 100.0)},${Math.fround(arc.radius * 100.0)}';
      if (arc.style == "hidden" && arc.faceName == null && visibleFullCircles.exists(ck)) continue;
      final isFull = Math.abs(arc.sweepDeg) >= 359.999;
      final ak = isFull
        ? '${arc.style}|${arc.faceName ?? ""}|$ck|full'
        : '${arc.style}|${arc.faceName ?? ""}|$ck|${Math.fround(arc.startDeg * 10.0)}|${Math.fround(arc.sweepDeg * 10.0)}';
      if (seen.exists(ak)) continue;
      seen.set(ak, true);
      out.push(arc);
    }
    return out;
  }

  static function appendThreadCircle(lines:Array<DrawingLine>,
      arcs:Array<DrawingArc>,
      circle:ThreadCircleSpec,
      ctx:ProjectionContext):Void {
    final centre = circle.centre;
    final axisX = circle.axisX;
    final axisY = circle.axisY;
    final radius = circle.radius;
    final full = circle.full;
    final style = circle.style;
    final faceName = circle.faceName;
    final project = ctx.project;
    final section = ctx.section;
    final occlusion = ctx.occlusion;
    final showHidden = ctx.showHidden;
    final epsilon = ctx.epsilon;
    final unitScale = ctx.unitScale;
    final start = full ? 0.0 : Math.PI / 4.0;
    final finish = full ? 2.0 * Math.PI : start + 1.5 * Math.PI;
    // Emit a single exact analytical DrawingArc when the thread plane is parallel to the view plane,
    // unclipped by any section cut, and uniformly visible or hidden.
    final p0 = project(centre);
    final pX = project(add(centre, axisX));
    final pY = project(add(centre, axisY));
    final uxX = (pX.x - p0.x) / unitScale;
    final uxY = (pX.y - p0.y) / unitScale;
    final uyX = (pY.x - p0.x) / unitScale;
    final uyY = (pY.y - p0.y) / unitScale;
    final lenX = Math.sqrt(uxX * uxX + uxY * uxY);
    final lenY = Math.sqrt(uyX * uyX + uyY * uyY);
    final dotXY = uxX * uyX + uxY * uyY;
    final isCoplanarCircle = Math.abs(lenX - 1.0) < 1e-4 && Math.abs(lenY - 1.0) < 1e-4
      && Math.abs(dotXY) < 1e-4 && section == null;
    if (isCoplanarCircle) {
      final sampleCount = full ? 36 : 28;
      var occludedCount = 0;
      for (i in 0...sampleCount) {
        final angle = start + (finish - start) * (i + 0.5) / sampleCount;
        final pt3 = add(centre, add(scale(axisX, radius * Math.cos(angle)), scale(axisY, radius * Math.sin(angle))));
        if (isPointOccluded(project(pt3), occlusion, epsilon)) occludedCount++;
      }
      if (occludedCount == 0 || occludedCount == sampleCount) {
        if (occludedCount == 0 || showHidden) {
          final radiusMm = radius * unitScale;
          final cross2d = uxX * uyY - uxY * uyX;
          final sx = uxX * Math.cos(start) + uyX * Math.sin(start);
          final sy = uxY * Math.cos(start) + uyY * Math.sin(start);
          final startDeg = Math.atan2(sy, sx) * 180.0 / Math.PI;
          final sweepDeg = if (full) 360.0 else if (cross2d >= 0.0) 270.0 else -270.0;
          arcs.push({
            cx: p0.x,
            cy: p0.y,
            radius: radiusMm,
            startDeg: startDeg,
            sweepDeg: sweepDeg,
            style: occludedCount == 0 ? style : "hidden",
            faceName: faceName
          });
        }
        return;
      }
    }
    var previous:Null<Point3> = null;
    final segments = full ? THREAD_CIRCLE_SEGMENTS : (THREAD_CIRCLE_SEGMENTS * 0.75).toInt();
    for (step in 0...segments + 1) {
      final angle = start + (finish - start) * step / segments;
      final current = add(centre, add(scale(axisX, radius * Math.cos(angle)), scale(axisY, radius * Math.sin(angle))));
      final prev = previous;
      if (prev != null) {
        appendThreadLine(lines, {a: prev, b: current}, ctx, style, faceName);
      }
      previous = current;
    }
  }

  /**
   * Conservatively consolidates contiguous chains of co-styled HLR line segments that lie on exact
   * circular loops (>= 10 segments, 360°) or clean circular arcs (>= 6 segments, >= 45°) into native
   * `DrawingArc` primitives while leaving straight polygons (rectangles, hexagons, octagons) and
   * oblique ellipses untouched.
   */
  static function consolidateCircularArcs(lines:Array<DrawingLine>, arcs:Array<DrawingArc>):Array<DrawingLine> {
    if (lines.length < 6) return lines;
    final groups = Map<String, {style:String, faceName:Null<String>, indices:Array<Int>}>();
    for (idx in 0...lines.length) {
      final line = lines[idx];
      if (line.style != "visible" && line.style != "hidden" && line.style != "section") continue;
      final key = line.style + "|" + (line.faceName ?? "");
      var group = groups.get(key);
      if (group == null) {
        group = {style: line.style, faceName: line.faceName, indices: []};
        groups.set(key, group);
      }
      group.indices.push(idx);
    }

    final consumed = Map<Int, Bool>();

    for (group in groups) {
      if (group.indices.length < 6) continue;
      final coords:Array<{x:Float, y:Float}> = [];
      final vertIds = Map<String, Int>();
      final adj:Array<Array<Int>> = [];
      final edges:Array<{u:Int, v:Int, lineIndices:Array<Int>}> = [];
      final edgeUsed:Array<Bool> = [];
      final edgeMap = Map<String, Int>();

      function internVert(x:Float, y:Float):Int {
        final k = '${Math.fround(x * 1000.0)},${Math.fround(y * 1000.0)}';
        final existing = vertIds.get(k);
        if (existing != null) return existing;
        final id = coords.length;
        coords.push({x: x, y: y});
        adj.push([]);
        vertIds.set(k, id);
        return id;
      }

      for (lineIdx in group.indices) {
        final l = lines[lineIdx];
        final u = internVert(l.x1, l.y1);
        final v = internVert(l.x2, l.y2);
        if (u == v) continue;
        final ek = u < v ? '$u:$v' : '$v:$u';
        final existing = edgeMap.get(ek);
        if (existing != null) {
          edges[existing].lineIndices.push(lineIdx);
        } else {
          final eid = edges.length;
          edges.push({u: u, v: v, lineIndices: [lineIdx]});
          edgeUsed.push(false);
          edgeMap.set(ek, eid);
          adj[u].push(eid);
          adj[v].push(eid);
        }
      }

      function markConsumed(edgeIds:Array<Int>, startIdx:Int, endIdx:Int):Void {
        for (i in startIdx...endIdx + 1) {
          for (li in edges[edgeIds[i]].lineIndices) consumed.set(li, true);
        }
      }

      function pushArc(cx:Float, cy:Float, r:Float, startDeg:Float, sweepDeg:Float):Void {
        final fn = group.faceName;
        if (fn != null) {
          arcs.push({
            cx: cx,
            cy: cy,
            radius: r,
            startDeg: startDeg,
            sweepDeg: sweepDeg,
            style: group.style,
            faceName: fn
          });
        } else {
          arcs.push({
            cx: cx,
            cy: cy,
            radius: r,
            startDeg: startDeg,
            sweepDeg: sweepDeg,
            style: group.style
          });
        }
      }

      function processChain(verts:Array<Int>, chainEdges:Array<Int>, closed:Bool):Void {
        final segCount = chainEdges.length;
        if (segCount < 6) return;
        if (closed && segCount >= 10) {
          final closedFit = fitClosedCircle(verts, coords);
          if (closedFit != null) {
            markConsumed(chainEdges, 0, segCount - 1);
            pushArc(closedFit.cx, closedFit.cy, closedFit.r, 0.0, 360.0);
            return;
          }
          // Mixed closed loop (e.g. rounded rectangle): rotate seam onto the longest edge before open-arc scan.
          var bestEdge = 0;
          var bestLen = -1.0;
          for (i in 0...segCount) {
            final a = coords[verts[i]];
            final b = coords[verts[i + 1]];
            final len = Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
            if (len > bestLen) {
              bestLen = len;
              bestEdge = i;
            }
          }
          if (bestEdge > 0) {
            final rotVerts:Array<Int> = [];
            final rotEdges:Array<Int> = [];
            for (i in 0...segCount) {
              rotVerts.push(verts[(bestEdge + i) % segCount]);
              rotEdges.push(chainEdges[(bestEdge + i) % segCount]);
            }
            rotVerts.push(rotVerts[0]);
            processOpenChain(rotVerts, rotEdges, coords, markConsumed, pushArc);
            return;
          }
        }
        processOpenChain(verts, chainEdges, coords, markConsumed, pushArc);
      }

      function traceFrom(startV:Int, firstEdge:Int):Void {
        final verts:Array<Int> = [startV];
        final chainEdges:Array<Int> = [];
        var curV = startV;
        var curE = firstEdge;
        while (true) {
          edgeUsed[curE] = true;
          chainEdges.push(curE);
          final nextV = edges[curE].u == curV ? edges[curE].v : edges[curE].u;
          verts.push(nextV);
          if (nextV == startV) {
            processChain(verts, chainEdges, true);
            return;
          }
          if (adj[nextV].length != 2) {
            processChain(verts, chainEdges, false);
            return;
          }
          final n0 = adj[nextV][0];
          final n1 = adj[nextV][1];
          final nextE = n0 == curE ? n1 : n0;
          if (edgeUsed[nextE]) {
            processChain(verts, chainEdges, false);
            return;
          }
          curV = nextV;
          curE = nextE;
        }
      }

      // First extract all chains anchored at non-degree-2 vertices (endpoints / junctions).
      for (v in 0...adj.length) {
        if (adj[v].length == 2) continue;
        for (eid in adj[v]) {
          if (!edgeUsed[eid]) traceFrom(v, eid);
        }
      }
      // Then extract pure degree-2 closed loops.
      for (eid in 0...edges.length) {
        if (!edgeUsed[eid]) traceFrom(edges[eid].u, eid);
      }
    }

    if (consumed.keys().hasNext() == false) return lines;
    final remaining:Array<DrawingLine> = [];
    for (idx in 0...lines.length) {
      if (!consumed.exists(idx)) remaining.push(lines[idx]);
    }
    return remaining;
  }

  static function fitKasaCircle(pts:Array<{x:Float, y:Float}>):Null<{cx:Float, cy:Float, r:Float}> {
    final n = pts.length;
    if (n < 3) return null;
    var mx = 0.0, my = 0.0;
    for (p in pts) {
      mx += p.x;
      my += p.y;
    }
    mx /= n;
    my /= n;
    var suu = 0.0, svv = 0.0, suv = 0.0, suw = 0.0, svw = 0.0;
    for (p in pts) {
      final u = p.x - mx, v = p.y - my;
      final w = u * u + v * v;
      suu += u * u;
      svv += v * v;
      suv += u * v;
      suw += u * w;
      svw += v * w;
    }
    suw *= 0.5;
    svw *= 0.5;
    final det = suu * svv - suv * suv;
    if (!Math.isFinite(det) || Math.abs(det) < 1e-12) return null;
    final uc = (suw * svv - svw * suv) / det;
    final vc = (suu * svw - suv * suw) / det;
    final cx = mx + uc, cy = my + vc;
    var sumR = 0.0;
    for (p in pts) {
      sumR += Math.sqrt((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy));
    }
    final r = sumR / n;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(r) || r < 0.5 || r > 1e6) return null;
    return {cx: cx, cy: cy, r: r};
  }

  static function circumcircle2d(a:{x:Float, y:Float}, b:{x:Float, y:Float},
      c:{x:Float, y:Float}):Null<{
        cx:Float,
        cy:Float,
        r:Float
      }> {
    final d = 2.0 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y));
    if (Math.abs(d) < 1e-9) return null;
    final a2 = a.x * a.x + a.y * a.y;
    final b2 = b.x * b.x + b.y * b.y;
    final c2 = c.x * c.x + c.y * c.y;
    final ux = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d;
    final uy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d;
    final r = Math.sqrt((a.x - ux) * (a.x - ux) + (a.y - uy) * (a.y - uy));
    if (!Math.isFinite(ux) || !Math.isFinite(uy) || !Math.isFinite(r) || r < 0.5 || r > 1e6) return null;
    return {cx: ux, cy: uy, r: r};
  }

  static function normRad(rad:Float):Float {
    var a = rad;
    while (a <= -Math.PI) a += 2.0 * Math.PI;
    while (a > Math.PI) a -= 2.0 * Math.PI;
    return a;
  }

  static function fitClosedCircle(verts:Array<Int>,
      coords:Array<{x:Float, y:Float}>):Null<{cx:Float, cy:Float, r:Float}> {
    final n = verts.length - 1;
    if (n < 10) return null;
    final pts = [for (i in 0...n) coords[verts[i]]];
    final fit = fitKasaCircle(pts);
    if (fit == null) return null;
    final tol = Math.max(0.05, fit.r * 0.015);
    var rMin = Math.POSITIVE_INFINITY, rMax = 0.0;
    for (p in pts) {
      final d = Math.sqrt((p.x - fit.cx) * (p.x - fit.cx) + (p.y - fit.cy) * (p.y - fit.cy));
      if (Math.abs(d - fit.r) > tol) return null;
      if (d < rMin) rMin = d;
      if (d > rMax) rMax = d;
    }
    if (rMin <= 1e-6 || rMax / rMin >= 1.03) return null;

    // Verify monotonic angular progression covering 360°, bounded chord steps, and uniform curvature.
    final maxStepRad = 42.0 * Math.PI / 180.0;
    var sign = 0.0;
    var totalRad = 0.0;
    var minLocalR = Math.POSITIVE_INFINITY, maxLocalR = 0.0;
    var localSamples = 0;
    for (i in 0...n) {
      final p0 = pts[i], p1 = pts[(i + 1) % n];
      final chord = Math.sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
      if (chord > fit.r * 0.75) return null;
      final a0 = Math.atan2(p0.y - fit.cy, p0.x - fit.cx);
      final a1 = Math.atan2(p1.y - fit.cy, p1.x - fit.cx);
      final da = normRad(a1 - a0);
      if (Math.abs(da) < 1e-5 || Math.abs(da) > maxStepRad) return null;
      if (sign == 0.0) sign = da > 0.0 ? 1.0 : -1.0;
      else if (da * sign <= 0.0) return null;
      totalRad += da;

      final pPrev = pts[(i + n - 1) % n];
      final cPrev = Math.sqrt((p0.x - pPrev.x) * (p0.x - pPrev.x) + (p0.y - pPrev.y) * (p0.y - pPrev.y));
      if (cPrev >= fit.r * 0.05 && chord >= fit.r * 0.05) {
        final cc = circumcircle2d(pPrev, p0, p1);
        if (cc != null) {
          if (cc.r < minLocalR) minLocalR = cc.r;
          if (cc.r > maxLocalR) maxLocalR = cc.r;
          localSamples++;
        }
      }
    }
    final totalDeg = Math.abs(totalRad) * 180.0 / Math.PI;
    if (Math.abs(totalDeg - 360.0) > 1.0) return null;
    if (localSamples >= 3 && (minLocalR <= 1e-6 || maxLocalR / minLocalR >= 1.10)) return null;
    return fit;
  }

  static function processOpenChain(verts:Array<Int>, chainEdges:Array<Int>, coords:Array<{x:Float, y:Float}>,
      markConsumed:(Array<Int>, Int, Int) -> Void, pushArc:(Float, Float, Float, Float, Float) -> Void):Void {
    final segCount = chainEdges.length;
    if (segCount < 6) return;
    final minTurnRad = 0.5 * Math.PI / 180.0;
    final maxTurnRad = 42.0 * Math.PI / 180.0;

    // Classify each interior vertex i in [1 .. segCount - 1] by its local circumcircle & turn angle.
    final info:Array<Null<{cx:Float, cy:Float, r:Float, turn:Float}>> = [for (_ in 0...segCount) null];
    for (i in 1...segCount) {
      final a = coords[verts[i - 1]], b = coords[verts[i]], c = coords[verts[i + 1]];
      final d0x = b.x - a.x, d0y = b.y - a.y;
      final d1x = c.x - b.x, d1y = c.y - b.y;
      final l0 = Math.sqrt(d0x * d0x + d0y * d0y);
      final l1 = Math.sqrt(d1x * d1x + d1y * d1y);
      if (l0 < 1e-4 || l1 < 1e-4) continue;
      final turn = Math.atan2(d0x * d1y - d0y * d1x, d0x * d1x + d0y * d1y);
      if (Math.abs(turn) < minTurnRad || Math.abs(turn) > maxTurnRad) continue;
      final cc = circumcircle2d(a, b, c);
      if (cc == null || l0 > cc.r * 0.75 || l1 > cc.r * 0.75) continue;
      info[i] = {cx: cc.cx, cy: cc.cy, r: cc.r, turn: turn};
    }

    // Group maximal contiguous runs of interior vertices sharing a consistent circumcircle & turning sign.
    var i = 1;
    while (i < segCount) {
      final first = info[i];
      if (first == null) {
        i++;
        continue;
      }
      final runStart = i;
      var runEnd = i;
      var refCx = first.cx, refCy = first.cy, refR = first.r;
      final refSign = first.turn > 0.0 ? 1.0 : -1.0;
      var count = 1;
      while (runEnd + 1 < segCount) {
        final next = info[runEnd + 1];
        if (next == null || next.turn * refSign <= 0.0) break;
        final tolC = Math.max(0.08, refR * 0.08);
        final distC = Math.sqrt((next.cx - refCx) * (next.cx - refCx) + (next.cy - refCy) * (next.cy - refCy));
        if (Math.abs(next.r - refR) > tolC || distC > tolC) break;
        runEnd++;
        count++;
        refCx = (refCx * (count - 1) + next.cx) / count;
        refCy = (refCy * (count - 1) + next.cy) / count;
        refR = (refR * (count - 1) + next.r) / count;
      }
      // Interior vertices [runStart..runEnd] span edges [runStart - 1 .. runEnd].
      final edgeStart = runStart - 1;
      final edgeEnd = runEnd;
      final runSegs = edgeEnd - edgeStart + 1;
      if (runSegs >= 6) {
        final pts = [for (vi in edgeStart...edgeEnd + 2) coords[verts[vi]]];
        final fit = fitKasaCircle(pts);
        if (fit != null) {
          final tol = Math.max(0.05, fit.r * 0.015);
          var ok = true;
          var rMin = Math.POSITIVE_INFINITY, rMax = 0.0;
          for (p in pts) {
            final d = Math.sqrt((p.x - fit.cx) * (p.x - fit.cx) + (p.y - fit.cy) * (p.y - fit.cy));
            if (Math.abs(d - fit.r) > tol) {
              ok = false;
              break;
            }
            if (d < rMin) rMin = d;
            if (d > rMax) rMax = d;
          }
          if (ok && rMin > 1e-6 && rMax / rMin < 1.03) {
            var totalRad = 0.0;
            var stepSign = 0.0;
            for (k in 0...runSegs) {
              final p0 = pts[k], p1 = pts[k + 1];
              final chord = Math.sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
              if (chord > fit.r * 0.75) {
                ok = false;
                break;
              }
              final a0 = Math.atan2(p0.y - fit.cy, p0.x - fit.cx);
              final a1 = Math.atan2(p1.y - fit.cy, p1.x - fit.cx);
              final da = normRad(a1 - a0);
              if (Math.abs(da) < 1e-5 || Math.abs(da) > maxTurnRad) {
                ok = false;
                break;
              }
              if (stepSign == 0.0) stepSign = da > 0.0 ? 1.0 : -1.0;
              else if (da * stepSign <= 0.0) {
                ok = false;
                break;
              }
              totalRad += da;
            }
            final sweepDeg = totalRad * 180.0 / Math.PI;
            final absSweep = Math.abs(sweepDeg);
            var minLocalR = Math.POSITIVE_INFINITY, maxLocalR = 0.0;
            for (vi in runStart...runEnd + 1) {
              final entry = info[vi];
              if (entry != null) {
                if (entry.r < minLocalR) minLocalR = entry.r;
                if (entry.r > maxLocalR) maxLocalR = entry.r;
              }
            }
            if (ok && absSweep >= 45.0 && absSweep < 359.0 && minLocalR > 1e-6 && maxLocalR / minLocalR < 1.10) {
              final startDeg = Math.atan2(pts[0].y - fit.cy, pts[0].x - fit.cx) * 180.0 / Math.PI;
              markConsumed(chainEdges, edgeStart, edgeEnd);
              pushArc(fit.cx, fit.cy, fit.r, startDeg, sweepDeg);
            }
          }
        }
      }
      i = runEnd + 1;
    }
  }

  static function minorDiameterMm(thread:ThreadRenderData):Float {
    final spec = thread.spec;
    final reduction = switch spec.profile {
      case ThreadProfile.Metric:
        spec.internal ? 1.082532 * spec.pitch : 1.226869 * spec.pitch;
      case ThreadProfile.Trapezoidal:
        spec.pitch;
      case ThreadProfile.Acme:
        0.5 * spec.pitch;
      case ThreadProfile.Ball:
        throw 'Ball-race face "${thread.faceName}" has no screw-thread minor diameter';
    };
    final value = spec.majorDiameter - reduction;
    if (!Math.isFinite(value)
      || value <= 0) {
      throw 'Thread "${thread.faceName}" has no positive symbolic minor diameter';
    }
    return value;
  }

  static function threadCallout(thread:ThreadRenderData, unitScale:Float):String {
    final spec = thread.spec;
    final pitch = fmt(spec.pitch);
    final lengthMm = thread.length * unitScale;
    final starts = spec.starts > 1 ? ' · ${spec.starts}-start' : "";
    final hand = switch spec.hand {
      case materia.project.ThreadSpecData.ThreadHand.LeftHand:
        " LH";
      case _:
        "";
    };
    final extent = spec.internal ? " deep" : " long";
    return '${spec.designation} × ${pitch}${starts}${hand} · ${spec.toleranceClass} · ${fmt(lengthMm)} mm$extent';
  }

  static function triangleSection(a:Point3,
      b:Point3, c:Point3, section:{origin:Point3, normal:Point3, sign:Float}):Null<Segment3> {
    if (Math.abs(signedSection(a,
      section)) < 1e-10 && Math.abs(signedSection(b, section)) < 1e-10 && Math.abs(signedSection(c,
      section)) < 1e-10) {
      return null;
    }
    final points:Array<Point3> = [];
    for (edge in [{a: a, b: b}, {a: b, b: c}, {a: c, b: a}]) {
      final da = signedSection(edge.a, section), db = signedSection(edge.b, section);
      if (Math.abs(da) < 1e-10) addUnique(points, edge.a, 1e-9);
      if (da * db < -1e-20) addUnique(points, lerp(edge.a, edge.b, da / (da - db)), 1e-9);
    }
    if (points.length < 2) return null;
    var first = points[0], second = points[1], farthest = distanceSquared(first, second);
    for (i in 0...points.length) {
      for (j in i + 1...points.length) {
        final distance = distanceSquared(points[i], points[j]);
        if (distance > farthest) {
          first = points[i];
          second = points[j];
          farthest = distance;
        }
      }
    }
    return farthest < 1e-18 ? null : {a: first, b: second};
  }

  static function clipTriangle(a:Point3,
      b:Point3, c:Point3, section:{origin:Point3, normal:Point3, sign:Float}):Array<Point3> {
    final input = [a, b, c], output:Array<Point3> = [];
    for (index in 0...input.length) {
      final current = input[index], next = input[(index + 1) % input.length];
      final currentDistance = signedSection(current, section), nextDistance = signedSection(next, section);
      final currentInside = currentDistance >= -1e-10, nextInside = nextDistance >= -1e-10;
      if (currentInside && nextInside) output.push(next);
      else if (currentInside && !nextInside) {
        output.push(lerp(current,
          next,
          currentDistance / (currentDistance - nextDistance)));
      }
      else if (!currentInside && nextInside) {
        output.push(lerp(current, next, currentDistance / (currentDistance - nextDistance)));
        output.push(next);
      }
    }
    return output;
  }

  static function clipEdge(a:Point3, b:Point3, section:{origin:Point3, normal:Point3, sign:Float}):Null<Segment3> {
    final da = signedSection(a, section), db = signedSection(b, section);
    final insideA = da >= -1e-10, insideB = db >= -1e-10;
    if (!insideA && !insideB) return null;
    if (insideA && insideB) return {a: a, b: b};
    final crossing = lerp(a, b, da / (da - db));
    return insideA ? {
      a: a, b: crossing
    }
      : {a: crossing, b: b};
  }

  static function signedSection(point:Point3,
      section:{origin:Point3, normal:Point3, sign:Float}):Float return dot(sub(point, section.origin),
    section.normal) * section.sign;

  static function addUnique(points:Array<Point3>, value:Point3, epsilon:Float):Void {
    for (point in points) {
      if (distanceSquared(point, value) <= epsilon * epsilon) return;
    }
    points.push(value);
  }

  static function segmentKey(segment:Segment3):String {
    final first = pointKey(segment.a);
    final second = pointKey(segment.b);
    return std.Comparison.compare(first, second) <= 0 ? first + "|" + second : second + "|" + first;
  }

  static function pointKey(value:Point3):String {
    return coordKey(value.x) + "," + coordKey(value.y) + "," + coordKey(value.z);
  }

  static function coordKey(value:Float):String {
    final quantized = Math.fround(value * 1e8);
    if (quantized == 0.0) return "0:0";
    final sign = quantized < 0.0 ? "-" : "";
    final mag = Math.abs(quantized);
    final whole = Math.ffloor(mag / 1e8);
    final frac = Math.round(mag - whole * 1e8);
    final wholeText = whole < 2e9 ? '${Math.round(whole)}' : '${whole}';
    return '$sign$wholeText:$frac';
  }

  static function point(values:Array<Float>, label:String):Point3 {
    if (values == null || values.length != 3) throw '$label must contain three coordinates';
    for (value in values) {
      if (!Math.isFinite(value)) throw '$label must be finite';
    }
    return {x: values[0], y: values[1], z: values[2]};
  }

  static function normalized(value:Point3, label:String):Point3 {
    final length = Math.sqrt(dot(value, value));
    if (!Math.isFinite(length) || length <= 1e-9) throw '$label must be nonzero';
    return scale(value, 1 / length);
  }

  static function unit(values:Array<Float>, label:String):Point3 {
    return unitPoint(point(values, label), label);
  }

  static function unitPoint(value:Point3, label:String):Point3 {
    final length = Math.sqrt(dot(value, value));
    if (!Math.isFinite(length) || length <= 1e-12) throw '$label must be nonzero';
    if (Math.abs(length - 1) > 1e-6) throw '$label must be normalized';
    return scale(value, 1 / length);
  }

  static function add(a:Point3, b:Point3):Point3 return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};
  static function sub(a:Point3, b:Point3):Point3 return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  static function scale(a:Point3, factor:Float):Point3 return {x: a.x * factor, y: a.y * factor, z: a.z * factor};
  static function dot(a:Point3, b:Point3):Float return a.x * b.x + a.y * b.y + a.z * b.z;
  static function cross(a:Point3, b:Point3):Point3 return {
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x
  };
  static function lerp(a:Point3, b:Point3, t:Float):Point3 return add(a, scale(sub(b, a), t));
  static function distanceSquared(a:Point3, b:Point3):Float return dot(sub(a, b), sub(a, b));
  static function fmt(value:Float):String return '${value.roundTo(3)}';
}

private typedef ProjectionContext = {
  project:(Point3) -> Point2,
  section:Null<{origin:Point3, normal:Point3, sign:Float}>,
  occlusion:Null<DrawingOcclusionNode>,
  showHidden:Bool,
  epsilon:Float,
  unitScale:Float
}

private typedef ThreadCircleSpec = {
  centre:Point3,
  axisX:Point3,
  axisY:Point3,
  radius:Float,
  full:Bool,
  style:String,
  faceName:String
}
