import machinekit.assembly.AssemblyPreview;
import machinekit.pendant.PendantScene;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Materia project entrypoint for the table-top XYZ stage. */
class XyzStagePreview {
  public static function stage():Bytes return SceneArtifact.encode(AssemblyPreview.scene(new XyzStage(), "xyz-stage"));

  /**
   * The stage with a jog pendant beside it, lying on the bench face up: its operator profile is derived from the stage's joints and its
   * wheel jogs them. `savedDocument` is the pendant case's recipe as the editor last saved it.
   */
  public static function withPendant(?savedDocument:String):Bytes {
    return SceneArtifact.encode(PendantScene.attach(new XyzStage(),
      materia.assembly.AssemblyFrames.translation(-150, 75, 50), savedDocument));
  }

  public static function main():Void {
    var problems = new XyzStage().check();
    if (problems.hasErrors()) throw "The XYZ stage is not a valid machine";
    var bytes = stage();
    std.fs.Files.createDirectory("build").unwrap();
    std.fs.Files.write("build/xyz-stage.scene", bytes).unwrap();
    Sys.println("XYZ stage scene written: " + bytes.length + " bytes");
  }
}
