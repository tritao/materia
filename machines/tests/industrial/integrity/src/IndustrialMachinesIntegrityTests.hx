import machines.testing.integrity.MachineIntegrityHarness;
import machines.testing.integrity.MachineIntegrityHarness.MachineIntegritySpec;

/** OCCT physical integrity gate for the 3 heavy industrial machines. */
class IndustrialMachinesIntegrityTests {
  static final MACHINES:Array<MachineIntegritySpec> = [
    {
      name: "bench-mill",
      parts: [{id: "machines.bench-mill.mineral-cast-base", relPath: "parts/mineral-cast-base.part.hxon"}],
      expectedDocuments: 2,
      expectedOccurrences: 6,
      expectedMates: 4,
      expectedFixedMates: 2,
      expectedKinematicJoints: 2,
      logSummary: true
    },
    {
      name: "press-brake",
      parts: [{id: "machines.press-brake.backgauge-finger", relPath: "parts/backgauge-finger.part.hxon"}],
      expectedDocuments: 2,
      expectedOccurrences: 5,
      expectedMates: 3,
      expectedFixedMates: 1,
      expectedKinematicJoints: 2,
      logSummary: true
    },
    {
      name: "cabinet-assembly",
      parts: [{id: "machines.cabinet-assembly.din-backpanel", relPath: "parts/din-backpanel.part.hxon"}],
      expectedDocuments: 2,
      expectedOccurrences: 6,
      expectedMates: 4,
      expectedFixedMates: 4,
      expectedKinematicJoints: 0,
      logSummary: true
    }
  ];

  static function main():Void {
    MachineIntegrityHarness.verifySuite(MACHINES);
    println("Heavy industrial machines OCCT integrity gate PASSED (3/3 machines, 0 overlaps, 0 floating mates, 0 OCCT handle leaks)");
  }
}
