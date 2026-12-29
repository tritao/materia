package materia.tooling.process;

import materia.tooling.ToolingCodec;
import materia.tooling.ToolingValidation;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.process.CastingProcessSpec;
import materia.tooling.process.FillAnalysis;
import materia.casting.CastingInput;
import materia.tooling.process.CastingProcessSpec.CastabilityLimits;
import materia.tooling.process.CastingProcessSpec.CompoundThicknessLimit;
import materia.tooling.process.CastingProcessSpec.ProcessSpecs;
import materia.tooling.process.FillAnalysis.FillAssessment;
import materia.tooling.process.FillAnalysis.FillPanel;
import materia.tooling.process.FillAnalysis.FillReport;
import materia.tooling.process.FillAnalysis.FillSourceSettings;

/** Native exact fill at the same critical levels used by the box path. */
typedef ExactFillBackend = (CastingMoldPlan, FillSourceSettings) -> FillAssessment;

typedef ExactAggregateBackend = (CastingMoldPlan, CastabilityLimits) -> AggregateGate.AggregateReport;

typedef CastingProcessReport = {
  var sourceFingerprint:String;
  var processFingerprint:String;
  var spec:CastingProcessSpec;
  var fill:Null<FillReport>;
  var pour:Null<PourPlanning.PourAssessment>;
  var compound:ToolingValidation;
  var sections:Null<OrthogonalSections.OrthogonalSectionReport>;
  var castability:CastabilityAnalysis.CastabilityReport;
  var aggregate:Null<AggregateGate.AggregateReport>;
  var validation:Array<ToolingValidation>;
  var fabrication:materia.tooling.ToolingValidation.FabricationReadiness;
}

/** One source-bound fill, geometric screening and supplier-datasheet pass. */
class CastingProcessAnalysis {
  public static function analyze(p:CastingMoldPlan,
      raw:CastingProcessSpec,
      gravityMps2:Float,
      ?fabrication:materia.tooling.export.FabricationSpec,
      ?exactFill:ExactFillBackend,
      ?exactAggregate:ExactAggregateBackend):CastingProcessReport {
    CastingMoldPlanner.validate(p);
    if (fabrication != null) fabrication = materia.tooling.export.FabricationSpec.FabricationSpecs.copy(fabrication);
    final spec = ProcessSpecs.copy(raw);
    if (spec.recipeFingerprint
      != ToolingCodec.recipeFingerprint(p.document.recipe)) {
      throw "Stale process recipe fingerprint";
    }
    final sourceFingerprint = CastingMoldPlanner.fingerprint(p);
    final fingerprint = CastingProcessAnalysis.fingerprint(p, spec, gravityMps2, fabrication);
    final projection = FillTooling.project(p);
    final panels:Array<FillPanel> = [for (member in p.panels.members.concat(p.supportPanels)) {
      final bounds =
        materia.casting.CastingProfileGeometry.bounds(materia.tooling.panel.PanelContours.outside(member.panel));
      var bottom = Math.POSITIVE_INFINITY;
      for (x in [bounds.x, bounds.x + bounds.width]) {
        for (y in [bounds.y, bounds.y + bounds.height]) {
          for (z in [
            0.0,
            member.panel.stock.measuredThickness
          ]) {
            bottom = Math.min(bottom,
              materia.assembly.AssemblyFrames.transformPoint(member.pose, x, y, z).z);
          }
        }
      }
      {
        id: member.panel.id, bottomMm: Math.max(p.envelope.z, bottom)
      };
    }];
    final fillSettings:FillSourceSettings = {
      sourceFingerprint: sourceFingerprint,
      processFingerprint: fingerprint,
      cores: [for (c in p.cores) {
        id: c.id, geometry: c.cavity
      }],
      densityKgM3: p.document.recipe.mixDensityKgM3,
      gravityMps2: gravityMps2,
      pourRateMm3PerSecond: spec.pourRateMm3PerSecond,
      maximumAirEscapeWidthMm: spec.maximumAirEscapeWidthMm,
      extraLevels: [],
      fillObstructions: projection.blockers,
      panels: panels
    };
    final geometry = materia.tooling.casting.CastingSourceRegions.derive(p.document);
    final pourGeometry = materia.tooling.casting.CastingSourceRegions.derive(p.document);
    var fillAssessment:FillAssessment;
    if (pourGeometry.regions == null) {
      fillAssessment = exactFill == null ? {
        report: null,
        validation: materia.tooling.casting.CastingSourceRegions.checks(pourGeometry, "process.fill.geometry")
      }
        : exactFill(p, fillSettings);
    }
    else {
      fillAssessment = FillAnalysis.assessRegions(pourGeometry, p.document.setup.fillHeightMm, fillSettings);
    }
    if (projection.unsupportedIds.length > 0) {
      fillAssessment.validation.push(FillAnalysis.check("process.fill.tooling-projection",
        projection.unsupportedIds,
        Unsupported,
        "Exact tooling projection is unavailable for these members.",
        []));
    }
    final fill = fillAssessment.report;
    final sectionAssessment = OrthogonalSections.assessRegions(geometry, sourceFingerprint);
    final sections = sectionAssessment.report;
    var aggregate:Null<AggregateGate.AggregateReport> = null;
    if (exactAggregate != null) {
      aggregate = exactAggregate(p, spec.castability);
      if (aggregate.sourceFingerprint != sourceFingerprint || ToolingCodec.canonical(aggregate.limits)
        != ToolingCodec.canonical(spec.castability)) {
        throw "Stale aggregate wall geometry or mix-design limits";
      }
    } else if (sections != null) {
      aggregate = AggregateGate.fromSections(p.document,
        sourceFingerprint,
        spec.castability,
        sections);
    }
    if (aggregate != null) aggregate = AggregateGate.withFill(p.document.input.id, aggregate, fill);
    final castability = CastabilityAnalysis.analyze(p.document,
      spec,
      {
        fill: fill,
        sections: sections,
        expectedSourceFingerprint: sourceFingerprint,
        expectedProcessFingerprint: fingerprint,
        plannerChecks: p.validation,
        aggregate: aggregate
      });
    final pour = fill == null ? null : PourPlanning.analyze(p.document.input.id, fill, spec.mixComposition, spec.mixer);
    var compound = compoundCheck(p.document.input.id, spec, sections, pour, fabrication);
    if (compound.status == Unsupported && sections == null) {
      final ids = compound.affectedIds.copy();
      for (finding in sectionAssessment.validation) {
        if (finding.status == Unsupported) {
          for (id in finding.affectedIds) {
            final owner = id;
            if (!ids.contains(owner)) ids.push(owner);
          }
        }
      }
      std.Comparison.sort(ids);
      compound = {
        rule: compound.rule,
        affectedIds: ids,
        status: compound.status,
        severity: compound.severity,
        message: compound.message,
        evidence: compound.evidence
      };
    }
    var checks = p.validation.concat(fillAssessment.validation).concat(sectionAssessment.validation)
      .concat(castability.validation);
    if (pour != null) checks = checks.concat(pour.validation);
    checks.push(compound);
    final unique:Map<String, ToolingValidation> = [];
    for (check in checks) {
      final previous = unique.get(check.rule);
      if (previous != null && ToolingCodec.canonical(previous)
        != ToolingCodec.canonical(check)) {
        throw "Conflicting process validation: " + check.rule;
      }
      unique.set(check.rule, check);
    }
    checks = [for (check in unique) check];
    checks.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return {
      sourceFingerprint: sourceFingerprint,
      processFingerprint: fingerprint,
      spec: spec,
      fill: fill,
      pour: pour,
      compound: compound,
      sections: sections,
      castability: castability,
      aggregate: aggregate,
      validation: checks,
      fabrication: materia.tooling.ToolingValidation.ToolingReadiness.evaluate(checks)
    };
  }

  public static function fingerprint(p:CastingMoldPlan,
      raw:CastingProcessSpec,
      gravityMps2:Float,
      ?fabrication:materia.tooling.export.FabricationSpec):String {
    if (!Math.isFinite(gravityMps2) || gravityMps2 <= 0) throw "Invalid process gravity";
    return ToolingCodec.digest({
      source: CastingMoldPlanner.fingerprint(p),
      spec: ProcessSpecs.copy(raw),
      gravityMps2: gravityMps2,
      fabrication: fabrication == null ? null : {
        resinReference: fabrication.resinReference,
        adhesiveContainsEPS: fabrication.adhesiveContainsEPS
      }
    });
  }

  public static function compoundPending(sourceId:String):ToolingValidation return FillAnalysis.check("process.compound.datasheet",
    [sourceId],
    Pending,
    "Declare the production compound datasheet, its section/layer thickness and mass-per-lift limits, and the pour schedule.",
    []);

  /** A certified diameter interval is enough to evaluate a section limit.
   * This does not make the box-only section/junction solvers support other geometry. */
  public static function sectionLimit(lowerMm:Float, upperMm:Float, limit:CompoundThicknessLimit):{
    status:ToolingCheckStatus,
    message:String
  } {
    if (!Math.isFinite(lowerMm + upperMm)
      || lowerMm < 0 || upperMm < lowerMm || upperMm <= 0) {
      throw "Invalid certified section interval";
    }
    return switch limit {
      case Unresolved(reason):
        {status: Pending, message: reason};
      case Layer(_):
        {status: Pending, message: "A layer limit requires the continuous pour/lift schedule, not a section diameter"};
      case Section(maximum):
        if (lowerMm > maximum + 1e-7) {
          status: Fail, message: "Section exceeds the compound datasheet"
        };
        else if (upperMm > maximum + 1e-7) {
          status: Pending, message: "Section interval refinement at the datasheet threshold"
        };
        else {
          status: Pass, message: "Certified section upper bound meets the declared maximum"
        };
    };
  }

  public static function compoundCheck(sourceId:String,
      raw:CastingProcessSpec,
      sections:Null<OrthogonalSections.OrthogonalSectionReport>,
      pour:Null<PourPlanning.PourAssessment>,
      fabrication:Null<materia.tooling.export.FabricationSpec>):ToolingValidation {
    final spec = ProcessSpecs.copy(raw);
    final missing:Array<String> = [];
    final failures:Array<String> = [];
    final unsupported:Array<String> = [];
    final notes:Array<String> = [];
    final evidence:Array<String> = [];
    final ids = [sourceId];
    final schedule = pour?.schedule;
    switch spec.compound.reference {
      case Unresolved(reason):
        missing.push(reason);
      case Known(reference):
        evidence.push(reference);
        if (fabrication == null) missing.push("Fabrication compound identity");
        else if (reference != fabrication.resinReference)
          failures.push("Compound datasheet and fabrication name different resin systems");
        if (spec.mixComposition != null && reference != spec.mixComposition
          .compoundReference) {
          failures.push("Compound datasheet and weighed mix name different resin systems");
        }
    }
    switch spec.compound.thickness {
      case Unresolved(reason):
        missing.push(reason);
      case Section(maximum):
        if (sections == null) {
          unsupported.push("Exact non-box maximum section is unsupported");
        }
        else {
          final bound = sections.junction;
          for (id in bound.witnessSourceIds) {
            if (!ids.contains(id)) ids.push(id);
          }
          notes.push("Section diameter "
            + bound.lowerDiameterMm + ".." + bound.upperDiameterMm + " mm; datasheet maximum " + maximum + " mm");
          final section = sectionLimit(bound.lowerDiameterMm, bound.upperDiameterMm, spec.compound.thickness);
          if (section.status == Fail) failures.push(section.message);
          else if (section.status == Pending) missing.push(section.message);
        }
      case Layer(maximum):
        if (schedule == null) {
          missing.push("Mixer and batch level ranges");
        }
        else {
          final layer = schedule.batches[schedule.batches.length - 1].upperHeightMm - schedule.batches[0].lowerHeightMm;
          notes.push("Continuous poured layer "
            + layer + " mm; datasheet maximum " + maximum + " mm. Mixer batches are not separate cured lifts");
          if (layer > maximum + 1e-7) failures.push("Poured layer exceeds the compound datasheet");
        }
    }
    switch spec.compound.maximumMassPerLiftKg {
      case Unresolved(reason):
        missing.push(reason);
      case Known(maximum):
        if (pour == null) {
          missing.push("Exact pour quantity");
        }
        else {
          final mass = pour.totalMixMassKg;
          notes.push("Continuous lift mass " + mass
            + " kg; datasheet maximum " + maximum + " kg. No cooling or cure pause is inferred between mixer batches");
          if (mass > maximum + 1e-7) failures.push("Lift mass exceeds the compound datasheet");
        }
    }
    std.Comparison.sort(ids);
    final status:ToolingCheckStatus = if (failures.length
      > 0) Fail else if (unsupported.length > 0) Unsupported else if (missing.length > 0) Pending else Pass;
    if (missing.length > 0) notes.push("Missing inputs: " + missing.join("; "));
    return FillAnalysis.check("process.compound.datasheet",
      ids,
      status,
      failures.concat(unsupported).concat(notes).join(". "),
      evidence);
  }
}
