package framingkit;

import bimkit.core.RoofSurface.RoofVertex;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

struct HouseJoint {
  public final id:String;
  public final hosts:Array<String>;
  public final tags:Array<String>;
  public final point:RoofVertex;
  public final code:String;
}

class HouseManual {
  public final plan:AssemblyPlan;
  public final joints:Array<HouseJoint> = [];
  public final walls:Array<WallGuide> = [];
  public private(set) var unlinked = 0;

  public function new(plan:AssemblyPlan) {
    this.plan = plan;
    final hardware:Map<String, String> = [];
    for (r in plan.frame.walls) for (pin in r.rivets) hardware.set(pin.id, pin.code);
    for (r in plan.frame.floors) for (pin in r.rivets) hardware.set(pin.id, pin.code);
    for (r in plan.frame.cassettes) for (pin in r.rivets) hardware.set(pin.id, pin.code);
    for (a in plan.frame.anchors) hardware.set(a.id, a.description());
    for (b in plan.frame.bearings) hardware.set(b.id, b.description());
    final seen:Map<String, HouseJoint> = [];
    for (host in plan.hosts) {
      if (host.stage == "Exterior" || host.stage == "Interior") walls.push(new WallGuide(plan, host.id, host.level));
      for (kit in host.kits) for (i in 0...kit.pieces.length) {
        final tag = kit.tag(i);
        for (op in kit.pieces[i].part.entry.operations) {
          final bore = op.bore;
          if (bore == null) {
            if (op.kind == ConnectionHole || op.kind == FlangeDimple) unlinked++;
            continue;
          }
          var joint = seen.get(bore.id);
          if (joint == null) {
            final point = plan.checks.borePoint(bore.id) ?? throw new Exception("Missing joint " + bore.id);
            joint = new HouseJoint(bore.id, [], [], point, hardware.get(bore.id) ?? "Review");
            seen.set(bore.id, joint);
            joints.push(joint);
          }
          if (!joint.tags.contains(tag)) joint.tags.push(tag);
          if (!joint.hosts.contains(host.id)) joint.hosts.push(host.id);
        }
      }
    }
    joints.sort((a, b) -> a.hosts.length != b.hosts.length ? b.hosts.length - a.hosts.length : a.hosts.join(" ")
      != b.hosts.join(" ") ? std.Comparison.compare(a.hosts.join(" "), b.hosts.join(" ")) : std.Comparison.compare(a.id,
      b.id));
  }

  static function mm(x:Float):Float return Math.fround(x * 1000) / 1000;

  public function csv():String {
    final out = new StringBuilder();
    out.append("revision,ref,hosts,fastener,hardware,kit_tags,world_x_mm,world_y_mm,world_z_mm,checked\n");
    for (i in 0...joints.length) {
      final j = joints[i], p = j.point;
      out.append([plan.limits.revision, "J" + (i + 1), j.hosts.join(" "), j.id, j.code,
        j.tags.join(" ")].map(SteelFraming.quote).join(","));
      out.append(',${mm(p.x)},${mm(p.y)},${mm(p.z)},\n');
    }
    return out.toString();
  }

  static function obj(fields:Array<JsonField>):JsonValue return Object(JsonObject.of(fields));
  static function field(k:String, v:JsonValue):JsonField return new JsonField(k, v);
  static function point(p:RoofVertex):JsonValue return List([Number(mm(p.x)), Number(mm(p.y)), Number(mm(p.z))]);

  function roof(unit:RoofCassette):JsonValue {
    final host = plan.hosts.find(h -> h.id == unit.id) ?? throw new Exception("Missing roof kits");
    final parts:Array<JsonValue>= [];
    for (kit in host.kits) for (i in 0...kit.pieces.length) {
      final m = kit.pieces[i].part.entry.member;
      final c = m.component;
      // The machining station follows strip width. Draw the long axis in the cassette plane.
      final axis = m.role == "transverse-strap" ? [for (side in [-0.5, 0.5])
        unit.point(m.centerX(), c.offset + side * c.depth, m.centerZ() - unit.roof.spec.thickness)]
        : plan.checks.memberAxis(host.id + "/" + c.id);
      if (axis.length != 2) throw new Exception("Missing member axis " + m.component.id);
      parts.push(obj([
        field("tag", Text(kit.tag(i))), field("panel", Text(kit.panel)), field("mark", Text(m.mark())),
        field("id", Text(m.component.id)), field("length", Number(mm(m.length))),
        field("blank", Number(mm(m.sheetPiece?.blank ?? 0))), field("role", Text(m.role)),
        field("profile", Text(m.profile)), field("hand", Text(m.flipped ? "Flipped" : "Base")),
        field("handling", Text(kit.handling + " / " + kit.status())), field("axis", List(axis.map(point)))
      ]));
    }
    function direction(v:RoofVertex):JsonValue return List([Number(v.x), Number(v.y), Number(v.z)]);
    return obj([
      field("id", Text(host.id)),
      field("parts", List(parts)),
      field("origin", point(unit.origin)),
      field("basis", List([direction(unit.x), direction(unit.y), direction(unit.normal)]))
    ]);
  }

  public function html():String {
    final pins = [for (j in joints) obj([
      field("id", Text(j.id)),
      field("code", Text(j.code)),
      field("tags", List([for (t in j.tags) Text(t)])),
      field("hosts", List([for (h in j.hosts) Text(h)])),
      field("point", point(j.point))
    ])];
    final data = obj([
      field("project", Text(plan.label)),
      field("revision", Text(plan.limits.revision)),
      field("errors", Number(plan.checks.errors)),
      field("reviews", Number(plan.checks.reviews)),
      field("unlinked", Number(unlinked)),
      field("walls", List([for (w in walls) w.payload()])),
      field("roofs", List(plan.frame.cassettes.map(roof))),
      field("pins", List(pins))
    ]);
    return Embed.text("house-manual.html").replace("HOUSE_MANUAL_DATA", Json.print(data).replace("<", "\\u003c"));
  }
}
