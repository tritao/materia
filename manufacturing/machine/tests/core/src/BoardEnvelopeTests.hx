import materia.machine.assembly.MachineAssembly;
import materia.machine.component.PartRecordings;
import materia.machine.document.BoardEnvelope;
import materia.machine.hmi.PanelSolid;
import materia.machine.hmi.pendant.ReferencePendant;

/** materia.machine.document.BoardEnvelope on a small assembly, and the pendant board's record kept current. */
class BoardEnvelopeTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw message;

  /** A 40 x 30 board, 1.6 thick, with a 2.7 hole at (10, 10); a wall over its right half 4.4 above it. */
  static function sample(interiorCut:Bool):MachineAssembly {
    final assembly = MachineAssembly();
    assembly.addComponent("board", PanelSolid("TEST-BOARD", "board", () -> PartRecordings.evaluate(b -> {
      final cut = b.subtract(b.boxBetween(0, 40, 0, 30, 0, 1.6), b.cylinderZ(1.35, -1, 3, 10, 10));
      return interiorCut ? b.subtract(cut, b.boxBetween(25, 30, 10, 15, -1, 3)) : cut;
    })));
    assembly.addComponent("wall", PanelSolid("TEST-WALL", "wall",
      () -> PartRecordings.evaluate(b -> b.boxBetween(20, 45, -5, 35, 6.0, 8.0))));
    return assembly;
  }

  static function spec():BoardEnvelopeSpec {
    final s = BoardEnvelopeSpec {board = "sample", member = "board", topUp = true};
    final hw = EnvelopeHardware("M2.5 screw", 5.0, 1.5, EnvelopeSource.assumed("test"));
    s.holes = [EnvelopeHole("h1", {
      x: 10,
      y: 10,
      drill: 2.7,
      plated: false,
      conductive: true,
      top: hw,
      bottom: hw,
      source: EnvelopeSource.assumed("test")
    })];
    return s;
  }

  public static function run():Void {
    final text = BoardEnvelope.write(sample(false), spec());
    // Top faces +z: x right as is, y down from the top edge (y = 30), so the hole at (10, 10) is at (10, 20).
    check(text.contains('"pos_mm": [10, 20]'), "hole in the board frame:\n" + text);
    check(text.contains('"matrix": [\n') && text.contains('"offset_mm": [0, 30]'), "frame offset:\n" + text);
    check(text.contains('"thickness_mm": {') && text.contains('"value": 1.6'), "thickness from the solid");
    // The wall starts 4.4 above the top surface: the first cut in it is at 4.5, so the room recorded is 4.0, over the
    // board's part of the wall (x from 20 to 40, all of y).
    check(text.contains('"wall-top-8"'), "zone named after the member, side and level:\n" + text);
    check(text.contains('"rects_mm": [\n        [20, 0, 40, 30]'), "the wall's rectangle on the board:\n" + text);
    check(text.contains('"value": 4,') || text.contains('"value": 4\n'),
      "4 mm of room under the wall:\n" + text);
    check(text.contains('"bottom"') && !text.contains('"wall-bottom'), "nothing below the board");
    var refused = false;
    try BoardEnvelope.write(sample(true), spec()) catch (_:Exception) refused = true;
    check(refused, "an interior cut-out that is not a declared hole is refused");
    pendantRecord();
  }

  /** The pendant board's envelope, `pendant.envelope.json` in its pcbkit folder, is what the model gives today. */
  static function pendantRecord():Void {
    final pendantCase = ReferencePendant.pendantCase();
    final text = BoardEnvelope.write(ReferencePendant.assembly(),
      pendantCase.boardEnvelope("ReferencePendant, reference layout"));
    final path = repoRoot() + "/manufacturing/machine/examples/pendant/electronics/pendant/pendant.envelope.json";
    if (std.process.Environment.variable("PENDANT_ENVELOPE") == "write") std.fs.Files.writeText(path, text).unwrap();
    else if (!std.fs.Files.metadata(path).isOk() || std.fs.Files.readText(path).unwrap()
      != text) {
      throw "The pendant board's envelope differs from the case model; review and run with PENDANT_ENVELOPE=write:\n"
        + text;
    }
  }

  static function repoRoot():String {
    var dir = std.fs.Files.workingDirectory().toString();
    for (_ in 0...8) {
      if (std.fs.Files.metadata(dir + "/manufacturing/machine/examples/pendant").isOk()) return dir;
      dir = dir + "/..";
    }
    throw "Cannot find manufacturing/machine/examples/pendant";
  }

  public static function main():Void run();
}
