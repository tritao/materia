package framingkit;

import framingkit.FramingMachining.MachiningOperation;
import framingkit.FramingMachining.MemberSchedule;
import std.text.StringBuilder;

struct ShopPart {
  public final storey:String;
  public final host:String;
  public final entry:MemberSchedule;

  /** Globally unique physical piece ID across storeys and hosts. */
  public function pieceId():String return PieceIdentity.steelMember(storey, host, entry.member.component.id);
}

/** One bought-in roof steel member tracked alongside shop-cut framing. */
struct BoughtRoofPart {
  public final storey:String;
  public final host:String;
  public final part:PurlinRoof.RoofSteelPart;

  public function pieceId():String return part.pieceId(storey, host);

  public function kg():Float return part.kg();
}

private struct ToolStation {
  public final tool:String;
  public final station:Float;
}

class PartFamily {
  public final parts:Array<ShopPart> = [];
  public final stock:String;
  public final blank:String;
  public final setup:String;
  public final pattern:String;
  public final length:Float;
  public final tools:Array<String> = [];
  public final kgPerMetre:Float;
  public final width:Float;
  public final gauge:Float;
  public var id:String = "";
  final stations:Array<ToolStation> = [];

  // Remove arithmetic noise only. This is not a supplier tolerance.
  static function size(v:Float):Float {
    if (!v.isFinite()) throw new Exception("Non-finite shop dimension");
    final rounded = Math.fround(v * 1e6) / 1e6;
    return rounded == 0 ? 0.0 : rounded;
  }

  static function dim(v:Null<Float>):String return v == null ? "-" : '${size(v)}';

  static function toolKey(op:MachiningOperation):String {
    final b = op.bore;
    final bore = b == null ? "" : [for (v in [b.x, b.y, b.z, b.dx, b.dy, b.dz, b.seat, b.seatRadius]) dim(v)].join("/");
    return '${op.kind}/${dim(op.length)}/${dim(op.diameter)}/${dim(op.step)}/${dim(op.lead)}/${op.reversed}/$bore';
  }

  public function new(part:ShopPart) {
    parts.push(part);
    final m = part.entry.member, sheet = m.sheetPiece, section = m.component.section;
    length = size(m.length);
    if (length <= 0 || section == null) throw new Exception('Missing stock geometry for ${m.component.id}');
    gauge = section.thickness;
    final forming = SteelFraming.formingOperation(m);
    if (forming != "") tools.push(forming);
    var shape = "";
    if (sheet != null) {
      shape = '${dim(sheet.fold)}/${dim(sheet.bevel)}/' + [for (p in sheet.points) '${dim(p.y)},${dim(p.z)}'].join(";");
      width = sheet.blank;
      kgPerMetre = sheet.blank * gauge * 7850 / 1e6;
    } else {
      // Rigid blocking uses an internal channel outside the wall preset catalogue.
      final profile:Null<steelkit.Channel> = m.role == "blocking"
        ? new steelkit.Channel(m.profile, m.component.depth, m.component.height, section.lip, gauge)
        : SteelPreset.catalog().find(p -> p.profile == m.profile);
      if (profile == null) throw new Exception("Missing stock mass for " + m.profile);
      width = profile.web + 2 * (profile.flange + profile.lip);
      kgPerMetre = profile.stockKg(1000);
    }
    stock = '${m.profile}/${dim(gauge)}/${dim(section.lip)}/${dim(width)}';
    blank = '$stock/${dim(length)}';
    final strap = m.strap;
    final angle = strap == null ? "" : '${dim(strap.dx)}/${dim(strap.dz)}/${dim(strap.width)}';
    final geometry = '$stock/${m.role}/${m.flipped}/${section.horizontal}/${section.flipped}/${m.lattice}'
      + '/${dim(m.trackSlope)}/${dim(m.headSlope)}/${dim(m.braceRise)}/$forming/$shape/$angle';
    for (op in part.entry.operations) {
      stations.push(new ToolStation(toolKey(op), size(op.station)));
      tools.push(op.kind);
    }
    stations.sort((a, b) -> a.tool == b.tool ? std.Comparison.compare(a.station,
      b.station) : std.Comparison.compare(a.tool, b.tool));
    tools.sort((a, b) -> std.Comparison.compare(a, b));
    setup = geometry + "|" + [for (s in stations) s.tool].join(";");
    pattern = setup + "|" + dim(length) + "|" + [for (s in stations) dim(s.station)].join(";");
  }

  public function stationChange(other:PartFamily):Float {
    if (setup != other.setup) throw new Exception("Cannot pair unlike tool sets");
    var delta = 0.0;
    for (i in 0...stations.length) delta = Math.max(delta, Math.abs(stations[i].station - other.stations[i].station));
    return size(delta);
  }
}

struct StandardisationOption {
  public final source:PartFamily;
  public final target:PartFamily;
  public final shift:Float;
  public function lengthChange():Float return target.length - source.length;
  public function stockChangeKg():Float return source.parts.length * lengthChange() * source.kgPerMetre / 1000;
}

/** A read-only view over the members the shop cuts and machines. IDs are local to the current report.
    Bought-in roof steel stays outside these totals. SteelReconciliation adds the two together. */
class ManufacturingAudit {
  public final families:Array<PartFamily> = [];
  public final blanks:Map<String, Int> = [];
  public final tools:Map<String, Int> = [];
  public final options:Array<StandardisationOption> = [];
  public final window:Float;
  /** Bought-in roof steel in the same building. Its parts have no machining schedule. */
  public final roofs:Array<PurlinRoof>;
  public final roofParts:Array<BoughtRoofPart> = [];
  public private(set) var members = 0;
  public private(set) var operations = 0;
  public private(set) var kg = 0.0;
  public private(set) var roofMembers = 0;
  public private(set) var roofKg = 0.0;

  public function totalMembers():Int return members + roofMembers;

  public function totalKg():Float return kg + roofKg;

  public function reconciliation():SteelReconciliation return new SteelReconciliation(this);

  /** Deterministic, globally unique physical piece IDs across all shop-cut and bought-in roof steel. */
  public function pieceIds():Array<String> {
    final ids:Array<String> = [];
    final seen:Map<String, Bool> = [];
    function pushUnique(id:String):Void {
      if (seen.exists(id)) throw new Exception('Duplicate physical piece ID $id');
      seen.set(id, true);
      ids.push(id);
    }
    for (f in families) for (p in f.parts) pushUnique(p.pieceId());
    for (b in roofParts) pushUnique(b.pieceId());
    return ids;
  }

  public static function resolve(frame:ResolvedFraming, window:Float = 15):ManufacturingAudit {
    final parts:Array<ShopPart> = [];
    function add(level:String, host:String, entries:Array<MemberSchedule>):Void {
      for (entry in entries) parts.push(new ShopPart(level, host, entry));
    }
    for (wall in frame.walls) add(wall.storey.id, wall.wall.id, wall.schedule);
    for (floor in frame.floors) add(floor.storey.id, floor.panel.id, floor.schedule);
    for (unit in frame.cassettes) add(unit.roof.spec.level, unit.id, unit.schedule);
    for (roofFrame in frame.generalRoofs)
      add(roofFrame.roof.spec.level, roofFrame.id, [for (m in roofFrame.members) m.toMemberSchedule()]);
    return new ManufacturingAudit(parts, window, frame.purlins);
  }

  public function new(parts:Array<ShopPart>, window:Float = 15, ?roofs:Array<PurlinRoof>) {
    if (!window.isFinite() || window < 0) throw new Exception("Expected a non-negative review window in mm");
    this.window = window;
    this.roofs = roofs ?? [];
    for (roof in this.roofs) for (p in roof.parts) {
      final bought = new BoughtRoofPart(roof.roof.spec.level, roof.roof.spec.id, p);
      roofParts.push(bought);
      roofMembers++;
      roofKg += bought.kg();
    }
    final groups:Map<String, PartFamily> = [];
    for (part in parts) {
      final candidate = new PartFamily(part);
      final match = groups.get(candidate.pattern);
      if (match == null) {
        groups.set(candidate.pattern, candidate);
        families.push(candidate);
      } else match.parts.push(part);
      members++;
      kg += part.entry.member.length * candidate.kgPerMetre / 1000;
      blanks.set(candidate.blank, (blanks.get(candidate.blank) ?? 0) + 1);
      operations += candidate.tools.length;
      final forming = SteelFraming.formingOperation(part.entry.member);
      if (forming != "") tools.set(forming, (tools.get(forming) ?? 0) + 1);
      for (op in part.entry.operations) {
        final tool:String = op.diameter == null ? op.kind : '${op.kind} Ø${op.diameter} mm';
        tools.set(tool, (tools.get(tool) ?? 0) + 1);
      }
    }
    // Prefer larger runs, then shorter stock. A target cannot itself be replaced.
    families.sort((a, b) -> a.parts.length != b.parts.length ? b.parts.length - a.parts.length
      : a.length != b.length ? std.Comparison.compare(a.length, b.length) : std.Comparison.compare(a.pattern,
      b.pattern));
    final retained:Map<String, Array<PartFamily>> = [];
    for (i in 0...families.length) {
      final family = families[i];
      family.id = "F" + (i + 1);
      final pool = retained.get(family.setup) ?? [];
      var best:Null<StandardisationOption> = null;
      var distance = Math.POSITIVE_INFINITY;
      for (target in pool) {
        final change = Math.abs(target.length - family.length);
        if (change > window) continue;
        final shift = family.stationChange(target);
        if (shift <= window && change + shift < distance) {
          best = new StandardisationOption(family, target, shift);
          distance = change + shift;
        }
      }
      if (best != null) options.push(best);
      else {
        pool.push(family);
        retained.set(family.setup, pool);
      }
    }
  }

  static function round(v:Float):Float return Math.fround(v * 1e6) / 1e6;

  public function register():String {
    final out = new StringBuilder();
    out.append("family,copies,storey,host,member,mark,profile,role,flipped,length_mm,gauge_mm,developed_width_mm,blank_copies,stock_kg,operations,tools\n");
    for (f in families) for (p in f.parts) {
      final m = p.entry.member;
      final fields = [p.storey, p.host, m.component.id, m.mark(), m.profile, m.role].map(SteelFraming.quote);
      out.append('${f.id},${f.parts.length},${fields.join(",")},${m.flipped},${f.length},${round(f.gauge)},${round(f.width)},${blanks.get(f.blank)},'
        + '${round(m.length*f.kgPerMetre/1000)},${f.tools.length},${f.tools.join(";")}\n');
    }
    return out.toString();
  }

  public function comparisons():String {
    final out = new StringBuilder();
    out.append("review_family,target_family,profile,role,affected,target_copies,from_mm,to_mm,change_mm,max_station_shift_mm,stock_change_kg,status\n");
    for (o in options) {
      final a = o.source, b = o.target, m = a.parts[0].entry.member;
      out.append('${a.id},${b.id},${SteelFraming.quote(m.profile)},${SteelFraming.quote(m.role)},${a.parts.length},${b.parts.length},'
        + '${a.length},${b.length},${round(o.lengthChange())},${o.shift},${round(o.stockChangeKg())},DESIGN_REVIEW\n');
    }
    return out.toString();
  }
}
