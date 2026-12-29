package materia.machine.ui;

import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.toolpath.foam.WireCuttingArtifact;

/** The extension owners whose records the editor executes: every artifact it loads is checked by these. */
class SceneArtifactValidators {
  public static function all():Array<SceneArtifactExtensionValidator>
    return [SheetBendingArtifact.validator(), WireCuttingArtifact.validator()];
}
