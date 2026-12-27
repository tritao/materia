package framingkit;

import framingkit.ProductionPlan.ProductionLimits;
import framingkit.ProductionPlan.ProductionPiece;
import std.text.StringBuilder;

/** Packing targets only. These are not manual lifting limits. */
struct KitLimits {
  public final mass:Float = 50;
  public final count:Int = 24;
  public final span:Float = 6000;
  public final revision:String = "DRAFT";

  public function validate():Void {
    final bytes = revision.utf8Bytes();
    if (bytes.length == 0 || bytes.length > 16)
      throw new Exception("Choose a revision code of 1 to 16 characters");
    for (i in 0...bytes.length) {
      final c = bytes.get(i);
      final ok = (c >= "a".code && c <= "z".code) || (c >= "A".code && c <= "Z".code)
        || (c >= "0".code && c <= "9".code) || c == ".".code || c == "_".code || c == "-".code;
      if (!ok) throw new Exception("Invalid revision code");
    }
    if (!mass.isFinite() || !span.isFinite() || mass <= 0 || count <= 0 || span <= 0)
      throw new Exception("Kit mass, count and span must be positive");
  }
}

class AssemblyKit {
  public final id:String;
  public final panel:String;
  public final dispatch:String;
  public final handling:String;
  public final stockHold:Bool;
  public function status():String return stockHold ? "HOLD_STOCK / " + dispatch : dispatch;
  public final pieces:Array<ProductionPiece> = [];
  public private(set) var kg = 0.0;
  public private(set) var span = 0.0;

  public function new(id:String, panel:String, dispatch:String, handling:String, stockHold:Bool) {
    this.id = id;
    this.panel = panel;
    this.dispatch = dispatch;
    this.handling = handling;
    this.stockHold = stockHold;
  }

  public function add(piece:ProductionPiece):Void {
    pieces.push(piece);
    kg += piece.kg;
    span = Math.max(span, piece.span);
  }

  public function tag(index:Int):String return id + "-" + (index + 1);
}

class AssemblyHost {
  public final level:String;
  public final id:String;
  public final label:String;
  public final stage:String;
  public final supports:Array<String>;
  public final kits:Array<AssemblyKit> = [];
  public final pieces:Array<ProductionPiece> = [];
  public var kg = 0.0;
  public var span = 0.0;

  public function new(level:String, id:String, label:String, stage:String, supports:Array<String>) {
    this.level = level;
    this.id = id;
    this.label = label;
    this.stage = stage;
    this.supports = supports;
  }
}

/** Review order for loose-part preparation. Structural erection remains a separate release. */
class AssemblyPlan {
  public final hosts:Array<AssemblyHost> = [];
  public final kits:Array<AssemblyKit> = [];
  public final production:ProductionPlan;
  public final checks:ConnectionAudit;
  public final frame:ResolvedFraming;
  public final limits:KitLimits;
  public final label:String;
  public private(set) var special = 0;
  final stockHolds:Map<String, Bool> = [];

  public function new(frame:ResolvedFraming, limits:KitLimits, delivery:ProductionLimits) {
    limits.validate();
    this.frame = frame;
    this.limits = limits;
    label = frame.building.label;
    checks = new ConnectionAudit(frame);
    production = new ProductionPlan(ManufacturingAudit.resolve(frame), delivery);
    for (batch in production.batches) {
      for (piece in batch.oversize) stockHolds.set(piece.key, true);
    }
    final levels = frame.building.storeys.copy();
    levels.sort((a, b) -> a.elevation == b.elevation ? std.Comparison.compare(a.id,
      b.id) : std.Comparison.compare(a.elevation, b.elevation));
    for (level in levels) {
      final floors = frame.floors.filter(f -> f.storey.id == level.id);
      for (floor in floors) {
        if (floor.panel.floorFoundation != 0)
          hosts.push(new AssemblyHost(level.id, floor.panel.id, "Base frame", "Base", ["foundation"]));
      }
      for (outside in [true, false]) {
        for (run in frame.walls) {
          final wall = run.wall;
          if (run.storey.id != level.id || (wall.neighbor == "") != outside) continue;
          final supports:Array<String> = [];
          for (anchor in frame.anchors) {
            if (anchor.run.wall.id == wall.id && anchor.run.storey.id == level.id
              && !supports.contains(anchor.supportId)) {
              supports.push(anchor.supportId);
            }
          }
          hosts.push(new AssemblyHost(level.id, wall.id, wall.label, outside ? "Exterior" : "Interior", supports));
        }
      }
      for (floor in floors) {
        if (floor.panel.floorFoundation == 0) {
          final supports:Array<String> = [];
          for (b in frame.bearings) {
            if (b.spec.frame == floor.panel.id
              && !supports.contains(b.spec.target)) {
              supports.push(b.spec.target);
            }
          }
          hosts.push(new AssemblyHost(level.id, floor.panel.id, floor.panel.ceiling == null ? "Floor" : "Ceiling",
            "Horizontal", supports));
        }
      }
      for (unit in frame.cassettes) {
        if (unit.roof.spec.level == level.id) {
          final supports = [for (seat in unit.bearings) seat.wall.id];
          hosts.push(new AssemblyHost(level.id, unit.id, "Roof cassette " + unit.index, "Roof", supports));
        }
      }
      for (roofFrame in frame.generalRoofs) {
        if (roofFrame.roof.spec.level == level.id) {
          hosts.push(new AssemblyHost(level.id, roofFrame.id, roofFrame.roof.spec.label, "Roof", []));
        }
      }
    }
    final seen:Map<String, Bool> = [];
    for (batch in production.batches) {
      for (piece in batch.pieces) {
        if (seen.exists(piece.key)) throw new Exception("Duplicate assembly member " + piece.key);
        seen.set(piece.key, true);
        final host = hosts.find(h -> h.level == piece.part.storey && h.id == piece.part.host)
          ?? throw new Exception("Unassigned assembly member " + piece.key);
        host.pieces.push(piece);
      }
    }
    for (host in hosts) pack(host);
  }

  function pack(host:AssemblyHost):Void {
    // Stay within a single subassembly and load. Long or overweight pieces travel alone.
    host.pieces.sort((a, b) -> {
      final left = a.part.entry.member, right = b.part.entry.member;
      if (left.panel != right.panel) return std.Comparison.compare(left.panel, right.panel);
      if (a.span != b.span) return std.Comparison.compare(b.span, a.span);
      if (a.family.id != b.family.id) return std.Comparison.compare(a.family.id, b.family.id);
      return std.Comparison.compare(a.key, b.key);
    });
    for (piece in host.pieces) {
      final panel = piece.part.entry.member.panel;
      final long = piece.span > limits.span;
      final heavy = piece.kg > limits.mass;
      final handling = long ? (heavy ? "LONG_HEAVY" : "LONG") : heavy ? "HEAVY" : "GROUP";
      final stockHold = stockHolds.exists(piece.key);
      var kit = !stockHold && handling == "GROUP" && !piece.dispatch.startsWith("HOLD")
        ? host.kits.find(k -> !k.stockHold && k.panel == panel && k.dispatch == piece.dispatch && k.handling == "GROUP"
        && k.pieces.length < limits.count && k.kg + piece.kg <= limits.mass) : null;
      if (kit == null) {
        kit = new AssemblyKit("K" + (kits.length + 1), panel, piece.dispatch, handling, stockHold);
        kits.push(kit);
        host.kits.push(kit);
        if (handling != "GROUP") special++;
      }
      kit.add(piece);
      host.kg += piece.kg;
      host.span = Math.max(host.span, piece.span);
    }
  }

  public function register():String {
    final out = new StringBuilder();
    out.append("revision,stage,storey,host,panel,kit,tag,member,mark,family,profile,role,flipped,length_mm,span_mm,kg,kit_kg,handling,dispatch,stock_hold,received,checked\n");
    for (h in hosts) {
      for (kit in h.kits) {
        for (i in 0...kit.pieces.length) {
          final p = kit.pieces[i], m = p.part.entry.member;
          final values = [
            limits.revision,
            h.stage,
            h.level,
            h.id,
            kit.panel,
            kit.id,
            kit.tag(i),
            m.component.id,
            m.mark(),
            p.family.id,
            m.profile,
            m.role
          ].map(SteelFraming.quote);
          out.append(values.join(",")
            + ',${m.flipped},${num(p.length)},${num(p.span)},${num(p.kg)},${num(kit.kg)},${kit.handling},${kit.dispatch},${kit.stockHold},,\n');
        }
      }
    }
    return out.toString();
  }

  static function num(v:Float):Float return v.roundTo(6);
}
