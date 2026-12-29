package materia.framing;

import materia.framing.AssemblyPlan.AssemblyHost;
import materia.framing.ProductionPlan.ProductionPiece;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

struct GuideMember {
  public final tag:String;
  public final piece:ProductionPiece;
  public final step:Int;
  public final handling:String;
}

struct GuideFixing {
  public final id:String;
  public final group:String;
  public final hardware:String;
  public final tags:Array<String>;
  public final step:Int;
  public final along:Float;
  public final across:Float;
  public final height:Float;
  public final hole:Float;
}

/** Wall-local review drawings. Fastener coordinates come from the connection audit. */
class WallGuide {
  public final host:AssemblyHost;
  public final wall:materia.bim.core.Wall;
  public final members:Array<GuideMember> = [];
  public final fixings:Array<GuideFixing> = [];
  public final datum:Float;
  public final elevation:Float;
  public private(set) var unlinked = 0;

  public function new(public final plan:AssemblyPlan, id:String, ?level:String) {
    final run = plan.frame.walls.find(r -> r.wall.id == id && (level == null || r.storey.id == level))
      ?? throw Exception('Unknown framed wall "$id"');
    wall = run.wall;
    host = plan.hosts.find(h -> h.id == id && h.level == run.storey.id) ?? throw Exception("Missing kit host");
    datum = wall.vertical ? wall.bottom() : wall.left();
    elevation = run.storey.elevation;
    final participants:Map<String, Array<String>> = [];
    final phases:Map<String, Int> = [];
    final hole:Map<String, Float> = [];
    final hardware = plan.frame.hardwareById();
    final anchors:Map<String, String> = [];
    for (a in plan.frame.anchors) anchors.set(a.id, a.description());
    for (h in plan.hosts) {
      for (kit in h.kits) {
        for (i in 0...kit.pieces.length) {
          final piece = kit.pieces[i];
          final entry = piece.part.entry;
          final m = entry.member;
          final tag = kit.tag(i);
          final step = h != host ? 5 : switch m.role {
            case "top-track", "bottom-track": 1;
            case "stud": m.component.id.endsWith("/above") || m.component.id.endsWith("/below") ? 4 : 2;
            case "header", "sill": 3;
            default: 4;
          };
          if (h == host) members.push(GuideMember(tag, piece, step, kit.handling + " / " + kit.status()));
          for (op in entry.operations) {
            final bore = op.bore;
            if (bore == null) {
              if (h == host && (op.kind == ConnectionHole || op.kind == FlangeDimple)) unlinked++;
              continue;
            }
            final tags = participants.get(bore.id) ?? [];
            if (!tags.contains(tag)) tags.push(tag);
            participants.set(bore.id, tags);
            if (step > (phases.get(bore.id) ?? 0)) phases.set(bore.id, step);
            if (h == host) hole.set(bore.id, op.diameter ?? 0);
          }
        }
      }
    }
    if (members.length == 0) throw Exception("No scheduled members for " + id);
    for (key => diameter in hole) {
      final point = plan.checks.borePoint(key) ?? throw Exception("Missing bore position " + key);
      final tags = participants.get(key) ?? [];
      final phase = phases.get(key) ?? 5;
      final group = if (anchors.exists(key)) "Base" else if (phase == 5) "Interface" else "Frame";
      fixings.push(GuideFixing(key, group, anchors.get(key) ?? hardware.get(key) ?? "Review", tags,
        group == "Frame" ? phase : 5, (wall.vertical ? point.y : point.x) - datum,
        wall.vertical ? wall.x - point.x : point.y - wall.y, point.z - elevation, diameter));
    }
    members.sort((a, b) -> {
      final x = a.piece.part.entry.member.component, y = b.piece.part.entry.member.component;
      return if (a.step != b.step) a.step - b.step else if (x.along != y.along) std.Comparison.compare(x.along,
        y.along) else std.Comparison.compare(x.base, y.base);
    });
    fixings.sort((a,
      b) -> if (a.step != b.step) a.step - b.step else if (a.along != b.along) std.Comparison.compare(a.along,
      b.along) else if (a.height != b.height) std.Comparison.compare(a.height,
      b.height) else std.Comparison.compare(a.id, b.id));
  }

  static function mm(value:Float):Float return value.roundTo(6);

  public function csv():String {
    final out = StringBuilder();
    out.append("revision,wall,ref,step,group,fastener,hardware,kit_tags,along_mm,across_mm,height_mm,bore_mm,checked\n");
    for (i in 0...fixings.length) {
      final f = fixings[i];
      final fields = [
        plan.limits.revision,
        wall.id,
        "P" + (i + 1),
        '${f.step}',
        f.group,
        f.id,
        f.hardware,
        f.tags.join(" ")
      ].map(SteelFraming.quote);
      out.append(fields.join(",") + ',${mm(f.along)},${mm(f.across)},${mm(f.height)},${mm(f.hole)},\n');
    }
    return out.toString();
  }

  static function data(fields:Array<JsonField>):JsonValue return Object(JsonObject.of(fields));
  static function text(name:String, value:String):JsonField return JsonField(name, Text(value));
  static function num(name:String, value:Float):JsonField return JsonField(name, Number(mm(value)));

  public function payload():JsonValue {
    final parts:Array<JsonValue> = [];
    for (item in members) {
      final m = item.piece.part.entry.member;
      final c = m.component;
      final strap = m.strap;
      final outline:Array<JsonValue> = [];
      function point(x:Float, z:Float):Void outline.push(List([Number(mm(x)), Number(mm(z))]));
      final a = c.along;
      final b = a + c.width;
      final top = c.base + c.height;
      if (strap != null) {
        for (u in [0.0, m.length]) {
          for (d in [-strap.width / 2, strap.width / 2]) {
            final v = u == 0 ? d : -d;
            point(strap.along(u, v), strap.height(u, v));
          }
        }
      } else if (m.trackSlope != 0) {
        point(a, m.trackBottomAt(a));
        point(b, m.trackBottomAt(b));
        point(b, m.elevation + m.trackSlope * c.width);
        point(a, m.elevation);
      } else {
        point(a, c.base);
        point(b, c.base);
        point(b, top + Math.min(0, m.headSlope * c.width));
        point(a, top - Math.max(0, m.headSlope * c.width));
      }
      parts.push(data([
        text("tag", item.tag),
        text("id", c.id),
        text("mark", m.mark()),
        text("role", m.role),
        text("profile", m.profile),
        text("hand", m.flipped ? "Flipped" : "Base"),
        text("handling", item.handling),
        num("step", item.step),
        num("length", m.length),
        num("x", a),
        num("z", c.base),
        JsonField("path", List(outline))
      ]));
    }
    final pins = [for (f in fixings) data([
      text("id", f.id),
      text("hardware", f.hardware),
      text("group", f.group),
      JsonField("tags", List([for (tag in f.tags) Text(tag)])),
      num("x", f.along),
      num("y", f.across),
      num("z", f.height),
      num("step", f.step),
      num("hole", f.hole)
    ])];
    final openings = [for (o in wall.openings) data([
      text("name", o.label),
      num("x", o.along - wall.startTrim),
      num("z", o.sill),
      num("w", o.width),
      num("h", o.height)
    ])];
    return data([
      text("project", plan.label),
      text("revision", plan.limits.revision),
      text("wall", wall.id),
      text("name", wall.label),
      text("axis", wall.vertical ? "Y" : "X"),
      num("datum", datum),
      num("levelZ", elevation),
      num("kg", host.kg),
      num("kits", host.kits.length),
      num("errors", plan.checks.errors),
      num("reviews", plan.checks.reviews),
      num("unlinked", unlinked),
      JsonField("parts", List(parts)),
      JsonField("pins", List(pins)),
      JsonField("openings", List(openings))
    ]);
  }

  public function html():String {
    return Embed.text("wall-guide.html").replace("WALL_GUIDE_DATA", Json.print(payload()).replace("<", "\\u003c"));
  }
}
