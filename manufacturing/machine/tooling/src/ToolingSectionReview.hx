package materia.machine.tooling;

import materia.machine.tooling.ToolingSectionDrawing.ToolingSectionSheet;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.MoldCores;
import materia.tooling.casting.MoldRegions.MoldVolumeRecords;

typedef ToolingSectionRecord = {
  var id:String;
  var geometryFingerprint:String;
  var sections:Array<materia.casting.CastingSection>;
  var validation:ToolingValidation;
}

typedef ToolingSectionReviewResult = {
  var records:Array<ToolingSectionRecord>;
  var sheets:Array<{id:String, sheet:ToolingSectionSheet}>;
  var validation:Array<ToolingValidation>;
}

/** Finished-tooling drawing evidence, separate from machining and physical fit. */
class ToolingSectionReview {
  public static function build(plan:CastingMoldPlan):ToolingSectionReviewResult {
    final items = [for (former in plan.formers) {
      volume: former.volume, direction: former.withdrawal, ids: [former.volume.id].concat(former.featureIds)
    }];
    for (fixture in plan.fixtures) {
      for (volume in MoldFixtures.volumes(fixture)) {
        items.push({
          volume: volume,
          direction: MoldFixtures.withdrawal(fixture),
          ids: [volume.id, fixture.insertId]
        });
      }
    }
    final cuttingFiles = Map<String, String>();
    for (core in plan.cores) {
      for (index in 0...core.layers.length) {
        final id = MoldCores.layerId(core, index);
        final cutting = core.layers[index];
        items.push({
          volume: ToolingVolume.fromCoreCutting(id, cutting).volume,
          direction: cutting.wireDirection,
          ids: [id, core.id, core.featureId]
        });
        cuttingFiles.set(id, id + ".cutting.json");
      }
    }
    items.sort((a, b) -> std.Comparison.compare(a.volume.id, b.volume.id));
    final result:ToolingSectionReviewResult = {records: [], sheets: [], validation: []};
    for (item in items) {
      final id = item.volume.id;
      final rule = "fabrication.tooling-drawing." + id;
      var status:ToolingCheckStatus = Pass;
      var message = "Exact nominal sections derive from finished tooling geometry.";
      var sections:Array<materia.casting.CastingSection> = [];
      try {
        final sheet = ToolingSectionDrawing.byDirection(item.volume, item.direction);
        sections = sheet.sections;
        result.sheets.push({id: id, sheet: sheet});
      } catch (error:Exception) {
        message = '$error';
        if (!message.contains("Unsupported section curve")
          && !message.contains("Ambiguous section junction")) {
          throw error;
        }
        status = Unsupported;
      }
      final ids:Array<String> = [];
      for (source in item.ids) {
        if (!ids.contains(source)) ids.push(source);
      }
      std.Comparison.sort(ids);
      final evidence = status == Pass ? [filename(id) + ".svg", filename(id) + ".dxf"] : [];
      if (cuttingFiles.exists(id)) evidence.push(cuttingFiles.get(id));
      final check = materia.tooling.process.FillAnalysis.check(rule, ids, status, message, evidence);
      result.validation.push(check);
      result.records.push({
        id: id,
        geometryFingerprint: ToolingCodec.digest(MoldVolumeRecords.record(item.volume)),
        sections: sections,
        validation: check
      });
    }
    return result;
  }

  public static function record(review:ToolingSectionReviewResult, sourceFingerprint:String):{
    format:String,
    version:Int,
    sourceFingerprint:String,
    drawings:Array<ToolingSectionRecord>,
    validation:Array<ToolingValidation>
  } return {
    format: "materia.tooling.section-drawings",
    version: 1,
    sourceFingerprint: sourceFingerprint,
    drawings: review.records,
    validation: review.validation
  };

  public static function filename(id:String):String return materia.tooling.ToolingIds.derive("volume-", id);
}
