import cadkit.sheetmetal.SheetDefinitionCodec;
import machinekit.milling.MillPanel;
import machinekit.robotics.CobotClass;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Physical stock loading probe; registration and automatic handling are separate mission work. */
class BendingStockPreview {
  public static function preview():Bytes {
    var part = new BendingPartPlan(1), cell = new BendingControllers(part, Reach1300, 450, 550);
    cell.addComponent("stockTable", new MillPanel(300, 300, 800), AssemblyFrames.translation(-950, -950, 0));
    cell.addComponent("blank", new BendingBlank(part.sheet),
      AssemblyFrames.translation(-1000, -1000, 800 + part.sheet.thickness()));
    var program = switch part.plan() {
      case Planned(value): value;
      case _: throw "Stock preview needs its press setup";
    };
    var scene = cell.scene(program);
    scene.project = {dynamicParts: ["blank"], motions: []};
    scene.sheets = [{
      occurrence: "blank",
      graph: SheetDefinitionCodec.describe(part.sheet),
      initialAngles: [],
      maximumErrorMm: 0.05
    }];
    return SceneArtifact.encode(scene);
  }

  public static function main():Void trace('Physical bending stock: ${SceneArtifact.decode(preview()).parts.length} parts');
}
