package materia.machine.testing;

import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robot.RobotScene;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Equipment preview fixture only; the tightening process and mission are in ScrewdrivingAssemblyPreviewFixture. */
class ScrewdrivingPreviewFixture {
  public static function state(cell:ScrewdrivingCellFixture,
      assemblyId:String = "screwdriving-cell"):AssemblyState {
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition(assemblyId));
    cell.initializeState(state);
    return state;
  }

  public static function cell():Bytes {
    final cell = ScrewdrivingCellFixture();
    ScrewdrivingChecksFixture.check(cell);
    var scene = AssemblyPreview.scene(cell, "screwdriving-cell");
    scene = {
      extensions: scene.extensions,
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

  public static function check():Void {
    final scene = SceneArtifact.decode(ScrewdrivingPreviewFixture.cell());
    if (scene.robotTools == null) throw "Screwdriving cell lost its tool";
    println("Screwdriving equipment cell passed");
  }
}
