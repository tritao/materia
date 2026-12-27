import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.BomLine;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ProjectReader;
import projectkit.authoring.PurePartComponent;
import std.expression.Value;
import std.test.Expect;

/**
 * Pure-data Host + Wasm-GC configurator gate for the 3 heavy industrial machines:
 *   1. machines/bench-mill       (BT30 mineral-cast bench mill)
 *   2. machines/press-brake      (sheet-metal hydraulic/servo press brake)
 *   3. machines/cabinet-assembly (CNC control & tool-changer cabinet)
 *
 * Zero OCCT / native CAD dependencies — runs identically on Host and `--target wasm-gc`.
 */
class IndustrialMachinesTests {
  static final BENCH_MILL_PROJECT = Embed.text("../../../bench-mill/materia.project.hxon");
  static final BENCH_MILL_ASSEMBLY = Embed.text("../../../bench-mill/bench-mill.assembly.hxon");
  static final BENCH_MILL_BASE_PART = Embed.text("../../../bench-mill/parts/mineral-cast-base.part.hxon");
  static final BENCH_MILL_LOCK = Embed.text("../../../bench-mill/materia.lock.hxon");

  static final PRESS_BRAKE_PROJECT = Embed.text("../../../press-brake/materia.project.hxon");
  static final PRESS_BRAKE_ASSEMBLY = Embed.text("../../../press-brake/press-brake.assembly.hxon");
  static final PRESS_BRAKE_FINGER_PART = Embed.text("../../../press-brake/parts/backgauge-finger.part.hxon");
  static final PRESS_BRAKE_LOCK = Embed.text("../../../press-brake/materia.lock.hxon");

  static final CABINET_PROJECT = Embed.text("../../../cabinet-assembly/materia.project.hxon");
  static final CABINET_ASSEMBLY = Embed.text("../../../cabinet-assembly/cabinet-assembly.assembly.hxon");
  static final CABINET_PANEL_PART = Embed.text("../../../cabinet-assembly/parts/din-backpanel.part.hxon");
  static final CABINET_LOCK = Embed.text("../../../cabinet-assembly/materia.lock.hxon");

  static function main():Void {
    final registry = buildRegistry();
    testBenchMill(registry);
    testPressBrake(registry);
    testCabinetAssembly(registry);
    println("Heavy industrial machines pure-data gate PASSED (bench-mill, press-brake, cabinet-assembly)");
  }

  static function buildRegistry():ComponentRegistry {
    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();
    registry.register(PurePartComponent.describe("machines.bench-mill.mineral-cast-base", BENCH_MILL_BASE_PART,
      "1.0.0").unwrap()).unwrap();
    registry.register(PurePartComponent.describe("machines.press-brake.backgauge-finger", PRESS_BRAKE_FINGER_PART,
      "1.0.0").unwrap()).unwrap();
    registry.register(PurePartComponent.describe("machines.cabinet-assembly.din-backpanel", CABINET_PANEL_PART,
      "1.0.0").unwrap()).unwrap();
    return registry;
  }

  static function findBomLine(lines:Array<BomLine>, partNumber:String):Null<BomLine> {
    for (line in lines) {
      if (line.partNumber == partNumber) return line;
    }
    return null;
  }

  static function testBenchMill(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/bench-mill/materia.project.hxon", BENCH_MILL_PROJECT).unwrap();
    Expect.equal(project.name, "BT30 Mineral-Cast Bench Mill");

    final evaluated = ComponentAssembly.open(BENCH_MILL_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 6);
    Expect.equal(evaluated.mates.length, 4);
    Expect.equal(evaluated.connections.length, 6);
    Expect.equal(evaluated.bomItems.length, 5);
    Expect.equal(evaluated.ports.length, 3);

    // Lockfile verification == Pinned (clean, 0 findings).
    final lockVerify = ComponentLockfile.verify(evaluated, BENCH_MILL_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (components + tooling + lubrication + consumables).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 10);
    Expect.that(findBomLine(bom, "MK-BM-BASE-EG640") != null);
    Expect.that(findBomLine(bom, "MK-MLH-BT30-2200W-12K-PDB") != null);
    final holders = findBomLine(bom, "BT30-ER32-70");
    Expect.that(holders != null && holders.quantity == 6.0);
    final pump = findBomLine(bom, "MK-LUBE-WAY-2L");
    Expect.that(pump != null && pump.quantity == 1.0);
    Expect.that(findBomLine(bom, "OIL-VG68-5L") != null);
    Expect.that(findBomLine(bom, "COOL-SYN-5L") != null);

    // Verify required service connection kinds.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("fluid.pneumatic"));
    Expect.that(connKinds.contains("fluid.coolant"));

    // Live setInput edit on #x_stage position + #mill_head maxRpm updates blueprint hash and triggers drift.
    final beforeHeadHash = evaluated.hash("mill_head") ?? "";
    final beforeXHash = evaluated.hash("x_stage") ?? "";
    var edited = ComponentAssembly.setInput(BENCH_MILL_ASSEMBLY, "mill_head", "maxRpm", Number(15000.0, "")).unwrap();
    edited = ComponentAssembly.setInput(edited, "x_stage", "position", Number(240.0, "length")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("mill_head") ?? "") != beforeHeadHash);
    Expect.that((editedEval.hash("x_stage") ?? "") != beforeXHash);
    final drift = ComponentLockfile.verify(editedEval, BENCH_MILL_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testPressBrake(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/press-brake/materia.project.hxon", PRESS_BRAKE_PROJECT).unwrap();
    Expect.equal(project.name, "Hydraulic Servo Press Brake");

    final evaluated = ComponentAssembly.open(PRESS_BRAKE_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 5);
    Expect.equal(evaluated.mates.length, 3);
    Expect.equal(evaluated.connections.length, 5);
    Expect.equal(evaluated.bomItems.length, 4);
    Expect.equal(evaluated.ports.length, 3);

    // Lockfile verification == Pinned (clean, 0 findings).
    final lockVerify = ComponentLockfile.verify(evaluated, PRESS_BRAKE_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (press ram + backgauge stages + finger + segmented punch/V-die + light curtain + hydraulic oil).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 9);
    Expect.that(findBomLine(bom, "MK-PRB-1250MM-35T") != null);
    Expect.that(findBomLine(bom, "MK-PRB-FINGER-160") != null);
    Expect.that(findBomLine(bom, "MK-PRB-PUNCH-SEG-1250") != null);
    Expect.that(findBomLine(bom, "MK-PRB-VDIE-SEG-1250") != null);
    Expect.that(findBomLine(bom, "MK-SAFE-LC-1400") != null);
    final hydOil = findBomLine(bom, "OIL-HYD-VG46-20L");
    Expect.that(hydOil != null && hydOil.quantity == 2.0);

    // Verify required service connection kinds.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("fluid.hydraulic"));
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("electrical.safety-io"));

    // Live setInput edit on #bg_finger reach_length + #bg_x_stage position updates blueprints cleanly.
    final beforeFingerHash = evaluated.hash("bg_finger") ?? "";
    final beforeRamHash = evaluated.hash("press_ram") ?? "";
    var edited = ComponentAssembly.setInput(PRESS_BRAKE_ASSEMBLY, "bg_finger", "reach_length",
      Number(190.0, "length")).unwrap();
    edited = ComponentAssembly.setInput(edited, "press_ram", "tonnageT", Number(50.0, "")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("bg_finger") ?? "") != beforeFingerHash);
    Expect.that((editedEval.hash("press_ram") ?? "") != beforeRamHash);
    final drift = ComponentLockfile.verify(editedEval, PRESS_BRAKE_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 2);
  }

  static function testCabinetAssembly(registry:ComponentRegistry):Void {
    final project = ProjectReader.parse("machines/cabinet-assembly/materia.project.hxon", CABINET_PROJECT).unwrap();
    Expect.equal(project.name, "CNC Control and Tool-Changer Cabinet");

    final evaluated = ComponentAssembly.open(CABINET_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, 6);
    Expect.equal(evaluated.variants.length, 1);
    Expect.equal(evaluated.mates.length, 4);
    Expect.equal(evaluated.connections.length, 3);
    Expect.equal(evaluated.bomItems.length, 6);
    Expect.equal(evaluated.ports.length, 3);

    // Verify shared variant inheritance across all 3 servo drives + local brake override on #drive_z.
    Expect.equal(evaluated.occurrence("drive_x")?.variantId ?? "", "v_servo_drive");
    Expect.equal(evaluated.occurrence("drive_y")?.variantId ?? "", "v_servo_drive");
    Expect.equal(evaluated.occurrence("drive_z")?.variantId ?? "", "v_servo_drive");
    Expect.that(evaluated.occurrence("drive_x")?.resolvedInputs?.get("brake")?.match(Boolean(false)) == true);
    Expect.that(evaluated.occurrence("drive_y")?.resolvedInputs?.get("brake")?.match(Boolean(false)) == true);
    Expect.that(evaluated.occurrence("drive_z")?.resolvedInputs?.get("brake")?.match(Boolean(true)) == true);

    // Lockfile verification == Pinned (clean, 0 findings).
    final lockVerify = ComponentLockfile.verify(evaluated, CABINET_LOCK).unwrap();
    Expect.that(lockVerify.clean);
    Expect.equal(lockVerify.findings.length, 0);

    // Unified BOM (enclosure + 3-shelf rack + DIN backpanel + 2x NB servo + 1x BRK servo + DIN/breaker/contactor/terminal).
    final bom = evaluated.billOfMaterials();
    Expect.that(bom.length >= 11);
    final nbServos = findBomLine(bom, "MK-SRV-60-400W-IP65-NB");
    Expect.that(nbServos != null && nbServos.quantity == 2.0);
    final brkServo = findBomLine(bom, "MK-SRV-60-400W-IP65-BRK");
    Expect.that(brkServo != null && brkServo.quantity == 1.0);
    Expect.that(findBomLine(bom, "MK-CAB-BP-780X680") != null);
    Expect.that(findBomLine(bom, "MK-DIN-TS35-700") != null);
    Expect.that(findBomLine(bom, "MK-MCB-3P-32A") != null);
    Expect.that(findBomLine(bom, "MK-CONT-SAFE-24V") != null);
    final terminals = findBomLine(bom, "MK-TERM-4MM2");
    Expect.that(terminals != null && terminals.quantity == 24.0);

    // Verify required service connection kinds.
    final connKinds = [for (c in evaluated.connections) c.kind];
    Expect.that(connKinds.contains("electrical.power"));
    Expect.that(connKinds.contains("electrical.dc24v"));
    Expect.that(connKinds.contains("electrical.safety-io"));

    // Live setInput edit on shared variant #v_servo_drive propagates to all 3 servo drives cleanly!
    final beforeXHash = evaluated.hash("drive_x") ?? "";
    final beforeYHash = evaluated.hash("drive_y") ?? "";
    final beforeZHash = evaluated.hash("drive_z") ?? "";
    final edited = ComponentAssembly.setInput(CABINET_ASSEMBLY, "v_servo_drive", "sealing", Text("IP67")).unwrap();
    final editedEval = ComponentAssembly.open(edited, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.that((editedEval.hash("drive_x") ?? "") != beforeXHash);
    Expect.that((editedEval.hash("drive_y") ?? "") != beforeYHash);
    Expect.that((editedEval.hash("drive_z") ?? "") != beforeZHash);
    Expect.that(editedEval.occurrence("drive_z")?.resolvedInputs?.get("brake")?.match(Boolean(true)) == true);
    final drift = ComponentLockfile.verify(editedEval, CABINET_LOCK).unwrap();
    Expect.that(!drift.clean);
    Expect.equal(drift.findingsOf(BlueprintDrift).length, 3);
  }
}
