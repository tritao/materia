package machinekit.fluid;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.HoleSpec;
import cadkit.parametric.HoleSpec.HoleKind;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import materia.assembly.AssemblyFrames;

/**
 * Shared CAD geometry helpers for fluid parts (manifolds, piston rods, chamfered blocks, and front ports).
 */
class FluidBodies {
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

  /** A piston rod from z = -`length` to 0: chamfered ends, a wrench neck and a threaded-end shoulder at its tip. */
  public static function rod(b:DocumentBuilder, diameter:Float, length:Float):Feature {
    var r = diameter / 2, c = r * 0.15, flats = Math.min(length * 0.08, diameter), tip = -length;
    return b.label(new Outline(0, tip).line(r * 0.7 - c, tip).line(r * 0.7, tip + c).line(r * 0.7, tip + flats).line(r,
      tip + flats + c)
      .line(r, -c).line(r - c, 0).line(0, 0).close().turned(b), "Rod");
  }

  /** The front face (y = -depth / 2), drilled along +Y: the face's x is the part's, its y runs down (-Z). */
  public static function front(depth:Float):materia.assembly.AssemblyRecord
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
  public static function port(face:materia.assembly.AssemblyRecord.AssemblyFrame, x:Float, y:Float, diameter:Float,
      depth:Float, k:Int):HoleSpec
    return {frame: face, x: x, y: y, diameter: diameter, depth: depth, through: false, kind: Bore,
      name: 'port${k + 1}'};

  /** A box from x0 along +x of `dx`, `dy` across centred and `dz` up from `z0`, its top long edges chamfered by `c`. */
  public static function chamferedBox(b:DocumentBuilder, dx:Float, dy:Float, dz:Float, c:Float, x0:Float,
      z0:Float = 0):Feature {
    // Sketch x along +Y, sketch y up (+Z), extruded along +X.
    return new Outline(-dy / 2, z0).line(dy / 2, z0).line(dy / 2, z0 + dz - c).line(dy / 2 - c,
      z0 + dz).line(-dy / 2 + c, z0 + dz)
      .line(-dy / 2, z0 + dz - c).close().extruded(b, new Plane(new Vector(x0, 0, 0), Vector.Y(), Vector.X()), dx);
  }
}
