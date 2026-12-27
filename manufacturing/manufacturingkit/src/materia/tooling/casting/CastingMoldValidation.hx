package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.BoxAlgebra;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.CastingMoldPlan.MoldOpenings;
import materia.tooling.casting.CastingMoldPlan.MoldOptions;
import materia.tooling.casting.CastingMoldPlan.MoldVolumeProfile;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.casting.MoldRegions.MoldVolumeRecords;

/** Full multi-core and single-pocket validation for `CastingMoldPlan`. */
class CastingMoldValidation {
  public static function validate(p:CastingMoldPlan):Void {
    if (ToolingCodec.canonical(p.coreUnits) != ToolingCodec.canonical(CastingMoldSupport.coreUnits(p.document.input,
      p.cores, p.features))) {
      throw "Core units disagree with source feature lineage";
    }
    if (p.construction.match(SinglePocket)) {
      validateSinglePocket(p);
      return;
    }

    FoundationJointQualification.validate(p.document.input, p.options.foundationJointProcesses, p.validation);
    ReplicationJigs.validate(p.document.input, p.options.replicationJigs, p.options.precision, p.validation);
    InterfaceQualification.validate(p.document.input, p.validation);
    InsertQualifications.validateManufacturing(p.document.input.inserts
      .concat([for (row in p.document.input.postCureInserts) row.insert]),
      p.validation);
    InsertQualifications.validateAnchorage(p.document.input.inserts, p.validation);
    if (ToolingCodec.canonical(p.fabrication)
      != ToolingCodec.canonical(materia.tooling.ToolingValidation.ToolingReadiness.evaluate(p.validation))) {
      throw "Stale fabrication readiness";
    }
    if (Math.abs(p.document.setup.fillHeightMm - p.cavity.z - p.cavity.height) > 1e-7
      || p.document.setup.freeboardMm != 0) {
      throw "Box template needs full-height fill and zero freeboard";
    }
    if (ToolingCodec.documentFingerprint(p.document) != p.sourceFingerprint) throw "Stale multi-core mold source";
    materia.tooling.panel.PanelAssemblyPlan.validate(p.panels);
    if (p.supportPanels.length > 0) {
      materia.tooling.panel.PanelAssemblyPlan.validate({
        id: "shared-bridges",
        members: p.supportPanels,
        joints: []
      });
    }
    MoldOptions.copy(p.options);
    if (ToolingCodec.canonical(p.handling) != ToolingCodec.canonical(CastHandling.plan(p.document,
      p.options))) {
      throw "Stale source-derived handling plan";
    }
    DatumFixtures.validate(p);
    final members = Map<String, Bool>();
    function member(id:String):Void {
      materia.tooling.panel.PanelCodec.identifier(id);
      if (members.exists(id)) throw "Duplicate mold member";
      members.set(id, true);
    }
    for (m in p.panels.members.concat(p.supportPanels)) member(m.panel.id);
    for (c in p.cores) {
      member(c.id);
      if (c.layers.length == 0 || c.layers.length > 32) throw "Invalid EPS layers";
      for (id in MoldCores.assemblyMembers(c)) {
        if (id != c.id) member(id);
      }
    }
    for (f in p.formers) member(f.volume.id);
    for (volume in MoldFixtures.allVolumes(p)) member(volume.id);
    for (i in p.document.input.inserts) member(materia.tooling.ToolingIds.derive("insert-", i.id));
    final ruleIds = [for (v in p.validation) v.rule];
    for (strategy in CastingStrategies.resolve(p.document)) {
      if (strategy.strategy == CoreStrategy.ReusableFormer
        && p.document.input.features.filter(feature -> feature.id == strategy.featureId)[0].draft.degrees == 0
        && !ruleIds.contains("tooling.former.draft." + strategy.featureId)) {
        throw "Zero-draft former needs a release validation";
      }
    }
    for (former in p.formers) {
      if (former.featureIds.length == 0
        && former.draftDegrees == 0 && !ruleIds.contains("tooling.former.draft." + former.volume.id)) {
        throw "Zero-draft bed-backing former needs a release validation";
      }
    }
    for (seat in p.options.precision) {
      final source = p.document.input.inserts.filter(i -> i.id == seat.insertId)[0];
      final replication = InterfaceQualification.replicationRequirement(source, seat);
      final replicationChecks =
        p.validation.filter(check -> check.rule == "tooling.precision.replication." + source.id);
      if (replication == null ? replicationChecks.length != 0 : replicationChecks.length != 1
        || ToolingCodec.canonical(replicationChecks[0]) != ToolingCodec.canonical(replication)) {
        throw "Replication requirement differs from source interfaces and process choices";
      }
      final stock = InterfaceQualification.finishingStock(p.document.input, source);
      final decisions = p.validation.filter(decision -> decision.rule == stock.rule);
      if (decisions.length != 1 || ToolingCodec.canonical(decisions[0])
        != ToolingCodec.canonical(stock)) {
        throw "Finishing stock decision differs from source geometry";
      }
      final requests = p.changeRequests.filter(request -> request.id == "allowance-" + seat.insertId);
      if (stock.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass
        ? requests.length != 0 : requests.length != 1 || !requests[0].blockingChecks.contains(stock.rule)) {
        throw "Finishing stock change request differs from source decision";
      }
    }
    for (request in p.changeRequests) {
      for (rule in request.blockingChecks) {
        if (!ruleIds.contains(rule)) throw "Design change references unknown validation rule: " + rule;
      }
    }
    for (feature in p.features) {
      if (feature.kind == UnsupportedFeature
        && !p.validation.any(v -> v.status == "unsupported" && v.affectedIds.contains(feature.featureId))) {
        throw "Unsupported feature needs blocking validation";
      }
    }
    final ids = Map<String, Bool>();
    for (seal in p.seals) {
      member(seal.volume.id);
      if (p.panels.members.count(panel -> panel.panel.id == seal.panelId) != 1
        || p.document.input.inserts.count(insert -> insert.id == seal.insertId) != 1
        || seal.volume.material != SealantStock || seal.materialSpec != p.document
        .recipe.hardware.sealMaterial) {
        throw "Seal disagrees with its receiver, insert or recipe: " + seal.volume.id;
      }
      MoldVolumeRecords.copy(seal.volume);
    }
    for (f in p.features) {
      for (id in f.memberIds) {
        if (!members.exists(id)) throw "Unknown feature tooling member";
      }
      if (ids.exists(f.featureId)
        || (f.memberIds.length == 0 && f.kind != UnsupportedFeature)) {
        throw "Invalid feature ownership";
      }
      ids.set(f.featureId, true);
    }
    for (f in p.document.input.features) {
      if (!ids.exists(f.id)) throw "Unclassified source feature: " + f.id;
    }
    if (p.features.length != p.document.input.features.length) throw "Unexpected feature classification";
    final seen = Map<String, Bool>();
    for (o in p.openings) {
      final key = o.panelId + "/" + o.operationId;
      if (seen.exists(key)) throw "Duplicate mold opening";
      seen.set(key, true);
      if (o.protection != null && o.kind != ToolingOpening) throw "Protected opening must be tooling-sealed";
      if (o.kind == ToolingOpening && o.sealingIds.length == 0) throw "Unsealed tooling opening";
      for (id in o.sealingIds) {
        if (!members.exists(id)) throw "Unknown sealing member";
      }
    }
    for (m in p.panels.members) {
      for (id in m.panel.contactOpenings) {
        if (!seen.exists(m.panel.id
          + "/" + id)) {
          throw "Unclassified mold opening";
        }
      }
    }
    var sealingProfiles:Array<MoldVolumeProfile> =
      [for (seal in p.seals) for (profile in seal.volume.profiles) profile];
    for (f in p.formers) {
      MoldVolumeRecords.copy(f.volume);
      sealingProfiles = sealingProfiles.concat(f.volume.profiles);
    }
    for (core in p.cores) {
      if (core.support.kind == CoreSupportKind.RegisteredFlange && core.support.registrationProfiles.length
        != 1) {
        throw "Registered EPS needs one exact wall sealing profile: " + core.id;
      }
      sealingProfiles = sealingProfiles.concat(core.support.registrationProfiles);
    }
    for (profile in sealingProfiles) {
      final panels = p.panels.members.filter(m -> m.panel.id == profile.panelId);
      if (panels.length != 1) throw "Unknown former sealing panel";
      final operations = panels[0].panel.operations.filter(o -> o.id == profile.operationId);
      if (operations.length != 1 || ToolingCodec.canonical(operations[0].contour)
        != ToolingCodec.canonical(profile.contour) || ToolingCodec.canonical(F.compose(panels[0].pose,
        F.translation(0,
        0,
        operations[0].side == materia.tooling.ToolingEnums.MachiningSide.PositiveZ
        ? panels[0].panel.stock.measuredThickness - operations[0].depth : 0))) != ToolingCodec.canonical(profile.pose)
        || profile.depth != operations[0].depth) {
        throw "Former sealing profile differs from panel operation";
      }
    }
    final exactResin = CastingMoldSupport.requiresRegions(p.document);
    final volumes = MoldFixtures.allVolumes(p);
    final resin = p.fixtures.length == 0 || exactResin ? [] : CastingMoldSupport.resinAtFill(p.document);
    for (volume in volumes) {
      MoldVolumeRecords.copy(volume);
      if (volume.profiles.length > 0
        || volume.regions.length > 0) {
        throw "Neutral datum/resin validation does not support datum profiles or regions";
      }
      for (piece in volume.pieces) {
        for (resinPiece in resin) {
          if (BoxAlgebra.intersection(piece,
            resinPiece) != null) {
            throw "Datum fixture intersects resin: " + volume.id;
          }
        }
      }
    }
    if (exactResin && volumes.length > 0) {
      final kernel = CastingMoldPlanner.geometry;
      if (kernel == null) throw "Exact tooling geometry kernel required: " + p.document.input.id;
      final regions = [for (volume in volumes)
        materia.casting.CastingRegion.Union([for (piece in volume.pieces) MoldRegions.box(piece)])];
      final intersections = kernel.resinIntersections(p.document, regions);
      if (intersections.length != volumes.length) throw "Incomplete datum/resin intersection batch";
      for (index in 0...volumes.length) {
        final value = intersections[index];
        if (!Math.isFinite(value) || value < 0) throw "Invalid datum/resin intersection: " + volumes[index].id;
        if (value > 1e-7) throw "Datum fixture intersects resin: " + volumes[index].id;
      }
    }
  }

  static function validateSinglePocket(plan:CastingMoldPlan):Void {
    InterfaceQualification.validate(plan.document.input, plan.validation);
    FoundationJointQualification.validate(plan.document.input, [], plan.validation);
    InsertQualifications.validateManufacturing(plan.document.input.inserts
      .concat([for (row in plan.document.input.postCureInserts) row.insert]),
      plan.validation);
    InsertQualifications.validateAnchorage(plan.document.input.inserts, plan.validation);
    for (source in plan.document.input.inserts) {
      final stock = InterfaceQualification.finishingStock(plan.document.input, source);
      final checks = plan.validation.filter(check -> check.rule == stock.rule);
      if (checks.length != 1 || ToolingCodec.canonical(checks[0]) != ToolingCodec.canonical(stock))
        throw "Box mold finishing stock decision differs from source geometry: " + source.id;
      final requests = plan.changeRequests.filter(request -> request.id == "allowance-" + source.id);
      if (stock.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass
        ? requests.length != 0 : requests.length != 1 || !requests[0].blockingChecks.contains(stock.rule)) {
        throw "Box mold finishing stock request differs from source geometry: " + source.id;
      }
    }
    if (ToolingCodec.canonical(plan.fabrication)
      != ToolingCodec.canonical(materia.tooling.ToolingValidation.ToolingReadiness.evaluate(plan.validation))) {
      throw "Stale fabrication readiness";
    }
    if (Math.abs(plan.document.setup.fillHeightMm - plan.cavity.z - plan.cavity.height) > 1e-7
      || plan.document.setup.freeboardMm != 0) {
      throw "Box template needs full-height fill and zero freeboard";
    }
    if (ToolingCodec.documentFingerprint(plan.document) != plan.sourceFingerprint) throw "Stale mold document";
    materia.tooling.panel.PanelAssemblyPlan.validate(plan.panels);
    if (plan.cores.length != 1
      || plan.fixtures.length != 1 || plan.panels.members.length != 5) {
      throw "Incomplete single-pocket mold";
    }
    if (plan.supportPanels.length > 0) {
      materia.tooling.panel.PanelAssemblyPlan.validate({
        id: "core-support",
        members: plan.supportPanels,
        joints: []
      });
    }
    for (c in plan.cores) {
      if (c.layers.length != 1) throw "Single-pocket core needs one cutting layer";
      if (CoreSupports.kind(MoldCores.singleBox(c.cavity,
        c.id), plan.cavity) != c.support.kind) {
        throw "Core support disagrees with opening";
      }
      final b = c.layers[0].block;
      final f = MoldCores.singleBox(c.foamEnvelope, c.id);
      final pose = c.layers[0].stockToMold;
      for (size in [b.width, b.depth,
        b.height, f.width, f.depth, f.height]) {
        if (!Math.isFinite(size) || size <= 0) throw "Invalid core block";
      }
      if (b.x != 0 || b.y != 0
        || b.z != 0 || Math.abs(b.width - f.width) + Math.abs(b.depth - f.depth) + Math.abs(b.height - f.height) > 1e-7
        || Math.abs(pose.x - f.x) + Math.abs(pose.y - f.y) + Math.abs(pose.z - f.z) > 1e-7
        || Math.abs(pose.qx) + Math.abs(pose.qy) + Math.abs(pose.qz) > 1e-8
        || Math.abs(Math.abs(pose.qw) - 1) > 1e-8 || false) {
        throw "Invalid ruled core cutting definition";
      }
      CoreSupports.validateCutting(c.layers[0], f, plan.document.recipe);
      CoreSupports.validateFoot(c, plan.document.recipe, plan.cavity);
      final support = c.support;
      if (support.kind == CoreSupportKind.Bridge) {
        final carrier = plan.supportPanels.filter(m -> m.panel.id == materia.tooling.ToolingIds.derive("",
          c.id,
          "-carrier"))[0];
        for (pad in plan.supportPanels) {
          if (pad.panel.id.endsWith("-pad")) {
            final a =
              materia.casting.CastingProfileGeometry.bounds(materia.tooling.panel.PanelContours.outside(carrier.panel));
            final padBounds =
              materia.casting.CastingProfileGeometry.bounds(materia.tooling.panel.PanelContours.outside(pad.panel));
            if (Math.min(carrier.pose.x + a.x + a.width, pad.pose.x + padBounds.x + padBounds.width)
              > Math.max(carrier.pose.x + a.x,
              pad.pose.x + padBounds.x) + 1e-7 && Math.min(carrier.pose.y + a.y + a.height,
              pad.pose.y + padBounds.y + padBounds.height) > Math.max(carrier.pose.y + a.y,
              pad.pose.y + padBounds.y) + 1e-7) {
              throw "Core carrier overlaps bridge pad: " + carrier.panel.id + "/"
                + pad.panel.id;
            }
            if (Math.min(plan.cavity.x + plan.cavity.width, pad.pose.x + padBounds.x + padBounds.width)
              > Math.max(plan.cavity.x,
              pad.pose.x + padBounds.x) + 1e-7 && Math.min(plan.cavity.y + plan.cavity.depth,
              pad.pose.y + padBounds.y + padBounds.height) > Math.max(plan.cavity.y,
              pad.pose.y + padBounds.y) + 1e-7) {
              throw "Bridge pad covers cavity fill opening: " + pad.panel.id;
            }
          }
        }
      }
      if (support.kind != CoreSupportKind.Bridge
        && support.kind != CoreSupportKind.RoutedSocket) {
        throw "Invalid core support kind";
      }
      if (!Math.isFinite(support.adhesiveThickness) || support.adhesiveThickness <= 0
        || !Math.isFinite(support.bondAreaMm2) || support.bondAreaMm2 <= 0) {
        throw "Invalid core bond dimensions";
      }
      for (id in support.panelIds) {
        if (plan.supportPanels.concat(plan.panels.members).count(m -> m.panel.id
          == id) != 1) {
          throw "Missing support panel";
        }
      }
      for (id in support.bondedPanelIds) {
        if (!support.panelIds.contains(id)) throw "Unknown bonded support panel";
      }
      if (support.kind == CoreSupportKind.Bridge && (support.bondedPanelIds.length != 2 || support.panelIds.length != 4
        || support.foot != null || support.socketOperationId != null)) {
        throw "Incomplete bridge";
      }
      if (support.kind == CoreSupportKind.RoutedSocket
        && (support.bondedPanelIds.length != 0 || support.panelIds.length != 1 || support.panelIds[0] != "bed"
        || support.foot == null || support.socketOperationId == null)) {
        throw "Incomplete bed socket";
      }
      final l = c.coveringThickness;
      final cb = MoldCores.singleBox(c.cavity, c.id);
      final bridge = support.kind == CoreSupportKind.Bridge;
      if (!Math.isFinite(l)
        || l < 0 || Math.abs(f.x - cb.x - l) + Math.abs(f.y - cb.y - l) + Math.abs(f.z - cb.z - (bridge
        ? l : 0)) + Math.abs(f.width + 2 * l - cb.width) + Math.abs(f.depth + 2 * l - cb.depth) + Math.abs(f.height + l
        + (bridge ? support.adhesiveThickness : 0) - cb.height) > 1e-7) {
        throw "Core covering does not reproduce cavity";
      }
    }
    for (fixture in plan.fixtures) DatumFixtures.validatePanel(plan, fixture);
    for (opening in plan.openings) {
      if (opening.protection != null
        && opening.kind != ToolingOpening) {
        throw "Protected opening must be tooling-sealed";
      }
    }
    final seen = Map<String, Bool>();
    for (p in MoldOpenings.records(plan)) {
      final key = p.panelId + "/" + p.operationId;
      if (seen.exists(key)) throw "Duplicate penetration";
      seen.set(key, true);
      final members = plan.panels.members.filter(m -> m.panel.id == p.panelId);
      if (members.length != 1
        || !members[0].panel.contactOpenings.contains(p.operationId)) {
        throw "Unknown penetration";
      }
      if (p.kind != OutsideCasting
        && p.kind != InsertSealed && p.kind != CoreSealed) {
        throw "Unsupported penetration class";
      }
      if (p.kind == InsertSealed && (p.insertId == null
        || plan.fixtures.count(f -> f.insertId == p.insertId) != 1)) {
        throw "Unknown sealing insert";
      }
      if (p.kind == InsertSealed) DatumFixtures.validatePanelSeal(plan, p);
      if (p.kind == CoreSealed && (p.coreId == null || plan.cores.count(c -> c.id == p.coreId
        && c.support.socketOperationId == p.operationId) != 1)) {
        throw "Unknown sealing core";
      }
      if (!Math.isFinite(p.sealMargin)
        || p.sealMargin < 0 || p.sealMaterial.trim() == "") {
        throw "Invalid penetration seal";
      }
    }
    for (m in plan.panels.members) {
      for (id in m.panel.contactOpenings) {
        if (!seen.exists(m.panel.id
          + "/" + id)) {
          throw "Unclassified contact opening " + m.panel.id + "/" + id;
        }
      }
    }
  }
}
