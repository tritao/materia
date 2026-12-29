import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.enclosure.EnclosureFrame;
import materia.machine.enclosure.EnclosurePanel;
import materia.machine.enclosure.SlidingDoor;
import materia.project.SceneArtifact;

/** Kit geometry example; no machine envelope or containment qualification is implied. */
class EnclosureKitPreview {
  public static function assembly():MachineAssembly {
    final result = MachineAssembly();
    result.group("Frame");
    result.include("frame", EnclosureFrame(1000, 600, 800));
    final root = AssemblyFrames.translation(-520, -320, -40);
    function panel(id:String, width:Float, pose:AssemblyFrame):Void {
      final part = EnclosurePanel(width, 800);
      result.addComponent(id, part, pose);
      result.addMemberConnector("frame/post00",
        id,
        AssemblyFrames.compose(AssemblyFrames.inverse(root),
        AssemblyFrames.compose(pose, part.connector("mount").frame)));
      result.addMate(id + "-mount", "fixed", "frame/post00", id, id, "mount");
    }
    result.group("Panels");
    panel("back", 1000, AssemblyFrames.translation(0, 320, 0));
    panel("left", 600, AssemblyFrames.fromRotationMatrix(-520, 0, 0, [0, -1, 0, 1, 0, 0, 0, 0, 1]));
    panel("right", 600, AssemblyFrames.fromRotationMatrix(520, 0, 0, [0, -1, 0, 1, 0, 0, 0, 0, 1]));
    panel("frontLeft", 250, AssemblyFrames.translation(-375, -320, 0));
    panel("frontRight", 250, AssemblyFrames.translation(375, -320, 0));
    final pose = AssemblyFrames.translation(0, -350, 0);
    result.group("Door");
    result.include("door", SlidingDoor(500, 800), pose);
    result.addMemberConnector("frame/post00", "door", AssemblyFrames.compose(AssemblyFrames.inverse(root), pose));
    result.addMate("door-mount", "fixed", "frame/post00", "door", "door/rail", "mount");
    return result;
  }
  public static function preview():std.bytes.Bytes return SceneArtifact.encode(AssemblyPreview.scene(assembly(),
    "enclosure-kit"));
  public static function main():Void {
    final bytes = preview();
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root
      + "/manufacturing/machine/examples/enclosure-kit/EnclosureKitPreview.hx").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Cannot locate enclosure example repository";
      root = parent;
    }
    final output = root + "/manufacturing/machine/examples/enclosure-kit/build";
    std.fs.Files.createDirectory(output).unwrap();
    std.fs.Files.write(output + "/enclosure.scene", bytes).unwrap();
    println("Enclosure kit scene written");
  }
}
