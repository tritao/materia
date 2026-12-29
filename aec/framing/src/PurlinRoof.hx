package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.PurlinSpec;
import materia.bim.core.Roof;
import materia.bim.core.RoofSurface.RoofVertex;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.collections.ReadonlyArray;
import std.text.StringBuilder;

/** One straight member. Its section lies in the plane of across and up, and is swept from origin along the third axis. */
struct RoofSteelPart {
  public final id:String;
  public final label:String;
  public final role:String;
  public final section:RoofSection;
  public final origin:RoofVertex;
  public final across:RoofVertex;
  public final along:RoofVertex;
  public final length:Float;

  public function kg():Float return section.kgM * length / 1000;

  /** Globally unique physical piece ID across storeys and roofs. */
  public function pieceId(storey:String, host:String):String return PieceIdentity.roofSteel(storey, host, id);
}

/** A beam where its walls put it: its place along the ridge, then its two ends across it. */
private struct Beam {
  public final id:String;
  public final label:String;
  public final profile:String;
  public final at:Int;
  public final start:Int;
  public final end:Int;
}

private typedef PostSpan = {
  final run:Float;
  final line:Float;
  final low:Float;
  final high:Float;
  final from:Float;
  final to:Float;
}

/** Purlins, the beams and posts that carry them, and the ceiling carriers they hold up.
    This places and measures the steel. Connections, bracing and sizes stay with the engineer. */
class PurlinRoof {
  static inline final PACKER = 5.0;
  // Room to fix the last line without touching the folded ridge flashing.
  static inline final RIDGE_EDGE = 75.0;

  public final faces:Array<RoofFace>;
  /** Upslope position of each line, shared by both slopes. */
  public final rows:Array<Float> = [];
  public final parts:Array<RoofSteelPart> = [];
  /** Longest purlin bay between supports. */
  public private(set) var bay = 0.0;

  final beams:Array<Beam> = [];
  final section:RoofSection;
  final alongX:Bool;

  public static function resolve(building:Building):Array<PurlinRoof> return [for (roof in building.roofs) {
    final spec = roof.spec.purlins;
    final storey = building.storeys.find(l -> l.id == roof.spec.level);
    if (spec != null && storey != null) PurlinRoof(roof, spec, storey);
  }];

  function fail(message:String):Void throw Exception('Purlins #${spec.id}: $message');

  function vertex(run:Float, across:Float, z:Float):RoofVertex
    return alongX ? {x: run, y: across, z: z} : {x: across, y: run, z: z};

  /** Section axis that keeps a member swept across the ridge upright. */
  function sideways():RoofVertex return vertex(alongX ? -1 : 1, 0, 0);

  static function find(sections:ReadonlyArray<RoofSection>, profile:String):RoofSection
    return sections.find(s -> s.profile == profile) ?? throw Exception('Unknown roof section $profile');

  function new(public final roof:Roof, public final spec:PurlinSpec, final storey:Storey) {
    alongX = roof.alongX();
    faces = [for (i in 0...roof.surface.faces.length) RoofFace(roof, i + 1, '${roof.spec.id}/purlins/${i + 1}')];
    section = find(RoofSection.purlins, spec.profile);
    if (roof.spec.thickness != section.depth) fail('roof thickness must be the ${section.depth} mm purlin depth');
    if (spec.lines < 2) fail("each slope needs an eave and a ridge line");
    final outside = storey.walls.filter(w -> w.neighbor == "" && !w.independent());
    final eaves = [for (w in outside) if (w.vertical != alongX) w.vertical ? w.x : w.y];
    final gables = [for (w in outside) if (w.vertical == alongX) w.vertical ? w.x : w.y];
    if (eaves.length == 0 || gables.length == 0) fail("walls must close the storey under the roof");
    eaves.sort((a, b) -> std.Comparison.compare(a, b));
    gables.sort((a, b) -> std.Comparison.compare(a, b));
    final south = eaves[0];
    final north = eaves[eaves.length - 1];
    final west = gables[0];
    final east = gables[gables.length - 1];
    final first = (south - roof.start()) / faces[0].normal.z;
    final last = faces[0].width - RIDGE_EDGE;
    for (i in 0...spec.lines) rows.push(first + (last - first) * i / (spec.lines - 1));
    final plate = storey.elevation * 1.0 + storey.clearHeight;
    for (g in spec.girders) beams.push(beam(g));
    for (g in beams) girder(g, plate);
    for (face in faces) {
      for (i in 0...rows.length) line(face, i, west, east, plate);
    }
    carriers(south, north, west, east, plate);
  }

  function beam(g:RoofGirder):Beam {
    final line = support(g.line, true);
    final start = support(g.start, false);
    final end = support(g.end, false);
    return Beam(g.id, g.label, g.profile, alongX ? line.x : line.y,
      (alongX ? start.y : start.x) - g.startOverhang, (alongX ? end.y : end.x) + g.endOverhang);
  }

  /** A steel wall that runs across the ridge or along it. */
  function support(id:String, across:Bool):Wall {
    final wall = storey.walls.find(w -> w.id == id);
    if (wall == null || wall.vertical != (across == alongX) || wall.assembly.wallContribution != SteelFraming.ID)
      throw Exception('Purlins #${spec.id}: #$id is not a steel wall ${across ? "across" : "along"} the ridge');
    return wall;
  }

  function girder(g:Beam, plate:Float):Void {
    final steel = find(RoofSection.girders, g.profile);
    if (g.end <= g.start || g.end - g.start > steel.reach) fail('beam #${g.id} is outside the ${steel.profile} span');
    for (end in [g.start + 50, g.end - 50]) {
      final p = vertex(g.at, end, 0);
      if (!storey.walls.exists(w -> w.assembly.wallContribution == SteelFraming.ID && p.x >= w.left()
        && p.x <= w.right() && p.y >= w.bottom() && p.y <= w.top())) {
        fail('beam #${g.id} must end on two steel walls');
      }
    }
    parts.push(RoofSteelPart(g.id, g.label, "girder", steel, vertex(g.at, g.start, plate), sideways(),
      vertex(0, 1, 0), g.end - g.start));
  }

  function line(face:RoofFace, row:Int, west:Float, east:Float, plate:Float):Void {
    final v = rows[row];
    final base = face.point(0, v, 0);
    final across = alongX ? base.y : base.x;
    final origin = alongX ? base.x : base.y;
    final sign = alongX ? face.x.x : face.x.y;
    final key = '${face.id}/$row';
    final cuts:Array<{at:Float, clear:Float}> = [];
    final supports = [west, east];
    for (g in beams) {
      if (across > g.start && across < g.end) {
        if (row == 0) {
          cuts.push({at: g.at, clear: find(RoofSection.girders, g.profile).width / 2 + PACKER});
        }
        else {
          supports.push(g.at);
          post(face, row, g.id, {
            run: g.at,
            line: across,
            low: g.start,
            high: g.end,
            from: plate + find(RoofSection.girders, g.profile).depth,
            to: base.z
          });
        }
      }
    }
    if (row > 0) {
      for (id in spec.walls) {
        final w = support(id, true);
        final low = alongX ? w.bottom() : w.left();
        final high = alongX ? w.top() : w.right();
        if (across < low || across > high) continue;
        final at = alongX ? w.x : w.y;
        supports.push(at);
        post(face, row, id, {run: at, line: across, low: low, high: high, from: plate, to: base.z});
      }
    }
    supports.sort((a, b) -> std.Comparison.compare(a, b));
    // The eave line lies on its wall. Other lines span between supports.
    if (row > 0) {
      for (i in 1...supports.length) bay = Math.max(bay, supports[i] - supports[i - 1]);
    }
    if (bay > section.reach) fail('a ${Math.round(bay)} mm bay exceeds ${section.profile}. Add a wall or beam');
    // An eave line stops either side of a beam end, which fills the depth under the panel.
    final gaps = [for (c in cuts) {at: (c.at - origin) * sign, clear: c.clear}];
    gaps.sort((a, b) -> std.Comparison.compare(a.at, b.at));
    var start = 0.0;
    var piece = 1;
    function add(end:Float):Void {
      parts.push(RoofSteelPart('$key/${piece++}', "Purlin", "purlin", section, face.point(start, v, 0), face.y,
        face.x, end - start));
    }
    for (gap in gaps) {
      add(gap.at - gap.clear);
      start = gap.at + gap.clear;
    }
    add(face.length);
  }

  /** Beam offcut standing on its support, short enough to take a packer under the sloping purlin. */
  function post(face:RoofFace, row:Int, host:String, span:PostSpan):Void {
    final steel = RoofSection.girders[0];
    final id = '${face.id}/$row/$host';
    // The two ridge lines are closer together than a post is deep, so they share one.
    final ridge = (roof.start() + roof.end()) / 2;
    final shared = row == rows.length - 1 && span.low < ridge - steel.depth / 2 && span.high > ridge + steel.depth / 2;
    if (shared && face.index > 1) return;
    final across = shared ? ridge : span.line;
    final slope = roof.spec.pitch / 100;
    final top = span.to - slope * steel.width / 2 - PACKER;
    if (top - span.from < 20) fail('no room for the post under $id');
    // Web along the beam, so the post stands over the flanges.
    final start = vertex(span.run, across + (alongX ? -1 : 1) * steel.depth / 2, span.from);
    parts.push(RoofSteelPart(id, "Post", "post", steel, start, vertex(1, 0, 0), {x: 0.0, y: 0.0, z: 1.0},
      top - span.from));
  }

  function carriers(south:Float, north:Float, west:Float, east:Float, plate:Float):Void {
    final steel = RoofSection.carrier;
    if (spec.carrierRise < 0) fail("carriers cannot hang below the wall head");
    // Stop clear of the eave line, and lower down the slope only where the panel leaves the full depth.
    final slope = roof.spec.pitch / 100;
    final factor = faces[0].normal.z;
    final needed = plate + spec.carrierRise + steel.depth + PACKER - roof.low - roof.spec.thickness / factor;
    final end = Math.max(70, needed / slope - (south - roof.start()));
    final middle = (south + north) / 2;
    // A beam and the wall beneath it hold their own line, so each bay between them is divided by itself.
    final lines = [west].concat([for (g in beams) g.at * 1.0]).concat([east]);
    lines.sort((a, b) -> std.Comparison.compare(a, b));
    var index = 0;
    for (bay in 1...lines.length) {
      final from = lines[bay - 1];
      final width = lines[bay] - from;
      final count = Math.ceil(width / spec.carrierSpacing);
      for (i in 1...count) {
        index++;
        for (half in 0...2) {
          final a = half == 0 ? south + end : middle + 5;
          final b = half == 0 ? middle - 5 : north - end;
          parts.push(RoofSteelPart('${spec.id}/carrier/$index/${half + 1}', "Ceiling carrier", "carrier", steel,
            vertex(from + width * i / count, a, plate + spec.carrierRise), sideways(), vertex(0, 1, 0), b - a));
        }
      }
      index++;
    }
  }

  public function report():String return schedule([this]);

  /** One CSV per building, with a single header even when several roofs have purlins. */
  public static function schedule(roofs:Array<PurlinRoof>):String {
    final out = StringBuilder();
    out.append("roof,part,role,profile,length_mm,kg,x_mm,y_mm,z_mm\n");
    function n(v:Float):String return '${v.roundTo(2)}';
    for (steel in roofs) {
      for (p in steel.parts) {
        out.append('${steel.roof.spec.id},${SteelFraming.quote(p.id)},${p.role},${p.section.profile},${n(p.length)},'
          + '${n(p.kg())},${n(p.origin.x)},${n(p.origin.y)},${n(p.origin.z)}\n');
      }
    }
    return out.toString();
  }
}
