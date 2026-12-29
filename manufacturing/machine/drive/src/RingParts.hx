package materia.machine.motion;

import materia.cad.parametric.Feature;
import materia.cad.parametric.HolePattern;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.MountingHoles;

/**
 * Drawings of annular purchased parts inside their envelope, the ring from `bore` to `outside` diameter and z from 0 to
 * `height` (`ComponentEnvelopes.recordAnnular`): bearings, ring encoders and frameless motors. Each is turned from its section, so
 * chamfers, steps and recesses cost nothing; the bore and the outside, the faces a seat fits, are named `bore` and `outside`.
 */
class RingParts {
  /** The envelope: the plain annulus (a disc without a bore). */
  public static function annulus(b:DocumentBuilder, outside:Float, bore:Float, height:Float):Feature {
    if (bore <= 0) return b.label(b.cylinderZ(outside / 2, 0, height), "Envelope");
    return b.label(Outline(bore / 2, 0).line(outside / 2, 0).to("outside", outside / 2, height).line(bore / 2,
      height).close("bore").turned(b),
      "Envelope");
  }

  /**
   * A bearing: chamfered outer and inner rings, each a third of the radial section, with a shield recessed into both faces
   * between them, all one section. `holes` > 0 drills that many axial mounting holes through each ring, on circles through
   * the rings' middles, as crossed-roller units are fixed.
   */
  public static function bearing(b:DocumentBuilder, outside:Float, bore:Float, height:Float, holes:Int = 0):Feature {
    final outer = outside / 2;
    final inner = bore / 2;
    final wall = (outer - inner) / 3;
    final c = Math.min(height, wall) * 0.1;
    final recess = Math.min(0.4, height * 0.05);
    final a = inner + wall;
    final z = outer - wall;
    final section = b.label(Outline(inner + c, 0).line(a, 0).line(a, recess).line(z, recess).line(z,
      0).line(outer - c, 0).line(outer, c)
      .to("outside", outer, height - c).line(outer - c, height).line(z, height).line(z, height - recess).line(a,
      height - recess).line(a, height)
      .line(inner + c, height).line(inner, height - c).to("bore", inner, c).close().turned(b), "Rings and shield");
    if (holes <= 0) return section;
    final diameter = Math.min(wall * 0.45, 9);
    final start = Math.PI / holes;
    return b.label(b.holes(section,
      MountingHoles.clearance(HolePattern.polar(holes, 2 * (outer - wall / 2), start), diameter, height, "outer-bolt")
      .concat(MountingHoles.clearance(HolePattern.polar(holes, 2 * (inner + wall / 2), start), diameter, height,
      "inner-bolt"))), "Mounting holes");
  }

  /**
   * A ring encoder: a mounting hub on the bore, the full height, carrying a graduated scale band on the outside diameter,
   * 60 % of the height, and `holes` mounting holes through the hub.
   */
  public static function encoder(b:DocumentBuilder, outside:Float, bore:Float, height:Float, holes:Int = 6):Feature {
    final outer = outside / 2;
    final inner = bore / 2;
    final hub = inner + (outer - inner) * 0.45;
    final band = height * 0.2;
    final body = b.label(Outline(inner, 0).line(hub, 0).line(hub, band).line(outer, band).to("scale", outer,
      height - band).line(hub, height - band)
      .line(hub, height).line(inner, height).close("bore").turned(b), "Hub and scale band");
    final circle = (inner + hub) / 2;
    final diameter = Math.min(3.4, (hub - inner) * 0.5);
    return b.label(b.holes(body, MountingHoles.clearance(HolePattern.polar(holes, 2 * circle), diameter, height)),
      "Mounting holes");
  }

  /**
   * A frameless motor: the stator, its outer 40 % of the section with recessed end turns on both faces, and the rotor, the
   * inner 40 % with a stepped hub, across a 0.5 mm air gap held by the shipping sleeve frameless kits arrive with, at the
   * lower face, so the part is one solid.
   */
  public static function framelessMotor(b:DocumentBuilder, outside:Float, bore:Float, height:Float):Feature {
    final outer = outside / 2;
    final inner = bore / 2;
    final section = outer - inner;
    final stator = outer - section * 0.4;
    final rotor = inner + section * 0.4;
    final gap = Math.min(0.5, (stator - rotor) / 2);
    final c = Math.min(height, section) * 0.04;
    final turns = height * 0.12;
    final step = height * 0.08;
    final hub = inner + (rotor - inner) * 0.5;
    // The stator iron runs to its inner face; the end turns stand off it, recessed from both faces.
    final statorIron = Outline(stator, 0).line(outer - c, 0).line(outer, c).to("outside", outer,
      height - c).line(outer - c, height)
      .line(stator, height).close().turned(b);
    final teeth = Outline(rotor + gap, turns).line(stator, turns).line(stator, height - turns).line(rotor + gap,
      height - turns).close().turned(b);
    final rotorBody = Outline(inner, 0).line(hub, 0).line(hub, step).line(rotor, step).line(rotor,
      height - step).line(inner, height - step)
      .close("bore").turned(b);
    final sleeve = Outline(rotor - 0.01, step).line(rotor + gap + 0.01, step).line(rotor + gap + 0.01,
      turns).line(rotor - 0.01, turns).close()
      .turned(b);
    return b.label(b.unionAll([
      b.label(statorIron, "Stator"),
      b.label(teeth, "End turns"),
      b.label(rotorBody, "Rotor"),
      b.label(sleeve, "Shipping sleeve")
    ]), "Frameless motor");
  }
}
