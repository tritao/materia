package machinekit.structural;

import cadkit.modeling.Part;
import machinekit.component.Dimension;
import machinekit.component.Solids;
import machinekit.structural.FrameAssembly.SectionBounds;

/** Round hollow structural tube, extruded along local +Z from z=0 to z=`length`. */
class RoundTube implements FrameAssembly.RecordedProfile {
  public final designation:String;
  public final description:String;
  public final outerDiameter:Float;
  public final wall:Float;

  public function new(outerDiameter:Float, wall:Float) {
    if (!(outerDiameter > 0) || !(wall > 0)) throw "Round tube needs a positive outer diameter and wall";
    if (!(2 * wall < outerDiameter)) throw "Round tube wall is too thick for its diameter";
    this.outerDiameter = outerDiameter;
    this.wall = wall;
    var od = Dimension.format(outerDiameter), wallText = Dimension.format(wall);
    designation = 'ROUND-${od}x$wallText';
    description = 'Round tube $od OD x $wallText wall';
  }

  public function record(b:cadkit.parametric.recording.DocumentBuilder, length:Float):cadkit.parametric.Feature {
    if (!(length > 0)) throw "Round tube needs a positive length";
    var outer = b.label(b.cylinderZ(outerDiameter / 2, 0, length), "Tube");
    return b.label(b.cutAll(outer, [b.cylinderZ(outerDiameter / 2 - wall, -0.1,
      length + 0.1)], ["Bore"]), "Hollow tube");
  }

  public function geometry(length:Float):Part {
    if (!(length > 0)) throw "Round tube needs a positive length";
    return Solids.cut(Part.cylinderSpan(outerDiameter / 2, 0, length),
      [Part.cylinderSpan(outerDiameter / 2 - wall, -0.1, length + 0.1)]);
  }

  /** A round tube's polar moment. */
  public function torsionConstant():Float {
    var inner = outerDiameter - 2 * wall;
    return Math.PI / 32 * (Math.pow(outerDiameter, 4) - Math.pow(inner, 4));
  }

  public function profileDesignation():String return designation;
  public function profileDescription():String return description;
  public function sectionBounds():SectionBounds return {
    minX: -outerDiameter / 2,
    maxX: outerDiameter / 2,
    minY: -outerDiameter / 2,
    maxY: outerDiameter / 2
  };
}
