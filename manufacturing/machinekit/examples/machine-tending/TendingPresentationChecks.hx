import materia.assembly.AssemblyDefinitionCodec;
import materia.presentation.PresentationCodec;
import materia.project.SceneArtifact;

/** Validate review presets against the real occurrence namespaces without running a mission. */
class TendingPresentationChecks {
  public static function main():Void {
    final tool = SceneArtifact.decode(TendingEndEffectorPreview.preview());
    if (tool.presentation == null || tool.presentation.views.length != 2) throw "End effector lost its service view";
    if (std.process.Environment.arguments().contains("--tool-only")) {
      println("Tending end-effector service view validated");
      return;
    }
    final definition = TendingControllers().definition();
    final before = AssemblyDefinitionCodec.encode(definition);
    final presentation = TendingCell.presentation(definition);
    PresentationCodec.decode(definition, PresentationCodec.encode(definition, presentation));
    if (presentation.views.length != 4
      || presentation.procedures[0].steps.length != 3) {
      throw "Tending review lost its views or steps";
    }
    if (AssemblyDefinitionCodec.encode(definition) != before) throw "Review changed the engineering cell";
    println("Tending presentation: real cell selectors, wire round trip, engineering isolation and end-effector service view passed");
  }
}
