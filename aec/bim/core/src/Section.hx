package materia.bim.core;

enum SectionKind {
  Floor;
  WallBody;
  Post;
  Girder;
  Flight;
  Cover;
  Door;
  Window;
}

/** A projected face in horizontal distance and absolute elevation, in millimetres. */
struct SectionFace {
  public final id:String;
  public final kind:SectionKind;
  public final left:Float;
  public final right:Float;
  public final bottom:Float;
  public final top:Float;
  public final outline:Null<Array<Roof.ProfilePoint>>;
  public final layer:Null<Layer> = null;
  public final layerIndex:Int = 0;

  public function contains(u:Float, z:Float):Bool {
    if (u < left || u >= right || z < bottom || z >= top) return false;
    final path = outline;
    if (path == null) return true;
    var inside = false;
    var a = path[path.length - 1];
    for (b in path) {
      if ((a.z > z) != (b.z > z) && u < a.u + (z - a.z) * (b.u - a.u) / (b.z - a.z))
        inside = !inside;
      a = b;
    }
    return inside;
  }
}

/** The lower edge owns coincident cuts. */
class Section extends Orthographic {
  public function new(building:Building, alongX:Bool, offset:Float)
    super(building, Cut(alongX, offset));
}
