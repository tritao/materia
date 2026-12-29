package materia.machine.motion;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.MountingHoles;
import materia.machine.motion.LinearRailProfile.LinearRailProfileSpec;
import materia.machine.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

/** Dimensions and named faces of a profile-rail or carriage-block envelope box. */
typedef ProfileEnvelopeSpec = {
  width:Float,
  bottom:Float,
  height:Float,
  z0:Float,
  z1:Float,
  bottomName:String,
  topName:String
}

/**
 * Nominal profile-rail and carriage-block drawings from catalogue data (`LinearRail.NOMINAL`, the nominal carriage).
 * Rail frame: section centred on x = 0, y from -railHeight to the rail top at 0, running along +Z. Block frame:
 * rail-facing side at y = 0, top at blockHeight - railHeight, centred on z = 0. Rail bores come from the rail table,
 * carriage threads from the socket-head cap screw catalogue. Holes are hole records in the face that mounts
 * (`HoleSpec`). The faces a machine mounts to are named: the rail's `base` and `top`, the block's `top`.
 */
class ProfileRailShapes {
  /** The section plane at `z`: sketch x and y are the frame's, extruded along +Z. */
  public static function sectionAt(z:Float):Plane return Plane(Vector(0, 0, z), Vector.X(), Vector.Z());

  /** A `width` x `height` box section from y = `bottom`, its bottom edge named `bottomName` and top edge `topName`, from z0 to z1. */
  public static function envelope(b:DocumentBuilder, spec:ProfileEnvelopeSpec):Feature {
    final section = Outline(-spec.width / 2, spec.bottom).to(spec.bottomName, spec.width / 2, spec.bottom)
      .line(spec.width / 2, spec.bottom + spec.height)
      .to(spec.topName, -spec.width / 2, spec.bottom + spec.height).close();
    return b.label(section.extruded(b, sectionAt(spec.z0), spec.z1 - spec.z0), "Envelope");
  }

  /**
   * The rail: its section with chamfered top edges and a ball-track groove along each side (two on four-row HG-type profiles,
   * one on MGN-type miniature ones), and counterbored mounting holes at `holes` (z).
   */
  public static function rail(b:DocumentBuilder, spec:LinearRailProfileSpec, length:Float, holes:Array<Float>):Feature {
    final w = spec.railWidth / 2;
    final h = spec.railHeight;
    final chamfer = Math.min(spec.railWidth, h) * 0.06;
    final section = Outline(-w, -h).to("base", w, -h).line(w, -chamfer).line(w - chamfer, 0).to("top", -w + chamfer,
      0)
      .line(-w, -chamfer).close().extruded(b, sectionAt(0), length);
    final groove = h * 0.11;
    final tracks = spec.rail.startsWith("MGN") ? [-h * 0.3] : [-h * 0.22, -h * 0.62];
    final body = b.label(b.cutAll(section,
      [for (side in [-w, w]) for (y in tracks) b.cylinderAlong(Vector(side, y, 0), Vector.Z(), groove,
      -0.1, length + 0.1)]), "Rail and ball tracks");
    return holes.length == 0 ? body : b.label(b.holes(body, railHoles(spec, holes)), "Mounting holes");
  }

  /**
   * The rail's mounting holes at `holes` (z), in the face it is bolted down by, its base (y = -railHeight): through the rail,
   * counterbored at the top for the screw heads.
   */
  public static function railHoles(spec:LinearRailProfileSpec, holes:Array<Float>):Array<HoleSpec> {
    // The face's x is the rail's, its y runs along -Z, its z up into the rail.
    final base = AssemblyFrames.fromRotationMatrix(0, -spec.railHeight, 0, [1, 0, 0, 0, 0, 1, 0, -1, 0]);
    final bore = spec.railBore;
    return [for (k => z in holes) {
      frame: base,
      x: 0,
      y: -z,
      diameter: bore.through,
      depth: spec.railHeight,
      through: true,
      kind: Clearance({}),
      name: 'mount${k + 1}',
      recess: {diameter: bore.counterbore, depth: bore.depth}
    }];
  }

  /**
   * The carriage block above the rail top: a steel body with chamfered top edges, plastic end caps and seals at both ends, and
   * four tapped mounting holes at the catalogue's spacings across and along the rail.
   */
  public static function block(b:DocumentBuilder, spec:LinearRailProfileSpec):Feature {
    final w = spec.blockWidth / 2;
    final top = spec.blockHeight - spec.railHeight;
    final l = spec.blockLength;
    final cap = l * 0.12;
    final seal = l * 0.03;
    final steel = l - 2 * (cap + seal);
    final c = Math.min(spec.blockWidth, top) * 0.08;
    final screw = SocketHeadCapScrew.catalog().get(spec.blockMountThread);
    final depth = spec.blockMountThreadDepth == null ? Math.min(top * 0.6, screw.diameter * 2) : Math.min(top * 0.8,
      spec.blockMountThreadDepth);
    final pieces = [b.label(Outline(-w, 0).line(w, 0).line(w, top - c).line(w - c, top).to("top", -w + c,
      top).line(-w, top - c).close()
      .extruded(b, sectionAt(-steel / 2), steel), "Steel body")];
    for (end in [-1.0, 1.0]) {
      final capW = w * 0.94;
      final capTop = top * 0.9;
      final sealW = capW * 0.97;
      final sealTop = capTop * 0.95;
      final capStart = end > 0 ? steel / 2 : -steel / 2 - cap;
      final sealStart = end > 0 ? steel / 2 + cap : -steel / 2 - cap - seal;
      pieces.push(b.boxBetween(-capW, capW, 0, capTop, capStart, capStart + cap));
      pieces.push(b.boxBetween(-sealW, sealW, 0, sealTop, sealStart, sealStart + seal));
    }
    final body = b.label(b.unionAll(pieces), "Body, end caps and seals");
    // Down from the top: the face's x is the block's, its y runs along the rail (+Z).
    final face = AssemblyFrames.fromRotationMatrix(0, top, 0, [1, 0, 0, 0, 0, -1, 0, 1, 0]);
    final points = [for (x in [-1.0, 1.0]) for (z in [-1.0, 1.0]) {
      x: x * spec.blockHoleSpacingAcross / 2,
      y: z * spec.blockHoleSpacingAlong / 2
    }];
    return b.label(b.holes(body,
      MountingHoles.placed(MountingHoles.tapped(points, spec.blockMountThread, depth, false, "mount"),
      face)), "Mounting holes");
  }
}
