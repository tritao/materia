import machines.testing.configurator.MachineConfiguratorHarness;
import machines.testing.configurator.MachineConfiguratorHarness.MachineConfiguratorSpec;
import materia.machine.facets.WeldingFacet;
import materia.project.authoring.ComponentAssembly;
import std.expression.Value;
import std.test.Expect;

/** Pure-data Host + Wasm-GC configurator gate for robot-welder, robot-screwdriver, picking-station, machine-tending. */
class WorkcellMachinesTests {
  static final WELDER_UNIT_ASSEMBLY = Embed.text("../../../robot-welder/parts/welding-robot-unit.assembly.hxon");

  static function specs():Array<MachineConfiguratorSpec> {
    final edit = MachineConfiguratorHarness.edit;
    final driftEdit = MachineConfiguratorHarness.driftEdit;
    return [{name: "robot-welder",
      projectSource: Embed.text("../../../robot-welder/materia.project.hxon"),
      assemblySource: Embed.text("../../../robot-welder/robot-welder.assembly.hxon"),
      lockSource: Embed.text("../../../robot-welder/materia.lock.hxon"),
      expectedProjectName: "6-Axis MIG Robot Welding Cell",
      expectedOccurrences: 3,
      expectedConnections: 5,
      expectedBomItems: 5,
      expectedPortsCount: 4,
      minBomLines: 12,
      expectedBom: [
        "MK-ENC-4040-2200X1600X2100", "MK-TBL-WLD-1000X800X800", "MK-WLD-GAS-ARCO2-50L",
        "MK-WLD-PSU-350A", "MK-EXH-HEPA-1200", "MK-RW-PED-700-S355",
        "MK-ARM-SER-900-10KG-FLR", "MK-RW-TORCH-MIG350", "MK-CTRL-WLD-6AX", "MK-DRESS-MIG-900"
      ],
      expectedBomQtys: ["MK-WLD-WIRE-ER70S6-10" => 2.0, "MK-WLD-TIP-10MM" => 2.0],
      expectedConnectionKinds: ["electrical.power", "welding", "fluid.gas", "fluid.exhaust"],
      onEvaluated: ev -> {
        final weldTableBp = ev.blueprint("weld_table");
        Expect.that(weldTableBp != null);
        if (weldTableBp != null) {
          final weldFacets = WeldingFacet.allFrom(weldTableBp).unwrap();
          Expect.equal(weldFacets.length, 1);
          Expect.that(weldFacets[0].role.match(WorkReturn("work_return", "top_surface")));
        }
      },
        liveEdits: [
          driftEdit([
            edit("robot_unit", "reach_mm", Number(1000.0, "length")),
            edit("weld_table", "depthMm", Number(900.0, "length"))
          ], [
            "robot_unit",
            "weld_table"
          ])
        ]},
        {
          name: "robot-screwdriver",
          projectSource: Embed.text("../../../robot-screwdriver/materia.project.hxon"),
          assemblySource: Embed.text("../../../robot-screwdriver/robot-screwdriver.assembly.hxon"),
          lockSource: Embed.text("../../../robot-screwdriver/materia.lock.hxon"),
          expectedProjectName: "Robotic Auto-Feed Screwdriving Cell",
          expectedOccurrences: 4,
          expectedMates: 3,
          expectedConnections: 5,
          expectedBomItems: 5,
          expectedPortsCount: 4,
          minBomLines: 9,
          expectedBom: [
            "MK-TBL-SLT-1400X900X850", "MK-ARM-COB-850-5KG-FLR", "MK-SCR-M4-35DNM-VAC",
            "MK-RS-FEEDER-M4-VB220", "MK-CTRL-TRQ-EC48", "MK-COBOT-CTRL-48V", "MK-VAC-GEN-65KPA"
          ],
          expectedBomQtys: ["MK-SCR-M4X12-A2-1K" => 2.0, "MK-BIT-T20-S2-5PK" => 2.0],
          expectedConnectionKinds: ["electrical.power", "fluid.pneumatic", "machinekit.screw-feeder"],
          liveEdits: [
            driftEdit([
              edit("screwdriver", "strokeMm", Number(60.0, "length")),
              edit("feeder", "bowl_diameter", Number(250.0, "length"))
            ], [
              "screwdriver",
              "feeder"
            ])
          ]
        },
        {
          name: "picking-station",
          projectSource: Embed.text("../../../picking-station/materia.project.hxon"),
          assemblySource: Embed.text("../../../picking-station/picking-station.assembly.hxon"),
          lockSource: Embed.text("../../../picking-station/materia.lock.hxon"),
          expectedProjectName: "Robotic Bin-Picking Station",
          expectedOccurrences: 6,
          expectedMates: 4,
          expectedConnections: 4,
          expectedBomItems: 4,
          expectedPortsCount: 4,
          minBomLines: 10,
          expectedBom: [
            "MK-TBL-RCK-1200X500X1500", "MK-TBL-SLT-1400X800X850", "MK-ARM-COB-850-5KG-FLR",
            "MK-VAC-4X30-65KPA-FIX", "MK-LIN-BLT-NEMA23-250", "MK-PS-TOTE-220X180",
            "MK-VIS-RGBD-BIN1", "MK-CTRL-PICK-48V", "MK-VAC-EJECT-65K"
          ],
          expectedBomQtys: ["MK-TOTE-ESD-400X300" => 6.0],
          expectedConnectionKinds: ["electrical.power", "pneumatic.vacuum"],
          prismaticJoint: {
            jointId: "j_tote_shuttle", occurrenceId: "tote_shuttle", axis: "x",
            restCoord: -5.0, midValue: 125.0, midCoord: 120.0, midZ: 908.0,
            maxValue: 250.0, maxCoord: 245.0, overLimitValue: 300.0
          },
          liveEdits: [
            driftEdit([
              edit("vacuum_head", "vacuumKpa", Number(75.0, "")),
              edit("rack", "widthMm", Number(1400.0, "length"))
            ], [
              "vacuum_head",
              "rack"
            ])
          ]
        },
        {
          name: "machine-tending",
          projectSource: Embed.text("../../../machine-tending/materia.project.hxon"),
          assemblySource: Embed.text("../../../machine-tending/machine-tending.assembly.hxon"),
          lockSource: Embed.text("../../../machine-tending/materia.lock.hxon"),
          expectedProjectName: "Multi-Machine CNC Tending Cell",
          expectedOccurrences: 6,
          expectedMates: 2,
          expectedConnections: 5,
          expectedBomItems: 5,
          expectedPortsCount: 5,
          expectedPortNames: ["floor_mount", "robot_tcp", "spindle_nose", "infeed_surface", "exhaust_port"],
          minBomLines: 17,
          expectedBom: [
            "MK-ENC-4040-2600X1800X2200", "MK-TBL-SLT-600X900X800", "MK-MT-CNC-BASE-560",
            "MK-MT-DRAWER-320X260", "MK-MLH-BT30-2200W-12K-PDB", "MK-PLC-TEND-PN24",
            "MK-VISE-PNE-125", "MK-MIST-EXH-125", "MK-RA-PED-700-S355",
            "MK-ARM-SER-900-10KG-FLR", "MK-GRP-ELC-60MM-200N", "MK-CTRL-6AX-400V",
            "MK-TP-10IN-ESTOP", "MK-DRESS-900-ELC"
          ],
          expectedBomQtys: ["MK-MT-TRAY-6061-12" => 4.0, "MK-TOOL-BT30-ER32" => 6.0, "MK-ANC-M16-140" => 4.0],
          expectedConnectionKinds: ["electrical.power", "fluid.pneumatic", "electrical.safety-io"],
          prismaticJoint: {
            jointId: "j_tending_drawer", occurrenceId: "tending_drawer", axis: "y",
            restCoord: -200.0, midValue: 100.0, midCoord: -100.0, midZ: 800.0,
            maxValue: 200.0, maxCoord: 0.0, overLimitValue: 250.0
          },
          liveEdits: [
            driftEdit([
              edit("mill_head", "quillTravelMm", Number(150.0, "length")),
              edit("robot_arm_unit", "reach_mm", Number(1050.0, "length"))
            ], [
              "mill_head",
              "robot_arm_unit"
            ])
          ]
        }];
  }

  static function main():Void {
    final registry = MachineConfiguratorHarness.buildRegistry([
      {id: "machines.robot-arm.robot-pedestal",
        source: Embed.text("../../../robot-arm/parts/robot-pedestal.part.hxon")},
      {
        id: "machines.robot-welder.welder-pedestal",
        source: Embed.text("../../../robot-welder/parts/welder-pedestal.part.hxon")
      },
      {
        id: "machines.robot-welder.mig-torch-eoat",
        source: Embed.text("../../../robot-welder/parts/mig-torch-eoat.part.hxon")
      },
      {
        id: "machines.robot-screwdriver.screw-feeder-bowl",
        source: Embed.text("../../../robot-screwdriver/parts/screw-feeder-bowl.part.hxon")
      },
      {
        id: "machines.picking-station.picking-tote",
        source: Embed.text("../../../picking-station/parts/picking-tote.part.hxon")
      },
      {
        id: "machines.machine-tending.cnc-column-base",
        source: Embed.text("../../../machine-tending/parts/cnc-column-base.part.hxon")
      },
      {
        id: "machines.machine-tending.tending-drawer-tray",
        source: Embed.text("../../../machine-tending/parts/tending-drawer-tray.part.hxon")
      }
    ], [
      {id: "machines.robot-welder.welding-robot-unit", source: WELDER_UNIT_ASSEMBLY},
      {id: "machines.robot-arm", source: Embed.text("../../../robot-arm/robot-arm.assembly.hxon")}
    ]);

    // Verify sub-assembly directly as well as composed inside the welding workcell.
    final unitEval = ComponentAssembly.open(WELDER_UNIT_ASSEMBLY, registry).unwrap();
    Expect.that(!unitEval.hasErrors());
    Expect.equal(unitEval.resolved.length, 3);
    Expect.equal(unitEval.mates.length, 2);

    MachineConfiguratorHarness.verifyAll(specs(), registry);
    println("Robotic workcell machines pure-data gate PASSED (robot-welder, robot-screwdriver, picking-station, machine-tending)");
  }
}
