package machinekit.structural;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.Dimension;
import machinekit.structural.FrameAssembly.SectionBounds;

/** Solid rectangular bar, extruded along local +Z from z=0 to z=`length`, cross-section centred
 * on the axis.
 */
class FlatBar implements FrameAssembly.RecordedProfile {
  public final designation:String;
  public final description:String;
  public final width:Float;
  public final thickness:Float;

  public function new(width:Float, thickness:Float) {
    if (!(width > 0) || !(thickness > 0)) throw "Flat bar needs a positive width and thickness";
    this.width = width;
    this.thickness = thickness;
    var size = '${Dimension.format(width)}x${Dimension.format(thickness)}';
    designation = 'FLAT-$size';
    description = 'Flat bar $size';
  }

  public function record(b:cadkit.parametric.recording.DocumentBuilder, length:Float):cadkit.parametric.Feature {
    if (!(length > 0)) throw "Flat bar needs a positive length";
    return b.label(b.extrude(b.polygon(section()), length), "Flat bar");
  }

  public function geometry(length:Float):Part {
    if (!(length > 0)) throw "Flat bar needs a positive length";
    return Part.prism(section(), 0, length);
  }

  /** The section, in its plane's x/y. */
  function section():Array<Vector> {
    return [
      new Vector(-width / 2, -thickness / 2),
      new Vector(width / 2, -thickness / 2),
      new Vector(width / 2, thickness / 2),
      new Vector(-width / 2, thickness / 2),
    ];
  }

  /** A solid rectangle (Saint-Venant's series to its usual two terms). */
  public function torsionConstant():Float {
    var a = Math.max(width, thickness), b = Math.min(width, thickness);
    return a * b * b * b * (1.0 / 3 - 0.21 * b / a * (1 - b * b * b * b / (12 * a * a * a * a)));
  }

  public function profileDesignation():String return designation;
  public function profileDescription():String return description;
  public function sectionBounds():SectionBounds return {
    minX: -width / 2,
    maxX: width / 2,
    minY: -thickness / 2,
    maxY: thickness / 2
  };
}
