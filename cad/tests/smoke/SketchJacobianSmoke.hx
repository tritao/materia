import materia.cad.sketch.ArcAngles;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchSolver;
import materia.kinematics.solve.JacobianCheck;

/** Every sketch constraint kind's analytic Jacobian agrees with central differences. */
class SketchJacobianSmoke {
  public static function run():Void {
    checkSketch("lines", lines());
    checkSketch("circles", circles());
    checkSketch("more kinds", moreKinds());
    checkSketch("more kinds at 1e-6", scaled(moreKinds(), 1e-6));
    checkSketch("more kinds at 1e6", scaled(moreKinds(), 1e6));
    checkSketch("conics", conics());
    checkSketch("conics at 1e-6", scaled(conics(), 1e-6));
    // (Not at 1e6: rho is a ratio, and the step rule of the check follows the largest length, which would move rho by a hundredth.)
    checkSketch("spline ends", splineEnds());
    checkSketch("spline ends at 1e-6", scaled(splineEnds(), 1e-6));
    checkSketch("conic ends", conicEnds());
    checkSketch("conic ends at 1e-6", scaled(conicEnds(), 1e-6));
    checkSketch("splines", splines());
    checkSketch("splines at 1e-6", scaled(splines(), 1e-6));
    checkSketch("splines at 1e6", scaled(splines(), 1e6));
    checkSketch("joins", joins());
    checkSketch("joins at 1e-6", scaled(joins(), 1e-6));
    checkSketch("joins at 1e6", scaled(joins(), 1e6));
    checkSketch("ellipses", ellipses());
    checkSketch("ellipses at 1e-6", scaled(ellipses(), 1e-6));
    checkSketch("ellipses at 1e6", scaled(ellipses(), 1e6));
    checkSketch("lines at 1e-6", scaled(lines(), 1e-6));
    checkSketch("circles at 1e6", scaled(circles(), 1e6));
  }

  /** The authored pose and ten nearby ones (±2% of the sketch size per coordinate). */
  static function checkSketch(label:String, sketch:ConstrainedSketch):Void {
    final probe = SketchSolver.probe(sketch);
    var size = 0.0;
    for (value in probe.variables) size = Math.max(size, Math.abs(value));
    var seed = 777;
    for (trial in 0...11) {
      final x = [for (value in probe.variables) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        trial == 0 ? value : value + (seed / 0x7fffffff - 0.5) * 0.04 * size;
      }];
      final result = JacobianCheck.compare(probe.residuals, probe.jacobian, x, 1e-5);
      if (!result.passed)
        throw '$label, pose $trial: $result (row ${result.row} is constraint ${rowOwner(sketch, result.row)})';
    }
  }

  /** Point/line kinds: fixed, coincident, horizontal, vertical, distance, equal, parallel, perpendicular, angle, pointOn, symmetric. */
  static function lines():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [
      [0.3, -0.2],
      [9.6, 0.4],
      [10.3, 5.2],
      [-0.4, 4.7],
      [3.1, 1.2],
      [6.8, 7.9],
      [2.2, 6.1],
      [7.7, 3.3],
      [4.9, 2.6]
    ];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('p$i', coordinates[i][0], coordinates[i][1]));
    sketch.addEntity(SketchEntity.line("l0", "p0", "p1")).addEntity(SketchEntity.line("l1", "p1", "p2"))
      .addEntity(SketchEntity.line("l2", "p2", "p3")).addEntity(SketchEntity.line("l3", "p3", "p0"))
      .addEntity(SketchEntity.line("l4", "p4", "p5"));
    sketch.addConstraint(SketchConstraint.fixed("fixed", "p0"))
      .addConstraint(SketchConstraint.coincident("coincident", "p4", "p8"))
      .addConstraint(SketchConstraint.horizontal("horizontal", "l0"))
      .addConstraint(SketchConstraint.vertical("vertical", "l1"))
      .addConstraint(SketchConstraint.distance("distance", "p0", "p2", 11))
      .addConstraint(SketchConstraint.equal("equal", "l0", "l2"))
      .addConstraint(SketchConstraint.parallel("parallel", "l0", "l2"))
      .addConstraint(SketchConstraint.perpendicular("perpendicular", "l1", "l2"))
      .addConstraint(SketchConstraint.angle("angle", "l3", "l4", 0.9))
      .addConstraint(SketchConstraint.pointOn("pointOn", "p6", "l3"))
      .addConstraint(SketchConstraint.symmetric("symmetric", "p6", "p7", "l4"));
    return sketch;
  }

  /** Circle kinds: radius, equal (circle-circle, line-circle), concentric, pointOn a circle, and every tangency form. */
  static function circles():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("c0", 0, 0)).addPoint(SketchPoint("c1", 2.9,
      0.1)).addPoint(SketchPoint("c2", 12.1, 0.3))
      .addPoint(SketchPoint("c3", 0.2, -0.1)).addPoint(SketchPoint("q0", -8,
      5.3)).addPoint(SketchPoint("q1", 15, 5.1))
      .addPoint(SketchPoint("q2", 4.1, 3.2)).addPoint(SketchPoint("q3", 9, -4.4)).addPoint(SketchPoint("q4",
      3.5, 0.9));
    sketch.addEntity(SketchEntity.circle("big", "c0", 5)).addEntity(SketchEntity.circle("inner", "c1", 2))
      .addEntity(SketchEntity.circle("ring", "c3", 7))
      .addEntity(SketchEntity.line("top", "q0", "q1")).addEntity(SketchEntity.line("side", "q3", "q4"));
    // The arc's own rows (its start and end on its circle) are checked with the rest.
    ArcAngles.add(sketch, "outer", {
      center: "c2",
      radius: 4,
      startAngle: 0.2,
      endAngle: 2.4
    });
    sketch.addConstraint(SketchConstraint.radius("radius", "big", 5))
      .addConstraint(SketchConstraint.equal("equal-circles", "inner", "outer"))
      .addConstraint(SketchConstraint.equal("equal-line-circle", "side", "ring"))
      .addConstraint(SketchConstraint.concentric("concentric", "big", "ring"))
      .addConstraint(SketchConstraint.pointOn("pointOn-circle", "q2", "big"))
      .addConstraint(SketchConstraint.tangent("tangent-line-circle", "top", "big"))
      .addConstraint(SketchConstraint.tangent("tangent-circle-line", "outer", "top"))
      .addConstraint(SketchConstraint.tangent("tangent-internal", "big", "inner"))
      .addConstraint(SketchConstraint.tangent("tangent-external", "big", "outer"));
    return sketch;
  }

  /** The signed and derived dimensions, midpoint, collinear and point symmetry, with an arc to measure. */
  static function moreKinds():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [
      [0.3, -0.2],
      [9.6, 0.4],
      [5.2, 0.1],
      [1.0, 5.2],
      [6.5, 4.7],
      [-2.0, 8.0],
      [3.3, 8.1],
      [2.2, 2.4],
      [8.1, 6.6],
      [4.1, 3.9],
      [7.2, 1.3]
    ];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('m$i', coordinates[i][0], coordinates[i][1]));
    sketch.addEntity(SketchEntity.line("la", "m0", "m1")).addEntity(SketchEntity.line("lb", "m3", "m4"))
      .addEntity(SketchEntity.line("lc", "m5", "m6")).addEntity(SketchEntity.arc("sweep", "m9", "m7", "m8"))
      .addEntity(SketchEntity.arc("turn", "m9", "m8", "m7", true)).addEntity(SketchEntity.circle("disc", "m10", 1.5));
    sketch.addConstraint(SketchConstraint.horizontalDistance("h-distance", "m0", "m1", 9))
      .addConstraint(SketchConstraint.verticalDistance("v-distance", "m0", "m3", 5))
      .addConstraint(SketchConstraint.lineDistance("line-distance", "m7", "la", 2.5))
      .addConstraint(SketchConstraint.diameter("arc-diameter", "sweep", 8))
      .addConstraint(SketchConstraint.diameter("disc-diameter", "disc", 3))
      .addConstraint(SketchConstraint.arcLength("sweep-length", "sweep", 6))
      .addConstraint(SketchConstraint.arcLength("turn-length", "turn", 9))
      .addConstraint(SketchConstraint.midpoint("midpoint", "m2", "la"))
      .addConstraint(SketchConstraint.collinear("collinear", "lb", "lc"))
      .addConstraint(SketchConstraint.pointSymmetric("symmetric-about-point", "m3", "m4", "m9"))
      .addConstraint(SketchConstraint.translated("translated", "m2", "m10", "la"))
      .addConstraint(SketchConstraint.rotated("rotated", "m6", "m5", "m9", 0.7));
    return sketch;
  }

  /** A conic arc with a point on it, a line tangent to it, and a line joined to it with G1. */
  static function conics():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [[0.0, 0.0], [6.0, 5.0], [10.0, 0.5], [4.0, 3.4], [-1.0, 5.2], [11.0, 5.4], [-5.0, -3.0]];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('k$i', coordinates[i][0], coordinates[i][1]));
    sketch.addEntity(SketchEntity.conic("arc", "k0", "k1", "k2", 0.4)).addEntity(SketchEntity.line("graze", "k4",
      "k5")).addEntity(SketchEntity.line("lead", "k6", "k0"));
    sketch.addConstraint(SketchConstraint.pointOn("on", "k3", "arc")).addConstraint(SketchConstraint.tangent("rest",
      "graze", "arc"))
      .addConstraint(SketchConstraint.g1("flow", "lead", "arc", "k0"));
    return sketch;
  }

  /**
    Points whose nearest point on a spline is an end of it (beyond the start, beyond the end) or close to one, and lines that never run parallel to the curve
    so their contact is the nearest approach: the cases where the nearest point is not a stationary one. The random poses of `checkSketch` rarely reach them.
   */
  static function splineEnds():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [
      [0.0, 0.0],
      [2.0, 5.5],
      [5.0, 6.0],
      [8.0, 5.0],
      [10.0, 0.2],
      [-1.0, -2.7],
      [11.0, -2.0],
      [0.3, 0.8],
      [9.6, 1.2],
      [3.0, -5.0],
      [4.0, 12.0],
      [-3.0, 3.0],
      [-3.0, 9.0]
    ];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('e$i', coordinates[i][0], coordinates[i][1]));
    sketch.addEntity(SketchEntity.spline("curve", ["e0", "e1", "e2", "e3", "e4"])).addEntity(SketchEntity.line("steep",
      "e9", "e10")).addEntity(SketchEntity.line("away", "e11", "e12"));
    sketch.addConstraint(SketchConstraint.pointOn("before", "e5",
      "curve")).addConstraint(SketchConstraint.pointOn("after", "e6", "curve"))
      .addConstraint(SketchConstraint.pointOn("near-start", "e7",
      "curve")).addConstraint(SketchConstraint.pointOn("near-end", "e8", "curve"))
      .addConstraint(SketchConstraint.tangent("crossing", "steep",
      "curve")).addConstraint(SketchConstraint.tangent("beside", "away", "curve"));
    return sketch;
  }

  /** The same for a conic arc. */
  static function conicEnds():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [
      [0.0, 0.0],
      [6.0, 5.0],
      [10.0, 0.5],
      [-1.0, -0.8],
      [11.0, -0.5],
      [0.4, 0.7],
      [9.5, 1.1],
      [3.0, -5.0],
      [4.0, 12.0],
      [-3.0, 3.0],
      [-3.0, 9.0]
    ];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('c$i', coordinates[i][0], coordinates[i][1]));
    sketch.addEntity(SketchEntity.conic("arc", "c0", "c1", "c2", 0.4)).addEntity(SketchEntity.line("steep", "c7",
      "c8")).addEntity(SketchEntity.line("away", "c9", "c10"));
    sketch.addConstraint(SketchConstraint.pointOn("before", "c3",
      "arc")).addConstraint(SketchConstraint.pointOn("after", "c4", "arc"))
      .addConstraint(SketchConstraint.pointOn("near-start", "c5",
      "arc")).addConstraint(SketchConstraint.pointOn("near-end", "c6", "arc"))
      .addConstraint(SketchConstraint.tangent("crossing", "steep",
      "arc")).addConstraint(SketchConstraint.tangent("beside", "away", "arc"));
    return sketch;
  }

  /** A cubic spline with a point on it and a line near the top of its arch, tangent to it. */
  static function splines():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [
      [0.0, 0.0],
      [2.0, 5.5],
      [5.0, 6.0],
      [8.0, 5.0],
      [10.0, 0.2],
      [3.1, 4.6],
      [-1.0, 7.4],
      [12.0, 7.1]
    ];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('s$i', coordinates[i][0], coordinates[i][1]));
    sketch.addEntity(SketchEntity.spline("curve", ["s0", "s1", "s2", "s3", "s4"])).addEntity(SketchEntity.line("flat",
      "s6", "s7"));
    sketch.addConstraint(SketchConstraint.pointOn("on-curve", "s5", "curve"))
      .addConstraint(SketchConstraint.tangent("graze", "flat", "curve"))
      .addConstraint(SketchConstraint.distance("span", "s0", "s4", 10));
    return sketch;
  }

  /** G1 and G2 where a line, an arc and splines meet. */
  static function joins():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [
      [0.0, 0.0],
      [2.0, 1.0],
      [4.5, 1.2],
      [7.0, 0.1],
      [9.0, -1.0],
      [11.5, -0.4],
      [13.0, 1.8],
      [10.0, 4.0],
      [12.0, 3.0],
      [8.0, 2.2],
      [6.0, 6.0]
    ];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('j$i', coordinates[i][0], coordinates[i][1]));
    // j0..j3 a spline, j3..j4 a line, j4 centre j5 start j6 end an arc, j6..j10 a spline.
    sketch.addEntity(SketchEntity.spline("first", ["j0", "j1", "j2", "j3"])).addEntity(SketchEntity.line("segment",
      "j3", "j4"))
      .addEntity(SketchEntity.arc("bend", "j5", "j4", "j6")).addEntity(SketchEntity.spline("last", [
        "j6",
        "j7",
        "j8",
        "j9",
        "j10"
      ], 3));
    sketch.addConstraint(SketchConstraint.g1("a", "first", "segment", "j3")).addConstraint(SketchConstraint.g2("b",
      "segment", "bend", "j4"))
      .addConstraint(SketchConstraint.g2("c", "bend", "last", "j6")).addConstraint(SketchConstraint.g1("d", "segment",
      "first", "j3"));
    return sketch;
  }

  /** An ellipse and an elliptic arc with points on them, a tangent line, and dimensions on the minor radius. */
  static function ellipses():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final coordinates = [
      [0.4, 0.2],
      [6.1, 1.3],
      [2.5, 3.1],
      [-3.0, 8.0],
      [9.2, 7.6],
      [1.0, -2.0],
      [8.0, -1.0],
      [5.1, 2.9],
      [3.3, 9.9]
    ];
    for (i in 0...coordinates.length) sketch.addPoint(SketchPoint('e$i', coordinates[i][0], coordinates[i][1]));
    sketch.addEntity(SketchEntity.ellipse("ell", "e0", "e1", 2.4)).addEntity(SketchEntity.ellipseArc("arc", "e2", "e4",
      3.1, "e5", "e6"))
      .addEntity(SketchEntity.line("tan", "e3", "e8")).addEntity(SketchEntity.ellipseArc("back", "e0", "e1", 2.4, "e7",
      "e2", {clockwise: true}));
    sketch.addConstraint(SketchConstraint.pointOn("on", "e7", "ell"))
      .addConstraint(SketchConstraint.pointOn("on-arc", "e8", "arc"))
      .addConstraint(SketchConstraint.tangent("touch", "tan", "ell"))
      .addConstraint(SketchConstraint.radius("minor", "ell", 2.4))
      .addConstraint(SketchConstraint.diameter("minor-diameter", "arc", 6.2))
      .addConstraint(SketchConstraint.concentric("same-centre", "ell", "back"))
      .addConstraint(SketchConstraint.tangent("touch-arc", "tan", "arc"));
    return sketch;
  }

  static function scaled(source:ConstrainedSketch, factor:Float):ConstrainedSketch {
    final result = ConstrainedSketch(source.plane, source.units, source.settings);
    for (point in source.points()) result.addPoint(SketchPoint(point.id, point.x * factor, point.y * factor));
    for (entity in source.entities()) {
      result.addEntity(switch entity.kind {
        case "circle": SketchEntity.circle(entity.id, entity.first, entity.radius * factor);
        case "ellipse": SketchEntity.ellipse(entity.id, entity.first,
          entity.second ?? throw Exception("Missing second point"), entity.radius * factor);
        case "spline": entity;
        case "ellipseArc": SketchEntity.ellipseArc(entity.id, entity.first,
          entity.second ?? throw Exception("Missing second point"), entity.radius * factor,
          entity.third ?? throw Exception("Missing third point"),
          entity.fourth ?? throw Exception("Missing fourth point"),
          {clockwise: entity.clockwise});
        default: entity;
      });
    }
    for (constraint in source.constraints()) {
      result.addConstraint(SketchConstraint.isLengthDimension(constraint.kind)
        ? constraint.withValue(constraint.value * factor) : constraint);
    }
    return result;
  }

  /** The constraint that emits residual `row` (rows per kind as the solver emits them). */
  static function rowOwner(sketch:ConstrainedSketch, row:Int):String {
    for (constraint in sketch.constraints()) {
      final rows = switch constraint.kind {
        case "fixed", "coincident", "concentric", "angle", "symmetric", "midpoint", "collinear", "pointSymmetric",
          "translated", "rotated", "g2": 2;
        default: 1;
      };
      if (row < rows) return constraint.id;
      row -= rows;
    }
    return "an arc's own row";
  }
}
