package materia.framing;

import materia.bim.core.Orthographic;
import materia.bim.core.Section.SectionFace;
import std.text.StringBuilder;

/** Local transverse cut at a real anchor, viewed with the room on the right. */
class RaftDetail {
  public static function svg(frame:ResolvedFraming, wallId:String):String {
    final raft = frame.building.raft ?? throw Exception("Choose a building with a raft");
    final pins = frame.anchors.filter(a -> a.run.wall.id == wallId && a.supportId == raft.id);
    if (pins.length == 0) throw Exception("Choose a raft-anchored wall");
    final wall = pins[0].run.wall;
    final track = SteelFraming.track(wall);
    final scale = Math.min(0.78, Math.min(395 / (raft.top - raft.bottom), 236 / Math.max(1, raft.spec.projection)));
    // Prefer a solid wall. A high window is also valid if its entire cut is above the clipped view.
    final viewTop = raft.top + (450 - 130) / scale;
    function station(a:BaseAnchor):Float return wall.vertical ? a.y - wall.y : a.x - wall.x;
    final candidates = pins.filter(a -> station(a) >= raft.spec.edgeWidth
      && station(a) <= wall.length - raft.spec.edgeWidth);
    function clear(a:BaseAnchor, allowWindow:Bool):Bool {
      final along = station(a);
      return !wall.openings.exists(o -> along >= o.along && along <= o.along + o.width
        && !(allowWindow && o.kind == "window" && a.run.storey.elevation + o.cutBase() > viewTop));
    }
    final pin = candidates.find(a -> clear(a, false)) ?? candidates.find(a -> clear(a, true))
      ?? throw Exception("No clear anchor away from corners and low openings");
    if (wall.neighbor != "" || wall.independent() || track.lipped())
      throw Exception("Choose an exterior wall with a U track");
    final cut = Orthographic(frame.building, Cut(wall.vertical, wall.vertical ? pin.y : pin.x));
    final origin = wall.vertical ? wall.x : wall.y;
    final sign = wall.exteriorPositive == wall.vertical ? 1 : -1;
    final base = raft.top;
    final floors = cut.faces.filter(f -> f.id.startsWith(wall.owner + ":derived:finish-"));
    if (floors.length == 0) throw Exception("No room floor at the anchor");
    function x(u:Float):Float return 286 + (u - origin) * scale * sign;
    function y(z:Float):Float return 450 - (z - base) * scale;
    final svg = StringBuilder();
    svg.append('<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="940" viewBox="0 0 1280 940" font-family="DejaVu Sans,sans-serif" fill="#163544">');
    function rect(l:Float, t:Float, w:Float, h:Float, color:String):Void
      svg.append('<rect x="$l" y="$t" width="$w" height="$h" fill="$color"/>');
    function label(l:Float, t:Float, value:String, size:Int = 18):Void {
      final s = value.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
      svg.append('<text x="$l" y="$t" font-size="$size">$s</text>');
    }
    rect(0, 0, 1280, 940, "white");
    label(38, 54, "Ground floor   /   Wall to raft", 32);
    final context = clear(pin, false) ? "" : "    ·    Below window";
    label(38, 91, 'Wall $wallId    ·    Anchor ${pin.id}    ·    Section in mm$context', 17);
    svg.append('<clipPath id="cut"><rect x="36" y="130" width="777" height="730"/></clipPath><g clip-path="url(#cut)">');
    rect(36, 130, 777, 730, "#f4f7f7");
    function draw(f:SectionFace, color:String):Void {
      final path = f.outline;
      final points = path == null ? [for (p in [
        [f.left, f.top],
        [f.right, f.top],
        [f.right, f.bottom],
        [f.left, f.bottom]
      ]) x(p[0]) + "," + y(p[1])]
        : [for (p in path) x(p.u) + "," + y(p.z)];
      svg.append('<polygon fill="$color" points="' + points.join(" ") + '" stroke="#314956" stroke-width="0.85"/>');
    }
    final colors = ["#098278", "#bbdada", "#c6bca9", "#a68461", "#c68b56"];
    for (f in cut.faces) {
      if (f.id == raft.id) draw(f, "#c6cfd3");
      if (f.id == wall.id) {
        draw(f, switch f.layer?.face {
          case "interior": "#f0ece1";
          case "exterior": f.layerIndex % 2 == 0 ? "#a5bbb9" : "#dfebe8";
          default: "#ffe6b6";
        });
      }
      if (f.id.startsWith(raft.spec.level + ":derived:plinth-")) {
        draw(f, switch f.layer?.material {
          case "XPS": "#c9dce8";
          default: "#5d6467";
        });
      }
      if (f.id.startsWith(wall.owner + ":derived:skirting-")) draw(f, "#c68b56");
      if (f.id.startsWith(wall.owner + ":derived:finish-")) draw(f, colors[f.layerIndex % colors.length]);
    }
    final steel = "#163544";
    final w = track.web * scale;
    final t = track.thickness * scale;
    rect(286 - w / 2, 450 - t, w, t, steel);
    for (u in [286 - w / 2, 286 + w / 2 - t]) rect(u, 450 - track.flange * scale, t, track.flange * scale, steel);
    final axis = x(wall.vertical ? pin.x : pin.y);
    rect(axis - BaseAnchor.bit * scale / 2, 450, BaseAnchor.bit * scale, BaseAnchor.drillDepth * scale, "white");
    rect(axis - pin.diameter() * scale / 2, 450 - t, pin.diameter() * scale, (pin.lower + pin.upper) * scale, steel);
    svg.append('</g>');
    final edge = frame.building.raftEdge;
    if (raft.spec.exposure > 0) {
      var reach = raft.spec.projection * 1.0;
      final counted:Map<String, Bool> = [];
      for (p in edge) {
        for (c in p.layers()) {
          if (!counted.exists(c.layer.id)) {
            counted.set(c.layer.id, true);
            reach += p.depth;
          }
        }
      }
      final level = 450 + raft.spec.exposure * scale;
      final end = 286 - reach * scale;
      svg.append('<path d="M36 $level H$end" stroke="#6b4f2c" stroke-width="3"/>');
      label(46, level - 10, 'Ground   −${raft.spec.exposure}', 15);
    }
    final finish = frame.building.floorFinishes.get(wall.owner) ?? throw Exception("Missing floor");
    label(57, 171, "OUTSIDE", 15);
    label(606, 171, "ROOM", 15);
    label(530, 430 - finish[0].height * scale, "Finished floor");
    label(530, 482, "Raft top   ±0");
    label(249, 183, "LGS core", 15);
    final skirt = cut.faces.find(f -> f.id.startsWith(wall.owner + ":derived:skirting-")
      && Math.min(x(f.left), x(f.right)) < 500);
    if (skirt != null) {
      final l = Math.max(x(skirt.left), x(skirt.right));
      final h = y(skirt.top);
      svg.append('<path d="M$l $h l34 -34 h22" stroke="#163544" fill="none"/>');
      label(l + 64, h - 29, 'Skirting   ${skirt.top-skirt.bottom} mm', 15);
    }
    svg.append('<path d="M$axis ${450+pin.lower*scale} l48 48 h30" stroke="#163544" fill="none"/>');
    label(axis + 85, 503 + pin.lower * scale, "Anchor", 15);
    label(846, 164, "Floor layers   /   bottom up", 23);
    var row = 207;
    final seen:Map<String, Bool> = [];
    for (f in floors) {
      final layer = f.layer ?? throw Exception("Missing layer");
      if (seen.exists(layer.id)) continue;
      seen.set(layer.id, true);
      rect(848, row - 15, 18, 18, colors[f.layerIndex % colors.length]);
      label(881, row, layer.material);
      label(1188, row, '${layer.thickness}');
      row += 39;
    }
    if (row > 490) throw Exception("Too many courses for the detail sheet");
    label(846, row + 8, 'Finished level   +${finish[0].height} mm', 21);
    label(846, row + 85, "Base connection", 23);
    label(846, row + 127, '${track.profile}    ·    ${track.web} × ${track.flange} × ${track.thickness}');
    label(846, row + 163, 'Anchor Ø${pin.diameter()}    ·    ${pin.lower} embedment');
    label(846, row + 199, 'Bore Ø${BaseAnchor.bit}    ·    ${BaseAnchor.drillDepth} deep');
    label(846, row + 269, "Raft profile", 23);
    label(846, row + 309, 'Slab ${raft.spec.thickness}    ·    Projection ${raft.spec.projection}');
    label(846, row + 345, 'Edge width ${raft.spec.edgeWidth}    ·    Drop ${raft.spec.edgeDrop}');
    if (edge.length > 0) {
      final names:Array<String> = [];
      for (p in edge) {
        final name = '${p.layers()[0].layer.material} ${p.depth}';
        if (!names.contains(name)) names.push(name);
      }
      label(846, row + 415, "Raft edge   /   outwards", 23);
      label(846, row + 451, names.join("    ·    "), 15);
    }
    label(38, 905,
      "Review only    /    Anchor shown schematically. "
      + (edge.length == 0 ? "Confirm perimeter insulation, damp proofing and fixings."
      : "Confirm laps under the track, products and anchor edge distance."), 17);
    svg.append('</svg>');
    return svg.toString();
  }
}
