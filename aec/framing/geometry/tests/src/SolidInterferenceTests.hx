import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.framing.geometry.SolidInterference;
import std.test.Expect;

@:test function framingContactAndSmallVolumes():Void {
  scoped var plate = Part.box(10, 10, 10);
  for (offset in [Vector(10, 0, 0), Vector(10, 10, 0), Vector(11, 0, 0)]) {
    scoped var other = plate.translated(offset);
    Expect.equal(SolidInterference.overlap(plate, other), 0.0);
  }
  // These volumes straddle FramingKit's cutoff. Both are below MachineKit's.
  scoped var speck = Part.box(0.005, 0.005, 0.005);
  scoped var chip = Part.box(0.02, 0.02, 0.02);
  Expect.equal(plate.intersectionVolume(speck) > 0, true);
  Expect.equal(SolidInterference.overlap(plate, speck), 0.0);
  Expect.equal(Math.abs(SolidInterference.overlap(plate, chip) - 0.000008) < 1e-10, true);
}
