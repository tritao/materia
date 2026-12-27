import machines.testing.integrity.MachineIntegrityHarness;
import machines.testing.integrity.MachineIntegrityHarness.MachineIntegritySpec;
import machines.testing.integrity.MachineIntegrityHarness.RepoFileSpec;
import std.test.TestCase;
import std.test.TestRun;

final SHARED_PARTS:Array<RepoFileSpec> = [
  {id: "project.printer.print-bed", relPath: "machines/printer/parts/print-bed.part.hxon"},
  {id: "project.mobile-base.sensor-deck", relPath: "machines/mobile-base/parts/sensor-deck.part.hxon"},
  {
    id: "project.sheet-router.spindle-carriage-plate",
    relPath: "machines/sheet-router/parts/spindle-carriage-plate.part.hxon"
  }
];

final MACHINES:Array<MachineIntegritySpec> = [
  {name: "foam-cutter", expectedOccurrences: 6, expectedMates: 6, expectedFixedMates: 6, expectedKinematicJoints: 0},
  {name: "printer", expectedOccurrences: 5, expectedMates: 4, expectedFixedMates: 3, expectedKinematicJoints: 1},
  {name: "mobile-base", expectedOccurrences: 3, expectedMates: 2, expectedFixedMates: 1, expectedKinematicJoints: 1},
  {name: "sheet-router", expectedOccurrences: 7, expectedMates: 7, expectedFixedMates: 5, expectedKinematicJoints: 2}
];

@:test function allFourMotionMachinesPassOcctIntegrityWithZeroHandleLeaks():Void {
  MachineIntegrityHarness.verifySuite(MACHINES, SHARED_PARTS);
}

function main():Int {
  return TestRun.run([
    new TestCase("allFourMotionMachinesPassOcctIntegrityWithZeroHandleLeaks",
      allFourMotionMachinesPassOcctIntegrityWithZeroHandleLeaks)
  ]);
}
