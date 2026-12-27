import machines.testing.configurator.MachineConfiguratorHarness;
import machines.testing.configurator.MachineConfiguratorHarness.MachineConfiguratorSpec;
import std.expression.Value;
import std.test.TestCase;
import std.test.TestRun;

final FOAM_SPEC:MachineConfiguratorSpec = {
  name: "foam-cutter",
  projectSource: Embed.text("../../../foam-cutter/materia.project.hxon"),
  assemblySource: Embed.text("../../../foam-cutter/foam-cutter.assembly.hxon"),
  lockSource: Embed.text("../../../foam-cutter/materia.lock.hxon"),
  expectedProjectName: "4-Axis Hot-Wire Foam Cutter",
  expectedOccurrences: 6,
  expectedVariants: 2,
  expectedMates: 6,
  expectedConnections: 4,
  expectedBomItems: 3,
  expectedPortsCount: 3,
  expectedBomQtys: [
    "MK-LIN-BLT-NEMA23-800" => 2.0, "MK-LIN-BS-NEMA17-500" => 2.0,
    "MK-HWB-1144MM-160W" => 1.0, "NICR8020-035-50M" => 2.0, "MK-FC-SPR-15N" => 4.0
  ],
  liveEdits: [
    {
      edits: [MachineConfiguratorHarness.edit("bow", "wirePowerW", Number(220.0, "power"))],
      changedOccurrences: ["bow"],
      unchangedOccurrences: ["table"],
      expectedBomQtys: ["MK-HWB-1144MM-220W" => 1.0]
    },
    {
      edits: [MachineConfiguratorHarness.edit("horiz_axis", "position", Number(550.0, "length"))],
      changedOccurrences: ["stage_x", "stage_u"],
      equalHashPairs: [{a: "stage_x", b: "stage_u"}]
    }
  ]
};

final PRINTER_SPEC:MachineConfiguratorSpec = {
  name: "printer",
  projectSource: Embed.text("../../../printer/materia.project.hxon"),
  assemblySource: Embed.text("../../../printer/printer.assembly.hxon"),
  lockSource: Embed.text("../../../printer/materia.lock.hxon"),
  expectedProjectName: "Enclosed CoreXY 3D Printer",
  expectedOccurrences: 5,
  expectedMates: 4,
  expectedConnections: 4,
  expectedBomItems: 3,
  expectedPortsCount: 4,
  expectedBomQtys: [
    "MK-ENC-3030-600X660X850" => 1.0, "MK-CXY-GT26-20T-430X350" => 1.0, "MK-LIN-BS-NEMA17-300" => 1.0,
    "MK-PRN-BED-350X350" => 1.0, "MK-PRN-PTFE-2X4" => 2.0, "MK-PRN-NOZ-KIT" => 1.0
  ],
  liveEdits: [
    {
      edits: [
        MachineConfiguratorHarness.edit("gantry", "headX", Number(300.0, "length")),
        MachineConfiguratorHarness.edit("print_bed", "thickness", Number(14.0, "length"))
      ],
      changedOccurrences: ["gantry", "print_bed"],
      unchangedOccurrences: ["enclosure"]
    }
  ]
};

final MOBILE_SPEC:MachineConfiguratorSpec = {
  name: "mobile-base",
  projectSource: Embed.text("../../../mobile-base/materia.project.hxon"),
  assemblySource: Embed.text("../../../mobile-base/mobile-base.assembly.hxon"),
  lockSource: Embed.text("../../../mobile-base/materia.lock.hxon"),
  expectedProjectName: "Differential-Drive Mobile Robot",
  expectedOccurrences: 3,
  expectedMates: 2,
  expectedConnections: 2,
  expectedBomItems: 4,
  expectedPortsCount: 4,
  expectedBomQtys: [
    "MK-AMR-700X520-600WH" => 1.0, "MK-AMR-DECK-660X480" => 1.0, "MK-FRM-2020-480X400X420-NF-NB" => 1.0,
    "MK-SAFE-ESTOP-22" => 1.0, "MK-BAT-48V-720WH-SPARE" => 1.0
  ],
  liveEdits: [
    {
      edits: [MachineConfiguratorHarness.edit("chassis", "batteryWh", Number(1200.0, ""))],
      changedOccurrences: ["chassis"],
      unchangedOccurrences: ["sensor_deck"],
      expectedBomQtys: ["MK-AMR-700X520-1200WH" => 1.0]
    }
  ]
};

final ROUTER_SPEC:MachineConfiguratorSpec = {
  name: "sheet-router",
  projectSource: Embed.text("../../../sheet-router/materia.project.hxon"),
  assemblySource: Embed.text("../../../sheet-router/sheet-router.assembly.hxon"),
  lockSource: Embed.text("../../../sheet-router/materia.lock.hxon"),
  expectedProjectName: "Full-Sheet 1220x2440 CNC Router",
  expectedOccurrences: 7,
  expectedVariants: 1,
  expectedMates: 7,
  expectedConnections: 5,
  expectedBomItems: 4,
  expectedPortsCount: 4,
  expectedBomQtys: [
    "MK-FRM-4040-1600X2600X760-FT-CB" => 1.0, "MK-LIN-BLT-80MM-2000" => 2.0, "MK-LIN-BLT-60MM-1400" => 1.0,
    "MK-LIN-BS-NEMA23-250" => 1.0, "MK-SHR-PLT-ZCAR-120X110" => 1.0, "MK-SPD-2200W-ER20-WC-24K" => 1.0,
    "MK-VAC-GSK-6X6-25M" => 1.0, "MK-DRAG-25X57" => 6.0
  ],
  liveEdits: [
    {
      edits: [MachineConfiguratorHarness.edit("spindle", "powerW", Number(3000.0, "power"))],
      changedOccurrences: ["spindle"],
      unchangedOccurrences: ["y_left"],
      expectedBomQtys: ["MK-SPD-3000W-ER20-WC-24K" => 1.0]
    }
  ]
};

function buildPureRegistry()
  return MachineConfiguratorHarness.buildRegistry([
    {id: "project.printer.print-bed", source: Embed.text("../../../printer/parts/print-bed.part.hxon")},
    {id: "project.mobile-base.sensor-deck", source: Embed.text("../../../mobile-base/parts/sensor-deck.part.hxon")},
    {
      id: "project.sheet-router.spindle-carriage-plate",
      source: Embed.text("../../../sheet-router/parts/spindle-carriage-plate.part.hxon")
    }
  ]);

@:test function projectManifestsValidateCleanly():Void {
  for (spec in [FOAM_SPEC, PRINTER_SPEC, MOBILE_SPEC, ROUTER_SPEC]) MachineConfiguratorHarness.verifyProject(spec);
}

@:test function foamCutterEvaluatesPinnedBomAndLiveEdit():Void MachineConfiguratorHarness.verify(FOAM_SPEC,
  buildPureRegistry());
@:test function printerEvaluatesPinnedBomAndLiveEdit():Void MachineConfiguratorHarness.verify(PRINTER_SPEC,
  buildPureRegistry());
@:test function mobileBaseEvaluatesPinnedBomAndLiveEdit():Void MachineConfiguratorHarness.verify(MOBILE_SPEC,
  buildPureRegistry());
@:test function sheetRouterEvaluatesPinnedBomAndLiveEdit():Void MachineConfiguratorHarness.verify(ROUTER_SPEC,
  buildPureRegistry());

function main():Int
  return TestRun.run([
    new TestCase("projectManifestsValidateCleanly", projectManifestsValidateCleanly),
    new TestCase("foamCutterEvaluatesPinnedBomAndLiveEdit", foamCutterEvaluatesPinnedBomAndLiveEdit),
    new TestCase("printerEvaluatesPinnedBomAndLiveEdit", printerEvaluatesPinnedBomAndLiveEdit),
    new TestCase("mobileBaseEvaluatesPinnedBomAndLiveEdit", mobileBaseEvaluatesPinnedBomAndLiveEdit),
    new TestCase("sheetRouterEvaluatesPinnedBomAndLiveEdit", sheetRouterEvaluatesPinnedBomAndLiveEdit)
  ]);
