import machinekit.assembly.AssemblyPreview;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

class SheetRouterPreview {
  public static function router():Bytes return SceneArtifact.encode(AssemblyPreview.scene(new SheetRouter(),
    "sheet-router",
    256));
  public static function longRouter():Bytes return SceneArtifact.encode(AssemblyPreview.scene(new SheetRouter(new SheetRouterSpec(3150)),
    "sheet-router-3150",
    256));

  /** Writes the standard router's scene to `build/sheet-router.mtrg` (the project uses `router` and `longRouter` directly). */
  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machinekit/examples/sheet-router/SheetRouter.hx").isOk()) {
      var parent = ({var _p = std.fs.Path.of(root).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == root || parent.length == 0) throw "Cannot locate the sheet-router example";
      root = parent;
    }
    var output = root + "/manufacturing/machinekit/examples/sheet-router/build";
    std.fs.Files.createDirectory(output).unwrap();
    std.fs.Files.write(output + "/sheet-router.mtrg", router()).unwrap();
    println("Sheet router scene written to " + output + "/sheet-router.mtrg");
  }
}
