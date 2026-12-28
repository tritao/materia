package materia.assembly;

/** Rigid frame in the artifact's length unit; quaternion order is x, y, z, w. */
@:wire struct AssemblyFrame implements Hashable {
  @:id(1) public final x:Float;
  @:id(2) public final y:Float;
  @:id(3) public final z:Float;
  @:id(4) public final qx:Float;
  @:id(5) public final qy:Float;
  @:id(6) public final qz:Float;
  @:id(7) public final qw:Float;

  public function new(x:Float, y:Float, z:Float, qx:Float, qy:Float, qz:Float, qw:Float) {
    this.x = x;
    this.y = y;
    this.z = z;
    this.qx = qx;
    this.qy = qy;
    this.qz = qz;
    this.qw = qw;
  }
}

@:wire typedef AssemblyConnector = {
  @:id(1) var name:String;
  @:id(2) var frame:AssemblyFrame;
  /**
    Set when the frame is derived from the component's geometry by the application that owns it (CadKit's
    geometric connectors: a face or edge to find again). Opaque here: `frame` is the last frame it resolved
    to, and stays valid for every consumer that does not re-derive it.
   */
  @:id(3) @:optional var reference:String;
}
