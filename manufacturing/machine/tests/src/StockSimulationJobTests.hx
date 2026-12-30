import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.CountertopCutoutSpec;
import materia.cabinetry.CabinetUnits.CountertopSpec;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.HoldDownStrategy;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cabinetry.PanelTargetMesh;
import materia.machine.process.cnc.StockSimulationSession;
import std.fs.Files;
import std.test.Expect;

/** A `.job.hxon` cut in the editor's stock simulation, and the demo program beside it. */
class StockSimulationJobTests {
  public static function run():Void {
    final base = fixtureDirectory();
    final source = switch Files.readText('$base/cam-mount-plate.job.hxon') {
      case Ok(text): text;
      case Err(error): throw 'Cannot read the job: $error';
    };
    final before = CadKit.resourceCountsGetChecked();
    {
      final session = switch StockSimulationSession.fromMachiningJob(source, {baseDir: base}, 0.0005) {
        case Ok(loaded): loaded;
        case Err(error): throw error;
      };
      defer session.dispose();
      Expect.near(session.width, 0.12, 1e-9);
      Expect.near(session.depth, 0.018, 1e-9);
      Expect.that(session.moveCount() > 10);
      Expect.equal(session.rapidContacts(), 0);
      Expect.equal(session.collisions(), 0);
      Expect.that(session.deepestGouge() < 0.00005);
      Expect.equal(session.fixtureBoxes.length, 1);
      Expect.that(session.toolpathSegments.length >= session.moveCount());
      Expect.that(session.toolpathOverlayGeometry() != null);
      Expect.that(session.fixtureOverlayGeometry() != null);
      Expect.that(session.geometry().triangleCount() > 0);
      session.setColorBy("deviation");
      session.seek(0);
      Expect.that(session.geometry().triangleCount() > 0);
      session.seek(session.moveCount());
      final last = session.moves[session.moveCount() - 1];
      Expect.equal(session.operationOf(last), 3);
      Expect.that(session.describe(last).contains("Operation 3 · line "));
    }
    final demo = StockSimulationSession(0.06, 0.04, 0.02);
    defer demo.dispose();
    Expect.that(demo.moveCount() > 50);
    Expect.equal(demo.rapidContacts(), 0);
    verifyCabinetrySheetProgram();
    Expect.equal(CadKit.resourceCountsGetChecked().get_shapeCount(), before.get_shapeCount());
  }

  /** A CabinetryKit nested worktop with sink cutout cut and verified in 3D StockKit with toolpath overlay. */
  static function verifyCabinetrySheetProgram():Void {
    final worktop = CabinetUnits.countertop(CountertopSpec("wt_sim", runLengthMm: 1200.0, baseDepthMm: 600.0,
      thicknessMm: 28.0, backsplashHeightMm: 0.0, cutouts: [
        CountertopCutoutSpec("sink_1", "sink", 200.0, 80.0, 450.0, 380.0)
      ])).unwrap();
    final nesting = PanelNesting.nest(worktop.panels, SheetBoardSpec(lengthMm: 1400.0, widthMm: 800.0,
      thicknessMm: 28.0, kerfMm: 8.0, trimMarginMm: 20.0, grainLocked: true)).unwrap();
    final sheet = nesting.sheets[0];
    final prog = PanelCnc.generateSheet(sheet, RouterProfile(toolDiameterMm: 6.0, cutDepthPerPassMm: 10.0,
      holdDown: HoldDownStrategy.Tabs(2, 12.0, 2.5), spoilboardClearanceMm: 0.2, dialect: "linuxcnc"));
    final targetMesh = PanelTargetMesh.build(sheet);

    final session = switch StockSimulationSession.fromToolpathProgram(prog.program, 0.002, {
      positions: targetMesh.positions,
      indices: targetMesh.indices
    }) {
      case Ok(loaded): loaded;
      case Err(error): throw error;
    };
    defer session.dispose();
    Expect.that(session.customProgram);
    Expect.near(session.width, 1.4, 1e-6);
    Expect.near(session.height, 0.8, 1e-6);
    Expect.near(session.depth, 0.028, 1e-6);
    final report = session.verify(0.5);
    Expect.that(report.moveCount > 20);
    Expect.equal(report.rapidContacts, 0);
    Expect.equal(report.collisions, 0);
    Expect.that(report.removedVolumeMm3 > 0.0);
    Expect.that(report.deepestGougeMm <= 0.5, 'Unexpected gouge: ${report.deepestGougeMm} mm');
    Expect.that(report.passed);
    Expect.that(session.toolpathOverlayGeometry() != null);
    Expect.that(session.geometry().triangleCount() > 0);
    session.setColorBy("deviation");
    Expect.that(session.geometry().triangleCount() > 0);
  }

  /** The MCP tests' CAM fixtures, found from wherever the test is run. */
  static function fixtureDirectory():String {
    var prefix = "";
    for (_ in 0...6) {
      final candidate = prefix + "tools/mcp/tests/fixtures";
      if (Files.metadata(candidate).isOk()) return candidate;
      prefix += "../";
    }
    throw 'Cannot locate the CAM fixtures from ${Files.workingDirectory()}';
  }
}
