package framingkit.geometry;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.GeneralRoofFraming;
import framingkit.GeneralRoofFraming.EndCut;
import framingkit.GeneralRoofFraming.RoofFrameMember;
import framingkit.GeneralRoofFraming.RoofMemberRole;
import framingkit.geometry.SolidClashReview.WorldBounds;

/** Validated cross-section dimensions for a `RoofFrameMember` in its local `MemberPose` frame. */
struct RoofMemberProfile {
  public final web:Float;
  public final flange:Float;
  public final lip:Float;
  public final thickness:Float;
  public final length:Float;
  public final track:Bool;
}

/** Built 3D CadKit/OCCT world solid paired with its originating `RoofFrameMember`. */
struct BuiltRoofMember {
  public final member:RoofFrameMember;
  public final solid:Part;
}

/** CadKit/OCCT 3D solid builder for headless `GeneralRoofFraming` members.
    In each member's local `MemberPose` frame, `x` spans `[-flange/2, +flange/2]` across the
    flange width, `y` spans `[0, length]` along the member axis, and `z` spans `[0, web]`
    along the structural depth (`pose.normal`). Plumb, mitre and compound-bevel end cuts
    trim cleanly inside `[0, length]`. */
class GeneralRoofGeometry {
  static inline final MAX_CUT_DEG = 75.0;
  static inline final CUT_ANGLE_EPS = 0.05;
  static final LOCAL_SWEEP_PLANE = new Plane(new Vector(), new Vector(0, 0, 1), new Vector(0, 1, 0));

  /** True when `role` uses a plain U-track section (zero return lip) rather than a lipped C-channel. */
  public static function isTrackRole(role:RoofMemberRole):Bool return switch role {
    case EaveTrack | RakeTrack | HighEaveTrack | DormerCheekTrack | DormerFrontTrack | DormerRoofTrack: true;
    default: false;
  };

  /** Validate and resolve the cross-section dimensions used to build `member`. */
  public static function profileOf(member:RoofFrameMember):Result<RoofMemberProfile, String> {
    final preset = member.preset;
    final web = preset.web;
    final flange = preset.flange;
    final thickness = preset.thickness;
    final track = isTrackRole(member.role);
    final lip = track ? 0.0 : preset.lip;
    final length = member.length;
    if (!finite(web) || !finite(flange) || !finite(lip) || !finite(thickness) || !finite(length))
      return Err('Non-finite dimensions on general roof member ${member.id}');
    if (thickness <= 0 || web <= 2 * thickness || flange <= 2 * thickness || length <= 1e-3)
      return Err('Invalid cross-section or length on general roof member ${member.id}');
    if (lip < 0 || (lip > 0 && (lip <= thickness || web <= 2 * lip)))
      return Err('Invalid lip dimension on general roof member ${member.id}');
    return Ok(new RoofMemberProfile(web, flange, lip, thickness, length, track));
  }

  /** Conservative world-space AABB for `member` derived directly from its `MemberPose` and section bounds. */
  public static function worldBounds(member:RoofFrameMember):Result<WorldBounds, String> {
    final p = try profileOf(member);
    return Ok(WorldBounds.fromPoseBox(member.pose, -p.flange / 2, p.flange / 2, 0.0, p.length, 0.0, p.web));
  }

  /** Deterministic representation key for IFC4 mesh deduplication across identical member shapes. */
  public static function geometryKey(member:RoofFrameMember):String {
    final preset = member.preset;
    final lip = isTrackRole(member.role) ? 0.0 : preset.lip;
    return [
      "general-roof",
      quant(preset.web),
      quant(preset.flange),
      quant(lip),
      quant(preset.thickness),
      quant(member.length),
      '${member.startCut.kind}',
      quant(member.startCut.plumbDeg),
      quant(member.startCut.bevelDeg),
      '${member.endCut.kind}',
      quant(member.endCut.plumbDeg),
      quant(member.endCut.bevelDeg)
    ].join("/");
  }

  /** Build the trimmed 3D OCCT solid for `member` in its local `MemberPose` coordinate frame. */
  public static function localSolid(member:RoofFrameMember):Result<Part, String> {
    final p = try profileOf(member);
    try {
      final outline = sectionOutline(p.web, p.flange, p.lip, p.thickness);
      final raw = Part.prism(outline, 0.0, p.length);
      defer raw.close();
      final placed = raw.placed(LOCAL_SWEEP_PLANE.location());
      final cut = applyEndCuts(placed, p, member.startCut, member.endCut);
      final volume = cut.volume();
      if (!volume.isFinite() || volume <= 0 || cut.solidCount() != 1) {
        cut.close();
        return Err('Invalid solid geometry for general roof member ${member.id} (volume=$volume)');
      }
      return Ok(cut);
    } catch (error:Exception) {
      return Err('Failed to build general roof solid for ${member.id}: ${error.message}');
    }
  }

  /** Build the trimmed 3D OCCT solid for `member` placed in building world coordinates via `member.pose`. */
  public static function solid(member:RoofFrameMember):Result<Part, String> {
    final local = try localSolid(member);
    defer local.close();
    try {
      final world = local.placed(MachinedProfile.toPlane(member.pose).location());
      final volume = world.volume();
      if (!volume.isFinite() || volume <= 0 || world.solidCount() != 1) {
        world.close();
        return Err('Invalid world solid for general roof member ${member.id} (volume=$volume)');
      }
      return Ok(world);
    } catch (error:Exception) {
      return Err('Failed to place general roof solid for ${member.id}: ${error.message}');
    }
  }

  /** Build world-coordinate OCCT solids for every member in `framing`. Cleans up all solids on error. */
  public static function buildAll(framing:GeneralRoofFraming):Result<Array<BuiltRoofMember>, String> {
    final built:Array<BuiltRoofMember> = [];
    for (member in framing.members) {
      switch solid(member) {
        case Ok(part):
          built.push(new BuiltRoofMember(member, part));
        case Err(reason):
          for (item in built) item.solid.close();
          return Err(reason);
      }
    }
    return Ok(built);
  }

  /** Close an array of built roof members. */
  public static function closeAll(items:Array<BuiltRoofMember>):Void {
    for (item in items) item.solid.close();
  }

  static function applyEndCuts(stock:Part, p:RoofMemberProfile, startCut:EndCut, endCut:EndCut):Part {
    final startTan = cutTangents(startCut);
    final endTan = cutTangents(endCut);
    var sx = startTan.tx, sz = startTan.tz;
    var ex = endTan.tx, ez = endTan.tz;
    if (sx == 0 && sz == 0 && ex == 0 && ez == 0) return stock;

    // Ensure opposing end cuts never cross on short jack rafters or dormer studs.
    final worstLoss = Math.max(sx, ex) * p.flange + Math.max(sz, ez) * p.web;
    final minKeep = Math.min(p.length * 0.25, 10.0);
    if (worstLoss > p.length - minKeep && worstLoss > 1e-9) {
      final scale = Math.max(0.0, (p.length - minKeep) / worstLoss);
      sx *= scale;
      sz *= scale;
      ex *= scale;
      ez *= scale;
    }

    final span = 2.0 * (p.length + p.web + p.flange + 200.0);
    var current = stock;
    if (sx > 0 || sz > 0) {
      final halfSpace = makeHalfSpace(new Vector(-p.flange / 2, 0.0, 0.0), new Vector(-sx, 1.0, -sz), span);
      defer halfSpace.close();
      final next = try current.intersect(halfSpace) catch (error:Exception) {
        current.close();
        throw error;
      };
      current.close();
      current = next;
    }
    if (ex > 0 || ez > 0) {
      final halfSpace = makeHalfSpace(new Vector(p.flange / 2, p.length, p.web), new Vector(ex, -1.0, ez), span);
      defer halfSpace.close();
      final next = try current.intersect(halfSpace) catch (error:Exception) {
        current.close();
        throw error;
      };
      current.close();
      current = next;
    }
    final refined = try current.refined() catch (error:Exception) {
      current.close();
      throw error;
    };
    current.close();
    return refined;
  }

  static function makeHalfSpace(origin:Vector, inwardNormal:Vector, span:Float):Part {
    final plane = Plane.normalTo(origin, inwardNormal);
    final blank = Part.box(span, span, span, Center, Center, Min);
    defer blank.close();
    return blank.placed(plane.location());
  }

  static function cutTangents(cut:EndCut):{tx:Float, tz:Float} {
    return switch cut.kind {
      case Square: {tx: 0.0, tz: 0.0};
      case Plumb: {tx: 0.0, tz: tanDeg(cut.plumbDeg)};
      case Mitre: {tx: tanDeg(cut.bevelDeg), tz: 0.0};
      case CompoundBevel: {tx: tanDeg(cut.bevelDeg), tz: tanDeg(cut.plumbDeg)};
    };
  }

  static function tanDeg(deg:Float):Float {
    final a = Math.abs(deg);
    if (!a.isFinite() || a < CUT_ANGLE_EPS) return 0.0;
    return Math.tan(Math.min(a, MAX_CUT_DEG) * Math.PI / 180.0);
  }

  /** Counterclockwise C-channel or U-track outline in `(u = z, v = x)` local sweep coordinates. */
  static function sectionOutline(web:Float, flange:Float, lip:Float, thickness:Float):Array<Vector> {
    final half = flange / 2;
    final t = thickness;
    if (lip <= 0) {
      return [
        new Vector(0, -half),
        new Vector(web, -half),
        new Vector(web, half),
        new Vector(web - t, half),
        new Vector(web - t, -half + t),
        new Vector(t, -half + t),
        new Vector(t, half),
        new Vector(0, half)
      ];
    }
    return [
      new Vector(0, -half),
      new Vector(web, -half),
      new Vector(web, half),
      new Vector(web - lip, half),
      new Vector(web - lip, half - t),
      new Vector(web - t, half - t),
      new Vector(web - t, -half + t),
      new Vector(t, -half + t),
      new Vector(t, half - t),
      new Vector(lip, half - t),
      new Vector(lip, half),
      new Vector(0, half)
    ];
  }

  static function finite(v:Float):Bool return v.isFinite();

  static function quant(v:Float):String return '${Math.ffloor(v * 1e4 + 0.5)}';
}
