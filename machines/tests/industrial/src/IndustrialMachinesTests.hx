import machines.testing.configurator.MachineConfiguratorHarness;
import machines.testing.configurator.MachineConfiguratorHarness.MachineConfiguratorSpec;
import std.expression.Value;
import std.test.Expect;

/** Pure-data Host + Wasm-GC configurator gate for bench-mill, press-brake, and cabinet-assembly. */
class IndustrialMachinesTests {
  static function specs():Array<MachineConfiguratorSpec> {
    final edit = MachineConfiguratorHarness.edit;
    final driftEdit = MachineConfiguratorHarness.driftEdit;
    return [{
      name: "bench-mill",
      projectSource: Embed.text("../../../bench-mill/materia.project.hxon"),
      assemblySource: Embed.text("../../../bench-mill/bench-mill.assembly.hxon"),
      lockSource: Embed.text("../../../bench-mill/materia.lock.hxon"),
      expectedProjectName: "BT30 Mineral-Cast Bench Mill",
      expectedOccurrences: 6,
      expectedMates: 4,
      expectedConnections: 6,
      expectedBomItems: 5,
      expectedPortsCount: 3,
      minBomLines: 10,
      expectedBom: ["MK-BM-BASE-EG640", "MK-MLH-BT30-2200W-12K-PDB", "OIL-VG68-5L", "COOL-SYN-5L"],
      expectedBomQtys: ["BT30-ER32-70" => 6.0, "MK-LUBE-WAY-2L" => 1.0],
      expectedConnectionKinds: ["electrical.power", "fluid.pneumatic", "fluid.coolant"],
      liveEdits: [
        driftEdit([
          edit("mill_head", "maxRpm", Number(15000.0, "")),
          edit("x_stage", "position", Number(240.0, "length"))
        ], [
          "mill_head",
          "x_stage"
        ])
      ]
    },
      {
        name: "press-brake",
        projectSource: Embed.text("../../../press-brake/materia.project.hxon"),
        assemblySource: Embed.text("../../../press-brake/press-brake.assembly.hxon"),
        lockSource: Embed.text("../../../press-brake/materia.lock.hxon"),
        expectedProjectName: "Hydraulic Servo Press Brake",
        expectedOccurrences: 5,
        expectedMates: 3,
        expectedConnections: 5,
        expectedBomItems: 4,
        expectedPortsCount: 3,
        minBomLines: 9,
        expectedBom: [
          "MK-PRB-1250MM-35T", "MK-PRB-FINGER-160", "MK-PRB-PUNCH-SEG-1250",
          "MK-PRB-VDIE-SEG-1250", "MK-SAFE-LC-1400"
        ],
        expectedBomQtys: ["OIL-HYD-VG46-20L" => 2.0],
        expectedConnectionKinds: ["fluid.hydraulic", "electrical.power", "electrical.safety-io"],
        liveEdits: [
          driftEdit([
            edit("bg_finger", "reach_length", Number(190.0, "length")),
            edit("press_ram", "tonnageT", Number(50.0, ""))
          ], [
            "bg_finger",
            "press_ram"
          ])
        ]
      },
      {name: "cabinet-assembly",
      projectSource: Embed.text("../../../cabinet-assembly/materia.project.hxon"),
      assemblySource: Embed.text("../../../cabinet-assembly/cabinet-assembly.assembly.hxon"),
      lockSource: Embed.text("../../../cabinet-assembly/materia.lock.hxon"),
      expectedProjectName: "CNC Control and Tool-Changer Cabinet",
      expectedOccurrences: 6,
      expectedVariants: 1,
      expectedMates: 4,
      expectedConnections: 3,
      expectedBomItems: 6,
      expectedPortsCount: 3,
      minBomLines: 11,
      expectedBom: ["MK-CAB-BP-780X680", "MK-DIN-TS35-700", "MK-MCB-3P-32A", "MK-CONT-SAFE-24V"],
      expectedBomQtys: [
        "MK-SRV-60-400W-IP65-NB" => 2.0,
        "MK-SRV-60-400W-IP65-BRK" => 1.0,
        "MK-TERM-4MM2" => 24.0
      ],
      expectedConnectionKinds: ["electrical.power", "electrical.dc24v", "electrical.safety-io"],
      onEvaluated: ev -> {
        for (id in ["drive_x", "drive_y", "drive_z"]) Expect.equal(ev.occurrence(id)?.variantId ?? "", "v_servo_drive");
        Expect.that(ev.occurrence("drive_x")?.resolvedInputs?.get("brake")?.match(Boolean(false)) == true);
        Expect.that(ev.occurrence("drive_y")?.resolvedInputs?.get("brake")?.match(Boolean(false)) == true);
        Expect.that(ev.occurrence("drive_z")?.resolvedInputs?.get("brake")?.match(Boolean(true)) == true);
      },
        liveEdits: [
          driftEdit([edit("v_servo_drive", "sealing", Text("IP67"))], ["drive_x", "drive_y", "drive_z"], 3,
            ev -> Expect.that(ev.occurrence("drive_z")?.resolvedInputs?.get("brake")?.match(Boolean(true)) == true))
        ]}];
  }

  static function main():Void {
    final registry = MachineConfiguratorHarness.buildRegistry([
      {
        id: "machines.bench-mill.mineral-cast-base",
        source: Embed.text("../../../bench-mill/parts/mineral-cast-base.part.hxon")
      },
      {
        id: "machines.press-brake.backgauge-finger",
        source: Embed.text("../../../press-brake/parts/backgauge-finger.part.hxon")
      },
      {
        id: "machines.cabinet-assembly.din-backpanel",
        source: Embed.text("../../../cabinet-assembly/parts/din-backpanel.part.hxon")
      }
    ]);
    MachineConfiguratorHarness.verifyAll(specs(), registry);
    println("Heavy industrial machines pure-data gate PASSED (bench-mill, press-brake, cabinet-assembly)");
  }
}
