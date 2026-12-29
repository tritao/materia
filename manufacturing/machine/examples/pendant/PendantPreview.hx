import materia.machine.assembly.MachineAssembly;
import materia.machine.hmi.pendant.PendantScene;
import materia.machine.hmi.pendant.ReferencePendant;
import materia.project.SceneArtifact;

/** The reference jog pendant: face plate, shell, board envelope and the placed controls. */
class PendantPreview {
  public static function assembly():MachineAssembly return ReferencePendant.assembly();

  /**
   * The scene's plate, shell and board come from their recorded steps, which the source map lists. `savedDocument` is
   * the editor's saved recipe: the case's dimensions, editable on the plate.
   */
  public static function preview(?savedDocument:String):std.bytes.Bytes
    return SceneArtifact.encode(PendantScene.build(savedDocument));

  public static function main():Void {
    final bytes = preview();
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machine/examples/pendant/PendantPreview.hx").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent.length == 0) throw "Cannot locate pendant example repository";
      root = parent;
    }
    final output = root + "/manufacturing/machine/examples/pendant/build";
    std.fs.Files.createDirectory(output).unwrap();
    std.fs.Files.write(output + "/pendant.scene", bytes).unwrap();
    println("Pendant scene written");
  }
}
