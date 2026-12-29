import machines.testing.integrity.MachineIntegrityHarness;
import machines.testing.integrity.MachineIntegrityHarness.MachineIntegritySpec;
import materia.machine.facets.PneumaticFacet;
import materia.machine.facets.WeldingFacet;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

class CartesianIntegrityTests {
  static function specs():Array<MachineIntegritySpec> {
    return [{
      name: "xyz-stage",
      checkProjectName: true,
      skipFloorCheck: true,
      expectedOccurrences: 4,
      expectedMates: 3,
      expectedFixedMates: 1,
      expectedKinematicJoints: 2,
      expectedConnections: 2
    },
      {name: "gantry-picker",
      parts: [{id: "parts/vacuum-ejector", relPath: "parts/vacuum-ejector.part.hxon"}],
      checkProjectName: true,
      skipFloorCheck: true,
      expectedOccurrences: 6,
      expectedMates: 5,
      expectedFixedMates: 2,
      expectedKinematicJoints: 3,
      expectedConnections: 3,
      onEvaluated: ev -> {
        final vacBp = ev.blueprint("vacuum_head");
        Expect.that(vacBp != null);
        if (vacBp != null) {
          Expect.equal(PneumaticFacet.allFrom(vacBp).unwrap().length, 5);
        }
      }
    },
      {name: "gantry-welder",
      parts: [
        {id: "parts/mig-power-source", relPath: "parts/mig-power-source.part.hxon"},
        {id: "parts/gas-supply", relPath: "parts/gas-supply.part.hxon"}
      ],
      checkProjectName: true,
      skipFloorCheck: true,
      expectedOccurrences: 4,
      expectedMates: 1,
      expectedFixedMates: 0,
      expectedKinematicJoints: 1,
      expectedConnections: 2,
      onEvaluated: ev -> {
        final welderBp = ev.blueprint("welder");
        Expect.that(welderBp != null);
        if (welderBp != null) {
          Expect.equal(WeldingFacet.allFrom(welderBp).unwrap().length, 2);
        }
      }
    },
      {
        name: "corexy",
        checkProjectName: true,
        skipFloorCheck: true,
        expectedOccurrences: 3,
        expectedMates: 2,
        expectedFixedMates: 1,
        expectedKinematicJoints: 1,
        expectedConnections: 2
      },
      {name: "cnc-router",
      parts: [{id: "parts/nema-mount-plate", relPath: "parts/nema-mount-plate.part.hxon"}],
      checkProjectName: true,
      skipFloorCheck: true,
      expectedOccurrences: 7,
      expectedMates: 7,
      expectedFixedMates: 5,
      expectedKinematicJoints: 2,
      expectedConnections: 3,
      onCompiledOccurrence: (occId, compiled) -> {
        if (occId == "mount_plate") {
          Expect.that(compiled.port("base") != null);
          Expect.that(compiled.port("mount_face") != null);
          Expect.that(compiled.port("top_face") != null);
          // 110 x 90 x 18 = 178,200 mm^3 minus pilot recess and 4 counterbored M5 holes
          Expect.that(compiled.part.volume() > 165000.0 && compiled.part.volume() < 176000.0);
        }
      }
    }];
  }

  static function testAllFiveMachinesIntegrityAndZeroLeaks():Void {
    MachineIntegrityHarness.verifySuite(specs());
  }

  static function main():Int {
    return TestRun.run([
      TestCase("allFiveCartesianAndGantryMachinesPassBlueprintIntegrityWithZeroLeaks",
        testAllFiveMachinesIntegrityAndZeroLeaks)
    ]);
  }
}
