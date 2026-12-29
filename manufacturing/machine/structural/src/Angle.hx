package materia.machine.structural;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.Dimension;
import materia.machine.component.PartRecordings;
import materia.machine.structural.FrameAssembly.SectionBounds;

/** L-section angle iron, extruded along local +Z from z=0 to z=`length`. The outer corner sits
 * at the local origin, with legs running along +X (`legA`) and +Y (`legB`).
 */
class Angle implements FrameAssembly.RecordedProfile {
  public final designation:String;
  public final description:String;

  public function new(public final legA:Float, public final legB:Float, public final thickness:Float) {
    if (!(legA > 0) || !(legB > 0) || !(thickness > 0)) throw "Angle needs positive legs and thickness";
    if (!(thickness < legA) || !(thickness < legB)) throw "Angle thickness must be less than either leg";
    final size = '${Dimension.format(legA)}x${Dimension.format(legB)}x${Dimension.format(thickness)}';
    designation = 'ANGLE-$size';
    description = 'Angle $size';
  }

  public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      length:Float):materia.cad.parametric.Feature {
    if (!(length > 0)) throw "Angle needs a positive length";
    return b.label(b.extrude(b.polygon(section()), length), "Angle");
  }

  public function geometry(length:Float):Part return PartRecordings.evaluate(b -> record(b, length));

  /** The section, in its plane's x/y. */
  function section():Array<Vector> {
    return [
      Vector(0, 0),
      Vector(legA, 0),
      Vector(legA, thickness),
      Vector(thickness, thickness),
      Vector(thickness, legB),
      Vector(0, legB),
    ];
  }

  /** An open section of two plates: the sum of b t³ / 3. */
  public function torsionConstant():Float return (legA + legB - thickness) * thickness * thickness * thickness / 3;

  public function profileDesignation():String return designation;
  public function profileDescription():String return description;
  public function sectionBounds():SectionBounds return {minX: 0, maxX: legA, minY: 0, maxY: legB};
}
