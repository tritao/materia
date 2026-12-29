package materia.bim.core;

import materia.bim.core.RoofSurface.RoofVertex;

/** Centre and outside frame dimensions in plan, in world millimetres. */
struct Skylight {
  public final id:String;
  public final label:String;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;
  public final frame:Layer;
  public final glass:Layer;

  public function opening():RoofOpening return RoofOpening(id, x, y, width, depth);
  public function contains(u:Float, v:Float):Bool return opening().contains(u, v);

  public function build(host:RoofOpening.HostPlane, thickness:Int, parts:Array<RoofTrim>):Result<Void, String> {
    final t = frame.thickness;
    if (t <= 0 || width <= 2 * t || depth <= 2 * t || glass.thickness <= 0 || glass.thickness > 40)
      return Err('Invalid skylight dimensions #$id');
    final cut = opening();
    function panel(l:Float, b:Float, h:Float, n:Float, z:Float):Array<RoofVertex> {
      function point(u:Float, v:Float):RoofVertex
        return {x: u, y: v, z: host.z + (u - x) * host.dx + (v - y) * host.dy + z};
      return [point(l, b), point(h, b), point(h, n), point(l, n)];
    }
    final l = cut.left();
    final h = cut.right();
    final b = cut.south();
    final n = cut.north();
    final rails = [
      panel(l, b, l + t, n, 0),
      panel(h - t, b, h, n, 0),
      panel(l + t, b, h - t, b + t, 0),
      panel(l + t, n - t, h - t, n, 0)
    ];
    parts.push(RoofTrim(id, label + " frame", frame, RoofPanels(rails), thickness + 60.0, []));
    final pane = panel(l + t, b + t, h - t, n - t, thickness + 50.0 - glass.thickness);
    parts.push(RoofTrim(id + ":derived:glass", label + " glazing", glass, RoofPanels([pane]), glass.thickness,
      []));
    return Ok();
  }
}
