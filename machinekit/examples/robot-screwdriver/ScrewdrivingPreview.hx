import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyPreview;
import machinekit.robot.RobotScene;
import materia.project.SceneArtifact;
import std.bytes.Bytes;
/** Equipment preview only; the tightening process and mission are later steps. */
class ScrewdrivingPreview {
  public static function state(cell:ScrewdrivingCell, assemblyId:String = "screwdriving-cell"):AssemblyState {
    var model = new AssemblyModel("mm");
    cell.addTo(model, "");
    var state = new AssemblyState(model.definition(assemblyId));
    cell.initializeState(state);
    return state;
  }
  public static function cell():Bytes {
    var cell = new ScrewdrivingCell();
    ScrewdrivingChecks.check(cell);
    var scene = AssemblyPreview.scene(cell, "screwdriving-cell");
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: state(cell).record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  public static function main():Void {

    var scene = SceneArtifact.decode(ScrewdrivingPreview.cell());
    if (scene.robotTools == null) throw "Screwdriving cell lost its tool";
    trace("Screwdriving equipment cell passed");
  }
}
