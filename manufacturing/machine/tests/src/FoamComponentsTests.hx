import CadKit;
import materia.cad.ElementNames;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.assembly.AxisBuilder.AxisSwitchRole;
import materia.machine.assembly.OccurrenceNames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.PartNumberLint;
import materia.machine.component.Same;
import materia.machine.foam.HotWire;
import materia.machine.foam.TensionSpring;
import materia.machine.foam.WireComb;
import materia.machine.foam.WireSupply;
import materia.machine.motion.CableChain;
import materia.machine.motion.CableChainFold;
import materia.machine.motion.CableChainTrough;
import materia.machine.control.power.PowerCable;
import materia.machine.control.power.PowerSwitch;
import materia.machine.control.power.PowerSwitch.PowerSwitchKind;
import materia.machine.testing.FoamCutterFixture;
import materia.spatial.Vec3;
import materia.toolpath.motion.WireBinding;
import materia.toolpath.setup.WireFrame;

/** Unit tests for foam-cutting parts, power switchgear/cables, cable chain folds/troughs, and machine-level wire binding. */
class FoamComponentsTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw 'Foam components: $message';

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-9):Void
    check(Math.abs(actual - expected) <= tolerance, '$message: expected $expected, got $actual');

  public static function run():Void {
    // HotWire electrical, thermal and BOM properties.
    final wire = HotWire("NICR80-0.4", 1500.0);
    near(wire.area(), Math.PI * 0.16 / 4, "wire cross-section", 1e-12);
    check(wire.resistance(400) > wire.resistance(20), "hot resistance rises with temperature");
    check(wire.thermalElongation(400) > 0 && wire.breakingLoad() > 50, "wire elongation and strength");
    final wireBom = wire.bomItem();
    check(wireBom.partNumber == "NICR80-0.4-L1500" && wireBom.fingerprint != null, "wire BOM identity");

    // TensionSpring preload, rate and over-extension rejection.
    final spring = TensionSpring();
    near(spring.length(), 100.0, "default spring free length");
    near(spring.tension(0), 20.0, "spring preload at zero stretch");
    near(spring.tension(40), 34.0, "spring tension at 40 mm stretch");
    var rejectedSpring = false;
    try spring.tension(spring.spec.maxExtension + 1) catch (_:Exception) rejectedSpring = true;
    check(rejectedSpring, "spring rejects stretch past rating");

    // WireComb slots and electrical conductivity.
    final comb = WireComb(10, 26, 30, 12);
    check(comb.conducts(), "copper wire comb conducts");
    near(comb.slotHeight(0), 10.0, "slot 0 height");
    near(comb.slotHeight(5), 60.0, "slot 5 height");
    check(comb.connector("slot0").frame.y == 12.0, "slot connector sits on front wire plane");

    // WireSupply voltage/current sizing and overload rejection.
    final supply = WireSupply();
    final one = supply.setting(45.0, wire.resistance(400), 1);
    check(one.volts > 0 && one.volts <= supply.spec.maxVolts && one.amps <= supply.spec.ratedCurrent,
      "single-wire setting fits supply");
    var overCurrent = false;
    try supply.setting(45.0, wire.resistance(400), 50) catch (_:Exception) overCurrent = true;
    check(overCurrent, "supply rejects current overload");

    // PowerCable ratings, loop resistance and invalid section rejection.
    final cable = PowerCable(2.5, 1, 3000);
    near(cable.ratedCurrent(), 25.0, "2.5 mm2 cable current rating");
    check(cable.loopResistance() > 0 && cable.bomItem().partNumber == "CABLE-FLEX-1x2.5-L3000", "cable BOM");
    var badCable = false;
    try PowerCable(2.0, 1, 1000) catch (_:Exception) badCable = true;
    check(badCable, "cable rejects non-standard gauge");

    // PowerSwitch kinds and ports.
    final isolator = PowerSwitch(Isolator, 25);
    final contactor = PowerSwitch(Contactor, 25);
    final regulator = PowerSwitch(PhaseAngleRegulator, 25);
    check(!isolator.hasPort("control") && contactor.hasPort("control") && regulator.hasPort("control"),
      "isolator has no control port while contactor and regulator do");
    check(!isolator.conducts(), "plastic switch housing is insulating");

    // CableChainFold and CableChainTrough adapted to main's CableChain.
    final chain = CableChain.sized(25, 15, 75, 4, 2000);
    near(chain.outerWidth(), 33.0, "sized cable chain outer width");
    near(chain.linkHeight(), 23.0, "sized cable chain link height");
    near(chain.foldHeight(), 196.0, "sized cable chain fold height");
    final fold = CableChainFold(chain);
    final trough = CableChainTrough(1000, chain);
    near(trough.insideWidth(), 39.0, "trough inside width");
    near(trough.wallHeight(), 201.0, "trough wall height");
    final foldPart = fold.geometry();
    final troughPart = trough.geometry();
    check(foldPart.valid() && foldPart.solidCount() == 1, "cable chain fold is one valid solid");
    check(troughPart.valid() && troughPart.solidCount() == 1, "cable chain trough is one valid solid");
    foldPart.close();
    troughPart.close();

    // Machine-level WireBinding on multi-wire FoamCutter.
    final multi = FoamCutterFixture([0, 5, 10]);
    final left = multi.notchAt(-1, 0, 0, 0);
    final right = multi.notchAt(1, 0, 0, 0);
    final towerFrame = WireFrame(Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 0, -1), left.y / 1000,
      right.y / 1000);
    final binding = WireBinding(multi.wireSetKinematics(FoamCutterFixture.WORKING_CELSIUS, left.y, right.y));
    final wireSet = binding.installedSet(towerFrame);
    check(wireSet.count == 3, 'multi-wire cutter binding exposes 3 wires, got ${wireSet.count}');
    near(wireSet.offsets[1].y, -0.05, "slot 5 is 50 mm above slot 0 in -Z frame v", 1e-9);
    near(wireSet.offsets[2].y, -0.10, "slot 10 is 100 mm above slot 0 in -Z frame v", 1e-9);

    // AxisBuilder.addAxisSwitch role validation.
    final axis:AxisSpec = {id: "x", lower: 0, upper: 100, initial: 0};
    final builder = AxisBuilder();
    builder.place("base", materia.machine.gantry.GantryParts.GantryPlate("TEST-SW-BASE", "Base", 400, 100, 10),
      materia.assembly.AssemblyFrames.translation(150, 0, 0));
    final rail = materia.machine.motion.LinearRail.metric("MGN12C", 300);
    builder.attach("rail", rail, AxisBuilder.orient(0, 0, 10 + rail.spec.railHeight, [0.0, 0, 1], [1.0, 0, 0]), "base");
    builder.slideOn(axis, "rail", "block", materia.machine.motion.LinearRailBlock.metric("MGN12C"), 80);
    builder.addAxisSwitch(AxisSwitchRole.HomeAndLimit, {
      drawingNamespace: "TEST",
      axis: axis,
      suffix: "X",
      fixed: "base",
      moving: "block",
      point: [80.0, 20.0, 20.0],
      size: [10.0, 10.0, 10.0],
      direction: [1.0, 0, 0],
      side: -1,
      transverse: [0.0, 0, 1]
    });
    builder.addAxisSwitch(AxisSwitchRole.Limit, {
      drawingNamespace: "TEST",
      axis: axis,
      suffix: "X",
      fixed: "base",
      moving: "block",
      point: [80.0, 20.0, 20.0],
      size: [10.0, 10.0, 10.0],
      direction: [1.0, 0, 0],
      side: 1,
      transverse: [0.0, 0, 1]
    });
    final sw = builder.definition().switches;
    check(sw != null && sw.length == 2 && sw[0].limitOnceReferenced == true && sw[1].role == "limit",
      "addAxisSwitch registers shared-flag HomeAndLimit and far-end Limit switches");

    // Recipe contract, envelope containment, part-number lint and strong face-name audit for all 6 new recipes.
    final builtIn = materia.machine.foam.FoamComponents.registry();
    for (id in [
      "machinekit.foam.wire-comb",
      "machinekit.foam.tension-spring",
      "machinekit.foam.wire-supply",
      "machinekit.motion.cable-chain-fold",
      "machinekit.motion.cable-chain-trough",
      "machinekit.power.power-switch"
    ]) {
      check(builtIn.category(id) != null && builtIn.kind(id) != null, '$id classified in ComponentClassification');
      final type = builtIn.byId(id);
      final part = type.create();
      check(PartNumberLint.problems(part.bom.partNumber).length == 0,
        '$id part number lint: ${part.bom.partNumber}');
      final rebuilt = type.create(part.values());
      check(rebuilt.designation == part.designation && rebuilt.bom.partNumber == part.bom.partNumber,
        '$id rebuild preserves designation and BOM part number');
      check(Same.connectors(part.connectors(), rebuilt.connectors()) && Same.ports(part.ports(), rebuilt.ports()),
        '$id rebuild preserves connectors and ports');
      final preview = part.geometry(ComponentDetail.Preview);
      final envelope = part.geometry(ComponentDetail.Envelope);
      final inner = preview.shape.bounds();
      final outer = envelope.shape.bounds();
      check(preview.valid() && preview.solidCount() == 1 && envelope.valid() && envelope.solidCount() == 1,
        '$id preview and envelope are single valid solids');
      check(inner.get_min().get_x() >= outer.get_min().get_x() - 1e-3
        && inner.get_min().get_y() >= outer.get_min().get_y() - 1e-3
        && inner.get_min().get_z() >= outer.get_min().get_z() - 1e-3
        && inner.get_max().get_x() <= outer.get_max().get_x() + 1e-3
        && inner.get_max().get_y() <= outer.get_max().get_y() + 1e-3
        && inner.get_max().get_z() <= outer.get_max().get_z() + 1e-3,
        '$id preview fits inside envelope');
      final seen = Map<String, Bool>();
      for (name in preview.shape.elementNames(CadKit.ShapeKind.Face)) {
        check(ElementNames.isStrong(name) && !seen.exists(name), '$id face "$name" is strong and unique');
        seen.set(name, true);
      }
      preview.close();
      envelope.close();
      final altMaterial = part.materialSpec() == "steel" ? "aluminium 6061" : "steel";
      final variant = type.create(part.values().copy().setToken("material", altMaterial));
      check(variant.materialSpec() == altMaterial && variant.bom.partNumber != part.bom.partNumber,
        '$id material variant distinguishes BOM part number');
    }

    // FoamCutter occurrence naming and BOM document export.
    final cutter = FoamCutterFixture();
    OccurrenceNames.requireReadable([for (occurrence in cutter.definition().occurrences) occurrence.id]);
    final doc = cutter.bomDocument("foam-cutter", "test-commit", "2026-12-22T00:00:00Z");
    check(doc.procurement.length > 0, "FoamCutter BOM document has procurement lines");
    for (line in doc.assembly.lines) {
      check(line.item.fingerprint != null, 'FoamCutter BOM missing fingerprint: ${line.item.partNumber}');
      check(PartNumberLint.problems(line.item.partNumber).length == 0,
        'FoamCutter BOM part number lint: ${line.item.partNumber}');
    }
    println("foam components: wire, spring, comb, supply, cable, switch, chain, recipes and wire-binding checks pass");
  }
}
