import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import std.bytes.Bytes;

/** The actual enclosed mill support assembly, isolated for visual inspection. */
class MillBasePreview {
  public static function base():Bytes {
    final cell = EnclosedBenchMill(false);
    final state = cell.state();
    final base = MachineAssembly();
    base.group("Base and chip tray");
    for (member in cell.components()) {
      if (cell.standIds.contains(member.id)
        || member.id == "chipTray") {
        base.addComponent(member.id.split("/").join("-"),
          member.component,
          state.worldPose(member.id));
      }
    }
    return materia.project.SceneArtifact.encode(AssemblyPreview.scene(base, "mill-base"));
  }
  public static function main():Void {
    final root = std.fs.Files.workingDirectory().toString();
    final relative = "manufacturing/machinekit/examples/bench-mill/build/mill-base.mtrg";
    final path = std.fs.Files.metadata(root + "/manufacturing/machinekit").isOk()
      ? root + "/" + relative : root + "/build/mill-base.mtrg";
    std.fs.Files.write(path, base()).unwrap();
    println('Mill base preview: $path');
  }
}
