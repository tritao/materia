package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.RoofSurface.RoofVertex;
import materia.bim.core.ServiceFrame;
import materia.framing.PurlinRoof.RoofSteelPart;

/** Posts and rails in one plane at the room side, so no pipe behind them needs a hole in the steel.
    Cleats, feet and fixings stay with the supplier. */
class ServiceFrameSteel {
  public final parts:Array<RoofSteelPart> = [];

  function new(public final spec:ServiceFrame, section:RoofSection) {
    final s = spec;
    final web = section.depth;
    // Unit vector out of the frame into the room.
    final out:RoofVertex = switch s.face {
      case North: {x: 0, y: 1, z: 0};
      case South: {x: 0, y: -1, z: 0};
      case East: {x: 1, y: 0, z: 0};
      case West: {x: -1, y: 0, z: 0};
    };
    // Outlines are swept along `along` with their web turned to the pipes.
    final along:RoofVertex = {x: out.y, y: -out.x, z: 0};
    final deep = section.width / 2;
    final front =
      (if (out.x + out.y > 0)(if (s.alongX()) s.y + s.depth else s.x + s.width) else if (s.alongX()) s.y else s.x)
      - (out.x + out.y) * deep;
    function at(u:Float, z:Float):RoofVertex return s.alongX() ? {x: s.x + u, y: front, z: s.elevation + z}
      : {x: front, y: s.y + u, z: s.elevation + z};
    final up:RoofVertex = {x: 0, y: 0, z: 1};
    final forward = along.x + along.y > 0;
    // A post's outline grows against the sweep direction of a rail.
    final posts = centres(s.run(), web, s.spacing);
    for (i => centre in posts) {
      parts.push(RoofSteelPart('${s.id}/post/${i + 1}', 'Post ${i + 1}', "post", section,
        at(centre + (forward ? web / 2 : -web / 2), 0), out, up, s.height));
    }
    final levels = [0.0];
    for (z in s.rails) levels.push(z);
    levels.push(s.height - web);
    for (row => z in levels) {
      for (i in 1...posts.length) {
        final left = posts[i - 1] + web / 2;
        final right = posts[i] - web / 2;
        parts.push(RoofSteelPart('${s.id}/rail/${row + 1}/$i', 'Rail ${row + 1}.$i', "rail", section,
          at(forward ? left : right, z), out, along, right - left));
      }
    }
  }

  static function centres(run:Float, web:Float, spacing:Float):Array<Float> {
    final clear = run - web;
    final bays = Math.max(1, Math.ceil(clear / spacing - 0.000001)).toInt();
    return [for (i in 0...bays + 1) web / 2 + clear * i / bays];
  }

  /** Room left for pipes between the steel and the back of the frame. */
  public function pipeSpace():Float return spec.reach() - parts[0].section.width;

  public function kg():Float {
    var sum = 0.0;
    for (p in parts) sum += p.kg();
    return sum;
  }

  /** Axis-aligned envelope of a member as low corner and size, for clash screening. */
  public static function box(p:RoofSteelPart):{low:Array<Float>, size:Array<Float>} {
    final up = {
      x: p.along.y * p.across.z - p.along.z * p.across.y,
      y: p.along.z * p.across.x - p.along.x * p.across.z,
      z: p.along.x * p.across.y - p.along.y * p.across.x
    };
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (v in p.section.outline) {
      for (t in [0.0, p.length]) {
        final q = [
          p.origin.x + p.across.x * v.y + up.x * v.z + p.along.x * t,
          p.origin.y + p.across.y * v.y + up.y * v.z + p.along.y * t,
          p.origin.z + p.across.z * v.y + up.z * v.z + p.along.z * t
        ];
        for (k in 0...3) {
          low[k] = Math.min(low[k], q[k]);
          high[k] = Math.max(high[k], q[k]);
        }
      }
    }
    return {low: low, size: [for (k in 0...3) high[k] - low[k]]};
  }

  static function build(spec:ServiceFrame):Result<ServiceFrameSteel, String> {
    if (!SteelPreset.studs().exists(p -> p.profile == spec.profile))
      return Err('Unknown stud profile ${spec.profile} on service frame #${spec.id}');
    final section = RoofSection.channel(spec.profile, spec.height);
    if (spec.run() < 2 * section.depth || spec.spacing < 2 * section.depth || spec.reach() <= section.width)
      return Err('Service frame #${spec.id} is too small for its profile');
    var floor = section.depth;
    for (z in spec.rails.concat([spec.height - section.depth.toInt()])) {
      if (z < floor) return Err('Rails on service frame #${spec.id} overlap or are out of order');
      floor = z + section.depth;
    }
    return Ok(ServiceFrameSteel(spec, section));
  }

  public static function check(building:Building):Result<Void, String> {
    for (spec in building.serviceFrames) _ = try build(spec);
    return Ok();
  }

  /** Frames of a building already accepted by `check`. */
  public static function resolve(building:Building):Array<ServiceFrameSteel>
    return [for (spec in building.serviceFrames) switch build(spec) {
      case Ok(steel): steel;
      case Err(error): throw Exception(error);
    }];
}
