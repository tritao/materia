package machinekit.pneumatic;

import cadkit.parametric.HoleSpec.HoleKind;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.HoleSpec;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import materia.assembly.AssemblyFrames;

/**
 * Drawings of purchased pneumatic parts inside their envelope, frame x across (centred), y through (centred, front
 * at -y), z up from the mounting face at 0: valves with solenoid coils, manifolds, vacuum generators and sensors,
 * the FRL unit, suction cups and cylinder rods. Ports are drilled into faces rather than standing proud, so the
 * envelope stays the clearance shape; fittings are their own parts.
 */
class PneumaticBodies {
  /**
	 * A spool valve: a chamfered body over the spool length `spool`, solenoid coil blocks beyond it at one end, or
	 * both when `coils` is 2, and ports of `portDiameter` drilled into the top at `ports` (x). A push-in port's bore is the
	 * tube's outside diameter, so a tube started at the port's mouth sits on its rim.
	 */
  public static function valve(b:DocumentBuilder, width:Float, depth:Float, height:Float, spool:Float, coils:Int,
      ports:Array<Float>,
      portDiameter:Float):Feature {
    var c = Math.min(depth, height) * 0.08, coil = (width - spool) / coils;
    var pieces = [b.label(chamferedBox(b, spool, depth, height, c, -spool / 2), "Spool body")];
    for (end in (coils == 2 ? [-1.0, 1.0] : [1.0])) {
      var x0 = end > 0 ? spool / 2 - 0.01 : -width / 2, x1 = end > 0 ? width / 2 : -spool / 2 + 0.01;
      pieces.push(b.label(chamferedBox(b, x1 - x0, depth * 0.9, height * 0.95, c, x0), "Coil"));
      // The manual-override button on the coil's top.
      pieces.push(b.cylinderAlong(new Vector((x0 + x1) / 2, 0, 0), Vector.Z(), Math.min(coil, depth) * 0.15,
        height * 0.95 - 0.01, height));
    }
    var body = b.unionAll(pieces);
    if (ports.length == 0) return body;
    var top = AssemblyFrames.fromRotationMatrix(0, 0, height, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    return b.label(b.holes(body, [for (k => x in ports) port(top, x, 0, portDiameter, height * 0.4, k)]), "Ports");
  }

  /** A manifold bar along z with `outlets` ports drilled into its front and the inlet into its base. */
  public static function manifold(b:DocumentBuilder, width:Float, depth:Float, height:Float, outlets:Int):Feature {
    var bar = b.label(chamferedBox(b, width, depth, height, Math.min(width, depth) * 0.08, -width / 2), "Bar");
    var pitch = (height - 12) / outlets, r = Math.min(width, height / outlets) * 0.2;
    var holes = [for (i in 0...outlets) port(front(depth), 0, -(6 + pitch * (i + 0.5)), 2 * r, depth / 2, i)];
    holes.push({
      frame: AssemblyFrames.identity(),
      x: 0,
      y: 0,
      diameter: 2 * r,
      depth: 5,
      through: false,
      kind: Bore,
      name: "inlet"
    });
    return b.label(b.holes(bar, holes), "Outlets and inlet");
  }

  /** A vacuum generator: a venturi body, a silencer on top, and its air and vacuum ports in the front. */
  public static function vacuumGenerator(b:DocumentBuilder, width:Float, depth:Float, height:Float):Feature {
    var body = height * 0.62, r = Math.min(width, depth) * 0.42, port = Math.min(width, body) * 0.14;
    var shape = b.unionAll([
      b.label(chamferedBox(b, width, depth, body, Math.min(width, depth) * 0.08, -width / 2), "Venturi body"),
      b.label(b.cylinderZ(r, body - 0.01, height), "Silencer")
    ]);
    return b.label(b.holes(shape,
      [for (k => z in [body * 0.3, body * 0.7]) PneumaticBodies.port(front(depth), 0, -z, 2 * port, depth / 2, k)]),
      "Ports");
  }

  /** A pressure sensor or switch: a body with a display window on its front, on a port boss. */
  public static function sensor(b:DocumentBuilder, width:Float, depth:Float, height:Float):Feature {
    var boss = height * 0.22, z = boss + (height - boss) * 0.55;
    var shape = b.unionAll([
      b.label(b.cylinderZ(Math.min(width, depth) * 0.25, 0, boss + 0.01), "Port boss"),
      b.label(chamferedBox(b, width, depth, height - boss, Math.min(width, depth) * 0.08, -width / 2, boss), "Body")
    ]);
    return b.label(b.cutAll(shape,
      [b.boxBetween(-width * 0.325, width * 0.325, -depth / 2 - 0.1, -depth / 2 + 0.7, z, z + (height - boss) * 0.35)]),
      "Display");
  }

  /** A filter-regulator: a head block with a gauge on its front, the filter bowl below it and a drain. */
  public static function frl(b:DocumentBuilder, width:Float, depth:Float, height:Float):Feature {
    var head = height * 0.38, bowl = Math.min(width, depth) * 0.42, drain = height * 0.06, base = height - head;
    var shape = b.unionAll([
      b.label(chamferedBox(b, width, depth, head, Math.min(width, depth) * 0.06, -width / 2, base), "Head"),
      b.label(new Outline(bowl * 0.35, drain).line(bowl, drain + bowl * 0.4).line(bowl, base + 0.01).line(0,
        base + 0.01).line(0, drain).close()
        .turned(b), "Bowl"),
      b.label(b.cylinderZ(bowl * 0.2, 0, drain + 0.01), "Drain")
    ]);
    var gauge = Math.min(width, head) * 0.3;
    return b.label(b.cutAll(shape,
      [b.cylinderAlong(new Vector(0, 0, height - head / 2), Vector.Y(), gauge, -depth / 2 - 0.1, -depth / 2 + 1.2)]),
      "Gauge");
  }

  /** A bellows-free flat suction cup: a stem with its fitting at the base, flaring to the sealing lip at the top. */
  public static function suctionCup(b:DocumentBuilder, diameter:Float, height:Float):Feature {
    var r = diameter / 2,
      stem = Math.max(r * 0.28, Math.min(r, 3.0)),
      neck = height * 0.45,
      inside = neck + height * 0.12;
    return b.label(new Outline(0, 0).line(stem, 0).line(stem, neck).line(r * 0.9, height * 0.85).line(r,
      height).line(r * 0.8, height)
      .line(stem * 0.6, inside).line(0, inside).close().turned(b), "Cup");
  }

  /** A piston rod from z = -`length` to 0: chamfered ends, a wrench neck and a threaded-end shoulder at its tip. */
  public static function rod(b:DocumentBuilder, diameter:Float, length:Float):Feature {
    var r = diameter / 2, c = r * 0.15, flats = Math.min(length * 0.08, diameter), tip = -length;
    return b.label(new Outline(0, tip).line(r * 0.7 - c, tip).line(r * 0.7, tip + c).line(r * 0.7, tip + flats).line(r,
      tip + flats + c)
      .line(r, -c).line(r - c, 0).line(0, 0).close().turned(b), "Rod");
  }

  /** The front face (y = -depth / 2), drilled along +Y: the face's x is the part's, its y runs down (-Z). */
  static function front(depth:Float):materia.assembly.AssemblyRecord
    .AssemblyFrame return AssemblyFrames.fromRotationMatrix(0, -depth / 2, 0, [
      1,
      0,
      0,
      0,
      0,
      1,
      0,
      -1,
      0
    ]);

  /** Port `k` (named from 1), a blind bore of `diameter` and `depth` at (x, y) in `face`. */
  static function port(face:materia.assembly.AssemblyRecord.AssemblyFrame, x:Float, y:Float, diameter:Float,
      depth:Float, k:Int):HoleSpec
    return {frame: face, x: x, y: y, diameter: diameter, depth: depth, through: false, kind: Bore,
      name: 'port${k + 1}'};

  /** A box from x0 along +x of `dx`, `dy` across centred and `dz` up from `z0`, its top long edges chamfered by `c`. */
  static function chamferedBox(b:DocumentBuilder, dx:Float, dy:Float, dz:Float, c:Float, x0:Float,
      z0:Float = 0):Feature {
    // Sketch x along +Y, sketch y up (+Z), extruded along +X.
    return new Outline(-dy / 2, z0).line(dy / 2, z0).line(dy / 2, z0 + dz - c).line(dy / 2 - c,
      z0 + dz).line(-dy / 2 + c, z0 + dz)
      .line(-dy / 2, z0 + dz - c).close().extruded(b, new Plane(new Vector(x0, 0, 0), Vector.Y(), Vector.X()), dx);
  }
}
