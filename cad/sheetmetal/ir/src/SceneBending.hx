package materia.cad.sheetmetal.ir;

import materia.cad.sheetmetal.ir.SceneArtifactSheet;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.cad.sheetmetal.ir.SceneArtifactBend;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactBendControl;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactPressBending;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactRegrip;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactSheetGrip;
import materia.cad.sheetmetal.ir.ProcessRuleRecord.ProcessToolingRecords;

/** Saved process references are checked before a mission or native stock is built. */
class SceneBending {
  public static function validatePress(binding:SceneArtifactPressBending, existsFrame:(SceneArtifactPlace) -> Bool,
      existsOccurrence:(String) -> Bool):Void {
    if (binding == null) throw "Scene bending has no installed press binding";
    if (binding.frame == null || !existsFrame(binding.frame)) throw "Scene bending press process frame is missing";
    if (binding.carrier == null || !existsOccurrence(binding.carrier)) throw "Scene bending press carrier is missing";
    if (binding.stations == null || binding.stations.length == 0 || binding.stations.length > 64)
      throw "Scene bending needs between one and 64 installed stations";
    final seen = Map<String, Bool>();
    for (station in binding.stations) {
      if (station == null || station.id == null || station.id == "" || seen.exists(station.id))
        throw "Scene bending station identity is missing or repeated";
      seen.set(station.id, true);
      for (value in [station.dieTopHeightMm, station.punchLineYmm, station.openTipHeightMm]) {
        if (!Math.isFinite(value)) throw 'Scene bending station "${station.id}" has a non-finite contact datum';
      }
      if (station.openTipHeightMm <= station.dieTopHeightMm)
        throw 'Scene bending station "${station.id}" has no positive open tool gap';
      final error = ProcessToolingRecords.invalid(station.tooling);
      if (error != null) throw 'Scene bending station "${station.id}": $error';
    }
  }

  public static function validateBend(bend:SceneArtifactBend, stock:SceneArtifactSheet, programSteps:Int):Void {
    if (bend == null) throw "Scene bending step has no bend definition";
    validateStock(bend.stock, stock);
    if (bend.programStep < 0 || bend.programStep >= programSteps)
      throw "Scene bending step names no configured press program step";
    final found = [for (item in stock.graph.bends) if (item.id == bend.bend) item];
    if (bend.bend <= 0 || found.length != 1) throw "Scene bending step names no unique stock bend";
    if (stock.graph.rips.contains(bend.bend)) throw "Scene bending step names a ripped bend";
    if (bend.orientation == null || !Math.isFinite(bend.orientation.bedCenterMm))
      throw "Scene bending insertion needs a finite lateral centre";
    validateGrip(bend.grip, stock);
    if (bend.clampRegrip != null) validateGrip(bend.clampRegrip, stock);
    validateControl(bend.control, bend.registrationAxis);
    if (bend.registrationEntry == null || bend.registrationEntry.length != 3)
      throw "Bend registration entry needs three press-frame coordinates";
    for (value in bend.registrationEntry) {
      if (!Math.isFinite(value))
        throw "Bend registration entry is not finite";
    }
    if (bend.withdrawalTranslation == null || bend.withdrawalTranslation.length != 3)
      throw "Bend withdrawal needs three press-frame coordinates";
    for (value in bend.withdrawalTranslation) {
      if (!Math.isFinite(value))
        throw "Bend withdrawal translation is not finite";
    }
  }

  public static function validateRegrip(regrip:SceneArtifactRegrip, stock:SceneArtifactSheet):Void {
    if (regrip == null) throw "Scene regrip step has no stock grip definition";
    if (regrip.toolFrame == null || regrip.toolFrame.occurrence == null || regrip.toolFrame.occurrence == ""
      || regrip.toolFrame.connector == null || regrip.toolFrame.connector == "") {
      throw "Scene regrip needs a named mounted tool grip datum";
    }
    validateStock(regrip.stock, stock);
    validateGrip(regrip.grip, stock);
  }

  public static function validateControl(control:SceneArtifactBendControl, axis:Array<Float>):Void {
    if (control == null) throw "Bend control bounds are missing";
    if (axis == null || axis.length != 3) throw "Bend registration needs a three-coordinate direction";
    var norm = 0.0;
    for (value in axis) {
      if (!Math.isFinite(value)) throw "Bend registration direction is not finite";
      norm += value * value;
    }
    if (Math.abs(norm - 1) > 1e-8) throw "Bend registration direction is not unit length";
    final bounds = [
      {name: "registration creep speed", value: control.creepSpeedMetresPerSecond},
      {name: "registration travel bound", value: control.maximumCreepMetres},
      {name: "phase timeout", value: control.phaseTimeoutSeconds},
      {name: "follow gain", value: control.gain},
      {name: "linear speed bound", value: control.maximumLinearSpeed},
      {name: "angular speed bound", value: control.maximumAngularSpeed},
      {name: "follow deviation bound", value: control.maximumFollowDeviationMetres},
      {name: "registration distance tolerance", value: control.registrationDistanceMetres},
      {name: "registration angle tolerance", value: control.registrationAngleRadians}
    ];
    for (bound in bounds) {
      if (!Math.isFinite(bound.value) || bound.value <= 0)
        throw 'Bend ${bound.name} must be finite and positive';
    }
    if (control.creepSpeedMetresPerSecond > control.maximumLinearSpeed)
      throw "Bend registration speed exceeds its streamed linear speed bound";
    if (control.registrationDistanceMetres > 0.00005)
      throw "Bend registration distance tolerance exceeds the 0.05 mm physical registration limit";
  }

  static function validateStock(id:String, stock:SceneArtifactSheet):Void {
    if (id == null || id == "" || stock == null || stock.occurrence != id || stock.graph == null)
      throw "Scene bending stock identity does not name its physical sheet graph";
    if (stock.graph.walls == null || stock.graph.walls.length == 0 || stock.graph.bends == null
      || stock.graph.rips == null) {
      throw "Scene bending stock graph is missing wall, bend or rip records";
    }
  }

  static function validateGrip(grip:SceneArtifactSheetGrip, stock:SceneArtifactSheet):Void {
    if (grip == null || grip.wall <= 0
      || [for (wall in stock.graph.walls) if (wall.id == grip.wall) wall].length != 1) {
      throw "Scene bending grip names no unique stock wall";
    }
    for (value in [grip.xMm, grip.yMm, grip.rotation]) {
      if (!Math.isFinite(value)) throw "Scene bending wall grip must have finite local coordinates and rotation";
    }
  }
}
