import componentkit.ComponentRegistry;
import machinekit.component.MachineKitBlueprints;
import machinekit.facets.WeldingFacet;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.BomLine;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ProjectReader;
import std.expression.Value;
import std.test.Expect;

/**
 * Pure-data Host + Wasm-GC configurator gate for the final 4 robotic workcells (20/20 machines):
 *   1. machines/robot-welder      (6-axis MIG welding cell with local .assembly.hxon sub-assembly)
 *   2. machines/robot-screwdriver (robotic auto-feed M4 screwdriving cell)
 *   3. machines/picking-station   (3-shelf rack + packing bench + vacuum cobot + prismatic tote shuttle)
 *   4. machines/machine-tending   (cross-machine robot-arm sub-assembly + BT30 CNC mill + prismatic drawer)
 *
 * Zero OCCT / native CAD dependencies — runs identically on Host and `--target wasm-gc`.
 */
class WorkcellMachinesTests {
  static final ROBOT_ARM_ASSEMBLY = Embed.text("../../../robot-arm/robot-arm.assembly.hxon");
  static final ROBOT_ARM_PEDESTAL = Embed.text("../../../robot-arm/parts/robot-pedestal.part.hxon");

  static final WELDER_PROJECT = Embed.text("../../../robot-welder/materia.project.hxon");
  static final WELDER_ASSEMBLY = Embed.text("../../../robot-welder/robot-welder.assembly.hxon");
  static final WELDER_UNIT_ASSEMBLY = Embed.text("../../../robot-welder/parts/welding-robot-unit.assembly.hxon");
  static final WELDER_PEDESTAL = Embed.text("../../../robot-welder/parts/welder-pedestal.part.hxon");
  static final WELDER_TORCH = Embed.text("../../../robot-welder/parts/mig-torch-eoat.part.hxon");
  static final WELDER_LOCK = Embed.text("../../../robot-welder/materia.lock.hxon");

  static final SCREWDRIVER_PROJECT = Embed.text("../../../robot-screwdriver/materia.project.hxon");
  static final SCREWDRIVER_ASSEMBLY = Embed.text("../../../robot-screwdriver/robot-screwdriver.assembly.hxon");
  static final SCREWDRIVER_FEEDER = Embed.text("../../../robot-screwdriver/parts/screw-feeder-bowl.part.hxon");
  static final SCREWDRIVER_LOCK = Embed.text("../../../robot-screwdriver/materia.lock.hxon");

  static final PICKING_PROJECT = Embed.text("../../../picking-station/materia.project.hxon");
  static final PICKING_ASSEMBLY = Embed.text("../../../picking-station/picking-station.assembly.hxon");
  static final PICKING_TOTE = Embed.text("../../../picking-station/parts/picking-tote.part.hxon");
  static final PICKING_LOCK = Embed.text("../../../picking-station/materia.lock.hxon");

  static final TENDING_PROJECT = Embed.text("../../../machine-tending/materia.project.hxon");
  static final TENDING_ASSEMBLY = Embed.text("../../../machine-tending/machine-tending.assembly.hxon");
  static final TENDING_CNC_BASE = Embed.text("../../../machine-tending/parts/cnc-column-base.part.hxon");
  static final TENDING_DRAWER = Embed.text("../../../machine-tending/parts/tending-drawer-tray.part.hxon");
  static final TENDING_LOCK = Embed.text("../../../machine-tending/materia.lock.hxon");

  static function main():Void {
    final registry = buildRegistry();
    testRobotWelder(registry);
    testRobotScrewdriver(registry);
    testPickingStation(registry);
    testMachineTending(registry);
    println("Robotic workcell machines pure-data gate PASSED (robot-welder, robot-screwdriver, picking-station, machine-tending)");
  }

  static function buildRegistry():ComponentRegistry {
    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();

    // Register self-describing `.part.hxon` components.
    registry.register(WorkcellsPurePartComponent.describe("machines.robot-arm.robot-pedestal", ROBOT_ARM_PEDESTAL,
      "1.0.0").unwrap()).unwrap();
    registry.register(WorkcellsPurePartComponent.describe("machines.robot-welder.welder-pedestal", WELDER_PEDESTAL,
      "1.0.0").unwrap()).unwrap();
    registry.register(WorkcellsPurePartComponent.describe("machines.robot-welder.mig-torch-eoat", WELDER_TORCH,
      "1.0.0").unwrap()).unwrap();
    registry.register(WorkcellsPurePartComponent.describe("machines.robot-screwdriver.screw-feeder-bowl",
      SCREWDRIVER_FEEDER, "1.0.0").unwrap()).unwrap();
    registry.register(WorkcellsPurePartComponent.describe("machines.picking-station.picking-tote", PICKING_TOTE,
      "1.0.0").unwrap()).unwrap();
    registry.register(WorkcellsPurePartComponent.describe("machines.machine-tending.cnc-column-base",
      TENDING_CNC_BASE, "1.0.0").unwrap()).unwrap();
    registry.register(WorkcellsPurePartComponent.describe("machines.machine-tending.tending-drawer-tray",
      TENDING_DRAWER, "1.0.0").unwrap()).unwrap();

    // Register `.assembly.hxon` sub-assemblies via ComponentAssembly.asDescriptor!
    ComponentAssembly.registerSubAssembly(registry, "machines.robot-welder.welding-robot-unit", "1.0.0",
      WELDER_UNIT_ASSEMBLY).unwrap();
    ComponentAssembly.registerSubAssembly(registry, "machines.robot-arm", "1.0.0", ROBOT_ARM_ASSEMBLY).unwrap();
    return registry;
  }

  static function findBomLine(lines:Array<BomLine>, partNumber:String):Null<BomLine> {
    for (line in lines) if (line.partNumber == partNumber) return line;
    return null;
  }

  static function promotedPortNames(evaluated:EvaluatedAssembly):Array<String>
    return [for (p in evaluated.ports) p.name];

  static function testRobotWelder(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/robot-welder/materia.project.hxon", WELDER_PROJECT).unwrap();
    Expect.equal(project.name, "6-Axis MIG Robot Welding Cell");

    // Verify sub-assembly directly as well as composed inside the welding workcell.
    final unitEval = ComponentAssembly.open(WELDER_UNIT_ASSEMBLY, registry).unwrap();
    Expect.that(!unitEval.hasErrors());
    Expect.equal(unitEval.resolved.length, 3);
    Expect.equal(unitEval.mates.length, 2);

    final evaluated = ComponentAssembly.open(WELDER_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 3);
    Expect.equal(evaluated.connections.length, 5);
    Expect.equal(evaluated.bomItems.length, 5);
    Expect.equal(evaluated.ports.length, 4);

    // Verify WeldingFacet.workReturn on weld_table.
    final weldTableBp = evaluated.blueprint("weld_table");
    Expect.that(weldTableBp != null);
    if (weldTableBp != null) {
      final weldFacets = WeldingFacet.allFrom(weldTableBp).unwrap();
      Expect.equal(weldFacets.length, 1);
      Expect.that(weldFacets[0].role.match(WorkReturn("work_return", "top_surface")));
    }

    // Verify lockfile == Pinned.
    final lockVerify = ComponentLockfile.verify(evaluated, WELDER_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM includes top-level workcell + rolled-up sub-assembly BOM lines!
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 12);
    // Top-level components & consumables:
    Expect.that(findBomLine(bom, "MK-ENC-4040-2200X1600X2100") != null);
    Expect.that(findBomLine(bom, "MK-TBL-WLD-1000X800X800") != null);
    final wire = findBomLine(bom, "MK-WLD-WIRE-ER70S6-10");
    Expect.that(wire != null && wire.quantity == 2.0);
    final tips = findBomLine(bom, "MK-WLD-TIP-10MM");
    Expect.that(tips != null && tips.quantity == 2.0);
    Expect.that(findBomLine(bom, "MK-WLD-GAS-ARCO2-50L") != null);
    Expect.that(findBomLine(bom, "MK-WLD-PSU-350A") != null);
    Expect.that(findBomLine(bom, "MK-EXH-HEPA-1200") != null);
    // Rolled-up from `parts/welding-robot-unit.assembly.hxon`:
    Expect.that(findBomLine(bom, "MK-RW-PED-700-S355") != null);
    Expect.that(findBomLine(bom, "MK-ARM-SER-900-10KG-FLR") != null);
    Expect.that(findBomLine(bom, "MK-RW-TORCH-MIG350") != null);
    Expect.that(findBomLine(bom, "MK-CTRL-WLD-6AX") != null);
    Expect.that(findBomLine(bom, "MK-DRESS-MIG-900") != null);

    // Verify gas, arc-power/work-return, fume-exhaust, and electrical connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("welding"));
    Expect.that(connKinds.contains("fluid.gas"));
    Expect.that(connKinds.contains("fluid.exhaust"));

    // Live setInput edit on sub-assembly exported param + weld table width updates hashes and detects drift.
    final beforeUnitHash = evaluated.hash("robot_unit") ?? "";
    final beforeTableHash = evaluated.hash("weld_table") ?? "";
    var edited = ComponentAssembly.setInput(WELDER_ASSEMBLY, "robot_unit", "reach_mm",
      Number(1000.0, "length")).unwrap();
    edited = ComponentAssembly.setInput(edited, "weld_table", "depthMm", Number(900.0, "length")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("robot_unit") ?? "") != beforeUnitHash);
    Expect.that((editedEval.hash("weld_table") ?? "") != beforeTableHash);
    final drift = ComponentLockfile.verify(editedEval, WELDER_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testRobotScrewdriver(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/robot-screwdriver/materia.project.hxon",
      SCREWDRIVER_PROJECT).unwrap();
    Expect.equal(project.name, "Robotic Auto-Feed Screwdriving Cell");

    final evaluated = ComponentAssembly.open(SCREWDRIVER_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 4);
    Expect.equal(evaluated.mates.length, 3);
    Expect.equal(evaluated.connections.length, 5);
    Expect.equal(evaluated.bomItems.length, 5);
    Expect.equal(evaluated.ports.length, 4);

    // Verify lockfile == Pinned.
    final lockVerify = ComponentLockfile.verify(evaluated, SCREWDRIVER_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (slotted table + cobot + M4 vacuum screwdriver + bowl feeder + screws + bits + controllers).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 9);
    Expect.that(findBomLine(bom, "MK-TBL-SLT-1400X900X850") != null);
    Expect.that(findBomLine(bom, "MK-ARM-COB-850-5KG-FLR") != null);
    Expect.that(findBomLine(bom, "MK-SCR-M4-35DNM-VAC") != null);
    Expect.that(findBomLine(bom, "MK-RS-FEEDER-M4-VB220") != null);
    final screws = findBomLine(bom, "MK-SCR-M4X12-A2-1K");
    Expect.that(screws != null && screws.quantity == 2.0);
    final bits = findBomLine(bom, "MK-BIT-T20-S2-5PK");
    Expect.that(bits != null && bits.quantity == 2.0);
    Expect.that(findBomLine(bom, "MK-CTRL-TRQ-EC48") != null);
    Expect.that(findBomLine(bom, "MK-COBOT-CTRL-48V") != null);
    Expect.that(findBomLine(bom, "MK-VAC-GEN-65KPA") != null);

    // Verify power, pneumatic/vacuum, and screw-feeder connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("fluid.pneumatic"));
    Expect.that(connKinds.contains("machinekit.screw-feeder"));

    // Live setInput edit on #screwdriver strokeMm and #feeder bowl_diameter updates hashes cleanly.
    final beforeDriverHash = evaluated.hash("screwdriver") ?? "";
    final beforeFeederHash = evaluated.hash("feeder") ?? "";
    var edited = ComponentAssembly.setInput(SCREWDRIVER_ASSEMBLY, "screwdriver", "strokeMm",
      Number(60.0, "length")).unwrap();
    edited = ComponentAssembly.setInput(edited, "feeder", "bowl_diameter", Number(250.0, "length")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("screwdriver") ?? "") != beforeDriverHash);
    Expect.that((editedEval.hash("feeder") ?? "") != beforeFeederHash);
    final drift = ComponentLockfile.verify(editedEval, SCREWDRIVER_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testPickingStation(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/picking-station/materia.project.hxon", PICKING_PROJECT).unwrap();
    Expect.equal(project.name, "Robotic Bin-Picking Station");

    final evaluated = ComponentAssembly.open(PICKING_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 6);
    Expect.equal(evaluated.mates.length, 4);
    Expect.equal(evaluated.connections.length, 4);
    Expect.equal(evaluated.bomItems.length, 4);
    Expect.equal(evaluated.ports.length, 4);

    // Verify lockfile == Pinned.
    final lockVerify = ComponentLockfile.verify(evaluated, PICKING_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (3-shelf rack + slotted bench + cobot + 4-cup vacuum head + belt shuttle + tote + totes/vision).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 10);
    Expect.that(findBomLine(bom, "MK-TBL-RCK-1200X500X1500") != null);
    Expect.that(findBomLine(bom, "MK-TBL-SLT-1400X800X850") != null);
    Expect.that(findBomLine(bom, "MK-ARM-COB-850-5KG-FLR") != null);
    Expect.that(findBomLine(bom, "MK-VAC-4X30-65KPA-FIX") != null);
    Expect.that(findBomLine(bom, "MK-LIN-BLT-NEMA23-250") != null);
    Expect.that(findBomLine(bom, "MK-PS-TOTE-220X180") != null);
    final rackTotes = findBomLine(bom, "MK-TOTE-ESD-400X300");
    Expect.that(rackTotes != null && rackTotes.quantity == 6.0);
    Expect.that(findBomLine(bom, "MK-VIS-RGBD-BIN1") != null);
    Expect.that(findBomLine(bom, "MK-CTRL-PICK-48V") != null);
    Expect.that(findBomLine(bom, "MK-VAC-EJECT-65K") != null);

    // Verify vacuum + power connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("pneumatic.vacuum"));

    // Verify kinematic `withJointValues` on prismatic tote-shuttle (#j_tote_shuttle: 0..250mm along +X).
    final restTote = evaluated.occurrence("tote_shuttle");
    Expect.that(restTote != null);
    if (restTote != null) Expect.that(Math.abs(restTote.pose.ox - (-5.0)) < 1e-6);

    final midEval = evaluated.withJointValues(["j_tote_shuttle" => 125.0], registry).unwrap();
    Expect.that(!midEval.hasErrors());
    final midTote = midEval.occurrence("tote_shuttle");
    Expect.that(midTote != null && Math.abs(midTote.pose.ox - 120.0) < 1e-6);
    Expect.that(midTote != null && Math.abs(midTote.pose.oz - 908.0) < 1e-6);

    final maxEval = evaluated.withJointValues(["j_tote_shuttle" => 250.0], registry).unwrap();
    Expect.that(!maxEval.hasErrors());
    final maxTote = maxEval.occurrence("tote_shuttle");
    Expect.that(maxTote != null && Math.abs(maxTote.pose.ox - 245.0) < 1e-6);

    final overLimit = evaluated.withJointValues(["j_tote_shuttle" => 300.0], registry).unwrap();
    Expect.that(overLimit.hasErrors());

    // Live setInput edit on #vacuum_head vacuumKpa and #rack widthMm updates hashes cleanly.
    final beforeVacHash = evaluated.hash("vacuum_head") ?? "";
    final beforeRackHash = evaluated.hash("rack") ?? "";
    var edited = ComponentAssembly.setInput(PICKING_ASSEMBLY, "vacuum_head", "vacuumKpa",
      Number(75.0, "")).unwrap();
    edited = ComponentAssembly.setInput(edited, "rack", "widthMm", Number(1400.0, "length")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("vacuum_head") ?? "") != beforeVacHash);
    Expect.that((editedEval.hash("rack") ?? "") != beforeRackHash);
    final drift = ComponentLockfile.verify(editedEval, PICKING_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testMachineTending(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/machine-tending/materia.project.hxon", TENDING_PROJECT).unwrap();
    Expect.equal(project.name, "Multi-Machine CNC Tending Cell");

    final evaluated = ComponentAssembly.open(TENDING_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 6);
    Expect.equal(evaluated.mates.length, 2);
    Expect.equal(evaluated.connections.length, 5);
    Expect.equal(evaluated.bomItems.length, 5);
    Expect.equal(evaluated.ports.length, 5);

    final ports = promotedPortNames(evaluated);
    Expect.that(ports.contains("floor_mount"));
    Expect.that(ports.contains("robot_tcp"));
    Expect.that(ports.contains("spindle_nose"));
    Expect.that(ports.contains("infeed_surface"));
    Expect.that(ports.contains("exhaust_port"));

    // Verify lockfile == Pinned.
    final lockVerify = ComponentLockfile.verify(evaluated, TENDING_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM includes top-level cell + rolled-up cross-machine `machines/robot-arm` sub-assembly BOM!
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 17);
    // Top-level cell components & tooling:
    Expect.that(findBomLine(bom, "MK-ENC-4040-2600X1800X2200") != null);
    Expect.that(findBomLine(bom, "MK-TBL-SLT-600X900X800") != null);
    Expect.that(findBomLine(bom, "MK-MT-CNC-BASE-560") != null);
    Expect.that(findBomLine(bom, "MK-MT-DRAWER-320X260") != null);
    Expect.that(findBomLine(bom, "MK-MLH-BT30-2200W-12K-PDB") != null);
    final trays = findBomLine(bom, "MK-MT-TRAY-6061-12");
    Expect.that(trays != null && trays.quantity == 4.0);
    final holders = findBomLine(bom, "MK-TOOL-BT30-ER32");
    Expect.that(holders != null && holders.quantity == 6.0);
    Expect.that(findBomLine(bom, "MK-PLC-TEND-PN24") != null);
    Expect.that(findBomLine(bom, "MK-VISE-PNE-125") != null);
    Expect.that(findBomLine(bom, "MK-MIST-EXH-125") != null);
    // Rolled-up from cross-machine `machines/robot-arm/robot-arm.assembly.hxon`!
    Expect.that(findBomLine(bom, "MK-RA-PED-700-S355") != null);
    Expect.that(findBomLine(bom, "MK-ARM-SER-900-10KG-FLR") != null);
    Expect.that(findBomLine(bom, "MK-GRP-ELC-60MM-200N") != null);
    Expect.that(findBomLine(bom, "MK-CTRL-6AX-400V") != null);
    Expect.that(findBomLine(bom, "MK-TP-10IN-ESTOP") != null);
    Expect.that(findBomLine(bom, "MK-DRESS-900-ELC") != null);
    final anchors = findBomLine(bom, "MK-ANC-M16-140");
    Expect.that(anchors != null && anchors.quantity == 4.0);

    // Verify power, air-blast, and safety interlock-IO connections.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("fluid.pneumatic"));
    Expect.that(connKinds.contains("electrical.safety-io"));

    // Verify kinematic `withJointValues` on prismatic billet tending drawer (#j_tending_drawer: 0..200mm along +Y).
    final restDrawer = evaluated.occurrence("tending_drawer");
    Expect.that(restDrawer != null && Math.abs(restDrawer.pose.oy - (-200.0)) < 1e-6);

    final midEval = evaluated.withJointValues(["j_tending_drawer" => 100.0], registry).unwrap();
    Expect.that(!midEval.hasErrors());
    final midDrawer = midEval.occurrence("tending_drawer");
    Expect.that(midDrawer != null && Math.abs(midDrawer.pose.oy - (-100.0)) < 1e-6);
    Expect.that(midDrawer != null && Math.abs(midDrawer.pose.oz - 800.0) < 1e-6);

    final maxEval = evaluated.withJointValues(["j_tending_drawer" => 200.0], registry).unwrap();
    Expect.that(!maxEval.hasErrors());
    final maxDrawer = maxEval.occurrence("tending_drawer");
    Expect.that(maxDrawer != null && Math.abs(maxDrawer.pose.oy) < 1e-6);

    final overLimit = evaluated.withJointValues(["j_tending_drawer" => 250.0], registry).unwrap();
    Expect.that(overLimit.hasErrors());

    // Live setInput edit on #mill_head quillTravelMm and #robot_arm_unit exported param reach_mm updates hashes cleanly.
    final beforeMillHash = evaluated.hash("mill_head") ?? "";
    final beforeRobotHash = evaluated.hash("robot_arm_unit") ?? "";
    var edited = ComponentAssembly.setInput(TENDING_ASSEMBLY, "mill_head", "quillTravelMm",
      Number(150.0, "length")).unwrap();
    edited = ComponentAssembly.setInput(edited, "robot_arm_unit", "reach_mm", Number(1050.0, "length")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("mill_head") ?? "") != beforeMillHash);
    Expect.that((editedEval.hash("robot_arm_unit") ?? "") != beforeRobotHash);
    final drift = ComponentLockfile.verify(editedEval, TENDING_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }
}
