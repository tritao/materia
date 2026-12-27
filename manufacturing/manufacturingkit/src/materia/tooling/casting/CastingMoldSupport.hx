package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.BoxAlgebra;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldPlan.CastingCoreUnit;
import materia.tooling.casting.CastingMoldPlan.CastingMoldCore;
import materia.tooling.casting.CastingMoldPlan.CastingMoldOptions;
import materia.tooling.casting.CastingMoldPlan.DesignChangeKind;
import materia.tooling.casting.CastingMoldPlan.FeatureTooling;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.MoldFormer;
import materia.tooling.casting.CastingMoldPlan.MoldOpening;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.casting.MoldPanels.RaisedWalls;

/** Box/region geometry helpers, source queries, plan seeding, ownership ordering, and change-request helpers. */
class CastingMoldSupport {
  public static function sourceSupport(input:CastingToolingInput):Array<materia.tooling.ToolingValidation>
    return CastingBoxSupport.check(input,
      "tooling.feature.box-geometry",
      false).concat(InsertQualifications.check(input.inserts));

  public static function envelope(d:ToolingDocument):MoldBox {
    var rows = d.input.envelope;
    if (rows.length != 1 || rows[0].profile.length != 4) throw "Multi-core box template needs one rectangular envelope";
    var e = rows[0], xs = [for (p in e.profile) p.x], ys = [for (p in e.profile) p.y];
    std.Comparison.sort(xs);
    std.Comparison.sort(ys);
    for (p in e.profile) {
      if ((p.x != xs[0]
        && p.x != xs[3]) || (p.y != ys[0] && p.y != ys[3])) {
        throw "Nonrectangular envelope unsupported by box template";
      }
    }
    return box(xs[3] - xs[0],
      ys[3] - ys[0],
      e.height,
      F.compose(d.setup.sourceToMold, F.compose(e.pose, F.translation((xs[0] + xs[3]) / 2, (ys[0] + ys[3]) / 2, 0))));
  }

  public static function shellBounds(document:ToolingDocument):MoldBox {
    var region = MoldRegions.envelope(document), pieces = MoldRegions.boxes(region);
    if (pieces != null && pieces.length == 1 && document.input.envelope.length == 1
      && document.input.envelope[0].profile.length == 4) {
      return envelope(document);
    }
    return MoldRegions.exactBounds(region, document.input.id);
  }

  public static function insertStockBounds(document:ToolingDocument, id:String):MoldBox {
    var region = MoldRegions.insert(document, id), boxes = MoldRegions.boxes(region);
    return boxes != null && boxes.length == 1 ? boxes[0] : MoldRegions.exactBounds(region, id);
  }

  public static function insertBox(document:ToolingDocument, id:String):MoldBox {
    var matches = document.input.inserts.filter(insert -> insert.id == id);
    if (matches.length != 1) throw "Expected one source insert: " + id;
    var insert = matches[0], dimensions = InsertBodies.box(insert.body, id);
    return box(dimensions.width,
      dimensions.depth,
      dimensions.height,
      F.compose(document.setup.sourceToMold, insert.pose));
  }

  public static function featureBox(d:ToolingDocument, f:materia.casting.CastingFeature):MoldBox {
    var boxes = MoldRegions.boxes(MoldRegions.feature(d, f.id));
    if (boxes == null || boxes.length != 1) throw "Unsupported non-box finished cavity: " + f.id;
    return boxes[0];
  }

  public static function box(width:Float, depth:Float, height:Float, pose:AssemblyFrame):MoldBox {
    var points = [];
    for (x in [-width / 2,
      width / 2]) {
      for (y in [-depth / 2, depth / 2]) {
        for (z in [0.0, height]) {
          points.push(F.transformPoint(pose,
            x,
            y,
            z));
        }
      }
    }
    var loX = Math.POSITIVE_INFINITY,
      loY = Math.POSITIVE_INFINITY,
      loZ = Math.POSITIVE_INFINITY,
      hiX = Math.NEGATIVE_INFINITY,
      hiY = Math.NEGATIVE_INFINITY,
      hiZ = Math.NEGATIVE_INFINITY;
    for (p in points) {
      loX = Math.min(loX, p.x);
      loY = Math.min(loY, p.y);
      loZ = Math.min(loZ, p.z);
      hiX = Math.max(hiX, p.x);
      hiY = Math.max(hiY, p.y);
      hiZ = Math.max(hiZ, p.z);
    }
    for (p in points) {
      if (Math.min(Math.abs(p.x - loX), Math.abs(p.x - hiX)) > 1e-7 || Math.min(Math.abs(p.y - loY),
        Math.abs(p.y - hiY)) > 1e-7 || Math.min(Math.abs(p.z - loZ),
        Math.abs(p.z - hiZ)) > 1e-7) {
        throw "Box mold needs axis-aligned setup geometry";
      }
    }
    return {x: loX, y: loY, z: loZ, width: hiX - loX, depth: hiY - loY, height: hiZ - loZ};
  }

  public static function volume(b:MoldBox):Float return b.width * b.depth * b.height;

  public static function clipped(a:MoldBox, b:MoldBox):MoldBox {
    var x = Math.max(a.x, b.x), y = Math.max(a.y, b.y), z = Math.max(a.z, b.z);
    var out = {
      x: x,
      y: y,
      z: z,
      width: Math.min(a.x + a.width, b.x + b.width) - x,
      depth: Math.min(a.y + a.depth, b.y + b.depth) - y,
      height: Math.min(a.z + a.height, b.z + b.height) - z
    };
    if (out.width <= 0 || out.depth <= 0 || out.height <= 0) throw "Feature misses casting envelope";
    return out;
  }

  public static function resinAtFill(document:ToolingDocument):Array<MoldBox> {
    var body = MoldRegions.boxes(MoldRegions.envelope(document));
    if (body == null) throw "Box resin query does not support source envelope: " + document.input.id;
    var wetted:Array<MoldBox> = [];
    for (piece in body) {
      var clippedHeight = Math.min(piece.height, document.setup.fillHeightMm - piece.z);
      if (clippedHeight > 0) {
        wetted.push({
          x: piece.x,
          y: piece.y,
          z: piece.z,
          width: piece.width,
          depth: piece.depth,
          height: clippedHeight
        });
      }
    }
    return BoxAlgebra.subtract(wetted, [for (feature in document.input.features) featureBox(document, feature)]);
  }

  public static function canPlanRegions(d:ToolingDocument):Bool {
    if (CastingMoldPlanner.geometry == null) return false;
    var strategies = CastingStrategies.resolve(d);
    shellBounds(d);
    for (feature in d.input.features) {
      if (feature.kind == CastingFeatureKind.InsertRecess) continue;
      if (feature.draft.degrees > 0 && materia.casting.CastingDraftSections.unsupportedReason(d.input.envelope,
        feature) != null) {
        return false;
      }
      var region = MoldRegions.feature(d, feature.id);
      if (MoldRegions.boxes(region) == null) {
        var selected = strategies.filter(strategy -> strategy.featureId == feature.id);
        if (selected.length != 1) return false;
        if (selected[0].strategy == CoreStrategy.SacrificialEPS) {
          if (!MoldCoreLayers.supported(region, feature.id)) return false;
        } else if (selected[0].strategy != CoreStrategy.ReusableFormer
          || selected[0].withdrawal == null || !MoldFormerAccess.supported(d,
          feature,
          selected[0].withdrawal)) {
          return false;
        }
      }
    }
    return true;
  }

  public static function requiresRegions(d:ToolingDocument):Bool {
    var body = MoldRegions.boxes(MoldRegions.envelope(d));
    return body == null || body.length != 1 || d.input.inserts.any(insert -> MoldRegions.boxes(MoldRegions.insert(d,
      insert.id)) == null) || materia.casting.CastingCavities.derive(d.input.envelope,
      d.input.features).any(cavity -> !materia.casting.CastingCavities.supportsBoxes(cavity));
  }

  public static function reservedDifference(source:materia.casting.CastingRegion,
      cuts:Array<materia.casting.CastingRegion>):materia.casting.CastingRegion {
    var boxes = MoldRegions.boxes(source), boxCuts:Array<MoldBox> = [], other:Array<materia.casting.CastingRegion> = [];
    for (cut in cuts) {
      var pieces = MoldRegions.boxes(cut);
      if (pieces == null) other.push(cut);
      else boxCuts = boxCuts.concat(pieces);
    }
    var material = source;
    if (boxes != null) {
      var retained = BoxAlgebra.coalesce(BoxAlgebra.subtract(boxes, boxCuts));
      if (retained.length == 0) return materia.casting.CastingRegion.Difference(source, [source]);
      material = materia.casting.CastingRegion.Union([for (box in retained) MoldRegions.box(box)]);
    } else if (boxCuts.length > 0) {
      material = materia.casting.CastingRegion.Difference(source,
        [for (box in boxCuts) MoldRegions.box(box)]);
    }
    var bounds = materia.casting.CastingRegionBounds.box(material);
    if (bounds == null) return material;
    other = other.filter(cut -> {
      var limit = materia.casting.CastingRegionBounds.box(cut);
      return limit != null && BoxAlgebra.intersection(bounds, limit) != null;
    });
    return other.length == 0 ? material : materia.casting.CastingRegion.Difference(material, other);
  }

  public static function bedPostObstacles(d:ToolingDocument):Null<Array<MoldBox>> {
    var body = MoldRegions.boxes(MoldRegions.envelope(d));
    if (body == null) return null;
    var voids:Array<MoldBox> = [];
    for (feature in d.input.features) {
      if (feature.kind != CastingFeatureKind.InsertRecess) {
        var boxes = MoldRegions.boxes(MoldRegions.feature(d, feature.id));
        if (boxes != null) voids = voids.concat(boxes);
      }
    }
    var obstacles = BoxAlgebra.subtract(body, voids);
    for (insert in d.input.inserts) {
      var bounds = materia.casting.CastingRegionBounds.box(MoldRegions.insert(d, insert.id));
      if (bounds == null) return null;
      obstacles.push(bounds);
    }
    return obstacles;
  }

  public static function formerRegion(former:MoldFormer):materia.casting.CastingRegion return materia.casting.CastingRegion.Union([for (piece in former.volume
    .pieces) MoldRegions.box(piece)].concat(former.volume.regions));

  public static function seed(d:ToolingDocument,
      o:CastingMoldOptions,
      e:MoldBox,
      b:MoldBox,
      geometryChecks:Array<materia.tooling.ToolingValidation>,
      walls:RaisedWalls = RaisedWalls.EastWest):CastingMoldPlan {
    var r = d.recipe;
    var shell = MoldPanels.box(b, r, walls), panels = shell.panels;
    var openings:Array<MoldOpening> = [for (p in shell.penetrations) {
      panelId: p.panelId,
      operationId: p.operationId, kind: ExteriorOpening, sealingIds: [], protection: null, sealSpec: p.sealMaterial
    }];
    return {
      construction: SharedBridges,
      handling: CastHandling.plan(d, o),
      id: materia.tooling.ToolingIds.derive("", d.input.id, "-mold"),
      document: d,
      sourceFingerprint: ToolingCodec.documentFingerprint(d),
      options: o,
      envelope: e,
      cavity: b,
      panels: panels,
      supportPanels: [],
      cores: [],
      coreUnits: [],
      formers: [],
      seals: [],
      fixtures: [],
      features: [],
      openings: openings,
      hardware: [],
      changeRequests: [],
      validation: geometryChecks,
      fabrication: {ready: false, blockingRules: []}
    };
  }

  public static function ownershipOrder(features:Array<materia.casting.CastingFeature>,
      strategies:Array<materia.tooling.casting.CastingStrategies.ResolvedFeatureStrategy>):Array<materia.casting.CastingFeature> {
    var ordered = features.copy();
    ordered.sort((a,
      b) -> {
        var aa = strategies.filter(v -> v.featureId == a.id), bb = strategies.filter(v -> v.featureId == b.id);
        var ap = aa.length == 0 ? 0 : aa[0].priority, bp = bb.length == 0 ? 0 : bb[0].priority;
        return ap == bp ? std.Comparison.compare(a.id, b.id) : std.Comparison.compare(bp, ap);
      });
    return ordered;
  }

  public static function coreUnits(input:CastingToolingInput,
      cores:Array<CastingMoldCore>,
      ?allocations:Array<FeatureTooling>):Array<CastingCoreUnit> {
    var groups = new Map<String, CastingCoreUnit>();
    for (core in cores) {
      var sourceIds = [core.featureId];
      if (allocations != null) {
        for (allocation in allocations) {
          if (allocation.kind == EPSFeature
            && allocation.memberIds.contains(core.id)
            && !sourceIds.contains(allocation.featureId)) {
            sourceIds.push(allocation.featureId);
          }
        }
      }
      var sources = input.features.filter(feature -> sourceIds.contains(feature.id));
      if (sources.length != sourceIds.length) throw "Core has no unique source feature: " + core.id;
      for (source in sources) {
        var parent = source.id;
        var group = groups.get(parent);
        if (group == null) {
          group = {id: materia.tooling.ToolingIds.derive("core-unit-", parent), featureId: parent, coreIds: []};
          groups.set(parent, group);
        }
        if (!group.coreIds.contains(core.id)) group.coreIds.push(core.id);
      }
    }
    var result = [for (group in groups) group];
    for (group in result) {
      std.Comparison.sort(group.coreIds);
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }

  public static function request(p:CastingMoldPlan,
      id:String,
      kind:DesignChangeKind,
      ids:Array<String>,
      message:String,
      rule:String,
      unsupported:Bool = false):Void {
    var check:materia.tooling.ToolingValidation = unsupported ? {
      rule: rule,
      affectedIds: ids.copy(),
      status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
      severity: materia.tooling.ToolingDiagnostic.ToolingSeverity.Error,
      message: message,
      evidence: []
    } : materia.tooling.ToolingValidation.ToolingReadiness.pending(rule, ids, message);
    requestDecision(p, id, kind, check);
  }

  public static function requestDecision(p:CastingMoldPlan,
      id:String,
      kind:DesignChangeKind,
      check:materia.tooling.ToolingValidation):Void {
    p.changeRequests.push({
      id: materia.tooling.ToolingIds.derive("", id),
      kind: kind,
      sourceIds: check.affectedIds.copy(),
      reason: check.message,
      blockingChecks: [check.rule]
    });
    var existing = p.validation.filter(item -> item.rule == check.rule);
    if (existing.length == 0) p.validation.push(check);
    else if (existing.length != 1 || ToolingCodec.canonical(existing[0])
      != ToolingCodec.canonical(check)) {
      throw "Conflicting design-change validation: " + check.rule;
    }
  }
}
