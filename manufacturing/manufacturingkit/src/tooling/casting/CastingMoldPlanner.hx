package materia.tooling.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldPlan.CastingCoreUnit;
import materia.tooling.casting.CastingMoldPlan.CastingMoldCore;
import materia.tooling.casting.CastingMoldPlan.CastingMoldOptions;
import materia.tooling.casting.CastingMoldPlan.DesignChangeKind;
import materia.tooling.casting.CastingMoldPlan.DesignChangeRequest;
import materia.tooling.casting.CastingMoldPlan.FeatureTooling;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.MoldOptions;

/** Source assessment can decline geometry without manufacturing a box stand-in. */
typedef CastingMoldAssessment = {
  var sourceFingerprint:String;
  var plan:Null<CastingMoldPlan>;
  var validation:Array<materia.tooling.ToolingValidation>;
  var changeRequests:Array<DesignChangeRequest>;
  var fabrication:materia.tooling.ToolingValidation.FabricationReadiness;
}

/** Orthogonal review template for multiple explicit EPS/former strategies.
 * All casting dimensions come from the source document. It never adds design cuts.
 */
class CastingMoldPlanner {
  /** Construction identity includes the source and its declared or recipe-derived choices. */
  public static function fingerprint(plan:CastingMoldPlan):String {
    final recipe = plan.document.recipe;
    final choices:std.json.JsonValue = switch plan.construction {
      case SharedBridges:
        MoldOptions.record(plan.options);
      case SinglePocket:
        std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("mode", std.json.JsonValue.Text("auto")),
          std.json.JsonField("embedDepth", std.json.JsonValue.Number(recipe.panel.measuredThickness / 3)),
          std.json.JsonField("fitClearance", std.json.JsonValue.Number(recipe.jointClearance)),
          std.json.JsonField("adhesiveThickness", std.json.JsonValue.Number(recipe.adhesiveLineThickness))
        ]));
    };
    return ToolingCodec.digest({
      document: ToolingCodec.documentRecord(plan.document),
      options: choices
    });
  }

  /** Application-owned exact kernel. A pure box-only process leaves it unset. */
  @:processWide("optional process-wide exact CAD kernel registered by the tooling layer")
  public static private(set) var geometry:Null<CastingMoldKernel>;

  public static function setGeometry(kernel:Null<CastingMoldKernel>):Void geometry = kernel;

  public static function sourceSupport(input:CastingToolingInput):Array<materia.tooling.ToolingValidation>
    return CastingMoldSupport.sourceSupport(input);

  public static function envelope(d:ToolingDocument):MoldBox return CastingMoldSupport.envelope(d);

  /** Shell stock bounds only. Material queries use MoldRegions.envelope. */
  public static function shellBounds(document:ToolingDocument):MoldBox return CastingMoldSupport.shellBounds(document);

  /** Layout/stock bounds only; material ownership uses MoldRegions.insert. */
  public static function insertStockBounds(document:ToolingDocument, id:String):MoldBox
    return CastingMoldSupport.insertStockBounds(document, id);

  public static function insertBox(document:ToolingDocument, id:String):MoldBox
    return CastingMoldSupport.insertBox(document, id);

  public static function featureBox(d:ToolingDocument, f:materia.casting.CastingFeature):MoldBox
    return CastingMoldSupport.featureBox(d, f);

  public static function assess(document:ToolingDocument, authored:CastingMoldOptions):CastingMoldAssessment {
    final d = ToolingCodec.copy(document);
    final options = MoldOptions.copy(authored);
    var checks = sourceSupport(d.input);
    // Hardware qualifications affect readiness, not whether the source cavity
    // can be panelled. Exact hardware is realized and checked by the CAD bridge.
    var unsupported = checks.filter(check -> check.rule.startsWith("tooling.feature.box-geometry")
      && check.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported);
    final regionTooling = unsupported.length > 0 && CastingMoldSupport.canPlanRegions(d);
    if (regionTooling) {
      checks = checks.filter(check -> !unsupported.contains(check));
      checks.push(materia.tooling.process.FillAnalysis.check("tooling.feature.box-geometry",
        [d.input.id].concat([for (feature in d.input.features) feature.id]),
        Pass,
        "Panel shell with exact source envelope/cavity tooling and registered CAD geometry.",
        []));
      unsupported = [];
    }
    if (unsupported.length > 0) {
      final changes:Array<DesignChangeRequest> =
        [for (check in unsupported) if (d.input.features.any(feature -> check.affectedIds.contains(feature.id))) {
          id: materia.tooling.ToolingIds.derive("geometry-", check.affectedIds.join("-")),
          kind: DesignChangeKind.ReleaseAlternative, sourceIds: check.affectedIds.copy(), reason: check.message
            + ". Select supported source geometry or implement profile-capable tooling before fabrication.",
          blockingChecks: [check.rule]
        }];
      checks = checks.concat(InterfaceQualification.source(d.input).concat(InsertQualifications.postCure(d.input)))
        .concat(InsertQualifications.manufacturing(d.input.inserts)).concat(ReplicationJigs.analyze(d.input,
        options.replicationJigs,
        options.precision)).concat(FoundationJointQualification.analyze(d.input,
        options.foundationJointProcesses));
      return {
        sourceFingerprint: ToolingCodec.documentFingerprint(d),
        plan: null,
        validation: checks,
        changeRequests: changes,
        fabrication: materia.tooling.ToolingValidation.ToolingReadiness.evaluate(checks)
      };
    }
    final result = CastingMoldAssembly.build(d, options, checks);
    return {
      sourceFingerprint: result.sourceFingerprint,
      plan: result,
      validation: result.validation.copy(),
      changeRequests: result.changeRequests.copy(),
      fabrication: result.fabrication
    };
  }

  public static function plan(document:ToolingDocument, authored:CastingMoldOptions):CastingMoldPlan {
    final assessment = assess(document, authored);
    final plan = assessment.plan;
    if (plan == null) throw [for (check in assessment.validation) check.message].join("\n");
    return plan;
  }

  /** Ownership ordering accepts raw caller order, before codec canonicalisation. */
  public static function ownershipOrder(features:Array<materia.casting.CastingFeature>,
      strategies:Array<materia.tooling.casting.CastingStrategies.ResolvedFeatureStrategy>):Array<materia.casting.CastingFeature>
    return CastingMoldSupport.ownershipOrder(features, strategies);

  public static function coreUnits(input:CastingToolingInput,
      cores:Array<CastingMoldCore>,
      ?allocations:Array<FeatureTooling>):Array<CastingCoreUnit>
    return CastingMoldSupport.coreUnits(input, cores, allocations);

  public static function resinAtFill(document:ToolingDocument):Array<MoldBox>
    return CastingMoldSupport.resinAtFill(document);

  public static function validate(p:CastingMoldPlan):Void CastingMoldValidation.validate(p);

  public static function box(width:Float, depth:Float, height:Float, pose:AssemblyFrame):MoldBox
    return CastingMoldSupport.box(width, depth, height, pose);

  public static function volume(b:MoldBox):Float return CastingMoldSupport.volume(b);

  public static function clipped(a:MoldBox, b:MoldBox):MoldBox return CastingMoldSupport.clipped(a, b);

  public static function planSinglePocket(input:ToolingDocument):CastingMoldPlan
    return CastingMoldSinglePocket.planSinglePocket(input);
}
