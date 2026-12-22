package camkit.hotwire;

import cadkit.modeling.Curve;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;

/**
 * Parts to cut with a hot wire for testing, built in code so tests need no files. Millimetres. The wire runs along +Y,
 * so each part's profiles lie in XZ planes and the part runs along +Y from y = 0; a straight extrusion is a ruled loft
 * between two equal profiles. The caller closes them.
 */
class HotWireTestParts {
  /** A profile (X, Z points) at `y`, as a closed polyline. */
  static function profile(points:Array<{x:Float, z:Float}>, y:Float):Curve
    return Curve.polyline([for (point in points) new Vector(point.x, y, point.z)], true);

  static function ruled(sections:Array<Curve>):Part {
    try {
      var part = Part.loft(sections, true);
      for (section in sections) section.close();
      return part;
    } catch (error:Exception) {
      for (section in sections) section.close();
      throw error;
    }
  }

  /** The outline of a star with `tips` points, `outer` and `inner` radii, centred at (0, `outer`) so it stands on z = 0. */
  public static function starOutline(tips:Int = 5, outer:Float = 80, inner:Float = 35):Array<{x:Float, z:Float}>
    return [for (i in 0...2 * tips) {
      var angle = Math.PI / 2 + Math.PI * i / tips;
      var radius = i % 2 == 0 ? outer : inner;
      {
        x:radius * Math.cos(angle), z:outer + radius * Math.sin(angle)
      };
    }];

  /** Star prism: a star extruded `length` along the wire. Sharp inner and outer corners for corner lag and melt-back. */
  public static function starPrism(length:Float = 300):Part {
    var outline = starOutline();
    return ruled([profile(outline, 0), profile(outline, length)]);
  }

  /** Frustum: a `bottom` square on y = 0 tapering to a `top` square at y = `length`, both centred above z = 0. */
  public static function frustum(bottom:Float = 200, top:Float = 100, length:Float = 400):Part {
    function square(side:Float):Array<{x:Float, z:Float}>
      return [
        {x: -side / 2, z: (bottom - side) / 2},
        {x: side / 2, z: (bottom - side) / 2},
        {x: side / 2, z: (bottom + side) / 2},
        {x: -side / 2, z: (bottom + side) / 2}
      ];
    return ruled([profile(square(bottom), 0), profile(square(top), length)]);
  }

  /**
   * Wing panel: NACA 2412, a 250 mm root at y = 0 and a 160 mm tip at y = 600, the tip's leading edge swept 40 mm back
   * (+X) and turned 2 degrees nose down (washout) about its quarter chord.
   */
  public static function wingPanel():Part {
    var aerofoil = Naca4.parse("2412");
    return ruled([wingSection(aerofoil, 250, 0, 0, 0), wingSection(aerofoil, 160, 600, 40, -2)]);
  }

  /** One section of `wingPanel`: the points it lofts through, in assembly coordinates. */
  public static function wingSectionPoints(aerofoil:Naca4, chord:Float, y:Float, sweep:Float,
      twistDegrees:Float):Array<Vector> {
    var angle = twistDegrees * Math.PI / 180;
    var pivot = chord / 4;
    return [for (point in aerofoil.section(chord)) {
      // Turn about the quarter chord, nose down for a negative angle (the leading edge drops).
      var dx = point.x - pivot;
      var dz = point.y;
      new Vector(sweep + pivot + dx * Math.cos(angle) + dz * Math.sin(angle),
        y,
        -dx * Math.sin(angle) + dz * Math.cos(angle));
    }];
  }

  static function wingSection(aerofoil:Naca4, chord:Float, y:Float, sweep:Float, twistDegrees:Float):Curve
    return Curve.polyline(wingSectionPoints(aerofoil, chord, y, sweep, twistDegrees), true);

  /** Mismatched profiles: a circle of `radius` at y = 0 and a square of the same width at y = `length`, centred above z = 0. */
  public static function mismatched(radius:Float = 80, length:Float = 300):Part {
    var circle = [for (i in 0...64) {
      x: radius * Math.cos(2 * Math.PI * i / 64),
      z: radius + radius * Math.sin(2 * Math.PI * i / 64)
    }];
    var square = [
      {x: -radius, z: 0.0},
      {x: radius, z: 0.0},
      {x: radius, z: 2 * radius},
      {x: -radius, z: 2 * radius}
    ];
    return ruled([profile(circle, 0), profile(square, length)]);
  }

  /** Not ruled: a sphere, which no straight wire traces. */
  public static function notRuled(radius:Float = 100):Part
    return Part.sphere(radius).translated(new Vector(0, radius, radius));

  /** Board slicing: an EPS block 1200 along X, 1000 along the wire and 1000 high, standing on z = 0. */
  public static function boardBlock():Part
    return Part.box(1200, 1000, 1000, Center, Min, Min);

  /** The cornice's crown-moulding profile: a cove between two fillets and a top band, 150 high and 120 deep. */
  public static function corniceOutline():Array<{x:Float, z:Float}> {
    var points:Array<{x:Float, z:Float}> = [{x: 0.0, z: 0.0}, {x: 20.0, z: 0.0}, {x: 20.0, z: 15.0}];
    // The cove: a quarter circle of 80 mm from (20, 15) out to (100, 95).
    for (i in 1...17) {
      var angle = Math.PI / 2 * i / 16;
      points.push({x: 100 - 80 * Math.cos(angle), z: 15 + 80 * Math.sin(angle)});
    }
    for (point in [{x: 100.0, z: 115.0}, {x: 120.0, z: 115.0}, {x: 120.0, z: 150.0}, {x: 0.0, z: 150.0}]) {
      points.push(point);
    }
    return points;
  }

  /** Cornice: the crown-moulding profile run `length` along the wire. */
  public static function cornice(length:Float = 1200):Part {
    var outline = corniceOutline();
    return ruled([profile(outline, 0), profile(outline, length)]);
  }
}
