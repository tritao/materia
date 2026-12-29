package materia.fabrication.testing;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.casting.CastingStrategies;
import materia.tooling.casting.CastingStrategies.StrategyOpening;
import materia.tooling.casting.CastingStrategies.WithdrawalAxis;

/** Tests author recipe rules and source axes, never obsolete setup overrides. */
class ToolingTestRules {
  public static function set(d:ToolingDocument,
      id:String,
      strategy:CoreStrategy,
      priority:Int = 0,
      ?direction:{x:Float, y:Float, z:Float}):ToolingDocument {
    var featureIndex = -1;
    for (i in 0...d.input.features.length) {
      if (d.input.features[i].id == id) {
        featureIndex = i;
        break;
      }
    }
    final feature = featureIndex < 0 ? null : d.input.features[featureIndex];
    if (feature == null || feature.kind == InsertRecess) throw "Invalid test source feature: " + id;
    final opening = !feature.openings.any(o -> o.kind == BodyFace) ? Enclosed : BodyOpening;
    var ruleIndex = -1;
    for (i in 0...d.recipe.featureRules.length) {
      final candidate = d.recipe.featureRules[i];
      if (candidate.kind == feature.kind && candidate.opening == opening) {
        ruleIndex = i;
        break;
      }
    }
    final rule = d.recipe.featureRules[ruleIndex];
    var preferredAxis = rule.preferredAxis;
    if (direction != null) {
      final axis = F.transformVector(F.inverse(d.setup.sourceToMold), direction.x, direction.y, direction.z);
      d.input.features[featureIndex] = {
        id: feature.id,
        kind: feature.kind,
        geometry: feature.geometry,
        openings: feature.openings,
        draft: {degrees: feature.draft.degrees, axis: axis},
        cornerRadius: feature.cornerRadius,
        owner: feature.owner,
        adjustable: feature.adjustable
      };
      preferredAxis = if (Math.abs(axis.x) > 0.9) X else if (Math.abs(axis.y) > 0.9) Y else Z;
    }
    d.recipe.featureRules[ruleIndex] = {
      kind: rule.kind,
      opening: rule.opening,
      strategy: strategy,
      priority: priority,
      preferredAxis: preferredAxis,
      useEPSAboveBoardThickness: rule.useEPSAboveBoardThickness
    };
    return {
      input: d.input,
      setup: {
        id: d.setup.id,
        revision: d.setup.revision,
        sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(d.input),
        sourceToMold: d.setup.sourceToMold,
        fillHeightMm: d.setup.fillHeightMm,
        freeboardMm: d.setup.freeboardMm
      },
      recipe: d.recipe
    };
  }
  public static function first(d:ToolingDocument,
      strategy:CoreStrategy, ?direction:{x:Float, y:Float, z:Float}):ToolingDocument {
    return set(d, d.input.features.filter(feature -> feature.kind != InsertRecess)[0].id, strategy, 0, direction);
  }
}
