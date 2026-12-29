package materia.project.drawing;

import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.ThreadRenderData.ThreadRenderDataValues;
import materia.project.drawing.DrawingAnnotationGenerator.DrawingViewAnnotations;
import materia.project.drawing.DrawingHiddenLines.DrawingOcclusionNode;
import materia.project.drawing.DrawingHiddenLines.ProjectedTriangle;
import materia.project.drawing.DrawingHiddenLines.ProjectionContext;
import materia.project.drawing.DrawingVectors.Point2;
import materia.project.drawing.DrawingVectors.Point3;
import materia.project.drawing.DrawingVectors.SectionPlane;
import materia.project.drawing.DrawingVectors.Segment3;
import materia.project.drawing.DrawingVectors.add;
import materia.project.drawing.DrawingVectors.cross;
import materia.project.drawing.DrawingVectors.dot;
import materia.project.drawing.DrawingVectors.normalized;
import materia.project.drawing.DrawingVectors.point;
import materia.project.drawing.DrawingVectors.scale;
import materia.project.drawing.DrawingVectors.unit;
import materia.project.drawing.DrawingVectors.unitPoint;
import materia.project.drawing.HoleCalloutExtractor.DrawingFeatureMetadata;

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

/** One explosion trail projected into view millimetres (+Y up). */
struct ProjectedTrailLine {
  public final x1:Float;
  public final y1:Float;
  public final x2:Float;
  public final y2:Float;
  public final occurrenceId:String;
  public final itemNumber:String;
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
  @:optional var explosionTrails:Array<ProjectedTrailLine>;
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
  static inline final SECTION_HATCH_SPACING_MM:Float = 3.0;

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
    var section:Null<SectionPlane> = null;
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
        final onPlaneA = Math.abs(DrawingSectionProjection.signedSection(a, sectionValue)) <= 1e-10;
        final onPlaneB = Math.abs(DrawingSectionProjection.signedSection(b, sectionValue)) <= 1e-10;
        final onPlaneC = Math.abs(DrawingSectionProjection.signedSection(c, sectionValue)) <= 1e-10;
        if (onPlaneA && onPlaneB && onPlaneC) {
          sectionCoplanarTriangles.push([projectPoint(a), projectPoint(b), projectPoint(c)]);
          for (edge in [{a: a, b: b}, {a: b, b: c}, {a: c, b: a}]) {
            final key = DrawingSectionProjection.segmentKey(edge);
            sectionFaceEdges.set(key, edge);
            sectionFaceEdgeCounts.set(key, sectionFaceEdgeCounts.exists(key) ? sectionFaceEdgeCounts.get(key) + 1 : 1);
          }
        } else {
          final cut = DrawingSectionProjection.triangleSection(a, b, c, sectionValue);
          if (cut != null) {
            final key = DrawingSectionProjection.segmentKey(cut);
            if (!sectionKeys.exists(key)) {
              sectionKeys.set(key, true);
              sectionLines.push(cut);
            }
          }
        }
      }
      final sectionForClip = section;
      final polygon = sectionForClip == null
        ? [a, b, c] : DrawingSectionProjection.clipTriangle(a, b, c, sectionForClip);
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
          final signedCenter = DrawingSectionProjection.signedSection({x: circle.cx, y: circle.cy, z: circle.cz},
            sectionForCircle);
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
        : DrawingSectionProjection.clipEdge(a, b, sectionForEdge);
      if (clipped == null) continue;
      DrawingHiddenLines.appendClassifiedEdge(edgeLines, clipped, projectionCtx, "visible", null);
    }
    final lines:Array<DrawingLine> = [];
    final arcs:Array<DrawingArc> = [];
    if (section != null) {
      final hAngle = sectionSpec != null && Math.isFinite(sectionSpec.hatchAngleDeg)
        ? sectionSpec.hatchAngleDeg : 45.0;
      final hSpace = (sectionSpec != null && Math.isFinite(sectionSpec.hatchSpacingMm)
        && sectionSpec.hatchSpacingMm > 0.2) ? sectionSpec.hatchSpacingMm : SECTION_HATCH_SPACING_MM;
      DrawingSectionProjection.appendSectionHatches(lines, sectionLines, sectionCoplanarTriangles, projectPoint, hAngle,
        hSpace);
    }
    for (cut in sectionLines) DrawingSectionProjection.appendLine(lines, cut, projectPoint, "section", null, section);
    for (line in edgeLines) lines.push(line);
    if (activeAnalyticalCircles.length > 0) {
      final analyticalEps = Math.max(depthEpsilon, 1e-3);
      for (circle in activeAnalyticalCircles) {
        DrawingCircleProjection.appendAnalyticalCircle(arcs, circle, projectPoint, occlusion,
          view.showHiddenLines == true, analyticalEps, unitScale);
      }
    }
    final callouts:Array<DrawingCallout> = [];
    final threads = part.threads;
    if (threads != null) {
      for (thread in threads) {
        ThreadRenderDataValues.validate(thread);
        DrawingThreadSymbols.appendThread(lines, arcs, callouts, thread, direction, projectionCtx);
      }
    }
    final consolidatedLines = DrawingArcFitting.consolidateCircularArcs(lines, arcs);
    final finalArcs = DrawingCircleProjection.deduplicateArcs(arcs);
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
      final ab = DrawingCircleProjection.arcBounds(arc);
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
    final notes = DrawingThreadSymbols.groupCallouts(callouts);
    DrawingThreadSymbols.layoutCallouts(notes, maxX, minY, maxY);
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

  /** A copy of `view` carrying the given component anchors and explosion trails. */
  internal static function withAssembly(view:ProjectedDrawingView, anchors:Null<Array<DrawingComponentAnchor>>,
      trails:Null<Array<ProjectedTrailLine>>):ProjectedDrawingView {
    return {
      partId: view.partId,
      viewId: view.viewId,
      lengthUnit: view.lengthUnit,
      lines: view.lines,
      arcs: view.arcs,
      callouts: view.callouts,
      bounds: view.bounds,
      annotations: view.annotations,
      componentAnchors: anchors,
      explosionTrails: trails
    };
  }

  internal static function arcBounds(arc:DrawingArc):DrawingBounds
    return DrawingCircleProjection.arcBounds(arc);
}
