package materia.tooling.process;

import materia.casting.Box3;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingValidation;
import materia.tooling.process.CastingProcessSpec.CastabilityLimits;

enum abstract AggregateGapKind(String) to String {
  var Wall = "wall-or-rib";
  var FlowPassage = "flow-passage";
  var SteelCover = "steel-cover";
  var SteelSpacing = "steel-clear-spacing";
  var WithinAssembly = "within-insert-assembly";
}

typedef AggregateBoundary = {
  var ids:Array<String>;
  var featureIds:Array<String>;
  var assemblyIds:Array<String>;
  var insert:Bool;
  var tooling:Bool;
}

typedef AggregateGap = {
  var id:String;
  var kind:AggregateGapKind;
  var first:AggregateBoundary;
  var second:AggregateBoundary;
  var featurePair:Array<String>;
  var sourceIds:Array<String>;
  var measuredMm:Float;
  var axis:Null<OrthogonalSections.SectionAxis>;
  /** Location envelope, not a fabricated closest-point witness or solid. */
  var region:Box3;
  var method:String;
  var witness:Null<{first:{x:Float, y:Float, z:Float}, second:{x:Float, y:Float, z:Float}}>;
}

typedef AggregateFinding = {
  var gap:AggregateGap;
  var requiredMm:Float;
}
typedef AggregateGroup = {
  var kind:AggregateGapKind;
  var featurePair:Array<String>;
  var sourceIds:Array<String>;
  var minimumMeasuredMm:Float;
  var requiredMm:Null<Float>;
  var witnessCount:Int;
  var region:Box3;
  var status:ToolingCheckStatus;
  var criterion:String;
}
typedef AggregateReport = {
  var sourceFingerprint:String;
  var limits:CastabilityLimits;
  var gaps:Array<AggregateGap>;
  var failures:Array<AggregateFinding>;
  var groups:Array<AggregateGroup>;
  var validation:Array<ToolingValidation>;
}

/** Aggregate-related recipe terms; these are not full reinforced-concrete code checks. */
class AggregateGate {
  public static function kinds():Array<AggregateGapKind> return [
    Wall,
    FlowPassage,
    SteelCover,
    SteelSpacing,
    WithinAssembly
  ];

  public static function classes(a:AggregateBoundary, b:AggregateBoundary):Array<AggregateGapKind> {
    if (a.insert && b.insert) {
      final owners = a.assemblyIds.copy();
      for (id in b.assemblyIds) {
        if (!owners.contains(id)) owners.push(id);
      }
      return owners.length == 1 ? [WithinAssembly] : [SteelSpacing];
    }
    if (a.insert || b.insert) return [SteelCover];
    // A permanent resin wall also carries a process clearance when bounded by
    // forming tooling. The flow threshold never weakens the structural wall threshold.
    return a.tooling || b.tooling ? [Wall, FlowPassage] : [Wall];
  }

  public static function required(kind:AggregateGapKind, limits:CastabilityLimits):Null<Float> {
    final dg = limits.maximumAggregateSizeMm;
    if (dg == null) return null;
    return switch kind {
      case Wall:
        dg * limits.minimumWallAggregateRatio;
      case FlowPassage:
        limits.minimumPassageAggregateRatio == null ? null : dg * limits.minimumPassageAggregateRatio;
      case SteelCover:
        dg + limits.steelAggregateMarginMm;
      case SteelSpacing:
        Math.max(dg + limits.steelAggregateMarginMm, dg * limits.steelSpacingAggregateRatio);
      case WithinAssembly:
        null;
      default:
        throw "Unknown aggregate rule class";
    };
  }

  public static function captureLimit(limits:CastabilityLimits):Float {
    var result = 0.0;
    for (kind in kinds()) {
      final value = required(kind, limits);
      if (value != null) result = Math.max(result, value);
    }
    return result;
  }

  public static function withFill(sourceId:String,
      report:AggregateReport, fill:Null<FillAnalysis.FillReport>):AggregateReport {
    final coverage = report.validation.filter(row -> row.rule.startsWith("process.castability.aggregate-coverage."));
    final result = evaluate(sourceId, report.sourceFingerprint, report.limits, report.gaps, fill, coverage);
    return result;
  }

  public static function rule(kind:AggregateGapKind):String return switch kind {
    case Wall:
      "process.castability.minimum-wall";
    case FlowPassage:
      "process.castability.minimum-passage";
    case SteelCover:
      "process.castability.steel-cover";
    case SteelSpacing:
      "process.castability.steel-spacing";
    case WithinAssembly:
      "process.castability.assembly-recess";
    default:
      throw "Unknown aggregate rule class";
  };

  public static function pairs(a:AggregateBoundary, b:AggregateBoundary):Array<Array<String>> {
    final result:Array<Array<String>> = [];
    final seen = Map<String, Bool>();
    for (first in a.featureIds) {
      for (second in b.featureIds) {
        final pair = [first, second];
        std.Comparison.sort(pair);
        final key = ToolingCodec.canonical(pair);
        if (!seen.exists(key)) {
          seen.set(key, true);
          result.push(pair);
        }
      }
    }
    result.sort((left, right) -> std.Comparison.compare(ToolingCodec.canonical(left), ToolingCodec.canonical(right)));
    return result;
  }

  public static function fromSections(document:materia.tooling.ToolingDocument,
      sourceFingerprint:String,
      limits:CastabilityLimits,
      sections:OrthogonalSections.OrthogonalSectionReport):AggregateReport {
    function boundary(ids:Array<String>):AggregateBoundary {
      final owners:Array<String> = [];
      var steel = false;
      var tooling = false;
      for (feature in document.input.features) {
        if (ids.contains(feature.id)
          && feature.kind != materia.casting.CastingFeature.CastingFeatureKind.InsertRecess) {
          tooling = true;
        }
      }
      for (feature in document.input.features) {
        if (ids.contains(feature.id)
          && feature.kind == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess) {
          steel = true;
          if (feature.owner != null && !owners.contains(feature.owner)) owners.push(feature.owner);
        }
      }
      return {ids: ids.copy(), featureIds: ids.copy(), assemblyIds: owners, insert: steel, tooling: tooling};
    }
    final gaps:Array<AggregateGap> = [];
    for (span in sections.spans) {
      for (region in materia.casting.BoxAlgebra.coalesce(span.strips)) {
        final a = boundary(span.lowerSourceIds);
        final b = boundary(span.upperSourceIds);
        final ids = a.ids.copy();
        for (id in b.ids) {
          if (!ids.contains(id)) ids.push(id);
        }
        std.Comparison.sort(ids);
        for (kind in classes(a, b)) {
          for (featurePair in pairs(a, b)) {
            final draft:AggregateGap = {
              id: "gap",
              kind: kind,
              first: a,
              second: b,
              featurePair: featurePair,
              sourceIds: ids,
              measuredMm: span.thicknessMm,
              axis: span.axis,
              region: region,
              method: "Exact merged opposing-face material span",
              witness: null
            };
            final draftDigest = ToolingCodec.digest(draft);
            final gap:AggregateGap = {
              id: "aggregate-gap-" + draftDigest.slice(draftDigest.startIndex(), draftDigest.utf8Bytes().textIndex(24)),
              kind: draft.kind,
              first: draft.first,
              second: draft.second,
              featurePair: draft.featurePair,
              sourceIds: draft.sourceIds,
              measuredMm: draft.measuredMm,
              axis: draft.axis,
              region: draft.region,
              method: draft.method,
              witness: draft.witness
            };
            gaps.push(gap);
          }
        }
      }
    }
    return evaluate(document.input.id, sourceFingerprint, limits, gaps);
  }

  /** The identity a gap's group is kept and ordered by. */
  static function groupKey(kind:AggregateGapKind, featurePair:Array<String>):String {
    final identity:Array<Any> = [kind, featurePair];
    return ToolingCodec.canonical(identity);
  }

  static function envelope(a:Box3, b:Box3):Box3 {
    final x = Math.min(a.x, b.x);
    final y = Math.min(a.y, b.y);
    final z = Math.min(a.z, b.z);
    return {
      x: x,
      y: y,
      z: z,
      width: Math.max(a.x + a.width, b.x + b.width) - x,
      depth: Math.max(a.y + a.depth, b.y + b.depth) - y,
      height: Math.max(a.z + a.height, b.z + b.height) - z
    };
  }

  /** Same-assembly gaps have no spacing floor. Their recess access uses the
   * existing exact fill topology, including owner-attributed trapped pockets. */
  public static function evaluate(sourceId:String,
      sourceFingerprint:String,
      limits:CastabilityLimits,
      gaps:Array<AggregateGap>,
      ?fill:FillAnalysis.FillReport,
      ?coverage:Array<ToolingValidation>):AggregateReport {
    final sorted = gaps.copy();
    sorted.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final grouped = Map<String, GroupAccum>();
    final failures:Array<AggregateFinding> = [];
    for (gap in sorted) {
      final key = groupKey(gap.kind, gap.featurePair);
      var group = grouped.get(key);
      final minimum = required(gap.kind, limits);
      if (group == null) {
        group = GroupAccum(gap.kind,
          gap.featurePair.copy(),
          gap.measuredMm,
          minimum,
          gap.region,
          if (gap.kind == WithinAssembly) "Open access to bulk resin; narrow recess criterion "
          + (if (limits.maximumAggregateSizeMm == null) "unresolved" else '${limits.maximumAggregateSizeMm}')
          + " mm; no spacing floor on an open assembly gap" else "Minimum finished-resin clearance");
        grouped.set(key, group);
      }
      group.minimumMeasuredMm = Math.min(group.minimumMeasuredMm, gap.measuredMm);
      group.witnessCount++;
      group.region = envelope(group.region, gap.region);
      for (id in gap.sourceIds) {
        if (!group.sourceIds.contains(id)) group.sourceIds.push(id);
      }
      if (minimum != null && gap.measuredMm < minimum - 1e-7) failures.push({gap: gap, requiredMm: minimum});
      if (gap.kind == WithinAssembly) {
        if (fill == null) {
          group.status = Pending;
        }
        else {
          final owners = gap.first
            .assemblyIds.concat(gap.second.assemblyIds).concat(gap.first.featureIds).concat(gap.second.featureIds);
          if (fill.trappedPockets.any(pocket -> pocket.sourceIds.any(id -> owners.contains(id)))) {
            group.status = Fail;
          }
        }
      } else if (minimum == null) group.status = Pending;
      else if (gap.measuredMm < minimum - 1e-7) group.status = Fail;
    }
    final accums = [for (group in grouped) group];
    if (coverage == null) coverage = [];
    for (group in accums) {
      if (group.status != Fail
        && coverage.any(check -> check.affectedIds.any(id -> group.sourceIds.contains(id)))) {
        group.status = Unsupported;
      }
    }
    for (group in accums) std.Comparison.sort(group.sourceIds);
    final groups:Array<AggregateGroup> = [for (group in accums) group.toRecord()];
    groups.sort((a, b) -> std.Comparison.compare(groupKey(a.kind, a.featurePair),
      groupKey(b.kind, b.featurePair)));
    final checks:Array<ToolingValidation> = [];
    for (kind in kinds()) {
      final rows = groups.filter(group -> group.kind == kind);
      final failed = rows.filter(group -> group.status == Fail);
      final pending = rows.filter(group -> group.status == Pending);
      final unsupported = rows.filter(group -> group.status == Unsupported);
      final ids:Array<String> = [];
      for (group in failed) {
        for (id in group.sourceIds) {
          if (!ids.contains(id)) ids.push(id);
        }
      }
      std.Comparison.sort(ids);
      var status = if (failed.length
        > 0) Fail else if (unsupported.length > 0) Unsupported else if (pending.length > 0) Pending else Pass;
      if (kind != WithinAssembly && required(kind, limits) == null) status = Pending;
      if (kind == WithinAssembly && fill == null && rows.length > 0) status = Pending;
      checks.push(FillAnalysis.check(rule(kind),
        ids.length == 0 ? [sourceId] : ids,
        status,
        failed.length + " failing feature pairs; " + rows.length + " measured pairs for " + kind + ". " + (kind
        == WithinAssembly
        ? "No aggregate flow-passage floor applies within one insert assembly; exact fill topology checks bulk access."
        : "Required " + required(kind,
        limits) + " mm. See aggregate-groups.csv; per-witness data remains attached."),
        limits.evidence));
    }
    return {
      sourceFingerprint: sourceFingerprint,
      limits: limits,
      gaps: sorted,
      failures: failures,
      groups: groups,
      validation: checks.concat(coverage)
    };
  }
}

private class GroupAccum {
  public var sourceIds:Array<String>;
  public var witnessCount:Int;
  public var status:ToolingCheckStatus;

  public function new(public var kind:AggregateGapKind,
      public var featurePair:Array<String>,
      public var minimumMeasuredMm:Float,
      public var requiredMm:Null<Float>,
      public var region:Box3,
      public var criterion:String) {
    this.sourceIds = [];
    this.witnessCount = 0;
    this.status = Pass;
  }

  public function toRecord():AggregateGroup return {
    kind: kind,
    featurePair: featurePair,
    sourceIds: sourceIds,
    minimumMeasuredMm: minimumMeasuredMm,
    requiredMm: requiredMm,
    witnessCount: witnessCount,
    region: region,
    status: status,
    criterion: criterion
  };
}
