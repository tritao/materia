import machines.testing.integrity.MachineIntegrityHarness;
import machines.testing.integrity.MachineIntegrityHarness.MachineIntegritySpec;
import machines.testing.integrity.MachineIntegrityHarness.RepoFileSpec;
import machines.testing.integrity.MachineIntegrityHarness.SubAssemblyIntegritySpec;

/** OCCT physical integrity & kinematic swept-clearance gate for the final 4 robotic workcells. */
class WorkcellMachinesIntegrityTests {
  static final SHARED_PARTS:Array<RepoFileSpec> = [
    {id: "machines.robot-arm.robot-pedestal", relPath: "machines/robot-arm/parts/robot-pedestal.part.hxon"},
    {id: "machines.robot-welder.welder-pedestal", relPath: "machines/robot-welder/parts/welder-pedestal.part.hxon"},
    {id: "machines.robot-welder.mig-torch-eoat", relPath: "machines/robot-welder/parts/mig-torch-eoat.part.hxon"},
    {
      id: "machines.robot-screwdriver.screw-feeder-bowl",
      relPath: "machines/robot-screwdriver/parts/screw-feeder-bowl.part.hxon"
    },
    {id: "machines.picking-station.picking-tote", relPath: "machines/picking-station/parts/picking-tote.part.hxon"},
    {
      id: "machines.machine-tending.cnc-column-base",
      relPath: "machines/machine-tending/parts/cnc-column-base.part.hxon"
    },
    {
      id: "machines.machine-tending.tending-drawer-tray",
      relPath: "machines/machine-tending/parts/tending-drawer-tray.part.hxon"
    }
  ];

  static final SHARED_SUB_ASSEMBLIES:Array<RepoFileSpec> = [
    {
      id: "machines.robot-welder.welding-robot-unit",
      relPath: "machines/robot-welder/parts/welding-robot-unit.assembly.hxon"
    },
    {id: "machines.robot-arm", relPath: "machines/robot-arm/robot-arm.assembly.hxon"}
  ];

  static final STANDALONE_SUB_ASSEMBLIES:Array<SubAssemblyIntegritySpec> = [
    {
      name: "welding-robot-unit",
      relPath: "machines/robot-welder/parts/welding-robot-unit.assembly.hxon",
      expectedOccurrences: 3,
      expectedFixedMates: 2
    }
  ];

  static final WORKCELLS:Array<MachineIntegritySpec> = [
    {
      name: "robot-welder",
      expectedDocuments: 4,
      expectedOccurrences: 3,
      expectedMates: 0,
      expectedFixedMates: 0,
      expectedKinematicJoints: 0,
      subAssemblyOccurrence: "robot_unit",
      logSummary: true
    },
    {
      name: "robot-screwdriver",
      expectedDocuments: 2,
      expectedOccurrences: 4,
      expectedMates: 3,
      expectedFixedMates: 1,
      expectedKinematicJoints: 2,
      logSummary: true
    },
    {
      name: "picking-station",
      expectedDocuments: 2,
      expectedOccurrences: 6,
      expectedMates: 4,
      expectedFixedMates: 3,
      expectedKinematicJoints: 1,
      logSummary: true
    },
    {
      name: "machine-tending",
      expectedDocuments: 3,
      expectedOccurrences: 6,
      expectedMates: 2,
      expectedFixedMates: 1,
      expectedKinematicJoints: 1,
      subAssemblyOccurrence: "robot_arm_unit",
      logSummary: true
    }
  ];

  static function main():Void {
    MachineIntegrityHarness.verifySuite(WORKCELLS, SHARED_PARTS, SHARED_SUB_ASSEMBLIES, STANDALONE_SUB_ASSEMBLIES);
    println("Robotic workcell machines OCCT integrity & sweep gate PASSED (4/4 workcells, 2/2 sub-assemblies, 3/3 kinematic sweeps, 0 overlaps, 0 OCCT handle leaks)");
  }
}
