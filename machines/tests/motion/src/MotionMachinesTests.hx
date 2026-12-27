import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.BomLine;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ProjectReader;
import projectkit.authoring.PurePartComponent;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

// Embedded machine project manifests, assemblies, self-describing parts, and lockfiles
// (runs identically on both Host and --target wasm-gc with zero native/filesystem deps).
final FOAM_PROJECT = Embed.text("../../../foam-cutter/materia.project.hxon");
final FOAM_ASSEMBLY = Embed.text("../../../foam-cutter/foam-cutter.assembly.hxon");
final FOAM_LOCK = Embed.text("../../../foam-cutter/materia.lock.hxon");

final PRINTER_PROJECT = Embed.text("../../../printer/materia.project.hxon");
final PRINTER_ASSEMBLY = Embed.text("../../../printer/printer.assembly.hxon");
final PRINTER_BED_PART = Embed.text("../../../printer/parts/print-bed.part.hxon");
final PRINTER_LOCK = Embed.text("../../../printer/materia.lock.hxon");

final MOBILE_PROJECT = Embed.text("../../../mobile-base/materia.project.hxon");
final MOBILE_ASSEMBLY = Embed.text("../../../mobile-base/mobile-base.assembly.hxon");
final MOBILE_DECK_PART = Embed.text("../../../mobile-base/parts/sensor-deck.part.hxon");
final MOBILE_LOCK = Embed.text("../../../mobile-base/materia.lock.hxon");

final ROUTER_PROJECT = Embed.text("../../../sheet-router/materia.project.hxon");
final ROUTER_ASSEMBLY = Embed.text("../../../sheet-router/sheet-router.assembly.hxon");
final ROUTER_PLATE_PART = Embed.text("../../../sheet-router/parts/spindle-carriage-plate.part.hxon");
final ROUTER_LOCK = Embed.text("../../../sheet-router/materia.lock.hxon");

function buildPureRegistry():ComponentRegistry {
  final reg = new ComponentRegistry();
  MachineKitBlueprints.registerAll(reg).unwrap();
  reg.register(PurePartComponent.describe("project.printer.print-bed", PRINTER_BED_PART, "1.0.0").unwrap()).unwrap();
  reg.register(PurePartComponent.describe("project.mobile-base.sensor-deck", MOBILE_DECK_PART, "1.0.0").unwrap())
    .unwrap();
  reg.register(PurePartComponent.describe("project.sheet-router.spindle-carriage-plate", ROUTER_PLATE_PART, "1.0.0")
    .unwrap())
    .unwrap();
  return reg;
}

function findBomLine(bom:Array<BomLine>, partNumber:String):Null<BomLine> {
  for (line in bom) {
    if (line.partNumber == partNumber) return line;
  }
  return null;
}

@:test function projectManifestsValidateCleanly():Void {
  final foam = ProjectReader.parse("materia.project.hxon", FOAM_PROJECT).unwrap();
  Expect.equal(foam.name, "4-Axis Hot-Wire Foam Cutter");

  final printer = ProjectReader.parse("materia.project.hxon", PRINTER_PROJECT).unwrap();
  Expect.equal(printer.name, "Enclosed CoreXY 3D Printer");

  final mobile = ProjectReader.parse("materia.project.hxon", MOBILE_PROJECT).unwrap();
  Expect.equal(mobile.name, "Differential-Drive Mobile Robot");

  final router = ProjectReader.parse("materia.project.hxon", ROUTER_PROJECT).unwrap();
  Expect.equal(router.name, "Full-Sheet 1220x2440 CNC Router");
}

@:test function foamCutterEvaluatesPinnedBomAndLiveEdit():Void {
  final reg = buildPureRegistry();
  final eval = ComponentAssembly.open(FOAM_ASSEMBLY, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.unresolved.length, 0);
  Expect.equal(eval.resolved.length, 6);
  Expect.equal(eval.variants.length, 2);
  Expect.equal(eval.mates.length, 6);
  Expect.equal(eval.connections.length, 4);
  Expect.equal(eval.bomItems.length, 3);
  Expect.equal(eval.ports.length, 3);

  // Lockfile verification == Pinned
  final verification = ComponentLockfile.verify(eval, FOAM_LOCK).unwrap();
  Expect.that(verification.clean);
  Expect.equal(verification.findings.length, 0);

  // Unified BOM aggregates shared horizontal/vertical stages + bow + NiCr wire spools
  final bom = eval.billOfMaterials();
  Expect.equal(findBomLine(bom, "MK-LIN-BLT-NEMA23-800")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bom, "MK-LIN-BS-NEMA17-500")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bom, "MK-HWB-1144MM-160W")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "NICR8020-035-50M")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bom, "MK-FC-SPR-15N")?.quantity ?? 0.0, 4.0);

  // Live setInput edit on hotwire power updates bow hash & BOM SKU while leaving towers intact
  final beforeBowHash = eval.hash("bow") ?? "";
  final beforeTableHash = eval.hash("table") ?? "";
  final edited = ComponentAssembly.setInput(FOAM_ASSEMBLY, "bow", "wirePowerW", Number(220.0, "power")).unwrap();
  final evalEdited = ComponentAssembly.open(edited, reg).unwrap();
  Expect.that(!evalEdited.hasErrors());
  Expect.that((evalEdited.hash("bow") ?? "") != beforeBowHash);
  Expect.equal(evalEdited.hash("table") ?? "", beforeTableHash);
  Expect.equal(findBomLine(evalEdited.billOfMaterials(), "MK-HWB-1144MM-220W")?.quantity ?? 0.0, 1.0);

  // Editing shared variant #horiz_axis updates BOTH #stage_x and #stage_u hashes simultaneously
  final editedVar = ComponentAssembly.setInput(FOAM_ASSEMBLY, "horiz_axis", "position", Number(550.0, "length"))
    .unwrap();
  final evalVar = ComponentAssembly.open(editedVar, reg).unwrap();
  Expect.that(!evalVar.hasErrors());
  Expect.that((evalVar.hash("stage_x") ?? "") != (eval.hash("stage_x") ?? ""));
  Expect.that((evalVar.hash("stage_u") ?? "") != (eval.hash("stage_u") ?? ""));
  Expect.equal(evalVar.hash("stage_x") ?? "", evalVar.hash("stage_u") ?? "");
}

@:test function printerEvaluatesPinnedBomAndLiveEdit():Void {
  final reg = buildPureRegistry();
  final eval = ComponentAssembly.open(PRINTER_ASSEMBLY, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.unresolved.length, 0);
  Expect.equal(eval.resolved.length, 5);
  Expect.equal(eval.mates.length, 4);
  Expect.equal(eval.connections.length, 4);
  Expect.equal(eval.bomItems.length, 3);
  Expect.equal(eval.ports.length, 4);

  // Lockfile verification == Pinned
  final verification = ComponentLockfile.verify(eval, PRINTER_LOCK).unwrap();
  Expect.that(verification.clean);
  Expect.equal(verification.findings.length, 0);

  // Unified BOM includes enclosure, frame, CoreXY gantry, Z stage, .part.hxon bed, PTFE & nozzle kit
  final bom = eval.billOfMaterials();
  Expect.equal(findBomLine(bom, "MK-ENC-3030-600X660X850")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-CXY-GT26-20T-430X350")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-LIN-BS-NEMA17-300")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-PRN-BED-350X350")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-PRN-PTFE-2X4")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bom, "MK-PRN-NOZ-KIT")?.quantity ?? 0.0, 1.0);

  // Live setInput edit on CoreXY head position + .part.hxon bed thickness updates hashes cleanly
  final beforeGantryHash = eval.hash("gantry") ?? "";
  final beforeBedHash = eval.hash("print_bed") ?? "";
  var edited = ComponentAssembly.setInput(PRINTER_ASSEMBLY, "gantry", "headX", Number(300.0, "length")).unwrap();
  edited = ComponentAssembly.setInput(edited, "print_bed", "thickness", Number(14.0, "length")).unwrap();
  final evalEdited = ComponentAssembly.open(edited, reg).unwrap();
  Expect.that(!evalEdited.hasErrors());
  Expect.that((evalEdited.hash("gantry") ?? "") != beforeGantryHash);
  Expect.that((evalEdited.hash("print_bed") ?? "") != beforeBedHash);
  Expect.equal(evalEdited.hash("enclosure") ?? "", eval.hash("enclosure") ?? "");
}

@:test function mobileBaseEvaluatesPinnedBomAndLiveEdit():Void {
  final reg = buildPureRegistry();
  final eval = ComponentAssembly.open(MOBILE_ASSEMBLY, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.unresolved.length, 0);
  Expect.equal(eval.resolved.length, 3);
  Expect.equal(eval.mates.length, 2);
  Expect.equal(eval.connections.length, 2);
  Expect.equal(eval.bomItems.length, 4);
  Expect.equal(eval.ports.length, 4);

  // Lockfile verification == Pinned
  final verification = ComponentLockfile.verify(eval, MOBILE_LOCK).unwrap();
  Expect.that(verification.clean);
  Expect.equal(verification.findings.length, 0);

  // Unified BOM includes chassis, sensor deck, payload frame, E-stop, LiFePO4 pack, charger & LiDAR
  final bom = eval.billOfMaterials();
  Expect.equal(findBomLine(bom, "MK-AMR-700X520-600WH")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-AMR-DECK-660X480")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-FRM-2020-480X400X420-NF-NB")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-SAFE-ESTOP-22")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-BAT-48V-720WH-SPARE")?.quantity ?? 0.0, 1.0);

  // Live setInput edit on chassis batteryWh updates SKU & hash while keeping sensor deck identical
  final beforeChassisHash = eval.hash("chassis") ?? "";
  final edited = ComponentAssembly.setInput(MOBILE_ASSEMBLY, "chassis", "batteryWh", Number(1200.0, "")).unwrap();
  final evalEdited = ComponentAssembly.open(edited, reg).unwrap();
  Expect.that(!evalEdited.hasErrors());
  Expect.that((evalEdited.hash("chassis") ?? "") != beforeChassisHash);
  Expect.equal(evalEdited.hash("sensor_deck") ?? "", eval.hash("sensor_deck") ?? "");
  Expect.equal(findBomLine(evalEdited.billOfMaterials(), "MK-AMR-700X520-1200WH")?.quantity ?? 0.0, 1.0);
}

@:test function sheetRouterEvaluatesPinnedBomAndLiveEdit():Void {
  final reg = buildPureRegistry();
  final eval = ComponentAssembly.open(ROUTER_ASSEMBLY, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.unresolved.length, 0);
  Expect.equal(eval.resolved.length, 7);
  Expect.equal(eval.variants.length, 1);
  Expect.equal(eval.mates.length, 7);
  Expect.equal(eval.connections.length, 5);
  Expect.equal(eval.bomItems.length, 4);
  Expect.equal(eval.ports.length, 4);

  // Lockfile verification == Pinned
  final verification = ComponentLockfile.verify(eval, ROUTER_LOCK).unwrap();
  Expect.that(verification.clean);
  Expect.equal(verification.findings.length, 0);

  // Unified BOM aggregates cross-braced frame, twin Y stages, X/Z stages, plate, 2200W ER20 spindle, gasket & drag chain
  final bom = eval.billOfMaterials();
  Expect.equal(findBomLine(bom, "MK-FRM-4040-1600X2600X760-FT-CB")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-LIN-BLT-80MM-2000")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bom, "MK-LIN-BLT-60MM-1400")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-LIN-BS-NEMA23-250")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-SHR-PLT-ZCAR-120X110")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-SPD-2200W-ER20-WC-24K")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-VAC-GSK-6X6-25M")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bom, "MK-DRAG-25X57")?.quantity ?? 0.0, 6.0);

  // Live setInput edit on spindle powerW updates SKU & hash while preserving frame & shared twin Y stages
  final beforeSpindleHash = eval.hash("spindle") ?? "";
  final edited = ComponentAssembly.setInput(ROUTER_ASSEMBLY, "spindle", "powerW", Number(3000.0, "power")).unwrap();
  final evalEdited = ComponentAssembly.open(edited, reg).unwrap();
  Expect.that(!evalEdited.hasErrors());
  Expect.that((evalEdited.hash("spindle") ?? "") != beforeSpindleHash);
  Expect.equal(evalEdited.hash("y_left") ?? "", eval.hash("y_left") ?? "");
  Expect.equal(findBomLine(evalEdited.billOfMaterials(), "MK-SPD-3000W-ER20-WC-24K")?.quantity ?? 0.0, 1.0);
}

function main():Int {
  return TestRun.run([
    new TestCase("projectManifestsValidateCleanly", projectManifestsValidateCleanly),
    new TestCase("foamCutterEvaluatesPinnedBomAndLiveEdit", foamCutterEvaluatesPinnedBomAndLiveEdit),
    new TestCase("printerEvaluatesPinnedBomAndLiveEdit", printerEvaluatesPinnedBomAndLiveEdit),
    new TestCase("mobileBaseEvaluatesPinnedBomAndLiveEdit", mobileBaseEvaluatesPinnedBomAndLiveEdit),
    new TestCase("sheetRouterEvaluatesPinnedBomAndLiveEdit", sheetRouterEvaluatesPinnedBomAndLiveEdit)
  ]);
}
