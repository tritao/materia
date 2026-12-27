import machines.testing.integrity.MachineIntegrityHarness;
import machines.testing.integrity.MachineIntegrityHarness.MachineIntegritySpec;

/** OCCT physical integrity gate for the 4 robotic arm machines. */
class RoboticsMachinesIntegrityTests {
  static final MACHINES:Array<MachineIntegritySpec> = [
    {
      name: "robot-arm",
      parts: [{id: "machines.robot-arm.robot-pedestal", relPath: "parts/robot-pedestal.part.hxon"}],
      expectedDocuments: 2,
      expectedOccurrences: 3,
      expectedMates: 2,
      expectedFixedMates: 0,
      expectedKinematicJoints: 2,
      logSummary: true
    },
    {
      name: "cobot-arm",
      expectedDocuments: 1,
      expectedOccurrences: 3,
      expectedMates: 2,
      expectedFixedMates: 0,
      expectedKinematicJoints: 2,
      logSummary: true
    },
    {
      name: "overhead-arm",
      parts: [{id: "machines.overhead-arm.overhead-mount-plate", relPath: "parts/overhead-mount-plate.part.hxon"}],
      expectedDocuments: 2,
      expectedOccurrences: 4,
      expectedMates: 3,
      expectedFixedMates: 1,
      expectedKinematicJoints: 2,
      logSummary: true
    },
    {
      name: "track-arm",
      parts: [{id: "machines.track-arm.track-riser-plate", relPath: "parts/track-riser-plate.part.hxon"}],
      expectedDocuments: 2,
      expectedOccurrences: 5,
      expectedMates: 4,
      expectedFixedMates: 1,
      expectedKinematicJoints: 3,
      logSummary: true
    }
  ];

  static function main():Void {
    MachineIntegrityHarness.verifySuite(MACHINES);
    println("Robotic arm machines OCCT integrity gate PASSED (4/4 machines, 0 overlaps, 0 floating mates, 0 OCCT handle leaks)");
  }
}
