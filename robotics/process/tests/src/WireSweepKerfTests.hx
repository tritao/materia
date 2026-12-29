import materia.process.foam.WireSweepKerf;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.foam.WireKerf;

class WireSweepKerfTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-12, '$message: $actual versus $expected');

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  public static function run():Void {
    checks = 0;
    final material = HotWireMaterial.eps();
    final before = [0.0, 0, 0, 0, 1, 0];
    final after = [0.005, 0, 0, -0.005, 1, 0];
    final sweep = WireSweepKerf(before, after, 1, [0, 1, 0], material, 20, 0.0001);
    final tolerance = 0.00001;
    final pieces = sweep.pieces(tolerance);
    check(pieces.length > 1 && pieces.length < 1024,
      "pivot subdivision is bounded without unnecessary time duplication");
    var area = 0.0;
    for (piece in pieces) {
      area += (piece.to - piece.from) * (piece.end - piece.start);
      check(piece.radius - piece.minRadius <= tolerance, "each complete axial/time cell meets its radius budget");
      for (si in 0...7) {
        for (ti in 0...7) {
          final fraction = piece.from + (piece.to - piece.from) * si / 6;
          final time = piece.start + (piece.end - piece.start) * ti / 6;
          final guides = sweep.point(0, time).concat(sweep.point(1, time));
          final sampled = WireKerf(guides, [0.005, 0, 0, -0.005, 0, 0], [0, 1, 0]).at(fraction, material, 20, 0.0001);
          final radius = Math.max(0.0001, sampled.kerf * Math.cos(sampled.tilt)) / 2;
          check(radius <= piece.radius + 1e-14 && radius >= piece.minRadius - 1e-14,
            "dense independent instantaneous samples lie inside the sweep bound");
        }
      }
    }
    near(area, 1, "resolved cells cover the measured surface exactly once");
    final tilt = WireSweepKerf([0, 0, 0, 1, 1, 0], [0, 0, 0.01, 1, 1, 0.01], 1, [0, 1, 0], material, 20,
      0.0001).pieces(tolerance);
    final face = WireKerf([0, 0, 0, 1, 1, 0], [0, 0, 0.01, 0, 0, 0.01], [0, 1, 0]).at(0.5, material, 20, 0.0001);
    check(tilt.length == 1, "uniform tilted translation needs one slab");
    near(tilt[0].radius, face.kerf * Math.cos(face.tilt) / 2, "perpendicular sweep radius undoes face tilt once");
    // Tapered sweep where one wire end moves slowly (saturated at maxKerf) and
    // the other end moves rapidly across the transition: must split along s
    // cleanly within the default depth budget, and support clipped s-bounds.
    final tapered = WireSweepKerf([0, 0, 0, 0, 1, 0], [0.0002, 0, 0, 0.006, 1, 0], 1, [0, 1, 0], material, 20,
      0.0001);
    final taperedPieces = tapered.pieces(tolerance);
    check(taperedPieces.length > 1 && taperedPieces.length < 1024,
      "saturated-to-fast tapered sweep resolves within depth budget");
    var taperedArea = 0.0;
    for (piece in taperedPieces) {
      taperedArea += (piece.to - piece.from) * (piece.end - piece.start);
      check(piece.radius - piece.minRadius <= tolerance, "tapered sweep cells satisfy radius tolerance");
    }
    near(taperedArea, 1, "tapered sweep covers full wire span");
    final clipped = tapered.pieces(tolerance, 4096, 20, 0.25, 0.75);
    check(clipped.length > 0 && clipped.length < 1024, "clipped s-bounds resolve cleanly");
    var clippedArea = 0.0;
    for (piece in clipped) {
      check(piece.from >= 0.25 - 1e-12 && piece.to <= 0.75 + 1e-12, "clipped cells stay within requested s-bounds");
      clippedArea += (piece.to - piece.from) * (piece.end - piece.start);
    }
    near(clippedArea, 0.5, "clipped s-bounds cover requested wire sub-span exactly once");
    // The towers swing the wire about a point in the foam: the kerf crosses its whole range within a few millimetres of
    // the pivot and hardly changes over the tick, so time must not be cut as finely as the wire.
    for (swingAfter in [
      [-0.00143, 0, -0.00144, 0.00057, 1.55, 0.00056],
      [-0.00207, 0, -0.001027, 0.00093, 1.55, 0.000473]
    ]) {
      final swing = WireSweepKerf([0, 0, 0, 0, 1.55, 0], swingAfter, 0.01, [0, 1, 0], material, 48, 0.0004);
      final cells = swing.pieces(0.0000125, 1200);
      var swept = 0.0;
      for (piece in cells) swept += (piece.to - piece.from) * (piece.end - piece.start);
      near(swept, 1, "a swinging wire is covered exactly once");
    }
    refuses(() -> {
      sweep.pieces(tolerance, 1);
    }, "cell budget");
    refuses(() -> {
      sweep.pieces(tolerance, 4096, 0);
    }, "depth budget");
    refuses(() -> {
      WireSweepKerf(before, after, 0, [0, 1, 0], material, 20, 0.0001);
    }, "elapsed time");
    println('Wire sweep kerf tests passed ($checks assertions)');
  }
}
