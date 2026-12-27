import machines.testing.configurator.MachineConfiguratorHarness;
import machines.testing.configurator.MachineConfiguratorHarness.MachineConfiguratorSpec;
import std.expression.Value;

/** Pure-data Host + Wasm-GC configurator gate for robot-arm, cobot-arm, overhead-arm, and track-arm. */
class RoboticsMachinesTests {
  static function specs():Array<MachineConfiguratorSpec> {
    final edit = MachineConfiguratorHarness.edit;
    final driftEdit = MachineConfiguratorHarness.driftEdit;
    return [
      {
        name: "robot-arm",
        projectSource: Embed.text("../../../robot-arm/materia.project.hxon"),
        assemblySource: Embed.text("../../../robot-arm/robot-arm.assembly.hxon"),
        lockSource: Embed.text("../../../robot-arm/materia.lock.hxon"),
        expectedProjectName: "6-Axis Industrial Robot Arm",
        expectedOccurrences: 3,
        expectedMates: 2,
        expectedConnections: 4,
        expectedBomItems: 4,
        expectedPortsCount: 4,
        expectedPortNames: ["base", "flange", "tcp", "power_in"],
        minBomLines: 7,
        expectedBom: [
          "MK-RA-PED-700-S355", "MK-ARM-SER-900-10KG-FLR", "MK-GRP-ELC-60MM-200N",
          "MK-CTRL-6AX-400V", "MK-TP-10IN-ESTOP", "MK-DRESS-900-ELC"
        ],
        expectedBomQtys: ["MK-ANC-M16-140" => 4.0],
        expectedConnectionKinds: ["electrical.power", "electrical.io"],
        liveEdits: [
          driftEdit([
            edit("arm", "payloadKg", Number(16.0, "mass")),
            edit("gripper", "openingMm", Number(45.0, "length"))
          ], [
            "arm",
            "gripper"
          ])
        ]
      },
      {
        name: "cobot-arm",
        projectSource: Embed.text("../../../cobot-arm/materia.project.hxon"),
        assemblySource: Embed.text("../../../cobot-arm/cobot-arm.assembly.hxon"),
        lockSource: Embed.text("../../../cobot-arm/materia.lock.hxon"),
        expectedProjectName: "Reach850 Collaborative Robot Arm",
        expectedOccurrences: 3,
        expectedMates: 2,
        expectedConnections: 4,
        expectedBomItems: 4,
        expectedPortsCount: 4,
        expectedPortNames: ["base", "flange", "tcp", "work_surface"],
        minBomLines: 7,
        expectedBom: [
          "MK-TBL-SLT-1200X800X850", "MK-ARM-COB-850-5KG-FLR", "MK-GRP-ELC-50MM-140N",
          "MK-FT-ISO50-200N", "MK-COBOT-CTRL-48V", "MK-COBOT-TP-8IN"
        ],
        expectedBomQtys: ["MK-KIT-TBN-M10" => 4.0],
        expectedConnectionKinds: ["electrical.power", "electrical.io.safety"],
        liveEdits: [
          driftEdit([
            edit("cobot", "j1Deg", Number(30.0, "angle")),
            edit("gripper", "gripForceN", Number(180.0, "force"))
          ], [
            "cobot",
            "gripper"
          ])
        ]
      },
      {
        name: "overhead-arm",
        projectSource: Embed.text("../../../overhead-arm/materia.project.hxon"),
        assemblySource: Embed.text("../../../overhead-arm/overhead-arm.assembly.hxon"),
        lockSource: Embed.text("../../../overhead-arm/materia.lock.hxon"),
        expectedProjectName: "Overhead Inverted Robot Arm",
        expectedOccurrences: 4,
        expectedMates: 3,
        expectedConnections: 4,
        expectedBomItems: 4,
        expectedPortsCount: 4,
        expectedPortNames: ["base", "flange", "tcp", "cabinet_in"],
        minBomLines: 8,
        expectedBom: [
          "MK-FRM-4040-1600X1400X1900-FT-CB", "MK-OHA-PLT-260X260X20", "MK-ARM-SER-900-10KG-INV",
          "MK-GRP-ELC-60MM-200N", "MK-FEST-C30-1600", "MK-CTRL-6AX-400V"
        ],
        expectedBomQtys: ["MK-GUS-4040-HVY" => 16.0],
        expectedConnectionKinds: ["electrical.power", "electrical.io"],
        liveEdits: [
          driftEdit([
            edit("mount_plate", "plate_thickness", Number(25.0, "length")),
            edit("arm", "j2Deg", Number(-20.0, "angle"))
          ], [
            "mount_plate",
            "arm"
          ])
        ]
      },
      {
        name: "track-arm",
        projectSource: Embed.text("../../../track-arm/materia.project.hxon"),
        assemblySource: Embed.text("../../../track-arm/track-arm.assembly.hxon"),
        lockSource: Embed.text("../../../track-arm/materia.lock.hxon"),
        expectedProjectName: "7-Axis Track-Mounted Robot Arm",
        expectedOccurrences: 5,
        expectedMates: 4,
        expectedConnections: 5,
        expectedBomItems: 4,
        expectedPortsCount: 4,
        expectedPortNames: ["base", "flange", "tcp", "carriage"],
        minBomLines: 9,
        expectedBom: [
          "MK-FRM-4040-2000X600X450-FT-CB", "MK-LIN-BLT-80MM-1500", "MK-TRA-RISER-220X220X24",
          "MK-ARM-SER-900-10KG-FLR", "MK-GRP-ELC-60MM-200N", "MK-ECHAIN-1500-55X75", "MK-CTRL-7AX-400V"
        ],
        expectedBomQtys: ["MK-ANC-M12-120" => 8.0],
        expectedConnectionKinds: ["electrical", "electrical.power", "electrical.io"],
        liveEdits: [
          driftEdit([
            edit("track", "payloadKg", Number(75.0, "mass")),
            edit("riser_plate", "plate_thickness", Number(30.0, "length"))
          ], [
            "track",
            "riser_plate"
          ])
        ]
      }
    ];
  }

  static function main():Void {
    final registry = MachineConfiguratorHarness.buildRegistry([
      {id: "machines.robot-arm.robot-pedestal",
        source: Embed.text("../../../robot-arm/parts/robot-pedestal.part.hxon")},
      {
        id: "machines.overhead-arm.overhead-mount-plate",
        source: Embed.text("../../../overhead-arm/parts/overhead-mount-plate.part.hxon")
      },
      {
        id: "machines.track-arm.track-riser-plate",
        source: Embed.text("../../../track-arm/parts/track-riser-plate.part.hxon")
      }
    ]);
    MachineConfiguratorHarness.verifyAll(specs(), registry);
    println("Robotic arm machines pure-data gate PASSED (robot-arm, cobot-arm, overhead-arm, track-arm)");
  }
}
