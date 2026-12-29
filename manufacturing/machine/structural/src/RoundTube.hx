package materia.machine.structural;

import materia.cad.modeling.Part;
import materia.machine.component.Dimension;
import materia.machine.component.PartRecordings;
import materia.machine.structural.FrameAssembly.SectionBounds;

/** Round hollow structural tube, extruded along local +Z from z=0 to z=`length`. */
class RoundTube implements FrameAssembly.RecordedProfile {
  public final designation:String;
  public final description:String;

  public function new(public final outerDiameter:Float, public final wall:Float) {
    if (!(outerDiameter > 0) || !(wall > 0)) throw "Round tube needs a positive outer diameter and wall";
    if (!(2 * wall < outerDiameter)) throw "Round tube wall is too thick for its diameter";
    final od = Dimension.format(outerDiameter);
    final wallText = Dimension.format(wall);
    designation = 'ROUND-${od}x$wallText';
    description = 'Round tube $od OD x $wallText wall';
  }

  public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      length:Float):materia.cad.parametric.Feature {
    if (!(length > 0)) throw "Round tube needs a positive length";
    final outer = b.label(b.cylinderZ(outerDiameter / 2, 0, length), "Tube");
    return b.label(b.cutAll(outer, [b.cylinderZ(outerDiameter / 2 - wall, -0.1,
      length + 0.1)], ["Bore"]), "Hollow tube");
  }

  public function geometry(length:Float):Part return PartRecordings.evaluate(b -> record(b, length));

  /** A round tube's polar moment. */
  public function torsionConstant():Float {
    final inner = outerDiameter - 2 * wall;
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
