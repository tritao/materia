package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import std.collections.ReadonlyArray;

/** Target bend metadata and fold-line geometry for `FlatBend`. */
typedef FlatBendSpec = {
  id:Int,
  angle:Float,
  innerRadius:Float,
  allowance:Float,
  nominalWidth:Float,
  ripped:Bool,
  guide:Segment,
  segments:Array<Segment>
}

/** Target bend data and the material-covered fold-line intervals in the exported frame. */
class FlatBend {
  public final id:Int;
  public final angle:Float;
  public final innerRadius:Float;
  public final allowance:Float;
  public final nominalWidth:Float;
  public final ripped:Bool;
  public final guide:Segment;
  final segments:Array<Segment>;

  public function new(spec:FlatBendSpec) {
    this.id = spec.id;
    this.angle = spec.angle;
    this.innerRadius = spec.innerRadius;
    this.allowance = spec.allowance;
    this.nominalWidth = spec.nominalWidth;
    this.ripped = spec.ripped;
    this.guide = spec.guide;
    this.segments = spec.segments.copy();
  }
  public function lines():ReadonlyArray<Segment> {
    return segments;
  }
  public function length():Float {
    var result = 0.0;
    for (segment in segments) result += segment.length();
    return result;
  }
  public function up():Bool {
    return angle > 0;
  }
}
