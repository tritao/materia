package materia.cad.parametric.features;

import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.modeling.Plane;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureGraph;
import materia.cad.parametric.FeatureGraphLowerer;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SolvedSketch;
import materia.component.Blueprint.BlueprintFeature;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;
import std.expression.Value;

/**
 * Structural rib solid feature (closed gusset or open-path stiffening web with optional draft)
 * evaluated natively in OCCT through the shared FeatureGraph `RIB` executor.
 */
class RibFeature extends Feature {
  public final openWeb:Bool;
  public final thickness:Float;
  public final depth:Null<Float>;
  public final draftDeg:Float;
  public final side:String;

  public function new(public final section:Feature, openWeb:Bool, thickness:Float, depth:Null<Float>,
      draftDeg:Float = 0.0, side:String = "midplane", public final reversed:Bool = false) {
    super();
    final spec = switch PartFeatureSemantics.resolveRibSpec(openWeb, thickness, depth, draftDeg, side, reversed,
      false) {
        case Ok(s): s;
        case Err(reason): throw ParametricError(reason);
      };
    this.openWeb = spec.openWeb;
    this.thickness = spec.thickness;
    this.depth = spec.openWeb ? spec.signedDepth : null;
    this.draftDeg = spec.draftDeg;
    this.side = PartFeatureSemantics.ribSideToken(spec.side);
  }

  override public function serializationType():String return "rib";

  override public function dependencies():Array<FeatureId> return [section.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [section];

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final fields:Map<String, Value> = [
      "thickness" => Number(thickness, "length"),
      "side" => Text(side)
    ];
    if (Math.abs(draftDeg) > 1e-12) fields.set("draft", Number(draftDeg, ""));

    var plane:Plane;
    if (openWeb) {
      final sketchFeat = section as? ConstrainedSketchFeature
        ?? throw ParametricError("open-path rib requires an open constrained sketch");
      plane = sketchFeat.workplaneForEvaluation(context);
      final signedDepth = depth ?? throw ParametricError("open-path rib requires depth");
      fields.set("path",
        encodePoint2DList(openPathPoints(sketchFeat.sketch(), sketchFeat.solvedForEvaluation(context))));
      fields.set("depth", Number(signedDepth, "length"));
    } else {
      final extracted = extractClosedProfile2D(section, context);
      plane = extracted.plane;
      fields.set("points", encodePoint2DList(extracted.outer));
      if (extracted.holes.length > 0) {
        fields.set("holes", List([for (h in extracted.holes) encodePoint2DList(h)]));
      }
    }

    fields.set("origin", List([
      Number(plane.origin.x, "length"),
      Number(plane.origin.y, "length"),
      Number(plane.origin.z, "length")
    ]));
    fields.set("xAxis", List([
      Number(plane.xDirection.x, ""),
      Number(plane.xDirection.y, ""),
      Number(plane.xDirection.z, "")
    ]));
    fields.set("axis", List([
      Number(plane.normal.x, ""),
      Number(plane.normal.y, ""),
      Number(plane.normal.z, "")
    ]));

    final program = switch FeatureGraphProgram.fromFeatures([BlueprintFeature("rib", "rib", fields)], 0, "",
      "rib", "RibFeature") {
        case Ok(p): p;
        case Err(e): throw ParametricError(e);
      };
    return EvaluationResult.fromShape(FeatureGraph.executeShape(program));
  }

  internal static function extractClosedProfile2D(feature:Feature, context:EvaluationContext):{
    plane:Plane,
    outer:Array<LoweredPoint2D>,
    holes:Array<Array<LoweredPoint2D>>
  } {
    if (feature is SketchFeature) {
      final sf:SketchFeature = feature;
      final outer:Array<LoweredPoint2D> = [
        for (pt in PartFeatureSemantics.tessellateSketchPrimitive2D(sf.resolvedPrimitive()))
          {x: pt.x, y: pt.y}
      ];
      final holes:Array<Array<LoweredPoint2D>> = [
        for (cut in sf.cutoutSpecs)
          FeatureGraphProgram.normalizeLoopWinding([
            for (pt in PartFeatureSemantics.tessellateSketchPrimitive2D(cut)) {x: pt.x, y: pt.y}
          ], false)
      ];
      return {plane: sf.plane, outer: outer, holes: holes};
    }

    if (feature is ProfileFeature) {
      final pf:ProfileFeature = feature;
      final geom = pf.geometry();
      final regions = geom.regions();
      if (regions.length != 1) throw ParametricError("profile must enclose exactly one region");
      final outer = FeatureGraphLowerer.sampleCurves(regions[0].outer(), 64).points;
      final holes = [for (h in regions[0].holes()) FeatureGraphLowerer.sampleCurves(h, 64).points];
      return {plane: pf.plane, outer: outer, holes: holes};
    }

    if (feature is ConstrainedSketchFeature) {
      final csf:ConstrainedSketchFeature = feature;
      if (csf.openPath) throw ParametricError("operation requires a closed sketch profile");
      final geom = csf.profileForEvaluation(context);
      final regions = geom.regions();
      if (regions.length != 1) throw ParametricError("sketch must enclose exactly one region");
      final outer = FeatureGraphLowerer.sampleCurves(regions[0].outer(), 64).points;
      final holes = [for (h in regions[0].holes()) FeatureGraphLowerer.sampleCurves(h, 64).points];
      return {plane: geom.plane, outer: outer, holes: holes};
    }

    throw ParametricError("expected a sketch or profile feature");
  }

  internal static function encodePoint2DList(pts:Array<LoweredPoint2D>):Value {
    return List([for (pt in pts) List([Number(pt.x, "length"), Number(pt.y, "length")])]);
  }

  /** The points of an open sketch as a rib follows it: from the free end of the first segment that has one. */
  internal static function openPathPoints(authored:ConstrainedSketch, solved:SolvedSketch):Array<LoweredPoint2D> {
    final scale = LengthUnit.millimetresPerUnit(authored.units);

    final segs:Array<{
      sx:Float,
      sy:Float,
      ex:Float,
      ey:Float,
      isArc:Bool,
      cx:Float,
      cy:Float,
      radius:Float,
      clockwise:Bool
    }> = [];

    for (entity in authored.viewEntities()) {
      if (entity.construction) continue;
      if (entity.kind == "line") {
        final second = entity.second ?? throw ParametricError('line "${entity.id}" missing endpoint');
        final a = solved.point(entity.first);
        final b = solved.point(second);
        segs.push({
          sx: a[0] * scale,
          sy: a[1] * scale,
          ex: b[0] * scale,
          ey: b[1] * scale,
          isArc: false,
          cx: 0.0,
          cy: 0.0,
          radius: 0.0,
          clockwise: false
        });
      } else if (entity.kind == "arc") {
        final second = entity.second ?? throw ParametricError('arc "${entity.id}" missing start');
        final third = entity.third ?? throw ParametricError('arc "${entity.id}" missing end');
        final c = solved.point(entity.first);
        final a = solved.point(second);
        final b = solved.point(third);
        segs.push({
          sx: a[0] * scale,
          sy: a[1] * scale,
          ex: b[0] * scale,
          ey: b[1] * scale,
          isArc: true,
          cx: c[0] * scale,
          cy: c[1] * scale,
          radius: solved.radius(entity.id) * scale,
          clockwise: entity.clockwise
        });
      } else {
        throw ParametricError('open-path rib supports line and arc segments (got "${entity.kind}")');
      }
    }
    if (segs.length == 0) throw ParametricError("open-path sketch has no segments");

    final tol = 1e-5;
    function nearPt(ax:Float, ay:Float, bx:Float, by:Float):Bool {
      final dx = ax - bx;
      final dy = ay - by;
      return dx * dx + dy * dy <= tol * tol;
    }

    function endpointDegree(px:Float, py:Float):Int {
      var deg = 0;
      for (s in segs) {
        if (nearPt(px, py, s.sx, s.sy)) deg++;
        if (nearPt(px, py, s.ex, s.ey)) deg++;
      }
      return deg;
    }

    var startSeg = -1;
    var startRev = false;
    var endCount = 0;
    for (i in 0...segs.length) {
      final s = segs[i];
      if (nearPt(s.sx, s.sy, s.ex, s.ey)) throw ParametricError("open-path contains a zero-length segment");
      final ds = endpointDegree(s.sx, s.sy);
      final de = endpointDegree(s.ex, s.ey);
      if (ds > 2 || de > 2) throw ParametricError("open-path cannot branch");
      if (ds == 1) {
        if (startSeg < 0) {
          startSeg = i;
          startRev = false;
        }
        endCount++;
      }
      if (de == 1) {
        if (startSeg < 0) {
          startSeg = i;
          startRev = true;
        }
        endCount++;
      }
    }
    if (endCount != 2 || startSeg < 0) throw ParametricError("open-path must form one connected open chain");

    final used = [for (_ in segs) false];
    final outPts:Array<LoweredPoint2D> = [];
    var curIdx = startSeg;
    var curRev = startRev;
    final firstSeg = segs[curIdx];
    outPts.push({x: curRev ? firstSeg.ex : firstSeg.sx, y: curRev ? firstSeg.ey : firstSeg.sy});
    var usedCount = 0;

    while (true) {
      used[curIdx] = true;
      usedCount++;
      final s = segs[curIdx];
      final ax = curRev ? s.ex : s.sx;
      final ay = curRev ? s.ey : s.sy;
      final bx = curRev ? s.sx : s.ex;
      final by = curRev ? s.sy : s.ey;
      if (s.isArc) {
        final a0 = Math.atan2(ay - s.cy, ax - s.cx);
        final a1 = Math.atan2(by - s.cy, bx - s.cx);
        final effCw = curRev ? !s.clockwise : s.clockwise;
        var sweep = a1 - a0;
        if (effCw) {
          while (sweep >= 0.0) sweep -= 2.0 * Math.PI;
        } else {
          while (sweep <= 0.0) sweep += 2.0 * Math.PI;
        }
        var steps = Math.ceil((Math.abs(sweep) / (2.0 * Math.PI)) * 64.0);
        if (steps < 4) steps = 4;
        if (steps > 128) steps = 128;
        for (k in 1...(steps + 1)) {
          final ang = a0 + sweep * (k / steps);
          outPts.push({x: s.cx + s.radius * Math.cos(ang), y: s.cy + s.radius * Math.sin(ang)});
        }
      } else {
        outPts.push({x: bx, y: by});
      }

      var nextIdx = -1;
      var nextRev = false;
      for (j in 0...segs.length) {
        if (used[j]) continue;
        if (nearPt(bx, by, segs[j].sx, segs[j].sy)) {
          nextIdx = j;
          nextRev = false;
          break;
        }
        if (nearPt(bx, by, segs[j].ex, segs[j].ey)) {
          nextIdx = j;
          nextRev = true;
          break;
        }
      }
      if (nextIdx < 0) break;
      curIdx = nextIdx;
      curRev = nextRev;
    }

    if (usedCount != segs.length || outPts.length < 2) {
      throw ParametricError("open-path has disconnected segments");
    }
    return outPts;
  }
}
