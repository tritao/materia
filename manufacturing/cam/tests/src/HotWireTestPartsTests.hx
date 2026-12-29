import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cam.hotwire.HotWireTestParts;
import materia.cam.hotwire.Naca4;

/** The hot-wire test parts and the NACA 4-digit generator they are built from. */
class HotWireTestPartsTests {
  static var assertions = 0;

  static function check(condition:Bool, message:String):Void {
    assertions++;
    if (!condition) throw 'Hot-wire test parts: $message';
  }

  static function near(actual:Float, expected:Float, tolerance:Float, message:String):Void
    check(Math.abs(actual - expected) <= tolerance, '$message: $actual, expected $expected');

  static function area(outline:Array<{x:Float, z:Float}>):Float {
    var sum = 0.0;
    for (i in 0...outline.length) {
      final a = outline[i];
      final b = outline[(i + 1) % outline.length];
      sum += a.x * b.z - b.x * a.z;
    }
    return Math.abs(sum) / 2;
  }

  /** One solid, of `volume` (relative tolerance 1e-6 when given). */
  static function solid(part:Part, label:String, ?volume:Float):Void {
    check(part.solidCount() == 1, '$label is one solid, got ${part.solidCount()}');
    if (volume != null) near(part.volume(), volume, volume * 1e-6, '$label volume');
    else check(part.volume() > 0, '$label has a volume');
  }

  /** Whether `point` lies on or in `part`, to `tolerance` (a ball that small, measured to the solid). */
  static function touches(part:Part, point:Vector, tolerance:Float):Bool {
    final ball = Part.sphere(tolerance / 2).translated(point);
    final gap = part.distance(ball);
    ball.close();
    return gap <= tolerance / 2;
  }

  public static function run():Int {
    assertions = 0;
    // The generator: a closed section with its edges where they belong, 12 % thick, 2 % camber near 40 %.
    final aerofoil = Naca4.parse("2412");
    final points = aerofoil.section(100);
    near(points[0].x, 100, 1e-9, "the section starts at the trailing edge");
    near(points[0].y, 0, 1e-9, "the closed trailing edge meets the chord");
    final lead = points[60];
    near(lead.x, 0, 1e-9, "the leading edge is at the origin");
    var thickest = 0.0;
    for (x in 1...100) thickest = Math.max(thickest, 2 * aerofoil.halfThickness(x / 100));
    near(thickest, 0.12, 0.002, "a 2412 is 12 % thick");
    near(aerofoil.camberLine(0.4).height, 0.02, 1e-12, "a 2412's camber is 2 % at 40 %");
    near(Naca4.parse("0012").camberLine(0.3).height, 0, 1e-12, "a 0012 has no camber");

    final star = HotWireTestParts.starPrism(300);
    solid(star, "the star prism", area(HotWireTestParts.starOutline()) * 300);
    star.close();
    final frustum = HotWireTestParts.frustum(200, 100, 400);
    solid(frustum, "the frustum", 400 / 3 * (200 * 200 + 100 * 100 + 200 * 100));
    frustum.close();
    final cornice = HotWireTestParts.cornice(1200);
    solid(cornice, "the cornice", area(HotWireTestParts.corniceOutline()) * 1200);
    cornice.close();
    final block = HotWireTestParts.boardBlock();
    solid(block, "the board block", 1200 * 1000 * 1000);
    block.close();
    final sphere = HotWireTestParts.notRuled(100);
    solid(sphere, "the sphere", 4 / 3 * Math.PI * 100 * 100 * 100);
    sphere.close();
    final mismatched = HotWireTestParts.mismatched();
    solid(mismatched, "the mismatched loft");
    mismatched.close();

    // The wing's root and tip are the generator's sections to 1e-6 mm: each point lies on the solid, and the same point
    // pushed 0.01 mm out from its section's centre does not.
    final wing = HotWireTestParts.wingPanel();
    solid(wing, "the wing panel");
    for (section in [
      {chord: 250.0, y: 0.0, sweep: 0.0, twist: 0.0},
      {chord: 160.0, y: 600.0, sweep: 40.0, twist: -2.0}
    ]) {
      final outline = HotWireTestParts.wingSectionPoints(aerofoil, section.chord, section.y, section.sweep,
        section.twist);
      var cx = 0.0;
      var cz = 0.0;
      for (point in outline) {
        cx += point.x / outline.length;
        cz += point.z / outline.length;
      }
      for (index in 0...outline.length) {
        if (index % 10 == 0) {
          final point = outline[index];
          check(touches(wing, point, 1e-6), 'wing section at y = ${section.y}: point $index lies on the solid');
          final dx = point.x - cx;
          final dz = point.z - cz;
          final length = Math.sqrt(dx * dx + dz * dz);
          final out = Vector(point.x + 0.01 * dx / length, point.y - (section.y == 0 ? 0.01 : -0.01),
            point.z + 0.01 * dz / length);
          check(!touches(wing, out, 1e-6),
            'wing section at y = ${section.y}: point $index pushed out lies off the solid');
        }
      }
    }
    wing.close();
    return assertions;
  }
}
