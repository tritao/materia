import cadkit.modeling.Part;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDefinitionCodec;
import cadkit.sheetmetal.SheetSolid;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.PartNumbers;
import materia.project.MaterialLibrary;
import materia.sheetmetal.SheetDefinition.SheetDefinitions;

/** Authored flat stock; physics receives its sheet graph rather than recovering it from this preview. */
class BendingBlank extends MachineComponent {
  final sheet:Sheet;

  public function new(sheet:Sheet) {
    super(PartNumbers.geometry("BENDING", "BLANK", SheetDefinitions.encode(SheetDefinitionCodec.describe(sheet))),
      "Authored bending blank", MaterialLibrary.require(sheet.material.id).physical.spec, true);
    this.sheet = sheet.copy();
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part
    return new Part(SheetSolid.build(sheet, sheet.flat()));
}
