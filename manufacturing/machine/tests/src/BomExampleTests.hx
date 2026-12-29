import FlexsplineHobber;
import materia.machine.assembly.BlueprintBom;
import materia.machine.assembly.BomDocument;
import materia.machine.assembly.MachineAssembly;
import materia.machine.testing.CncRouterFixture;
import materia.machine.testing.MobileBaseCellFixture;
import materia.machine.testing.MobileBaseFixture;
import materia.machine.testing.MobileBaseFixture.LidarPuck;
import materia.machine.testing.MobileWelderCellFixture;
import materia.machine.testing.PickingStationFixture;
import materia.machine.testing.PickingStationPartsFixture.PickingStationRecipesFixture;
import materia.machine.testing.ScrewdrivingCellFixture;
import materia.machine.testing.WeldingCellFixture;

/** Exercise real machine exports without the unrelated preview/interference checks. */
class BomExampleTests {
  public static function main():Void run();
  public static function run():Void {
    final bracket = BenchMill.MillDriveBox("MILL-TEST-BRACKET", 20, 30, 10);
    final revised = BenchMill.MillDriveBox("MILL-TEST-BRACKET", 20, 30, 10.001);
    if (bracket.bom.partNumber != revised.bom.partNumber || bracket.bom.fingerprint == null
      || bracket.bom.fingerprint == revised.bom.fingerprint) {
      throw "A bracket geometry change must preserve its drawing number and change its fingerprint";
    }
    final lidar = LidarPuck().bom;
    if (lidar.maturity != "Assumed" || lidar.requirements == null
      || [for (term in lidar.requirements) if (term.name == "range" && term.min == "6") term].length != 1) {
      throw "The mobile lidar must carry its assumed range";
    }
    for (recipe in PickingStationRecipesFixture.all()) {
      final item = recipe.create().bom;
      if (item.procurement == null || item.maturity == null)
        throw 'Picking station recipe is missing procurement intent: ${recipe.id}';
    }
    final weldingLead = materia.machine.welding.WeldingServiceStock.powerLead(false, 3, 35);
    final revisedLead = materia.machine.welding.WeldingServiceStock.powerLead(false, 4, 35);
    final weldingTerms = weldingLead.requirements;
    if (weldingLead.maturity != "Assumed" || weldingTerms == null || weldingTerms.length != 2
      || weldingLead.fingerprint == null || weldingLead.fingerprint == revisedLead.fingerprint) {
      throw "Welding leads need structured selection dimensions and a fingerprint";
    }
    final pack = materia.machine.welding.WeldingServiceStock.torchPack("ROBOT", 1.5);
    final packTerms = pack.requirements;
    if (packTerms == null || packTerms.length != 5)
      throw "A torch pack must declare each modeled service separately";
    final pressBlock = PressBrake.PressBlock("TEST-PRESS-BED", "test bed", 100, 80, 60).bom;
    final curtain = PressBrake.PressLightCurtain().bom;
    if (pressBlock.procurement == null || pressBlock.maturity != "Assumed" || pressBlock.requirements == null
      || pressBlock.requirements.length != 3 || curtain.procurement == null || curtain.maturity != "Assumed") {
      throw "Press-brake reference parts must declare their selection inputs";
    }
    check("bench-mill", BenchMill());
    check("cnc-router", CncRouterFixture());
    check("cnc-router-belt", CncRouterFixture(true));
    check("cnc-router-folded-z", CncRouterFixture(false, true));
    check("robot-welder", WeldingCellFixture());
    check("cobot-arm", materia.machine.robotics.CobotArm(materia.machine.robotics.CobotClass.Reach850));
    check("press-brake", PressBrake());
    check("robot-screwdriver", ScrewdrivingCellFixture());
    check("enclosed-bench-mill", EnclosedBenchMill());
    check("mobile-welder", MobileWelderCellFixture());
    check("mobile-base", MobileBaseFixture());
    check("mobile-base-cell", MobileBaseCellFixture());
    checkBlueprint("xyz-stage", "machines/xyz-stage/xyz-stage.assembly.hxon", [
      "MK-FRM-4040-600X500X400-FT-CB",
      "MK-LIN-BS-NEMA17-200",
      "MK-LIN-BS-NEMA17-150",
      "MK-LIN-BS-NEMA17-100",
      "MK-LIM-IND-NPN",
      "MK-CC-10X20",
      "MK-DRV-24V-3AX"
    ]);
    for (machine in [
      "bench-mill",
      "cabinet-assembly",
      "cnc-router",
      "cobot-arm",
      "corexy",
      "foam-cutter",
      "gantry-picker",
      "gantry-welder",
      "machine-tending",
      "mobile-base",
      "overhead-arm",
      "picking-station",
      "press-brake",
      "printer",
      "robot-arm",
      "robot-screwdriver",
      "robot-welder",
      "sheet-router",
      "track-arm"
    ]) {
      checkBlueprint(machine, 'machines/$machine/$machine.assembly.hxon', []);
    }
    check("linear-stage", materia.machine.structural.LinearAxis.forRailProfile("MGN12C", 23, 10, 200));
    check("picking-station", PickingStationFixture().assembly());
    check("flexspline-hobber", FlexsplineHobber());
  }

  static function checkNumbers(machine:String, node:materia.machine.assembly.BomDocument.BomAssemblyNode):Void {
    for (line in node.lines) {
      if (line.item.fingerprint == null)
        throw '$machine BOM at ${line.uses[0].path}: missing fingerprint for ${line.item.partNumber}';
      final problems = materia.machine.component.PartNumberLint.problems(line.item.partNumber);
      if (problems.length != 0)
        throw '$machine BOM at ${line.uses[0].path}: ${line.item.partNumber}: ${problems.join(", ")}';
    }
    for (child in node.children) checkNumbers(machine, child);
  }

  static function checkBlueprint(name:String, assemblyPath:String, expectedPartNumbers:Array<String>):Void {
    final document = BlueprintBom.fromAssemblyFile(name, assemblyPath, "test-commit", "2026-01-01T00:00:00Z");
    checkDocument(name, document);
    final present = [for (line in document.procurement) line.item.partNumber => true];
    for (partNumber in expectedPartNumbers) {
      if (!present.exists(partNumber))
        throw '$name blueprint BOM missing expected part number $partNumber';
    }
  }

  static function checkDocument(name:String, document:BomDocument):Void {
    checkNumbers(name, document.assembly);
    final encoded = materia.project.CanonicalJson.write(document);
    final parsed = materia.machine.component.BomJson.parse(encoded);
    if (parsed.schema != "machinekit.bom" || parsed.version != 1) throw 'Invalid $name BOM envelope';
    final json = materia.cad.parametric.DocumentCodec.parseJsonObject(encoded);
    if (json.string("schema") != "machinekit.bom" || json.int("version") != 1 || json.string("machineId") != name
      || json.string("sourceCommit") != "test-commit"
      || json.object("assembly")?.string("path") != "") {
      throw 'Invalid $name BOM document';
    }
    if (document.procurement.length == 0) throw 'Empty $name BOM';
    for (line in document.procurement) {
      var total = 0.0;
      for (use in line.uses) {
        if (use.quantity.unit != line.item.quantity.unit) throw 'Mismatched BOM use unit in $name';
        total += use.quantity.value;
      }
      if (Math.abs(total - line.item.quantity.value) > 0.00000001) throw 'BOM use quantity mismatch in $name';
    }
  }

  static function check(name:String, machine:MachineAssembly):Void {
    materia.machine.assembly.OccurrenceNames
      .requireReadable([for (occurrence in machine.definition().occurrences) occurrence.id]);
    final document = machine.bomDocument(name, "test-commit", "2026-01-01T00:00:00Z");
    checkDocument(name, document);
    if (name == "bench-mill") {
      final brakes =
        [for (line in document.procurement) if (line.item.partNumber.startsWith("BRAKE-ASSUMED-4NM-")) line];
      if (brakes.length != 1 || brakes[0].item.quantity.value != 1)
        throw "The bench mill shaft brake must be one purchased unit";
      final owner = brakes[0].item.partNumber;
      final included = countIncluded(document.assembly, owner);
      if (included != 27) throw 'The brake engineering tree must retain its disc and sectors, got $included';
      var railHoles = 0;
      for (entry in machine.components()) {
        if ((entry.component is materia.machine.motion.LinearRail)) {
          final rail = cast(entry.component, materia.machine.motion.LinearRail);
          railHoles += rail.holePositions.length;
        }
      }
      var blocks = 0;
      for (entry in machine.components()) {
        if ((entry.component is materia.machine.motion.LinearRailBlock))
          blocks++;
      }
      // Four screws per carriage block join the rail screws in the same M4 x 16 line.
      // The six covers add 16 M5x12 and 56 M5x10 flange screws, each with a washer.
      if (quantity(document, "ISO4762-M4x16") != railHoles + 4 * blocks || railHoles == 0
        || quantity(document, "ISO4762-M5x12") != 8 + 16 || quantity(document, "ISO4762-M6x12") != 4
        || quantity(document, "ISO4762-M5x10") != 56 || quantity(document, "ISO7089-M5") != 18 + 72
        || quantity(document, "ISO4762-M5x25") != 12 || quantity(document, "ISO4762-M5x20") != 4
        || quantity(document, "ISO8734-4x8") != 16) {
        throw "Bench mill fasteners must match the rail, motor and cover flange patterns";
      }
      final mill = cast(machine, BenchMill);
      for (drive in mill.axisDrives) {
        final id = 'motor${drive.spec.id.toUpperCase()}Plate';
        final matches = [for (entry in machine.components()) if (entry.id == id) entry.component];
        if (matches.length != 1 || !(matches[0] is BenchMill.MillMotorPlate)) throw 'Missing $id';
        final plate = cast(matches[0], BenchMill.MillMotorPlate);
        final motorFlange = drive.motor.mounting();
        if (plate.flange == null || motorFlange == null || plate.flange.holeDiameter != motorFlange.holeDiameter
          || materia.project.CanonicalJson.write(plate.flange.holes)
          != materia.project.CanonicalJson.write(motorFlange.holes)) {
          throw 'Motor plate $id must use its motor flange pattern';
        }
      }
      final power =
        [for (line in document.procurement) if (line.item.partNumber == "MILL-POWER-CABLE-4C-400V-ASSUMED") line];
      final encoder =
        [for (line in document.procurement) if (line.item.partNumber == "MILL-ENCODER-CABLE-ASSUMED") line];
      final chains =
        [for (line in document.procurement) if (line.item.partNumber.startsWith("CHAIN-ASSUMED-")) line];
      var chainCuts = 0;
      for (line in chains) {
        for (cut in line.item.cuts) chainCuts += cut.count;
      }
      if (power.length != 1 || power[0].item.quantity.unit != "m" || power[0].item.cuts.length != 4
        || encoder.length != 1 || encoder[0].item.quantity.unit != "m" || encoder[0].item.cuts.length != 3
        || chainCuts != 3 || quantity(document, "MILL-LUBE-15-OUT-ASSUMED") != 1) {
        throw "The mill must declare its cable cuts, three chains and lubrication set";
      }
    }
    if (name == "robot-welder") {
      final workpiece = findUse(document.assembly, "work/basePlate");
      if (workpiece == null || workpiece.procurement == null || workpiece.procurement.kind != "NotSupplied")
        throw "The weldment workpiece must remain in the engineering BOM as not supplied";
      for (line in document.procurement) {
        if (line.item.partNumber == workpiece.partNumber)
          throw "The weldment workpiece must not appear in the procurement view";
      }
      if (countIncludedPrefix(document.assembly, "WELD-TORCH-") != 2)
        throw "The torch neck and nozzle must be included in the torch purchase";
    }
    if (name == "cobot-arm" && countIncludedPrefix(document.assembly, "COBOT-ASSUMED-") != 6)
      throw "Each cobot gearhead must be included in its joint purchase";
    if (name == "press-brake" && countIncludedPrefix(document.assembly, "HYD-CYL-") != 2)
      throw "The hydraulic cylinder rods must be included in their cylinder purchases";
    if (name == "robot-screwdriver") {
      final body = findUse(document.assembly, "arm/tool/driver/body");
      final slide = findUse(document.assembly, "arm/tool/driver/slide");
      final carrier = findUse(document.assembly, "arm/tool/driver/carrier");
      if (body == null || slide == null || carrier == null) throw "Missing screwdriver body, slide or carrier";
      if (slide.includedIn != body.partNumber || carrier.includedIn != body.partNumber
        || countIncludedPrefix(document.assembly, body.partNumber) != 2) {
        throw "The screwdriver slide and carrier must be included in its purchase";
      }
    }
    if (name == "cnc-router") {
      final yBracket = [for (line in document.procurement)
        if (line.item.typeId == "machinekit.structural.block-bracket"
        && line.item.description == "Home switch bracket y") line];
      if (yBracket.length != 1 || yBracket[0].item.quantity.value != 2)
        throw "Identical Y home-switch brackets must roll up to two pieces";
    }
  }

  static function findUse(node:materia.machine.assembly.BomDocument.BomAssemblyNode,
      path:String):Null<materia.machine.assembly.BomDocument.BomDocumentItem> {
    for (line in node.lines) {
      for (use in line.uses) {
        if (use.path == path) return line.item;
      }
    }
    for (child in node.children) {
      final found = findUse(child, path);
      if (found != null) return found;
    }
    return null;
  }

  static function quantity(document:BomDocument, number:String):Float {
    for (line in document.procurement) {
      if (line.item.partNumber == number) return line.item.quantity.value;
    }
    return 0;
  }

  static function countIncluded(node:materia.machine.assembly.BomDocument.BomAssemblyNode, owner:String):Int {
    var count = 0;
    for (line in node.lines) {
      if (line.item.includedIn == owner) count++;
    }
    for (child in node.children) count += countIncluded(child, owner);
    return count;
  }

  static function countIncludedPrefix(node:materia.machine.assembly.BomDocument.BomAssemblyNode, prefix:String):Int {
    var count = 0;
    for (line in node.lines) {
      if (line.item.includedIn != null
        && line.item.includedIn.startsWith(prefix)) {
        count++;
      }
    }
    for (child in node.children) count += countIncludedPrefix(child, prefix);
    return count;
  }
}
