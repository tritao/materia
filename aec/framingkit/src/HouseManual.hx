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
    final hardware = plan.frame.hardwareById();
    final seen:Map<String, HouseJoint> = [];
    for (host in plan.hosts) {
      if (host.stage == "Exterior" || host.stage == "Interior") walls.push(new WallGuide(plan, host.id, host.level));
      for (kit in host.kits) {
        for (i in 0...kit.pieces.length) {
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
    }
    joints.sort((a, b) -> a.hosts.length != b.hosts.length ? b.hosts.length - a.hosts.length : a.hosts.join(" ")
      != b.hosts.join(" ") ? std.Comparison.compare(a.hosts.join(" "), b.hosts.join(" ")) : std.Comparison.compare(a.id,
      b.id));
  }

  static function mm(x:Float):Float return x.roundTo(3);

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

  static function direction(v:RoofVertex):JsonValue return List([Number(v.x), Number(v.y), Number(v.z)]);

  static function formatCut(cut:GeneralRoofFraming.EndCut):String return switch cut.kind {
    case Square: "SQUARE";
    case Plumb: 'PLUMB ${mm(cut.plumbDeg)}°';
    case Mitre: 'MITRE ${mm(cut.bevelDeg)}°';
    case CompoundBevel: 'BEVEL ${mm(cut.plumbDeg)}°/${mm(cut.bevelDeg)}°';
  }

  function floorPayload(floor:ResolvedFraming.ResolvedFloorFraming):JsonValue {
    final host = plan.hosts.find(h -> h.id == floor.panel.id && h.level == floor.storey.id)
      ?? throw new Exception("Missing floor kits");
    final p = floor.panel;
    final kind = p.ceiling == null ? "floor" : "ceiling";
    final parts:Array<JsonValue> = [];
    for (kit in host.kits) {
      for (i in 0...kit.pieces.length) {
        final m = kit.pieces[i].part.entry.member;
        final c = m.component;
        final axis = plan.checks.memberAxis(host.id + "/" + c.id);
        if (axis.length != 2) throw new Exception("Missing member axis " + c.id);
        parts.push(obj([
          field("tag", Text(kit.tag(i))),
          field("panel", Text(kit.panel == "" ? kind : kit.panel)),
          field("mark", Text(m.mark())),
          field("id", Text(c.id)),
          field("length", Number(mm(m.length))),
          field("blank", Number(mm(m.sheetPiece?.blank ?? 0))),
          field("role", Text(m.role)),
          field("profile", Text(m.profile)),
          field("hand", Text(m.flipped ? "Flipped" : "Base")),
          field("handling", Text(kit.handling + " / " + kit.status())),
          field("axis", List(axis.map(point)))
        ]));
      }
    }
    return obj([
      field("id", Text(host.id)),
      field("name", Text(floor.storey.label + " / " + (p.ceiling == null ? "Floor " : "Ceiling ") + p.space.label)),
      field("kind", Text(kind)),
      field("level", Text(floor.storey.id)),
      field("parts", List(parts)),
      field("origin", point({x: 1.0 * p.part.x, y: 1.0 * p.part.y, z: 1.0 * p.base(floor.storey.elevation)})),
      field("basis", List([
        direction({x: 1.0, y: 0.0, z: 0.0}),
        direction({x: 0.0, y: 1.0, z: 0.0}),
        direction({x: 0.0, y: 0.0, z: 1.0})
      ]))
    ]);
  }

  function cassettePayload(unit:RoofCassette):JsonValue {
    final host = plan.hosts.find(h -> h.id == unit.id) ?? throw new Exception("Missing roof kits");
    final parts:Array<JsonValue> = [];
    for (kit in host.kits) {
      for (i in 0...kit.pieces.length) {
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
    }
    return obj([
      field("id", Text(host.id)),
      field("parts", List(parts)),
      field("origin", point(unit.origin)),
      field("basis", List([direction(unit.x), direction(unit.y), direction(unit.normal)]))
    ]);
  }

  function generalRoofPayload(rf:GeneralRoofFraming):JsonValue {
    final host = plan.hosts.find(h -> h.id == rf.id && h.level == rf.roof.spec.level)
      ?? throw new Exception("Missing general roof kits");
    final byId:Map<String, GeneralRoofFraming.RoofFrameMember> = [];
    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY, minZ = Math.POSITIVE_INFINITY;
    for (m in rf.members) {
      byId.set(m.id, m);
      for (pt in [m.start, m.end]) {
        minX = Math.min(minX, pt.x);
        minY = Math.min(minY, pt.y);
        minZ = Math.min(minZ, pt.z);
      }
    }
    if (!minX.isFinite()) {
      minX = 0;
      minY = 0;
      minZ = 0;
    }
    final parts:Array<JsonValue> = [];
    for (kit in host.kits) {
      for (i in 0...kit.pieces.length) {
        final m = kit.pieces[i].part.entry.member;
        final c = m.component;
        final axis = plan.checks.memberAxis(host.id + "/" + c.id);
        if (axis.length != 2) throw new Exception("Missing member axis " + c.id);
        final roofMember = byId.get(c.id);
        final startCut = roofMember == null ? "SQUARE" : formatCut(roofMember.startCut);
        final endCut = roofMember == null ? "SQUARE" : formatCut(roofMember.endCut);
        parts.push(obj([
          field("tag", Text(kit.tag(i))),
          field("panel", Text(kit.panel == "" ? "roof" : kit.panel)),
          field("mark", Text(m.mark())),
          field("id", Text(c.id)),
          field("length", Number(mm(m.length))),
          field("blank", Number(0)),
          field("role", Text(m.role)),
          field("profile", Text(m.profile)),
          field("hand", Text(m.flipped ? "Flipped" : "Base")),
          field("startCut", Text(startCut)),
          field("endCut", Text(endCut)),
          field("handling", Text(kit.handling + " / " + kit.status())),
          field("axis", List(axis.map(point)))
        ]));
      }
    }
    return obj([
      field("id", Text(host.id)),
      field("name", Text(rf.roof.spec.label)),
      field("kind", Text("general-roof")),
      field("level", Text(rf.roof.spec.level)),
      field("faces", Number(rf.topology.faces.length)),
      field("dormers", Number(rf.dormers.length)),
      field("penetrations", Number(rf.penetrations.length)),
      field("parts", List(parts)),
      field("origin", point({x: minX, y: minY, z: minZ})),
      field("basis", List([
        direction({x: 1.0, y: 0.0, z: 0.0}),
        direction({x: 0.0, y: 1.0, z: 0.0}),
        direction({x: 0.0, y: 0.0, z: 1.0})
      ]))
    ]);
  }

  public function payload():JsonValue {
    final pins = [for (j in joints) obj([
      field("id", Text(j.id)),
      field("code", Text(j.code)),
      field("tags", List([for (t in j.tags) Text(t)])),
      field("hosts", List([for (h in j.hosts) Text(h)])),
      field("point", point(j.point))
    ])];
    final roofPayloads:Array<JsonValue> = [];
    for (host in plan.frame.roofs()) {
      switch host.source {
        case CassetteHost(unit): roofPayloads.push(cassettePayload(unit));
        case GeneralRoofHost(rf): roofPayloads.push(generalRoofPayload(rf));
        case WallHost(_) | FloorHost(_):
      }
    }
    return obj([
      field("project", Text(plan.label)),
      field("revision", Text(plan.limits.revision)),
      field("errors", Number(plan.checks.errors)),
      field("reviews", Number(plan.checks.reviews)),
      field("unlinked", Number(unlinked)),
      field("walls", List([for (w in walls) w.payload()])),
      field("floors", List([for (f in plan.frame.floors) floorPayload(f)])),
      field("roofs", List(roofPayloads)),
      field("pins", List(pins))
    ]);
  }

  public function html():String {
    return Embed.text("house-manual.html").replace("HOUSE_MANUAL_DATA", Json.print(payload()).replace("<", "\\u003c"));
  }
}
