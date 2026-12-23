package bimkit.core;

import bimkit.core.RoofOpening.HostPlane;
import bimkit.core.RoofSurface.RoofVertex;
import bimkit.core.RoofTrim.RoofPrism;
import bimkit.core.RoofTrim.RoofWedge;

/** u measures across the dormer, v uphill from its front wall. */
class DormerJunction {
  final d:Dormer;
  final alongX:Bool;
  final sign:Int;
  final slope:Float;
  final shed:Float;
  final gable:Float;
  final half:Float;
  final front:Float;
  final base:Float;
  final centre:Float;

  final gauge:Float;
  final thickness:Int;

  public function new(d:Dormer, host:HostPlane, thickness:Int) {
    this.thickness = thickness;
    // Keep the cheek depth nonnegative right up to the valley and preserve
    // the authored clear height even for a host thinner than the cap.
    gauge = Math.min(d.cover.thickness, thickness);
    this.d = d;
    alongX = Math.abs(host.dy) > Math.abs(host.dx);
    final rate = alongX ? host.dy : host.dx;
    slope = Math.abs(rate);
    sign = rate > 0 ? 1 : -1;
    shed = d.form == "shed" ? d.pitch / 100 : 0.0;
    gable = d.form == "gable" ? d.pitch / 100 : 0.0;
    half = d.width / 2;
    front = (alongX ? d.y : d.x) - sign * d.depth / 2;
    base = host.z - slope * d.depth / 2;
    centre = alongX ? d.x : d.y;
  }

  // Solve the two roof planes at the given cross-slope station. A positive
  // drop finds the intersection of the cap underside with the host finish.
  function join(u:Float, drop:Float = 0):Float
    return (d.height + gauge + gable * (half - Math.abs(u)) - drop) / (slope - shed);

  function point(u:Float, v:Float, z:Float):RoofVertex {
    final a = centre + u, b = front + sign * v;
    return {x: alongX ? a : b, y: alongX ? b : a, z: z};
  }

  function orient(points:Array<RoofVertex>):Array<RoofVertex> {
    if (alongX != (sign > 0)) points.reverse();
    return points;
  }

  function footprint(w:Float, projection:Float, extra:Float):Array<RoofVertex> {
    final end = join(w) + extra;
    final ring = [point(-w, -projection, 0), point(w, -projection, 0), point(w, end, 0)];
    if (gable > 0) ring.push(point(0, join(0) + extra, 0));
    ring.push(point(-w, end, 0));
    return orient(ring);
  }

  public function eaves():Array<RoofVertex>
    return footprint(half + d.overhang, d.overhang, 0);

  public function opening(surface:RoofSurface):Result<RoofOpening, String> {
    if (slope <= shed + 1e-7) return Err("The host pitch must exceed the dormer shed pitch");
    final w = half + d.overhang;
    if (join(0) < d.depth / 2 || join(w, gauge + 90) <= d.walls.thickness)
      return Err("Increase dormer height or reduce depth or overhang to clear the host roof");
    final width = Math.max(100, d.overhang);
    final cut = new RoofOpening(d.id, d.x, d.y, alongX ? d.width : d.depth, alongX ? d.depth : d.width,
      footprint(half, 0, 0), footprint(half + width, width, 80 + gable * (width - d.overhang) / (slope - shed)));
    try cut.validate(surface);
    return Ok(cut);
  }

  public function build(parts:Array<RoofTrim>, shell:Array<RoofPrism>):Void {
    final t = d.walls.thickness;
    final layer = new Layer(d.cover.id, d.cover.material, gauge, definition: d.cover.definition,
      origin: d.cover.origin);
    final e = d.overhang;
    final w = half + e;
    final roof:Array<Array<RoofVertex>> = [], flashing:Array<Array<RoofVertex>> = [];
    final cheeks:Array<RoofWedge> = [], tails:Array<RoofWedge> = [];
    final fascia:Array<Array<RoofVertex>> = [], ends:Array<RoofWedge> = [];
    final upstands:Array<RoofPrism> = [];
    function host(u:Float, v:Float):Float return base + slope * v;
    function finish(u:Float, v:Float):Float return host(u, v) + thickness;
    function cap(u:Float, v:Float):Float
      return base + thickness + d.height + gauge + gable * (half - Math.abs(u)) + shed * v;
    function soffit(u:Float, v:Float):Float return cap(u, v) - gauge;
    function board(u:Float, v:Float):Float return soffit(u, v) - 60;
    function band(l:Float, r:Float, a:Float, b:Float, c:Float, h:Float, z:(Float, Float) -> Float):Array<RoofVertex>
      return orient([point(l, a, z(l, a)), point(r, b, z(r, b)), point(r, h, z(r, h)), point(l, c, z(l, c))]);
    function wedge(bottom:Array<RoofVertex>, top:Array<RoofVertex>):RoofWedge
      return new RoofWedge(new RoofPanels([bottom]), new RoofPanels([top]));

    for (side in [-1, 1]) {
      final l = side < 0 ? -half : half - t, r = l + t;
      cheeks.push(wedge(band(l, r, 0, 0, join(l), join(r), host), band(l, r, 0, 0, join(l), join(r), soffit)));
      final a = side < 0 ? -half : 0.0, b = a + half;
      roof.push(band(a, b, -e, -e, join(a), join(b), soffit));
      if (e > 0) {
        // Outboard of the wall the parent roof stays intact. Taper only
        // the last strip of the eave where it bears on the host finish.
        final x = side < 0 ? -w : half, y = x + e;
        final u = join(x, gauge), v = join(y, gauge);
        roof.push(band(x, y, -e, -e, u, v, soffit));
        tails.push(wedge(band(x, y, u, v, join(x), join(y), finish), band(x, y, u, v, join(x), join(y), cap)));
        final fl = side < 0 ? -w : w - 18, fr = fl + 18;
        final stopL = join(fl, gauge + 60), stopR = join(fr, gauge + 60);
        fascia.push(band(fl, fr, 18 - e, 18 - e, stopL, stopR, board));
        ends.push(wedge(band(fl, fr, stopL, stopR, join(fl, gauge), join(fr, gauge), finish),
          band(fl, fr, stopL, stopR, join(fl, gauge), join(fr, gauge), soffit)));
        final fa = side < 0 ? -w : 0.0;
        fascia.push(band(fa, fa + w, -e, -e, 18 - e, 18 - e, board));
      }
      final x = side < 0 ? -w : 0.0, y = x + w;
      final v = join(x), end = join(y);
      flashing.push(band(x, y, v - 80, end - 80, v, end, cap));
      flashing.push(band(x, y, v, end, v + 80, end + 80, finish));
      final strip = side < 0 ? -half - 100 : half;
      final stop = join(w, gauge + 90);
      flashing.push(band(strip, strip + 100, 0, 0, stop, stop, finish));
      final line = centre + side * half;
      final path = [{u: front, z: finish(0, 0) + 2}, {u: front + sign * stop, z: finish(0, stop) + 2}];
      upstands.push(new RoofPrism(alongX, Math.min(line, line + side * 2), Math.max(line, line + side * 2),
        Roof.band(path, 0, 75)));
    }
    flashing.push(band(-half - 100, half + 100, -100, -100, 0, 0, finish));
    final apron = finish(0, 0) + 2;
    upstands.push(new RoofPrism(!alongX, Math.min(front, front - sign * 2), Math.max(front, front - sign * 2),
      Roof.band([{u: centre - half, z: apron}, {u: centre + half, z: apron}], 0, 75)));
    if (e > 0) {
      parts.push(new RoofTrim(d.id + ":derived:fascia", d.label + " fascia",
        new Layer(d.id + "-fascia", d.frame.material, 18, definition: d.frame.definition, origin: d.frame.origin),
        new RoofPanels(fascia), 60, [], wedges: ends));
    }
    parts.push(new RoofTrim(d.id, d.label + " walls", d.walls, new RoofPanels([]), 0, shell, wedges: cheeks));
    parts.push(new RoofTrim(d.id + ":derived:roof", d.label + " roof", layer, new RoofPanels(roof), gauge, [],
      wedges: tails));
    parts.push(new RoofTrim(d.id + ":derived:flashing", d.label + " flashing",
      new Layer(d.id + "-flashing", "Flashing", 2), new RoofPanels(flashing), 2, upstands));
  }
}
