package materia.machine.fluid;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.assembly.AssemblyFrames;

/**
 * Shared CAD geometry helpers for fluid parts (manifolds, piston rods, chamfered blocks, and front ports).
 */
class FluidBodies {
  /** A manifold bar along z with `outlets` ports drilled into its front and the inlet into its base. */
  public static function manifold(b:DocumentBuilder, width:Float, depth:Float, height:Float, outlets:Int):Feature {
    final bar = b.label(chamferedBox(b, width, depth, height, Math.min(width, depth) * 0.08, -width / 2), "Bar");
    final pitch = (height - 12) / outlets;
    final r = Math.min(width, height / outlets) * 0.2;
    final holes = [for (i in 0...outlets) port(front(depth), 0, -(6 + pitch * (i + 0.5)), 2 * r, depth / 2, i)];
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

  /** A piston rod from z = -`length` to 0: chamfered ends, a wrench neck and a threaded-end shoulder at its tip. */
  public static function rod(b:DocumentBuilder, diameter:Float, length:Float):Feature {
    final r = diameter / 2;
    final c = r * 0.15;
    final flats = Math.min(length * 0.08, diameter);
    final tip = -length;
    return b.label(Outline(0, tip).line(r * 0.7 - c, tip).line(r * 0.7, tip + c).line(r * 0.7, tip + flats).line(r,
      tip + flats + c)
      .line(r, -c).line(r - c, 0).line(0, 0).close().turned(b), "Rod");
  }

  /** The front face (y = -depth / 2), drilled along +Y: the face's x is the part's, its y runs down (-Z). */
  public static function front(depth:Float):materia.assembly.AssemblyRecord.AssemblyFrame return AssemblyFrames.fromRotationMatrix(0,
    -depth / 2, 0, [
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
  public static function port(face:materia.assembly.AssemblyRecord.AssemblyFrame, x:Float, y:Float, diameter:Float,
      depth:Float, k:Int):HoleSpec
    return {frame: face, x: x, y: y, diameter: diameter, depth: depth, through: false, kind: Bore,
      name: 'port${k + 1}'};

  /** A box from x0 along +x of `dx`, `dy` across centred and `dz` up from `z0`, its top long edges chamfered by `c`. */
  public static function chamferedBox(b:DocumentBuilder, dx:Float, dy:Float, dz:Float, c:Float, x0:Float,
      z0:Float = 0):Feature {
    // Sketch x along +Y, sketch y up (+Z), extruded along +X.
    return Outline(-dy / 2, z0).line(dy / 2, z0).line(dy / 2, z0 + dz - c).line(dy / 2 - c,
      z0 + dz).line(-dy / 2 + c, z0 + dz)
      .line(-dy / 2, z0 + dz - c).close().extruded(b, Plane(Vector(x0, 0, 0), Vector.Y(), Vector.X()), dx);
  }
}
