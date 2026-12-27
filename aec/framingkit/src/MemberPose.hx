package framingkit;

import bimkit.core.RoofSurface.RoofVertex;
import bimkit.core.Slab;
import bimkit.core.Storey;
import bimkit.core.Wall;
import framingkit.ConnectionPattern.Rivet;
import framingkit.PurlinRoof.RoofSteelPart;
import framingkit.ResolvedFraming.ResolvedFloorFraming;
import framingkit.SteelFraming.CutMember;

/** Pure 3D vector in millimetres for headless framing poses and topology. */
struct Vec3 implements Equatable {
  public static final ZERO = new Vec3(0, 0, 0);
  public static final X = new Vec3(1, 0, 0);
  public static final Y = new Vec3(0, 1, 0);
  public static final Z = new Vec3(0, 0, 1);

  public final x:Float;
  public final y:Float;
  public final z:Float;

  public function new(x:Float = 0, y:Float = 0, z:Float = 0) {
    this.x = x;
    this.y = y;
    this.z = z;
  }

  public static function fromVertex(v:RoofVertex):Vec3 return new Vec3(v.x, v.y, v.z);

  public function toVertex():RoofVertex return {x: x, y: y, z: z};

  public function add(other:Vec3):Vec3 return new Vec3(x + other.x, y + other.y, z + other.z);

  public function subtract(other:Vec3):Vec3 return new Vec3(x - other.x, y - other.y, z - other.z);

  public function scale(factor:Float):Vec3 return new Vec3(x * factor, y * factor, z * factor);

  public function dot(other:Vec3):Float return x * other.x + y * other.y + z * other.z;

  public function cross(other:Vec3):Vec3
    return new Vec3(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x);

  public function length():Float return Math.sqrt(x * x + y * y + z * z);

  public function normalized():Vec3 {
    final len = length();
    if (!len.isFinite() || len < 1e-12) throw new Exception("Cannot normalize zero-length pose vector");
    return new Vec3(x / len, y / len, z / len);
  }
}

/** Right-handed local-to-world frame for framing members, fasteners and roof faces.
    For standard channel profiles, xDirection runs across the web, yDirection runs
    along the member station axis, and normal runs up the flange. */
struct MemberPose implements Equatable {
  public final origin:Vec3;
  public final xDirection:Vec3;
  public final yDirection:Vec3;
  public final normal:Vec3;

  public function new(origin:Vec3, xDirection:Vec3, normal:Vec3) {
    this.origin = origin;
    this.xDirection = xDirection.normalized();
    this.normal = normal.normalized();
    if (Math.abs(this.xDirection.dot(this.normal)) > 1e-10)
      throw new Exception("Member pose axes must be perpendicular");
    yDirection = this.normal.cross(this.xDirection).normalized();
  }

  public static function xy():MemberPose return new MemberPose(Vec3.ZERO, Vec3.X, Vec3.Z);

  /** Right-handed world pose for a member swept from `start` to `end` with flange normal
      aligned to `normalHint` (projected perpendicular to the member axis). */
  public static function fromSegment(start:Vec3, end:Vec3, normalHint:Vec3):MemberPose {
    final dir = end.subtract(start).normalized();
    var rawNormal = normalHint.subtract(dir.scale(normalHint.dot(dir)));
    if (rawNormal.length() < 1e-9) {
      final fallback = Math.abs(dir.z) < 0.9 ? Vec3.Z : Vec3.X;
      rawNormal = fallback.subtract(dir.scale(fallback.dot(dir)));
    }
    final n = rawNormal.normalized();
    final across = dir.cross(n).normalized();
    return new MemberPose(start, across, n);
  }

  public function toWorld(local:Vec3):Vec3
    return origin.add(xDirection.scale(local.x)).add(yDirection.scale(local.y)).add(normal.scale(local.z));

  public function toLocal(world:Vec3):Vec3 {
    final v = world.subtract(origin);
    return new Vec3(v.dot(xDirection), v.dot(yDirection), v.dot(normal));
  }

  public function translated(delta:Vec3):MemberPose return new MemberPose(origin.add(delta), xDirection, normal);

  /** Orient a profile about the centre of its nominal box in a wall or horizontal frame. */
  public static function placement(web:Float, flange:Float, length:Float, horizontal:Bool, flipped:Bool,
      verticalWall:Bool, floor:Bool = false):MemberPose {
    final along = verticalWall ? Vec3.Y : Vec3.X;
    final up = floor ? Vec3.Y : Vec3.Z;
    final station = horizontal ? along : up;
    final normal = (horizontal ? up : along).scale(flipped ? -1 : 1);
    final across = station.cross(normal);
    final origin = across.scale(-web / 2).add(station.scale(-length / 2)).add(normal.scale(-flange / 2));
    return new MemberPose(origin, across, normal);
  }

  /** Local pose of any cut member about its nominal centre, including raking tracks,
      diagonal braces, tension straps, opening headers, block clips and folded sheets. */
  public static function forMember(member:CutMember, verticalWall:Bool = false):MemberPose {
    final item = member.component;
    final section = item.section ?? throw new Exception('Missing section for ${item.id}');
    final line = member.strap;
    if (line != null) {
      final along = verticalWall ? Vec3.Y : Vec3.X;
      return new MemberPose(Vec3.ZERO, along.scale(line.dx).add(Vec3.Z.scale(line.dz)),
        Vec3.Z.scale(line.dx).add(along.scale(-line.dz)));
    }
    if (member.role == "opening-header")
      return placement(item.width, item.height, member.length, true, true, true);
    if (member.role == "block-clip")
      return new MemberPose(Vec3.ZERO, verticalWall ? Vec3.X.scale(-1) : Vec3.Y, Vec3.Z);
    if (member.sheetPiece != null) return xy();
    if (member.braceRise != 0) {
      final dx = member.braceRun() / member.length;
      final dz = member.braceRise / member.length;
      final axis = new Vec3(dx, 0, dz);
      final side = new Vec3(dz, 0, -dx);
      final web = axis.cross(side);
      return new MemberPose(web.scale(-item.depth / 2).add(axis.scale(-member.length / 2))
        .add(side.scale(-item.width / 2)), web, side);
    }
    if (member.trackSlope == 0) {
      return placement(item.depth, section.horizontal ? item.height : item.width,
        member.length, section.horizontal, section.flipped, verticalWall,
        member.role == "joist" || member.role == "rim-track");
    }
    final along = verticalWall ? Vec3.Y : Vec3.X;
    final cosine = 1 / member.trackFactor();
    final sine = member.trackSlope * cosine;
    final station = along.scale(cosine).add(Vec3.Z.scale(sine));
    final normal = along.scale(sine).add(Vec3.Z.scale(-cosine));
    final across = station.cross(normal);
    return new MemberPose(across.scale(-item.depth / 2).add(station.scale(-member.length / 2)), across, normal);
  }

  /** Local fastener frame with its normal along the installed pin axis. */
  public static function forRivet(r:Rivet):MemberPose
    return new MemberPose(Vec3.ZERO, r.dx == 0 ? Vec3.X : Vec3.Y, new Vec3(r.dx, r.dy, r.dz));

  /** World frame of a swept purlin, girder, post or ceiling carrier section. */
  public static function forPurlin(part:RoofSteelPart):MemberPose
    return new MemberPose(Vec3.fromVertex(part.origin), Vec3.fromVertex(part.across), Vec3.fromVertex(part.along));

  static function wallTurn(vertical:Bool, v:Vec3):Vec3 return vertical ? new Vec3(-v.y, v.x, v.z) : v;

  /** Map a wall-local point (along, across, elevation) into building coordinates. */
  public static function wallPoint(wall:Wall, storey:Storey, x:Float, y:Float, z:Float):Vec3
    return new Vec3(wall.vertical ? wall.x - y : wall.left() + x,
      wall.vertical ? wall.bottom() + x : wall.y + y, storey.elevation + z);

  /** Map a wall-local pose about `origin` into building coordinates. */
  public static function wallWorld(origin:Vec3, vertical:Bool, local:MemberPose):MemberPose
    return new MemberPose(origin.add(wallTurn(vertical, local.origin)), wallTurn(vertical, local.xDirection),
      wallTurn(vertical, local.normal));

  /** Building-coordinate pose of a wall framing member. */
  public static function forWallMember(wall:Wall, storey:Storey, member:CutMember):MemberPose {
    final c = member.component;
    final center = wallPoint(wall, storey, member.centerX(), c.offset, member.centerZ());
    return wallWorld(center, wall.vertical, forMember(member, false));
  }

  /** Building-coordinate pose of a wall rivet. */
  public static function forWallRivet(wall:Wall, storey:Storey, rivet:Rivet):MemberPose
    return wallWorld(wallPoint(wall, storey, rivet.x, rivet.y, rivet.z), wall.vertical, forRivet(rivet));

  /** Rotate a cassette-local vector into building orientation. */
  public static function cassetteRotate(unit:RoofCassette, v:Vec3):Vec3
    return new Vec3(v.x * unit.x.x + v.y * unit.y.x + v.z * unit.normal.x,
      v.x * unit.x.y + v.y * unit.y.y + v.z * unit.normal.y,
      v.y * unit.y.z + v.z * unit.normal.z);

  /** Orient a cassette-local pose into building orientation. */
  public static function cassetteOrient(unit:RoofCassette, pose:MemberPose):MemberPose
    return new MemberPose(cassetteRotate(unit, pose.origin), cassetteRotate(unit, pose.xDirection),
      cassetteRotate(unit, pose.normal));

  /** Axis-aligned world extent of a cassette-local box. */
  public static function cassetteSize(unit:RoofCassette, length:Float, width:Float, height:Float):Vec3
    return new Vec3(Math.abs(unit.x.x) * length + Math.abs(unit.y.x) * width + Math.abs(unit.normal.x) * height,
      Math.abs(unit.x.y) * length + Math.abs(unit.y.y) * width + Math.abs(unit.normal.y) * height,
      unit.y.z * width + unit.normal.z * height);

  /** Building-coordinate pose of a roof cassette member. */
  public static function forCassetteMember(unit:RoofCassette, member:CutMember):MemberPose {
    final c = member.component;
    final center = Vec3.fromVertex(unit.point(member.centerX(), c.offset,
      member.centerZ() - unit.roof.spec.thickness));
    return cassetteOrient(unit, forMember(member, false)).translated(center);
  }

  /** Building-coordinate pose of a roof cassette rivet. */
  public static function forCassetteRivet(unit:RoofCassette, rivet:Rivet):MemberPose {
    final center = Vec3.fromVertex(unit.point(rivet.x, rivet.y, rivet.z - unit.roof.spec.thickness));
    return cassetteOrient(unit, forRivet(rivet)).translated(center);
  }

  static function horizontalRotate(v:Vec3):Vec3 return new Vec3(v.y, -v.x, v.z);

  /** Turn a horizontal-panel pose from Y-span shop coordinates to X-span plan coordinates. */
  public static function horizontalAxes(pose:MemberPose):MemberPose
    return new MemberPose(horizontalRotate(pose.origin), horizontalRotate(pose.xDirection),
      horizontalRotate(pose.normal));

  /** Place a shop-coordinate pose inside a floor or ceiling panel, turning it when `panel.turned` is set. */
  public static function horizontalPlace(panel:Slab, pose:MemberPose):MemberPose {
    if (!panel.turned) return pose;
    final r = horizontalAxes(pose);
    return new MemberPose(r.origin.add(new Vec3(0, panel.part.depth, 0)), r.xDirection, r.normal);
  }

  /** Building-coordinate pose of a floor or ceiling framing member. */
  public static function forFloorMember(floor:ResolvedFloorFraming, member:CutMember):MemberPose {
    final panel = floor.panel, c = member.component, lattice = member.lattice;
    final center = new Vec3(panel.part.x + panel.planX(member.centerX(), lattice ? c.offset : c.base + c.height / 2),
      panel.part.y + panel.planY(member.centerX(), lattice ? c.offset : c.base + c.height / 2),
      panel.base(floor.storey.elevation) + (lattice ? member.centerZ() : c.depth / 2));
    final local = forMember(member, false);
    return (panel.turned ? horizontalAxes(local) : local).translated(center);
  }
}
