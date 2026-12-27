import machinekit.facets.PneumaticFacet;
import machinekit.facets.WeldingFacet;
import machines.testing.configurator.MachineConfiguratorHarness;
import machines.testing.configurator.MachineConfiguratorHarness.MachineConfiguratorSpec;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

/**
 * Pure-data Host + Wasm-GC configurator gate for the 5 Cartesian & Gantry machines in `machines/`.
 * Zero OCCT or native dependencies — runs identically on Host and `--target wasm-gc`.
 */
class CartesianConfiguratorTests {
  static function specs():Array<MachineConfiguratorSpec> {
    final singleEdit = MachineConfiguratorHarness.singleHashEdit;
    return [{
      name: "xyz-stage",
      projectSource: Embed.text("../../../../xyz-stage/materia.project.hxon"),
      assemblySource: Embed.text("../../../../xyz-stage/xyz-stage.assembly.hxon"),
      lockSource: Embed.text("../../../../xyz-stage/materia.lock.hxon"),
      expectedOccurrences: 4,
      expectedMates: 3,
      expectedConnections: 2,
      expectedBom: [
        "MK-FRM-4040-600X500X400-FT-CB", "MK-LIN-BS-NEMA17-200", "MK-LIN-BS-NEMA17-150",
        "MK-LIN-BS-NEMA17-100", "MK-LIM-IND-NPN", "MK-CC-10X20", "MK-DRV-24V-3AX"
      ],
      liveEdits: [singleEdit("x_stage", "position", Number(150.0, "length"))]
    },
      {name: "gantry-picker",
      projectSource: Embed.text("../../../../gantry-picker/materia.project.hxon"),
      assemblySource: Embed.text("../../../../gantry-picker/gantry-picker.assembly.hxon"),
      lockSource: Embed.text("../../../../gantry-picker/materia.lock.hxon"),
      parts: [{
        id: "parts/vacuum-ejector",
        source: Embed.text("../../../../gantry-picker/parts/vacuum-ejector.part.hxon")
      }],
      expectedOccurrences: 6,
      expectedMates: 5,
      expectedConnections: 3,
      expectedBom: [
        "MK-FRM-4040-1000X800X600-FT-CB", "MK-LIN-BLT-NEMA23-500", "MK-LIN-BLT-NEMA23-800",
        "MK-LIN-BLT-NEMA17-250", "MK-VAC-4X30-65KPA-FIX", "MK-PNEU-EJCT-65KPA",
        "MK-PNEU-TUBE-6MM", "MK-PNEU-FIT-G18-6", "MK-VAC-CUP-30-NBR"
      ],
      onEvaluated: ev -> {
        final vacBp = ev.blueprint("vacuum_head");
        Expect.that(vacBp != null);
        if (vacBp != null) Expect.equal(PneumaticFacet.allFrom(vacBp).unwrap().length, 5);
      },
        liveEdits: [singleEdit("vacuum_head", "cupCount", Number(6.0, ""))]},
        {name: "gantry-welder",
        projectSource: Embed.text("../../../../gantry-welder/materia.project.hxon"),
        assemblySource: Embed.text("../../../../gantry-welder/gantry-welder.assembly.hxon"),
        lockSource: Embed.text("../../../../gantry-welder/materia.lock.hxon"),
        parts: [
          {id: "parts/mig-power-source",
            source: Embed.text("../../../../gantry-welder/parts/mig-power-source.part.hxon")},
          {id: "parts/gas-supply", source: Embed.text("../../../../gantry-welder/parts/gas-supply.part.hxon")}
        ],
        expectedOccurrences: 4,
        expectedMates: 1,
        expectedConnections: 2,
        expectedBom: [
          "MK-GWL-1200X1000X600-350A-INT", "MK-FRM-4040-900X600X760-FT-CB", "WLD-PSU-350A",
          "GAS-CYL-50L-ARCO2", "WLD-WIRE-ER70S6-1.2-15KG", "WLD-TIP-M6-1.2", "WLD-NOZ-350A"
        ],
        onEvaluated: ev -> {
      final welderBp = ev.blueprint("welder");
      Expect.that(welderBp != null);
      if (welderBp != null) Expect.equal(WeldingFacet.allFrom(welderBp).unwrap().length, 2);
    },
      liveEdits: [singleEdit("welder", "spanX", Number(1800.0, "length"))]},
      {
        name: "corexy",
        projectSource: Embed.text("../../../../corexy/materia.project.hxon"),
        assemblySource: Embed.text("../../../../corexy/corexy.assembly.hxon"),
        lockSource: Embed.text("../../../../corexy/materia.lock.hxon"),
        expectedOccurrences: 3,
        expectedMates: 2,
        expectedConnections: 2,
        expectedBom: [
          "MK-FRM-3030-460X460X420-FT-CB", "MK-CXY-GT26-20T-350X350", "MK-LIN-BS-NEMA17-150",
          "MK-BELT-GT2-6", "MK-PUL-GT2-20T-5", "MK-IDL-GT2-20T-5"
        ],
        liveEdits: [singleEdit("xy_gantry", "headX", Number(260.0, "length"))]
      },
      {
        name: "cnc-router",
        projectSource: Embed.text("../../../../cnc-router/materia.project.hxon"),
        assemblySource: Embed.text("../../../../cnc-router/cnc-router.assembly.hxon"),
        lockSource: Embed.text("../../../../cnc-router/materia.lock.hxon"),
        parts: [{
          id: "parts/nema-mount-plate",
          source: Embed.text("../../../../cnc-router/parts/nema-mount-plate.part.hxon")
        }],
        expectedOccurrences: 7,
        expectedVariants: 1,
        expectedMates: 7,
        expectedConnections: 3,
        expectedBom: [
          "MK-FRM-4040-800X1000X750-FT-CB", "MK-LIN-BS-NEMA23-650", "MK-LIN-BS-NEMA23-200",
          "CNC-PLATE-NEMA23-110X90X18", "MK-SPD-2200W-ER20-WC-24K", "MK-DRAG-18X37",
          "MK-COL-ER20-SET13", "MK-VFD-2200W-220V"
        ],
        expectedBomQtys: ["MK-LIN-BS-NEMA23-700" => 2.0],
        liveEdits: [singleEdit("mount_plate", "thickness", Number(24.0, "length"))]
      }];
  }

  static function testAllFiveMachinesPureDataLockfileBomAndEdits():Void
    MachineConfiguratorHarness.verifyAll(specs());

  static function main():Int
    return TestRun.run([
      new TestCase("allFiveCartesianAndGantryMachinesPureDataLockfileBomAndEdits",
        testAllFiveMachinesPureDataLockfileBomAndEdits)
    ]);
}
