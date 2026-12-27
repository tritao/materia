package materia.tooling.casting;

import materia.casting.InsertAnchorage.InsertAnchorageChecks;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;
import materia.casting.InsertOrigin.InsertGeometryBasis;
import materia.tooling.ToolingValidation.ToolingReadiness;

/** Product provenance survives every planner; nominal geometry data never clears readiness. */
class InsertQualifications {
  public static function check(inserts:Array<CastingToolingInsert>):Array<ToolingValidation> {
    var result:Array<ToolingValidation> = [];
    for (insert in inserts) {
      result = result.concat(InsertAnchorageChecks.check(insert));
      final origin = switch insert.origin {
        case Fabricated(_):
          continue;
        case Catalogue(product):
          product;
      };
      final rule = "tooling.insert.geometry." + insert.id;
      if (origin.geometryBasis == NominalStudy) {
        result.push(ToolingReadiness.pending(rule,
          [insert.id],
          "Supplier geometry dimensions are a nominal study; verify the actual product before fabrication"));
      }
      else {
        result.push({
          rule: rule,
          affectedIds: [insert.id],
          status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass,
          severity: materia.tooling.ToolingDiagnostic.ToolingSeverity.Info,
          message: "Geometry evidence is bound to the declared insert geometry; anchorage capacity is a separate check",
          evidence: [for (evidence in origin.evidence) evidence.reference + " sha256:" + evidence.sha256]
        });
      }
    }
    return result;
  }

  public static function validateAnchorage(inserts:Array<CastingToolingInsert>,
      validation:Array<ToolingValidation>):Void {
    var expected:Array<ToolingValidation> = [];
    for (insert in inserts) expected = expected.concat(InsertAnchorageChecks.check(insert));
    final actual = validation.filter(check -> check.rule.startsWith("tooling.insert.anchorage."));
    expected.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    actual.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    if (materia.tooling.ToolingCodec.canonical(expected)
      != materia.tooling.ToolingCodec.canonical(actual)) {
      throw "Insert anchorage validation differs from source";
    }
  }

  public static function postCure(input:CastingToolingInput):Array<ToolingValidation> {
    final result = manufacturing([for (row in input.postCureInserts) row.insert]);
    final missing = [for (row in input.postCureInserts)
      if (!materia.casting.CastingInput.CastingInputs.textIsKnown(row.bond.adhesive)) row.insert.id];
    if (missing.length > 0) {
      result.push(ToolingReadiness.pending("tooling.insert.post-cure-bond",
        missing,
        "Bonded inserts require the steel-to-compound adhesive and its coupon result. Drill the declared receivers after cure, clean, bond and cure before fitting the hatch."));
    }
    return result;
  }

  public static function manufacturing(inserts:Array<CastingToolingInsert>):Array<ToolingValidation> {
    var result:Array<ToolingValidation> = [];
    for (insert in inserts) {
      if (insert.origin is Fabricated(_)) {
        result = result.concat(InsertManufacturingPlan.build(insert).validation);
      }
    }
    return result;
  }

  public static function validateManufacturing(inserts:Array<CastingToolingInsert>,
      validation:Array<ToolingValidation>):Void {
    for (expected in manufacturing(inserts)) {
      final found = validation.filter(check -> check.rule == expected.rule);
      if (found.length != 1 || materia.tooling.ToolingCodec.canonical(found[0]) != materia.tooling.ToolingCodec
        .canonical(expected)) {
        throw "Insert manufacturing validation differs from source: " + expected.rule;
      }
    }
  }
}
