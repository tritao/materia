package cadkit.parametric.features;

import cadkit.modeling.Plane;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import cadkit.sketch.ProfileCurve;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.FeatureGraphLowerer.LoweredPoint2D;
import componentkit.FeatureGraphProgram;
import spatialkit.LengthUnit;
import std.collections.ReadonlyArray;
import std.expression.Value;

/**
 * Structural rib solid feature (closed gusset or open-path stiffening web with optional draft)
 * evaluated natively in OCCT through the shared FeatureGraph `RIB` executor.
 */
class RibFeature extends Feature {
  public final section:Feature;
  public final openWeb:Bool;
  public final thickness:Float;
  public final depth:Null<Float>;
  public final draftDeg:Float;
  public final side:String;
  public final reversed:Bool;

  public function new(section:Feature, openWeb:Bool, thickness:Float, depth:Null<Float>,
      draftDeg:Float = 0.0, side:String = "midplane", reversed:Bool = false) {
    super();
    if (!Math.isFinite(thickness) || thickness <= 1e-9) {
      throw new ParametricError("rib thickness must be positive");
    }
    if (!Math.isFinite(draftDeg) || Math.abs(draftDeg) >= 85.0) {
      throw new ParametricError("rib draft angle must be in (-85, 85) degrees");
    }
    if (openWeb && (depth == null || !Math.isFinite(depth) || Math.abs(depth) <= 1e-12)) {
      throw new ParametricError("open-path rib requires nonzero depth");
    }
    this.section = section;
    this.openWeb = openWeb;
    this.thickness = thickness;
    this.depth = depth;
    this.draftDeg = draftDeg;
    this.side = side;
    this.reversed = reversed;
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
        ?? throw new ParametricError("open-path rib requires an open constrained sketch");
      final extracted = extractOpenPath2D(sketchFeat, context);
      plane = extracted.plane;
      final rawDepth = depth ?? throw new ParametricError("open-path rib requires depth");
      final signedDepth = reversed ? -rawDepth : rawDepth;
      fields.set("path", encodePoint2DList(extracted.points));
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

    final program = switch FeatureGraphProgram.fromFeatures([new BlueprintFeature("rib", "rib", fields)], 0, "",
      "rib", "RibFeature") {
        case Ok(p): p;
        case Err(e): throw new ParametricError(e);
      };
    return EvaluationResult.fromShape(BlueprintCompiler.executeSingleProgramShape(program));
  }

  @:allow(cadkit.parametric.features.HelixFeature)
  static function extractClosedProfile2D(feature:Feature, context:EvaluationContext):{
    plane:Plane,
    outer:Array<LoweredPoint2D>,
    holes:Array<Array<LoweredPoint2D>>
  } {
    if (feature is SketchFeature) {
      final sf:SketchFeature = feature;
      final outer:Array<LoweredPoint2D> = switch sf.profile {
        case "rectangle":
          final hw = sf.width.value * 0.5;
          final hh = sf.height.value * 0.5;
          [{x: -hw, y: -hh}, {x: hw, y: -hh}, {x: hw, y: hh}, {x: -hw, y: hh}];
        case "circle":
          [for (pt in FeatureGraphProgram.tessellateCircle(sf.width.value)) {x: pt.x, y: pt.y}];
        case "rounded-rectangle":
          final r = sf.radius?.value ?? 0.0;
          [
            for (pt in FeatureGraphProgram.tessellateRoundedRect(sf.width.value, sf.height.value, r))
              {x: pt.x, y: pt.y}
          ];
        case "slot":
          [for (pt in FeatureGraphProgram.tessellateSlot(sf.width.value, sf.height.value)) {x: pt.x, y: pt.y}];
        case other:
          throw new ParametricError('unsupported sketch profile "$other"');
      };
      return {plane: sf.plane, outer: outer, holes: []};
    }

    if (feature is ProfileFeature) {
      final pf:ProfileFeature = feature;
      final geom = pf.geometry();
      final regions = geom.regions();
      if (regions.length != 1) throw new ParametricError("profile must enclose exactly one region");
      final outer = sampleProfileLoop(regions[0].outer(), 64);
      final holes = [for (h in regions[0].holes()) sampleProfileLoop(h, 64)];
      return {plane: pf.plane, outer: outer, holes: holes};
    }

    if (feature is ConstrainedSketchFeature) {
      final csf:ConstrainedSketchFeature = feature;
      if (csf.openPath) throw new ParametricError("operation requires a closed sketch profile");
      final geom = csf.profileForEvaluation(context);
      final regions = geom.regions();
      if (regions.length != 1) throw new ParametricError("sketch must enclose exactly one region");
      final outer = sampleProfileLoop(regions[0].outer(), 64);
      final holes = [for (h in regions[0].holes()) sampleProfileLoop(h, 64)];
      return {plane: geom.plane, outer: outer, holes: holes};
    }

    throw new ParametricError("expected a sketch or profile feature");
  }

  @:allow(cadkit.parametric.features.HelixFeature)
  static function encodePoint2DList(pts:Array<LoweredPoint2D>):Value {
    return List([for (pt in pts) List([Number(pt.x, "length"), Number(pt.y, "length")])]);
  }

  static function sampleProfileLoop(curves:ReadonlyArray<ProfileCurve>, arcSegments:Int):Array<LoweredPoint2D> {
    final pts:Array<LoweredPoint2D> = [];
    final segs = arcSegments < 8 ? 8 : arcSegments;
    for (curve in curves) {
      if (curve.through != null) {
        final through = curve.through;
        for (i in 0...(through.length - 1)) pts.push({x: through[i].x, y: through[i].y});
      } else if (curve.center != null) {
        final c = curve.center;
        final steps = Math.max(4, Math.ceil(Math.abs(curve.sweep) / (2.0 * Math.PI) * segs)).toInt();
        for (i in 0...steps) {
          final angle = curve.startAngle + curve.sweep * (i / steps);
          pts.push({x: c.x + curve.radius * Math.cos(angle), y: c.y + curve.radius * Math.sin(angle)});
        }
      } else {
        pts.push({x: curve.start.x, y: curve.start.y});
      }
    }
    return pts;
  }

  static function extractOpenPath2D(feature:ConstrainedSketchFeature, context:EvaluationContext):{
    plane:Plane,
    points:Array<LoweredPoint2D>
  } {
    if (!feature.openPath) throw new ParametricError("expected an open_path constrained sketch");
    final solved = feature.solvedForEvaluation(context);
    final plane = feature.workplaneForEvaluation(context);
    final authored = feature.sketch();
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
        final second = entity.second ?? throw new ParametricError('line "${entity.id}" missing endpoint');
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
        final second = entity.second ?? throw new ParametricError('arc "${entity.id}" missing start');
        final third = entity.third ?? throw new ParametricError('arc "${entity.id}" missing end');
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
        throw new ParametricError('open-path rib supports line and arc segments (got "${entity.kind}")');
      }
    }
    if (segs.length == 0) throw new ParametricError("open-path sketch has no segments");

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
      if (nearPt(s.sx, s.sy, s.ex, s.ey)) throw new ParametricError("open-path contains a zero-length segment");
      final ds = endpointDegree(s.sx, s.sy);
      final de = endpointDegree(s.ex, s.ey);
      if (ds > 2 || de > 2) throw new ParametricError("open-path cannot branch");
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
    if (endCount != 2 || startSeg < 0) throw new ParametricError("open-path must form one connected open chain");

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
      throw new ParametricError("open-path has disconnected segments");
    }
    return {plane: plane, points: outPts};
  }
}
