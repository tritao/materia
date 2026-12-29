import materia.cad.threads.Threads;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.motion.LinearRailBlock;
import materia.machine.standard.HexNut;

/** Manufacturing, persistence and block-reference checks for the revised connections. */
class RbkAxisConnectionChecks {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function main():Void {
    final legacy = cast(RbkAxisPart.recipeType().create(ComponentValues().setToken("kind", "base")), RbkAxisPart);
    check(legacy.revision == "v1-clearance", "Old saved recipes keep their clearance-hole design");
    final legacyPart = legacy.geometry();
    check(legacyPart.shape.threadedFaces().length == 0, "Legacy base has no new tap annotations");
    legacyPart.close();
    for (kind in ["base", "riserLeft", "riserRight", "nutBracket"]) {
      final component = RbkAxisPart(kind);
      final part = component.geometry();
      final expected = if (kind == "base") 12 else if (kind == "nutBracket") 10 else 5;
      check(part.valid() && part.solidCount() == 1, "Valid tapped fabrication part " + kind);
      check(part.shape.threadedFaces().length == expected, "Distinct named tap bores on " + kind);
      check(Threads.renderData(part.shape).length == expected, "All tap annotations resolve on " + kind);
      for (thread in part.shape.threadedFaces()) {
        check(thread.spec.internal,
          "Fabricated hole carries an internal thread");
      }
      part.close();
    }
    final oldPlate = RbkAxisPart("carriage",
      "v1-clearance").geometry();
    final plate = RbkAxisPart("carriage").geometry();
    check(Math.abs(oldPlate.volume() - plate.volume() - 8 * Math.PI * (3.75 * 3.75 - 2.25 * 2.25) * 2.5) < 0.001,
      "Only the eight 2.5 mm-deep block counterbores change carriage geometry");
    oldPlate.close();
    plate.close();
    final block = LinearRailBlock.metric("HGH15CA",
      LinearRailBlock.SUPPLIER);
    final reference = block.geometry();
    final box = LinearRailBlock.metric("HGH15CA").geometry();
    check(reference.valid() && reference.shape.bounds().get_min().get_y() < -10,
      "Detailed block retains lower sides missing from the envelope");
    check(block.mountThreadDepth() == 5, "HGH15CA uses M4x5 mounting depth");
    check(block.componentType() != null && block.designation == LinearRailBlock.metric("HGH15CA").designation,
      "Supplier drawing keeps the carriage's part identity");
    reference.close();
    box.close();
    final axis = RbkSfuAxis();
    final saved = axis.encode();
    final loaded = MachineAssembly.decode(saved, RbkSfuAxis.registry());
    var blocks = 0;
    var nuts = 0;
    for (entry in loaded.components()) {
      if ((entry.component is HexNut)) nuts++;
      if ((entry.component is LinearRailBlock)) {
        blocks++;
        final restored = cast(entry.component, LinearRailBlock);
        final p = restored.geometry();
        check(restored.drawing == LinearRailBlock.SUPPLIER && p.valid() && p.shape.bounds().get_min().get_y() < -10,
          "Reload retains detailed block geometry");
        p.close();
      }
    }
    check(blocks == 2 && nuts == 0, "Reloaded axis has two detailed blocks and no external hex nuts");
    var blockBolts = 0;
    for (h in axis.hardware) {
      if (h.interfacePair == "carriage/block") {
        blockBolts++;
        check(h.length == 12 && h.grip == 7.5 && h.engagement == 4.5 && h.availableDepth == 5,
          "Standard M4x12 has 4.5 mm engagement and 0.5 mm bottom clearance");
      }
    }
    check(blockBolts == 8, "Eight corrected block screws");
    println('Axis connection checks passed: $checks');
  }
}
