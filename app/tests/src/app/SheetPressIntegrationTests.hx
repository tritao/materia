package app;

import std.test.Shards;

/** Consolidated MuJoCo sheet-press & bending-cell acceptance runner (`--only`, `--shard`, `--list`). */
class SheetPressIntegrationTests {
  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/core/cadkit/examples/modeling/materia.project.toml").isOk()) {
      var parent = ({var _p = std.fs.Path.of(root).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == root || parent.length == 0) throw "Could not locate Materia repository";
      root = parent;
    }
    std.fs.Files.setWorkingDirectory(root).unwrap();
    var everything = Shards.run([{name: "BendingStrokeTests", run: BendingStrokeTests.run},
      {name: "PressBrakeSimulationChecks", run: () -> {
        PressBrakeSimulationChecks.run(root, false);
        PressBrakeSimulationChecks.run(root, true);
      }
    },
      {name: "PressBrakeExtractionChecks", run: () -> {
        PressBrakeSimulationChecks.run(root, false, true);
        PressBrakeSimulationChecks.run(root, true, true);
      }
    },
      {name: "BendingHandlingTests", run: () -> BendingHandlingTests.run(root, (ok, message) -> {
        if (!ok) throw message;
      })},
        {name: "BendingCellServoTests", run: () -> BendingCellServoTests.run(root)},
        {
          name: "BendingCellTests",
          run: () -> BendingCellTests.run(root)
        },
        {name: "BendingRegripTests", run: () -> {
      BendingRegripTests.run(root);
      BendingRegripTests.run(root, {occurrence: "centringTable/top", connector: "seat"});
    }
    }]);
    var running = motionkit.robot.ProgramPlanner.shutdown();
    if (running != 0) throw "Physical press test left a planner running";
    if (everything) println("Physical hydraulic sheet acceptance passed");
  }
}
