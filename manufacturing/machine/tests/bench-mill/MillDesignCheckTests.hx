import materia.machine.assembly.Diagnostics;
import materia.machine.component.PartRecordings;
import materia.machine.design.DesignChecks as D;

/** Deliberately bad physical examples, not just assertions of current constants. */
class MillDesignCheckTests {
  public static function run():Int {
    var count = 0;
    for (gap in [-0.2, 0.0, 0.5, 2.9, 3.1]) {
      final out = Diagnostics();
      D.minimum(out, "edge ligament", gap, 3);
      if (out.hasErrors() != (gap < 3)) throw "Minimum ligament must reject close holes as well as breakthroughs";
      count++;
    }
    for (thickness in [10.0, 11.5, 12.0]) {
      final out = Diagnostics();
      D.blindFastener(out, "M5", {
        length: 16,
        grip: 10,
        threadDepth: 8,
        cylindricalDrillDepth: 8.5,
        drillTip: 1.5,
        thickness: thickness,
        minEngagement: 5,
        minTipGap: 1,
        minBack: 2
      });
      if (out.hasErrors() != (thickness < 12)) throw "Blind tap check missed drill-point/back-wall stack";
      count++;
    }
    for (length in [14.0, 16.0, 18.0, 22.0]) {
      final out = Diagnostics();
      D.blindFastener(out, "M5", {
        length: length,
        grip: 10,
        threadDepth: 8,
        cylindricalDrillDepth: 8.5,
        drillTip: 1.5,
        thickness: 12,
        minEngagement: 5,
        minTipGap: 1,
        minBack: 2
      });
      if (out.hasErrors() != (length != 16)) throw "Blind screw check missed short engagement or bottoming";
      count++;
    }
    for (x in [0.0, 5.0, 7.0]) {
      final host = PartRecordings.evaluate(b -> b.cutAll(b.block(20, 20, 10), [b.cylinderZ(2, -1, 11, x, 0)]));
      final ring = PartRecordings.evaluate(b -> b.cutAll(b.cylinderZ(5, 0, 10, x, 0), [b.cylinderZ(2, -1, 11, x, 0)]));
      final out = Diagnostics();
      D.material(out, "3 mm radial wall", ring, host);
      if (out.hasErrors() != (x > 5)) throw "Actual-solid ligament check missed thin outside wall";
      count++;
      ring.close();
      host.close();
    }
    // An internal pocket can violate the ligament even far from outside edges.
    final host = PartRecordings.evaluate(b -> b.cutAll(b.block(30, 30, 10),
      [b.cylinderZ(2, -1, 11), b.cylinderZ(2, -1, 11, 5, 0)]));
    final ring = PartRecordings.evaluate(b -> b.cutAll(b.cylinderZ(5, 0, 10), [b.cylinderZ(2, -1, 11)]));
    final thin = Diagnostics();
    D.material(thin, "nearby pocket", ring, host);
    if (!thin.hasErrors()) throw "Ligament check missed nearby cavity";
    count++;
    host.close();
    ring.close();
    // A seated connector fits, but its approach crosses an obstruction.
    final obstacle = PartRecordings.evaluate(b -> b.boxBetween(-5, 5, 15, 25, 0, 10));
    final seated = PartRecordings.evaluate(b -> b.block(4, 4, 4));
    final approach = PartRecordings.evaluate(b -> b.block(4, 44, 4));
    final clear = Diagnostics();
    final blocked = Diagnostics();
    D.access(clear, "seated", seated, [{id: "wall", part: obstacle}]);
    D.access(blocked, "approach", approach, [{id: "wall", part: obstacle}]);
    if (clear.hasErrors() || !blocked.hasErrors()) throw "Access check must reject obstructed approach";
    count++;
    obstacle.close();
    seated.close();
    approach.close();
    final axes = Diagnostics();
    D.coaxial(axes,
      "shifted screw",
      materia.assembly.AssemblyFrames.translation(0, 0, 0),
      materia.assembly.AssemblyFrames.translation(1, 0, 0));
    if (!axes.hasErrors()) throw "Shifted fastener axis accepted";
    count++;
    final angles = Diagnostics();
    D.coaxial(angles,
      "tilted screw",
      materia.assembly.AssemblyFrames.translation(0, 0, 0),
      materia.assembly.AssemblyFrames.fromRotationMatrix(0, 0, 0, [0, 0, 1, 0, 1, 0, -1, 0, 0]));
    if (!angles.hasErrors()) throw "Tilted fastener axis accepted";
    count++;
    return count;
  }
}
