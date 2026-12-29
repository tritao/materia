package materia.tooling.process;

import materia.casting.BoxAlgebra;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingIds;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.process.FillAnalysis.FillBoundary;

enum abstract SectionAxis(String) to String {
  var X = "x";
  var Y = "y";
  var Z = "z";
}

typedef PlanarSectionSpan = {
  var id:String;
  var axis:SectionAxis;
  var startMm:Float;
  var endMm:Float;
  var thicknessMm:Float;
  var areaMm2:Float;
  var volumeMm3:Float;
  var lowerSourceIds:Array<String>;
  var upperSourceIds:Array<String>;

  /** Exact material strips, not the arbitrary boxes left by subtraction. */
  var strips:Array<MoldBox>;
}

typedef OrthogonalSectionReport = {
  var sourceFingerprint:String;
  var geometryFingerprint:String;
  var spans:Array<PlanarSectionSpan>;
  var mixVolumeMm3:Float;
  var coveredVolumeByAxisMm3:Array<{axis:SectionAxis, volumeMm3:Float}>;

  /** Exact scalar for a rectangular solid. Nonrectangular geometry uses the junction interval. */
  var maximumInscribedThicknessMm:Null<Float>;

  var junction:JunctionThickness.JunctionThicknessReport;

  var validation:Array<ToolingValidation>;
}

typedef OrthogonalSectionAssessment = {
  var report:Null<OrthogonalSectionReport>;
  var validation:Array<ToolingValidation>;
}

private typedef SectionRayCell = {
  var axis:Int;
  var u:Int;
  var v:Int;
  var u0:Float;
  var u1:Float;
  var v0:Float;
  var v1:Float;
}

/** Coordinate-compressed rays span the entire material interval between opposite
 * physical faces. Boolean partition sizes are never mistaken for wall thickness.
 */
class OrthogonalSections {
  public static function sourceSupport(input:materia.tooling
    .casting.CastingToolingInput):Array<ToolingValidation> return materia.tooling.casting.CastingBoxSupport.check(input,
    "process.sections.geometry");
  public static function assessSource(document:materia.tooling.ToolingDocument,
      sourceFingerprint:String):OrthogonalSectionAssessment return assessRegions(materia.tooling
    .casting.CastingSourceRegions.derive(document),
    sourceFingerprint);

  public static function assessRegions(geometry:materia.tooling.casting.CastingSourceRegions.CastingBoxRegions,
      sourceFingerprint:String):OrthogonalSectionAssessment {
    final checks = materia.tooling.casting.CastingSourceRegions.checks(geometry, "process.sections.geometry");
    final regions = geometry.regions;
    if (regions == null) return {report: null, validation: checks};
    final report = analyze(geometry.sourceId, sourceFingerprint, regions.resin, regions.boundaries);
    final validation = report.validation.concat(checks);
    final merged:OrthogonalSectionReport = {
      sourceFingerprint: report.sourceFingerprint,
      geometryFingerprint: report.geometryFingerprint,
      spans: report.spans,
      mixVolumeMm3: report.mixVolumeMm3,
      coveredVolumeByAxisMm3: report.coveredVolumeByAxisMm3,
      maximumInscribedThicknessMm: report.maximumInscribedThicknessMm,
      junction: report.junction,
      validation: validation
    };
    return {report: merged, validation: validation.copy()};
  }

  static inline final EPS = 1e-7;

  static function lo(b:MoldBox, a:Int):Float return if (a == 0) b.x else if (a == 1) b.y else b.z;

  static function size(b:MoldBox, a:Int):Float return if (a == 0) b.width else if (a == 1) b.depth else b.height;

  static function values(boxes:Array<MoldBox>, axis:Int):Array<Float> {
    final all:Array<Float> = [];
    for (b in boxes) {
      all.push(lo(b, axis));
      all.push(lo(b, axis) + size(b, axis));
    }
    std.Comparison.sort(all);
    final out:Array<Float> = [];
    for (v in all) {
      if (out.length == 0 || v - out[out.length - 1] > EPS) out.push(v);
    }
    return out;
  }

  static function owners(boundaries:Array<FillBoundary>,
      cell:SectionRayCell,
      plane:Float,
      lower:Bool,
      sourceId:String):Array<String> {
    final ids:Array<String> = [];
    for (b in boundaries) {
      final face = lo(b.box, cell.axis) + (lower ? size(b.box, cell.axis) : 0);
      if (Math.abs(face - plane) > EPS || lo(b.box, cell.u) > cell.u0 + EPS
        || lo(b.box, cell.u) + size(b.box, cell.u) < cell.u1 - EPS
        || lo(b.box, cell.v) > cell.v0 + EPS
        || lo(b.box, cell.v) + size(b.box, cell.v) < cell.v1 - EPS) {
        continue;
      }
      if (!ids.contains(b.id)) ids.push(b.id);
    }
    if (ids.length == 0) ids.push(sourceId);
    std.Comparison.sort(ids);
    return ids;
  }

  public static function analyze(sourceId:String,
      sourceFingerprint:String,
      region:Array<MoldBox>,
      boundaries:Array<FillBoundary>):OrthogonalSectionReport {
    ToolingIds.validate(sourceId);
    if (region.length == 0 || region.length > 2048 || boundaries.length > 512) throw "Invalid section geometry count";
    final canonical = region.copy();
    canonical.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
    for (boundary in boundaries) ToolingIds.validate(boundary.id);
    for (b in canonical.concat([for (boundary in boundaries) boundary.box])) {
      for (value in [b.x, b.y, b.z, b.width, b.depth, b.height]) {
        if (!Math.isFinite(value)) throw "Invalid section box";
      }
      if (b.width <= EPS || b.depth <= EPS || b.height <= EPS) throw "Invalid section box";
    }
    final boxes = BoxAlgebra.subtract(canonical, []);
    final result:Array<PlanarSectionSpan> = [];
    final coverage:Array<{
      axis:SectionAxis,
      volumeMm3:Float
    }> = [];
    final volume = BoxAlgebra.volume(boxes);
    final axes:Array<SectionAxis> = [X, Y, Z];
    for (axis in 0...3) {
      final u = (axis + 1) % 3;
      final v = (axis + 2) % 3;
      final us = values(boxes.concat([for (boundary in boundaries) boundary.box]),
        u);
      final vs = values(boxes.concat([for (boundary in boundaries) boundary.box]),
        v);
      if ((us.length - 1.0) * (vs.length - 1) * boxes.length > 10000000) throw "Orthogonal section work limit exceeded";
      final spans = Map<String, SpanAccum>();
      var total = 0.0;
      for (i in 0...us.length - 1) {
        for (j in 0...vs.length - 1) {
          final u0 = us[i];
          final u1 = us[i + 1];
          final v0 = vs[j];
          final v1 = vs[j + 1];
          final intervals:Array<{start:Float, end:Float}> = [];
          for (b in boxes) {
            if (lo(b, u) <= u0 + EPS && lo(b, u) + size(b, u) >= u1 - EPS && lo(b, v) <= v0 + EPS && lo(b,
              v) + size(b,
              v) >= v1 - EPS) {
              intervals.push({
                start: lo(b, axis),
                end: lo(b, axis) + size(b, axis)
              });
            }
          }
          intervals.sort((a,
            b) -> a.start == b.start ? std.Comparison.compare(a.end, b.end) : std.Comparison.compare(a.start, b.start));
          final runs:Array<{start:Float, end:Float}> = [];
          for (interval in intervals) {
            if (runs.length == 0 || interval.start > runs[runs.length - 1].end + EPS) {
              runs.push({
                start: interval.start,
                end: interval.end
              });
            }
            else {
              final last = runs[runs.length - 1];
              runs[runs.length - 1] = {start: last.start, end: Math.max(last.end, interval.end)};
            }
          }
          final cell:SectionRayCell = {axis: axis, u: u, v: v, u0: u0, u1: u1, v0: v0, v1: v1};
          for (run in runs) {
            final lower = owners(boundaries, cell, run.start, true, sourceId);
            final upper = owners(boundaries, cell, run.end, false, sourceId);
            final key = ToolingCodec.canonical({
              axis: axes[axis],
              start: run.start,
              end: run.end,
              lower: lower,
              upper: upper
            });
            var span = spans.get(key);
            if (span == null) {
              final keyHash = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(key)).toHex();
              span = SpanAccum(ToolingIds.derive("section-",
                keyHash.slice(keyHash.startIndex(), keyHash.utf8Bytes().textIndex(20))),
                axes[axis],
                run.start,
                run.end,
                lower,
                upper);
              spans.set(key, span);
            }
            final origin = [0.0, 0.0, 0.0];
            final extent = [0.0, 0.0, 0.0];
            origin[axis] = run.start;
            origin[u] = u0;
            origin[v] = v0;
            extent[axis] = run.end - run.start;
            extent[u] = u1 - u0;
            extent[v] = v1 - v0;
            final area = (u1 - u0) * (v1 - v0);
            final amount = area * (run.end - run.start);
            span.areaMm2 += area;
            span.volumeMm3 += amount;
            total += amount;
            span.strips.push({
              x: origin[0],
              y: origin[1],
              z: origin[2],
              width: extent[0],
              depth: extent[1],
              height: extent[2]
            });
          }
        }
      }
      if (Math.abs(total - volume) > Math.max(1e-6, volume * 1e-10)) throw "Section rays do not cover the mix volume";
      coverage.push({axis: axes[axis], volumeMm3: total});
      for (span in spans) result.push(span.toRecord());
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final minimum = [for (a in 0...3) values(boxes, a)[0]];
    final maximum = [for (a in 0...3) {
      final x = values(boxes, a);
      x[x.length - 1];
    }];
    final w = maximum[0] - minimum[0];
    final d = maximum[1] - minimum[1];
    final h = maximum[2] - minimum[2];
    final rectangular = Math.abs(w * d * h - volume) <= Math.max(1e-6, volume * 1e-10);
    final junction = JunctionThickness.analyze(sourceId, sourceFingerprint, boxes, boundaries);
    return {
      sourceFingerprint: sourceFingerprint,
      geometryFingerprint: ToolingCodec.digest({spans: result, volumeMm3: volume}),
      spans: result,
      mixVolumeMm3: volume,
      coveredVolumeByAxisMm3: coverage,
      maximumInscribedThicknessMm: rectangular ? Math.min(w, Math.min(d, h)) : null,
      junction: junction,
      validation: [
        FillAnalysis.check("process.sections.planar-coverage",
          [sourceId],
          ToolingCheckStatus.Pass,
          "Opposing-face material intervals cover the exact resin volume independently on all three axes.",
          [sourceFingerprint]),
        FillAnalysis.check("process.sections.junction-thickness",
          [sourceId],
          junction.converged ? ToolingCheckStatus.Pass : ToolingCheckStatus.Pending,
          "Largest inscribed diameter bounded by exposed-face distance: " + junction.lowerDiameterMm
          + ".." + junction.upperDiameterMm
          + " mm. Numerical geometry convergence does not qualify junction heat flow.",
          [sourceFingerprint])
      ]
    };
  }
}

private class SpanAccum {
  public var thicknessMm:Float;
  public var areaMm2:Float;
  public var volumeMm3:Float;
  public var strips:Array<MoldBox>;

  public function new(public var id:String,
      public var axis:SectionAxis,
      public var startMm:Float,
      public var endMm:Float,
      public var lowerSourceIds:Array<String>,
      public var upperSourceIds:Array<String>) {
    this.thicknessMm = endMm - startMm;
    this.areaMm2 = 0;
    this.volumeMm3 = 0;
    this.strips = [];
  }

  public function toRecord():PlanarSectionSpan return {
    id: id,
    axis: axis,
    startMm: startMm,
    endMm: endMm,
    thicknessMm: thicknessMm,
    areaMm2: areaMm2,
    volumeMm3: volumeMm3,
    lowerSourceIds: lowerSourceIds,
    upperSourceIds: upperSourceIds,
    strips: strips
  };
}
