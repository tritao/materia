package materia.bim.core;

/** Plan position and cross-section dimensions for a `Column`, in mm. */
typedef ColumnSection = {
  x:Int,
  y:Int,
  width:Int,
  depth:Int
}

/** A single rectangular member from the base datum to the clear ceiling of the last storey. */
class Column {
  public final base:String;
  public final top:String;
  public final bottom:Int;
  public final height:Int;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;
  public final pad:Null<PadFooting.PadSpec>;

  public function new(public final id:String, public final label:String, base:Storey, top:Storey,
      section:ColumnSection, ?pad:PadFooting.PadSpec) {
    this.x = section.x;
    this.y = section.y;
    this.width = section.width;
    this.depth = section.depth;
    this.pad = pad;
    this.base = base.id;
    this.top = top.id;
    bottom = base.elevation;
    height = top.elevation + top.clearHeight - bottom;
  }

  public function left():Float return x - width / 2;
  public function south():Float return y - depth / 2;
  public function volume():Float return 1.0 * width * depth * height;
  public function crosses(level:Storey):Bool
    return level.elevation >= bottom && level.elevation < bottom * 1.0 + height;

  internal function validate(levels:Array<Storey>):Result<Void, String> {
    final first = levels.find(l -> l.id == base);
    final last = levels.find(l -> l.id == top);
    if (first == null || last == null || last.elevation < first.elevation || bottom != first.elevation
      || height <= 0 || bottom * 1.0 + height != last.elevation * 1.0 + last.clearHeight) {
      return Err('Invalid storey span for column #$id');
    }
    if (width <= 0 || depth <= 0 || left() < -2147483648.0 || south() < -2147483648.0
      || left() + width > 2147483647.0 || south() + depth > 2147483647.0) {
      return Err('Invalid section for column #$id');
    }
    return Ok();
  }
}
