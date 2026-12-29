package materia.tooling.casting;

import materia.casting.InsertManufacturing;
import materia.casting.InsertManufacturing.InsertManufacturingCodec;
import materia.casting.InsertManufacturing.InsertInspection;
import materia.casting.InsertManufacturing.InsertHoleRoute;
import materia.casting.HoleClearanceBudget.HoleClearanceBudgets;
import materia.casting.InterfaceRequirement.InterfaceRoute;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;
import materia.tooling.ToolingValidation;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingValidation.ToolingReadiness;

enum abstract InsertOperationKind(String) to String {
  var CutStock = "cut-stock";
  var MachineBlank = "machine-blank";
  var Drill = "drill";
  var TransferDrill = "transfer-drill";
  var Tap = "tap";
  var Deburr = "deburr";
  var Clean = "clean";
  var PrepareBondSurface = "prepare-bond-surface";
  var FitAnchors = "fit-anchors";
  var Inspect = "inspect";
  var MachineInterface = "machine-interface";
  var GrindInterface = "grind-interface";
  var ReplicateInterface = "replicate-interface";
  var AdjustInterface = "adjust-interface";
}

enum abstract InsertOperationStage(String) to String {
  var BeforeCasting = "before-casting";
  var AfterCasting = "after-casting";
}

enum abstract InsertInspectionStage(String) to String {
  var BeforeCasting = "before-casting";
  var AfterCasting = "after-casting";
  var Undecided = "undecided";
}

enum abstract InsertInspectionKind(String) to String {
  var MaterialIdentity = "material-identity";
  var BlankDimensions = "blank-dimensions";
  var HolePosition = "hole-position";
  var ThreadGauge = "thread-gauge";
  var FaceFlatness = "face-flatness";
  var BondSurface = "bond-surface";
}

typedef InsertInspectionRequirement = {
  /** A checklist key scoped to this insert, not a global tooling member ID. */
  var key:String;
  var kind:InsertInspectionKind;
  var sourceIds:Array<String>;
  var stage:InsertInspectionStage;
  var declared:Bool;
  /** Null means the inspection's limit is not declared or is non-numerical.
   * A declared dimensional inspection always has a strictly positive limit.
   */
  var toleranceMm:Null<Float>;
}

typedef InsertOperationRecord = {
  var id:String;
  var kind:InsertOperationKind;
  var stage:InsertOperationStage;
  var sourceIds:Array<String>;
}

typedef InsertMountHoleReport = {
  var holeId:String;
  var componentPath:String;
  var componentFingerprint:String;
  var connectorId:String;
  var route:Null<InsertHoleRoute>;
  var beforeCastingMarginMm:Null<Float>;
  var transferMarginMm:Null<Float>;
  var missingInputs:Array<String>;
  var status:ToolingCheckStatus;
  var message:String;
}

typedef InsertManufacturingJob = {
  var insertId:String;
  var specification:InsertManufacturing;
  var holeBudgets:Array<InsertMountHoleReport>;
  var operations:Array<InsertOperationRecord>;
  var inspectionRequirements:Array<InsertInspectionRequirement>;
  var validation:Array<ToolingValidation>;
}

/** Source choices generate the shop sequence. An undecided hole produces no
 * drilling operation; neither geometry nor a fixture screw decides its route.
 */
class InsertManufacturingPlan {
  public static function record(job:InsertManufacturingJob):std.json.JsonValue
    return materia.project.CanonicalJson.toJsonValue({
      insertId: job.insertId,
      specification: InsertManufacturingCodec.record(job.specification),
      holeBudgets: job.holeBudgets,
      operations: job.operations,
      inspectionRequirements: job.inspectionRequirements,
      validation: job.validation
    });

  public static function build(insert:CastingToolingInsert):InsertManufacturingJob {
    final spec = switch insert.origin {
      case Fabricated(manufacturing):
        InsertManufacturingCodec.snapshot(InsertManufacturingCodec.record(manufacturing));
      case Catalogue(_):
        throw "A catalogue insert is not a fabricated manufacturing job: " + insert.id;
    };
    InsertManufacturingCodec.references(spec, insert.holes, insert.interfaces);
    if (spec.material.grade != insert.material.grade) throw "Insert manufacturing grade differs from source stock";
    var operations:Array<InsertOperationRecord> = [];
    final missing:Array<String> = [];
    function add(suffix:String,
        kind:InsertOperationKind, stage:InsertOperationStage, ids:Array<String>):Void operations.push({
          id: materia.tooling.ToolingIds.derive("make-", insert.id, "-" + suffix),
          kind: kind,
          stage: stage,
          sourceIds: ids
        });
    add("cut", CutStock, InsertOperationStage.BeforeCasting, [insert.id]);
    add("blank", MachineBlank, InsertOperationStage.BeforeCasting, [insert.id]);
    if (spec.processReference is Unresolved(reason)) {
      missing.push(reason);
    }
    final holes = insert.holes.copy();
    holes.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (hole in holes) {
      final routes = spec.holeRoutes.filter(choice -> choice.holeId == hole.id);
      if (routes.length == 0) {
        missing.push("hole route " + hole.id);
        continue;
      }
      final stage = routes[0].route
        == InsertHoleRoute.BeforeCasting ? InsertOperationStage.BeforeCasting : InsertOperationStage.AfterCasting;
      final holeHash = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(hole.id)).toHex();
      final suffix = holeHash.slice(holeHash.startIndex(), holeHash.utf8Bytes().textIndex(12));
      add("drill-" + suffix, stage == InsertOperationStage.BeforeCasting ? Drill : TransferDrill, stage, [hole.id]);
      if (hole.thread != null) add("tap-" + suffix, Tap, stage, [hole.id]);
    }
    final requirements = insert.interfaces.copy();
    requirements.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (requirement in requirements) {
      final kind:Null<InsertOperationKind> = switch requirement.route {
        case InterfaceRoute.Machined:
          MachineInterface;
        case InterfaceRoute.Ground:
          GrindInterface;
        case InterfaceRoute.Replicated:
          ReplicateInterface;
        case InterfaceRoute.AdjustedAtAssembly:
          AdjustInterface;
        case InterfaceRoute.AsSupplied, InterfaceRoute.AsCast:
          null;
        default:
          throw "Unknown source finishing route";
      };
      if (kind != null) {
        final reqHash = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(requirement.id)).toHex();
        add("finish-" + reqHash.slice(reqHash.startIndex(), reqHash.utf8Bytes().textIndex(12)),
          kind,
          InsertOperationStage.AfterCasting,
          [requirement.id]);
      }
    }
    add("deburr", Deburr, InsertOperationStage.BeforeCasting, [insert.id]);
    add("clean", Clean, InsertOperationStage.BeforeCasting, [insert.id]);
    add("bond", PrepareBondSurface, InsertOperationStage.BeforeCasting, [insert.id]);
    if (insert.anchorage is Bolted(_, anchors)) {
      for (anchor in anchors) {
        final anchorHash = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(anchor.id)).toHex();
        add("anchor-" + anchorHash.slice(anchorHash.startIndex(), anchorHash.utf8Bytes().textIndex(12)),
          FitAnchors,
          InsertOperationStage.BeforeCasting,
          [anchor.id, anchor.holeId]);
      }
    }
    add("inspect", Inspect, InsertOperationStage.BeforeCasting, [insert.id]);
    final finishing = operations.filter(operation -> operation.kind == MachineInterface
      || operation.kind == GrindInterface || operation.kind == ReplicateInterface || operation.kind == AdjustInterface);
    operations = operations.filter(operation -> operation.stage
      == InsertOperationStage.BeforeCasting).concat(finishing).concat(operations.filter(operation -> operation.stage
      == InsertOperationStage.AfterCasting && !finishing.contains(operation)));
    final hasPostCastOperations = operations.any(operation -> operation.stage
      == InsertOperationStage.AfterCasting);
    if (hasPostCastOperations) {
      add("post-deburr", Deburr, InsertOperationStage.AfterCasting, [insert.id]);
      add("post-clean", Clean, InsertOperationStage.AfterCasting, [insert.id]);
      add("post-inspect", Inspect, InsertOperationStage.AfterCasting, [insert.id]);
    }
    final inspections = inspectionRequirements(spec, insert);
    for (inspection in inspections) {
      if (!inspection.declared) missing.push("inspection " + inspection.key);
    }
    final validation:Array<ToolingValidation> = [];
    final holeBudgets = mountingHoleReports(spec);
    for (report in holeBudgets) {
      final rule = mountingRule(insert.id, report.holeId);
      validation.push(report.status == ToolingCheckStatus.Pending ? ToolingReadiness.pending(rule,
        [insert.id],
        report.message) : check(rule,
        insert.id,
        report.status,
        report.message));
    }
    final fit = materia.casting.InsertBlankFit.assess(insert.body,
      spec.blank);
    final blankRule = "fabrication.insert.blank." + insert.id;
    switch fit {
      case Unselected:
        validation.push(ToolingReadiness.pending(blankRule,
          [insert.id],
          "Select the insert's actual blank stock and its part-to-stock frame."));
      case Fits:
        validation.push(check(blankRule,
          insert.id,
          ToolingCheckStatus.Pass,
          "Nominal blank contains the raw insert; stock receipt and inspection remain separate."));
      case Invalid(reason):
        validation.push(check(blankRule, insert.id, ToolingCheckStatus.Fail, reason));
      case Unsupported(reason):
        validation.push(check(blankRule, insert.id, ToolingCheckStatus.Unsupported, reason));
    }
    final planRule = "fabrication.insert.plan." + insert.id;
    validation.push(missing.length == 0 ? check(planRule,
      insert.id,
      ToolingCheckStatus.Pass,
      "Manufacturing routes, process reference and inspection limits are declared.")
      : ToolingReadiness.pending(planRule,
      [insert.id],
      "Declare " + missing.join("; ") + "."));
    validation.push(ToolingReadiness.pending("fabrication.insert.inspection." + insert.id,
      [insert.id],
      "Execute and record the pre-cast inspections before the insert enters the mold; a planned checklist is not a result."));
    if (hasPostCastOperations) {
      validation.push(ToolingReadiness.pending("fabrication.insert.final-inspection." + insert.id,
        [insert.id],
        "Execute and record inspection after post-cast finishing and drilling before service assembly."));
    }
    final unresolved = holes.filter(hole -> !spec.holeRoutes.any(choice -> choice.holeId == hole.id));
    final geometryRule = "fabrication.insert.hole-geometry." + insert.id;
    validation.push(unresolved.length > 0 ? ToolingReadiness.pending(geometryRule,
      [insert.id],
      "Declare the manufacturing stage of source holes before qualifying pre-cast insert geometry.")
      : check(geometryRule,
      insert.id,
      ToolingCheckStatus.Pass,
      "Pre-cast geometry uses only the holes declared before casting; service geometry includes the final hole set."));
    validation.push(finishGeometry(insert));
    return {
      insertId: insert.id,
      specification: spec,
      holeBudgets: holeBudgets,
      operations: operations,
      inspectionRequirements: inspections,
      validation: validation
    };
  }

  public static function mountingRule(insertId:String,
      holeId:String):String return "fabrication.insert.mounting-hole." + insertId + "." + holeId;

  public static function mountingHoleReports(spec:InsertManufacturing):Array<InsertMountHoleReport> {
    final reports:Array<InsertMountHoleReport> = [];
    for (requirement in spec.mountingRequirements) {
      final assessed = HoleClearanceBudgets.assess(requirement.budget);
      var route:Null<InsertHoleRoute> = null;
      var status:ToolingCheckStatus = ToolingCheckStatus.Pending;
      var missing:Array<String> = [];
      var message = "";
      switch HoleClearanceBudgets.choose(requirement.budget, requirement.permittedRoutes) {
        case UsePreCast(margin):
          route = InsertHoleRoute.BeforeCasting;
          status = ToolingCheckStatus.Pass;
          message = "Pre-cast drilling closes the nominal bolt-clearance budget with "
            + margin + " mm remaining margin.";
        case UseTransfer(margin):
          route = InsertHoleRoute.TransferAfterCasting;
          status = ToolingCheckStatus.Pass;
          message = "Transfer drilling through the aligned part closes the nominal budget with "
            + margin + " mm remaining margin.";
        case ProposeTransfer(inputs):
          route = InsertHoleRoute.TransferAfterCasting;
          missing = inputs;
          message = "Transfer drilling after alignment is proposed; declare "
            + inputs.join(", ") + " before qualifying its clearance.";
        case AwaitInputs(inputs):
          missing = inputs;
          message = "Pre-cast route needs " + inputs.join(", ") + "; transfer drilling is not permitted.";
        case ChangeDesign(reason):
          status = ToolingCheckStatus.Fail;
          message = reason + " for " + requirement.holeId + ".";
      }
      if (requirement.clearanceReference is Unresolved(reason)) {
        missing.push(reason);
        if (status == ToolingCheckStatus.Pass) status = ToolingCheckStatus.Pending;
        message += " Record the mating part's clearance source.";
      }
      reports.push({
        holeId: requirement.holeId,
        componentPath: requirement.componentPath,
        componentFingerprint: requirement.componentFingerprint,
        connectorId: requirement.connectorId,
        route: route,
        beforeCastingMarginMm: assessed.beforeCastingMarginMm,
        transferMarginMm: assessed.transferMarginMm,
        missingInputs: missing,
        status: status,
        message: message
      });
    }
    return reports;
  }

  public static function instructions(operation:InsertOperationRecord):Array<String> {
    if (operation.kind == TransferDrill) {
      return [
        "Align and clamp the mating part before drilling through its own mounting holes.",
        "Fit a guide bushing and protect the casting and replication compound from swarf."
      ];
    }
    if (operation.kind == Tap && operation.stage == InsertOperationStage.AfterCasting) {
      return [
        "Use a tap guide; keep the aligned mating part located.",
        "Remove swarf protection and clean before fitting the service screws."
      ];
    }
    return [];
  }

  static function finishGeometry(insert:CastingToolingInsert):ToolingValidation {
    final rule = "fabrication.insert.finish-geometry." + insert.id;
    if (insert.interfaces.length == 0 && insert.finish != materia.casting.InsertSpec.InsertFinish.AsSupplied
      && insert.finish != materia.casting.InsertSpec.InsertFinish.SourceAsCast) {
      return ToolingReadiness.pending(rule,
        [insert.id],
        "Declare finished interfaces before qualifying service body geometry.");
    }
    return switch materia.casting.InsertFinishing.assess(insert.body, insert.interfaces) {
      case Invalid(issues):
        check(rule,
          insert.id,
          ToolingCheckStatus.Fail,
          [for (issue in issues) issue.interfaceIds.join(", ") + ": " + issue.message].join("; "));
      case Unsupported(issues):
        check(rule,
          insert.id,
          ToolingCheckStatus.Unsupported,
          [for (issue in issues) issue.interfaceIds.join(", ") + ": " + issue.message].join("; "));
      case Resolved(steel):
        var error:Null<String> = null;
        final box = materia.casting.InsertFinishing.box(steel);
        try {
          if (box != null && steel.removedSteel.length
            > 0) {
            for (hole in insert.holes) {
              materia.casting.InsertStages.validateServiceHole(hole,
                box);
            }
          }
          InsertFixturePlanner.holes(insert);
        } catch (failure:Exception) error = '$failure';
        if (error != null) check(rule, insert.id, ToolingCheckStatus.Fail, error);
        else if (steel.replicatedLayers.length > 0) {
          check(rule,
            insert.id,
            ToolingCheckStatus.Unsupported,
            [for (layer in steel.replicatedLayers) layer.interfaceId].join(", ")
            + ": replicated service surface still needs its material-layer realization");
        }
        else {
          check(rule,
            insert.id,
            ToolingCheckStatus.Pass,
            "Finished steel and drilling derive from the declared stock and source interfaces; process and inspection remain separate.");
        }
    };
  }

  static function inspectionRequirements(spec:InsertManufacturing,
      insert:CastingToolingInsert):Array<InsertInspectionRequirement> {
    final result:Array<InsertInspectionRequirement> = [];
    function add(kind:InsertInspectionKind, ids:Array<String>, stage:InsertInspectionStage):Void {
      final key = (kind:String) + (ids.length == 0 ? "" : "/" + ids[0]);
      final declarations = spec.inspections.filter(inspection -> InsertManufacturingCodec.inspectionKey(inspection)
        == key);
      var tolerance:Null<Float> = null;
      if (declarations.length == 1) {
        tolerance = switch declarations[0] {
          case BlankDimensions(value), HolePosition(_, value), FaceFlatness(_, value):
            value;
          case MaterialIdentity, ThreadGauge(_), BondSurface:
            null;
        };
      }
      result.push({
        key: key,
        kind: kind,
        sourceIds: ids,
        stage: stage,
        declared: declarations.length == 1,
        toleranceMm: tolerance
      });
    }
    for (kind in [
      InsertInspectionKind.MaterialIdentity,
      InsertInspectionKind.BlankDimensions,
      InsertInspectionKind.BondSurface
    ]) {
      add(kind,
        [],
        InsertInspectionStage.BeforeCasting);
    }
    final holes = insert.holes.copy();
    holes.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (hole in holes) {
      final route = spec.holeRoutes.filter(choice -> choice.holeId == hole.id);
      final stage = if (route.length == 0) InsertInspectionStage.Undecided else if (route[0].route
        == InsertHoleRoute.BeforeCasting) InsertInspectionStage.BeforeCasting else InsertInspectionStage.AfterCasting;
      add(InsertInspectionKind.HolePosition, [hole.id], stage);
      if (hole.thread != null) add(InsertInspectionKind.ThreadGauge, [hole.id], stage);
    }
    final interfaces = insert.interfaces.copy();
    interfaces.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (requirement in interfaces) {
      if (requirement.geometry is Plane(_)) {
        add(InsertInspectionKind.FaceFlatness, [requirement.id], InsertInspectionStage.BeforeCasting);
      }
    }
    return result;
  }

  static function check(rule:String, id:String, status:ToolingCheckStatus, message:String):ToolingValidation return {
    rule: rule,
    affectedIds: [id],
    status: status,
    severity: status == ToolingCheckStatus.Pass ? ToolingSeverity.Info : ToolingSeverity.Error,
    message: message,
    evidence: []
  };
}
