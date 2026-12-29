package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.fluid.FluidBodies;

/** Envelope, spool, coil and port dimensions for `PneumaticBodies.valve`. */
typedef PneumaticValveBodySpec = {
  width:Float,
  depth:Float,
  height:Float,
  spool:Float,
  coils:Int,
  ports:Array<Float>,
  portDiameter:Float
}

/**
 * Drawings of purchased pneumatic parts inside their envelope, frame x across (centred), y through (centred, front
 * at -y), z up from the mounting face at 0: valves with solenoid coils, manifolds, vacuum generators and sensors,
 * the FRL unit, suction cups and cylinder rods. Ports are drilled into faces rather than standing proud, so the
 * envelope stays the clearance shape; fittings are their own parts.
 */
class PneumaticBodies {
  /**
   * A spool valve: a chamfered body over the spool length `spec.spool`, solenoid coil blocks beyond it at one end, or
   * both when `spec.coils` is 2, and ports of `spec.portDiameter` drilled into the top at `spec.ports` (x). A push-in
   * port's bore is the tube's outside diameter, so a tube started at the port's mouth sits on its rim.
   */
  public static function valve(b:DocumentBuilder, spec:PneumaticValveBodySpec):Feature {
    final width = spec.width;
    final depth = spec.depth;
    final height = spec.height;
    final spool = spec.spool;
    final coils = spec.coils;
    final ports = spec.ports;
    final portDiameter = spec.portDiameter;
    final c = Math.min(depth, height) * 0.08;
    final coil = (width - spool) / coils;
    final pieces = [b.label(FluidBodies.chamferedBox(b, spool, depth, height, c, -spool / 2), "Spool body")];
    for (end in (coils == 2 ? [-1.0, 1.0] : [1.0])) {
      final x0 = end > 0 ? spool / 2 - 0.01 : -width / 2;
      final x1 = end > 0 ? width / 2 : -spool / 2 + 0.01;
      pieces.push(b.label(FluidBodies.chamferedBox(b, x1 - x0, depth * 0.9, height * 0.95, c, x0), "Coil"));
      // The manual-override button on the coil's top.
      pieces.push(b.cylinderAlong(Vector((x0 + x1) / 2, 0, 0), Vector.Z(), Math.min(coil, depth) * 0.15,
        height * 0.95 - 0.01, height));
    }
    final body = b.unionAll(pieces);
    if (ports.length == 0) return body;
    final top = AssemblyFrames.fromRotationMatrix(0, 0, height, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    return b.label(b.holes(body, [for (k => x in ports) FluidBodies.port(top, x, 0, portDiameter, height * 0.4, k)]),
      "Ports");
  }

  /** A manifold bar along z with `outlets` ports drilled into its front and the inlet into its base. */
  public static function manifold(b:DocumentBuilder, width:Float, depth:Float, height:Float, outlets:Int):Feature
    return FluidBodies.manifold(b, width, depth, height, outlets);

  /** A vacuum generator: a venturi body, a silencer on top, and its air and vacuum ports in the front. */
  public static function vacuumGenerator(b:DocumentBuilder, width:Float, depth:Float, height:Float):Feature {
    final body = height * 0.62;
    final r = Math.min(width, depth) * 0.42;
    final port = Math.min(width, body) * 0.14;
    final shape = b.unionAll([
      b.label(FluidBodies.chamferedBox(b, width, depth, body, Math.min(width, depth) * 0.08, -width / 2),
        "Venturi body"),
      b.label(b.cylinderZ(r, body - 0.01, height), "Silencer")
    ]);
    return b.label(b.holes(shape,
      [for (k => z in [body * 0.3, body * 0.7]) FluidBodies.port(FluidBodies.front(depth), 0, -z, 2 * port, depth / 2,
      k)]),
      "Ports");
  }

  /** A pressure sensor or switch: a body with a display window on its front, on a port boss. */
  public static function sensor(b:DocumentBuilder, width:Float, depth:Float, height:Float):Feature {
    final boss = height * 0.22;
    final z = boss + (height - boss) * 0.55;
    final shape = b.unionAll([
      b.label(b.cylinderZ(Math.min(width, depth) * 0.25, 0, boss + 0.01), "Port boss"),
      b.label(FluidBodies.chamferedBox(b, width, depth, height - boss, Math.min(width, depth) * 0.08, -width / 2, boss),
        "Body")
    ]);
    return b.label(b.cutAll(shape,
      [b.boxBetween(-width * 0.325, width * 0.325, -depth / 2 - 0.1, -depth / 2 + 0.7, z, z + (height - boss) * 0.35)]),
      "Display");
  }

  /** A filter-regulator: a head block with a gauge on its front, the filter bowl below it and a drain. */
  public static function frl(b:DocumentBuilder, width:Float, depth:Float, height:Float):Feature {
    final head = height * 0.38;
    final bowl = Math.min(width, depth) * 0.42;
    final drain = height * 0.06;
    final base = height - head;
    final shape = b.unionAll([
      b.label(FluidBodies.chamferedBox(b, width, depth, head, Math.min(width, depth) * 0.06, -width / 2, base), "Head"),
      b.label(Outline(bowl * 0.35, drain).line(bowl, drain + bowl * 0.4).line(bowl, base + 0.01).line(0,
        base + 0.01).line(0, drain).close()
        .turned(b), "Bowl"),
      b.label(b.cylinderZ(bowl * 0.2, 0, drain + 0.01), "Drain")
    ]);
    final gauge = Math.min(width, head) * 0.3;
    return b.label(b.cutAll(shape,
      [b.cylinderAlong(Vector(0, 0, height - head / 2), Vector.Y(), gauge, -depth / 2 - 0.1, -depth / 2 + 1.2)]),
      "Gauge");
  }

  /** A bellows-free flat suction cup: a stem with its fitting at the base, flaring to the sealing lip at the top. */
  public static function suctionCup(b:DocumentBuilder, diameter:Float, height:Float):Feature {
    final r = diameter / 2;
    final stem = Math.max(r * 0.28, Math.min(r, 3.0));
    final neck = height * 0.45;
    final inside = neck + height * 0.12;
    return b.label(Outline(0, 0).line(stem, 0).line(stem, neck).line(r * 0.9, height * 0.85).line(r,
      height).line(r * 0.8, height)
      .line(stem * 0.6, inside).line(0, inside).close().turned(b), "Cup");
  }

  /** A piston rod from z = -`length` to 0: chamfered ends, a wrench neck and a threaded-end shoulder at its tip. */
  public static function rod(b:DocumentBuilder, diameter:Float, length:Float):Feature
    return FluidBodies.rod(b, diameter, length);
}
