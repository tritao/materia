import materia.cam.CamContour;

import materia.cam.CamJob;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;

/** Generated plate and clamp keep-out, independent of external example files. */
class CamSetupFixture {
  public static function run(check:(Bool, String) -> Void):Void {
    final contour = CamContour([
      Vec3(0.0, 0.0, 0.0),
      Vec3(0.04, 0.0, 0.0),
      Vec3(0.04, 0.03, 0.0),
      Vec3(0.0, 0.03, 0.0)
    ]);
    final tool = Tool(7, 0.0, 0.002);
    final machine = CamTestRig();
    machine.toolLibrary.set(tool);
    final program = CamJob(0.008, 12000).profile(contour, tool, -0.002, 0.01, "on").finish();
    final clear = Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: -0.01, maxX: 0.05, minY: -0.01, maxY: 0.04, top: 0.0, bottom: -0.003, safeZ: 0.008
    }));
    final withSetup = CamJob(0.008, 12000).profile(contour, tool, -0.002, 0.01, "on").finish(clear);
    check(switch withSetup.ops[0] {
      case ToolpathOp.SetSetup("1", _):
        true;
      case _:
        false;
    }, "CAM job emits its setup switch");
    check(machine.export(program, clear).contains("G1"), "generated plate exports with a clear setup");
    final clamp = Fixture("edge-clamp", 0.018, 0.022, 0.0005, 0.005, -0.003, 0.006);
    final occupied = Setup("1",
      Vec3(0, 0, 0),
      SetupStock({
        minX: -0.01, maxX: 0.05, minY: -0.01, maxY: 0.04, top: 0.0, bottom: -0.003, safeZ: 0.008, fixtures: [clamp]
      }));
    var collision = "";
    try machine.export(program, occupied) catch (error:Exception) collision = '$error';
    check(collision.contains("line 1") && collision.contains("edge-clamp"),
      "tool radius catches the edge clamp and names the CAM operation");
    final tooShallow = Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: -0.01, maxX: 0.05, minY: -0.01, maxY: 0.04, top: 0.0, bottom: -0.001, safeZ: 0.008
    }));
    var depthError = "";
    try machine.export(program, tooShallow) catch (error:Exception) depthError = '$error';
    check(depthError.contains("below stock bottom"), "setup rejects a cut below planned stock depth");
    final highClearance = Setup("1",
      Vec3(0, 0, 0),
      SetupStock({
        minX: -0.01, maxX: 0.05, minY: -0.01, maxY: 0.04, top: 0.0, bottom: -0.003, safeZ: 0.009
      }));
    var rapidError = "";
    final traverse = ToolpathProgram([
      ToolpathOp.Move(MoveKind.Rapid,
        PathGeometry.Line(Vec3(0.0, 0.0, 0.008), Vec3(0.01, 0.0, 0.008)),
        0.0,
        0.0,
        Provenance(2, 1, 1)),
      ToolpathOp.End(Provenance(3, 1, 1))
    ],
      ToolLibrary(),
      [highClearance]);
    try machine.export(traverse, highClearance) catch (error:Exception) rapidError = '$error';
    check(rapidError.contains("below safe Z"), "setup rejects lateral rapids below its safe Z: " + rapidError);
    var blockedSafeZ = false;
    try Setup("1",
      Vec3(0, 0, 0),
      SetupStock({
        minX: -0.01,
        maxX: 0.05,
        minY: -0.01,
        maxY: 0.04,
        top: 0.0,
        bottom: -0.003,
        safeZ: 0.008,
        fixtures: [Fixture("tall-clamp", 0.01, 0.02, 0.01, 0.02, 0.0, 0.009)]
      })) catch (_:Exception) blockedSafeZ = true;
    check(blockedSafeZ, "setup rejects a safe Z below a fixture top");
    final arcProgram = ToolpathProgram([
      ToolpathOp.ToolChange(7, Provenance(4, 1, 1)),
      ToolpathOp.Move(MoveKind.Cut,
        PathGeometry.Arc(Vec3(0.02, 0.02, -0.001), 0.01, 0.0, Math.PI),
        0.01,
        0.0,
        Provenance(5, 1, 1)),
      ToolpathOp.End(Provenance(6, 1, 1))
    ],
      machine.toolLibrary,
      [clear]);
    final arcClamp = Setup("1",
      Vec3(0, 0, 0),
      SetupStock({
        minX: -0.01,
        maxX: 0.05,
        minY: -0.01,
        maxY: 0.04,
        top: 0.0,
        bottom: -0.003,
        safeZ: 0.008,
        fixtures: [Fixture("arc-clamp", 0.019, 0.021, 0.029, 0.031, -0.003, 0.006)]
      }));
    var arcError = "";
    try machine.export(arcProgram, arcClamp) catch (error:Exception) arcError = '$error';
    check(arcError.contains("line 5") && arcError.contains("arc-clamp"),
      "setup checks the curved cutter path between arc endpoints");
  }
}
