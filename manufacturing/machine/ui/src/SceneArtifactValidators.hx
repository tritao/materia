package materia.machine.ui;

import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.process.SuctionArtifact;
import materia.process.WeldingArtifact;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.printing.PrintingArtifact;

/** The extension owners whose records the editor executes: every artifact it loads is checked by these. */
class SceneArtifactValidators {
  public static function all():Array<SceneArtifactExtensionValidator>
    return [
      SheetBendingArtifact.validator(),
      WireCuttingArtifact.validator(),
      ScrewdrivingArtifact.validator(),
      SuctionArtifact.validator(),
      MachiningArtifact.validator(),
      PrintingArtifact.validator(),
      WeldingArtifact.validator()
    ];
}
