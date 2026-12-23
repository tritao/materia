package machinekit.structural;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.Dimension;
import machinekit.component.Solids;
import machinekit.structural.FrameAssembly.SectionBounds;

/** Rectangular (or, with `width == height`, square) hollow structural tube, extruded along
 * local +Z from z=0 to z=`length`, cross-section centred on the axis.
 */
class RectTube implements FrameAssembly.RecordedProfile {
  public final designation:String;
  public final description:String;
  public final width:Float;
  public final height:Float;
  public final wall:Float;

  public function new(width:Float, height:Float, wall:Float) {
    if (!(width > 0) || !(height > 0) || !(wall > 0)) throw "Rect tube needs a positive width, height, and wall";
    if (!(2 * wall < Math.min(width, height))) throw "Rect tube wall is too thick for its section";
    this.width = width;
    this.height = height;
    this.wall = wall;
    var size = '${Dimension.format(width)}x${Dimension.format(height)}x${Dimension.format(wall)}';
    designation = 'RECT-$size';
    description = 'Rectangular tube $size';
  }

  public function record(b:cadkit.parametric.recording.DocumentBuilder, length:Float):cadkit.parametric.Feature {
    if (!(length > 0)) throw "Rect tube needs a positive length";
    var outer = b.label(b.boxBetween(-width / 2, width / 2, -height / 2, height / 2, 0, length), "Tube");
    var w = width / 2 - wall, h = height / 2 - wall;
    return b.label(b.cutAll(outer, [b.boxBetween(-w, w, -h, h, -0.1, length + 0.1)], ["Bore"]), "Hollow tube");
  }

  public function geometry(length:Float):Part {
    if (!(length > 0)) throw "Rect tube needs a positive length";
    var outer = Solids.named(Part.prism(rectangle(width, height), 0, length), "outer");
    var inner = Solids.named(Part.prism(rectangle(width - 2 * wall, height - 2 * wall), -0.1, length + 0.1), "bore");
    return Solids.cut(outer, [inner]);
  }

  /** A closed thin-walled tube (Bredt): 4 Am² t / pm over the wall's mid-line. */
  public function torsionConstant():Float {
    var w = width - wall, h = height - wall;
    return 4 * (w * h) * (w * h) * wall / (2 * (w + h));
  }

  public function profileDesignation():String return designation;
  public function profileDescription():String return description;
  public function sectionBounds():SectionBounds return {
    minX: -width / 2,
    maxX: width / 2,
    minY: -height / 2,
    maxY: height / 2
  };

  static function rectangle(width:Float, height:Float):Array<Vector> return [
    new Vector(-width / 2, -height / 2),
    new Vector(width / 2, -height / 2),
    new Vector(width / 2, height / 2),
    new Vector(-width / 2, height / 2)
  ];
}
