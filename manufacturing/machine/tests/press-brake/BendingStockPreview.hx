import materia.assembly.AssemblyFrames;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.milling.MillPanel;
import materia.machine.robotics.CobotClass;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Physical stock loading probe; registration and automatic handling are separate mission work. */
class BendingStockPreview {
  public static function preview():Bytes {
    final part = BendingPartPlan(1);
    final cell = BendingControllers(part, Reach1300, 450, 550);
    cell.addComponent("stockTable", MillPanel(300, 300, 800), AssemblyFrames.translation(-950, -950, 0));
    cell.addComponent("blank", BendingBlank(part.sheet),
      AssemblyFrames.translation(-1000, -1000, 800 + part.sheet.thickness()));
    final program = switch part.plan() {
      case Planned(value): value;
      case _: throw "Stock preview needs its press setup";
    };
    var scene = cell.scene(program);
    scene = {
      extensions: [SheetBendingArtifact.stockExtension([{
        occurrence: "blank",
        graph: SheetDefinitionCodec.describe(part.sheet),
        initialAngles: [],
        maximumErrorMm: 0.05
      }])],
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: {dynamicParts: ["blank"], motions: []},
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  public static function main():Void trace('Physical bending stock: ${SceneArtifact.decode(preview()).parts.length} parts');
}
