package materia.machine.artifacts;

import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.process.SuctionArtifact;
import materia.process.WeldingArtifact;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.printing.PrintingArtifact;

/**
 * The extension owners whose records Materia executes. The desktop editor, the headless tools, and the web export
 * check every artifact they load or publish with these.
 */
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

  /** The built-in checks, followed by those of any further extensions. */
  public static function validation(?extra:Array<SceneArtifactExtensionValidator>):SceneArtifactValidation
    return ValidateExtensions(extra == null ? all() : all().concat(extra));
}
