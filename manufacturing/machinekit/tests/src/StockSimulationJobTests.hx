import machinekit.process.cnc.StockSimulationSession;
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
    Expect.equal(CadKit.resourceCountsGetChecked().get_shapeCount(), before.get_shapeCount());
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
