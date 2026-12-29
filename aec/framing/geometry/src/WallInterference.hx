package materia.framing.geometry;

import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.MemberPose;
import materia.framing.ResolvedFraming;
import materia.framing.ResolvedFraming.ResolvedWallFraming;
import materia.framing.WallClash;
import materia.framing.WallClash.JunctionPart;

/** Defer profile machining until two conservative world envelopes overlap. */
private class Envelope {
  var placed:Null<Part>;

  public function new(public final part:JunctionPart, final center:Vector, final radius:Vector,
      final make:() -> Part) {}

  public function touches(other:Envelope):Bool return Math.abs(center.x - other.center.x) < radius.x + other.radius.x
    && Math.abs(center.y - other.center.y) < radius.y + other.radius.y
    && Math.abs(center.z - other.center.z) < radius.z + other.radius.z;

  public function solid():Part {
    final existing = placed;
    if (existing != null) return existing;
    final result = make();
    placed = result;
    return result;
  }

  public function close():Void {
    final stock = placed;
    stock?.close();
  }
}

class WallInterference {
  public static function world(origin:Vector, vertical:Bool, local:Plane):Plane
    return MachinedProfile.toPlane(MemberPose.wallWorld(MachinedProfile.fromVector(origin), vertical,
      MachinedProfile.fromPlane(local)));

  static function envelopes(run:ResolvedWallFraming):Array<Envelope> {
    final w = run.wall;
    function point(x:Float, y:Float, z:Float):Vector
      return MachinedProfile.toVector(MemberPose.wallPoint(w, run.storey, x, y, z));
    final items:Array<Envelope> = [];
    for (entry in run.schedule) {
      final m = entry.member;
      final c = m.component;
      final center = point(c.along + c.width / 2, c.offset, c.base + c.height / 2);
      final inclined = m.trackSlope != 0 || m.headSlope != 0 || m.strap != null || m.braceRise != 0;
      final dx = inclined ? m.length + c.width : c.width / 2;
      final dz = inclined ? m.length + c.height : c.height / 2;
      final dy = c.depth / 2;
      final radius = Vector(w.vertical ? dy : dx, w.vertical ? dx : dy, dz);
      items.push(Envelope(JunctionPart(w.id, c.id), center, radius, () -> {
        final stock = MachinedProfile.forMember(entry);
        defer stock.close();
        return stock.placed(MachinedProfile.toPlane(MemberPose.forWallMember(w, run.storey, m)).location());
      }));
    }
    for (pin in run.rivets) {
      final center = point(pin.x, pin.y, pin.z);
      final r = pin.grip() + pin.spec().headRadius + pin.spec().headHeight;
      items.push(Envelope(JunctionPart(w.id, pin.secondHost == "" ? pin.second : pin.first, pin.id), center,
        Vector(r, r, r), () -> {
          final stock = CassetteGeometry.rivet(pin);
          defer stock.close();
          return stock.placed(MachinedProfile.toPlane(MemberPose.forWallRivet(w, run.storey, pin)).location());
        }));
    }
    return items;
  }

  /** Check both sides of each affected junction, including unchanged neighbours. */
  public static function check(frame:ResolvedFraming, changed:Map<String, String>):Array<WallClash> {
    final hits:Array<WallClash>= [];
    final runs = [for (run in frame.walls) run.wall.id => run];
    final cache:Map<String, Array<Envelope>>= [];
    function release():Void for (list in cache) for (item in list) item.close();
    defer release();
    function parts(run:ResolvedWallFraming):Array<Envelope> {
      final found = cache.get(run.wall.id);
      if (found != null) return found;
      final items = envelopes(run);
      cache.set(run.wall.id, items);
      return items;
    }
    final seen:Map<String, Bool>= [];
    for (run in frame.walls) {
      if (changed.exists(run.wall.id)) {
        for (node in run.junctions) {
          for (contact in node.contacts) {
            final other = runs.get(contact.wall.id);
            if (other == null || other.wall.id == run.wall.id || other.storey.id != run.storey.id) continue;
            final key = run.wall.id + "/" + other.wall.id;
            if (seen.exists(key)) continue;
            seen.set(key, true);
            seen.set(other.wall.id + "/" + run.wall.id, true);
            final neighbours = parts(other);
            for (a in parts(run)) {
              for (b in neighbours) {
                if (a.touches(b)) {
                  final volume = SolidInterference.overlap(a.solid(), b.solid());
                  if (volume > 0) hits.push(WallClash(a.part, b.part, volume));
                }
              }
            }
          }
        }
      }
    }
    return hits;
  }
}
