package materia.framing.geometry;

import materia.bim.core.Building;
import materia.bim.core.ServiceBox;
import materia.cad.modeling.Part;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.FramingMachining.OperationKind;
import materia.framing.GeneralRoofFraming;
import materia.framing.GeneralRoofFraming.RoofFrameMember;
import materia.framing.MemberPose;
import materia.framing.MemberPose.Vec3;
import materia.framing.PieceIdentity;
import materia.framing.PurlinRoof.RoofSteelPart;
import materia.framing.ResolvedFraming;
import materia.framing.ResolvedFraming.ResolvedWallFraming;
import std.text.StringBuilder;

/** Axis-aligned bounding box in building world coordinates (mm). */
struct WorldBounds implements Equatable {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;

  public function overlaps(other:WorldBounds, margin:Float = 0):Bool
    return minX < other.maxX + margin && maxX + margin > other.minX
      && minY < other.maxY + margin && maxY + margin > other.minY
      && minZ < other.maxZ + margin && maxZ + margin > other.minZ;

  public function sizeX():Float return Math.max(0, maxX - minX);

  public function sizeY():Float return Math.max(0, maxY - minY);

  public function sizeZ():Float return Math.max(0, maxZ - minZ);

  public function minExtent():Float return Math.min(sizeX(), Math.min(sizeY(), sizeZ()));

  public function maxExtent():Float return Math.max(sizeX(), Math.max(sizeY(), sizeZ()));

  public static function fromCadBounds(bounds:CadKit.Bounds):WorldBounds {
    final lo = bounds.get_min();
    final hi = bounds.get_max();
    return WorldBounds(lo.get_x(), lo.get_y(), lo.get_z(), hi.get_x(), hi.get_y(), hi.get_z());
  }

  /** Exact world AABB of a local box transformed by `pose`. */
  public static function fromPoseBox(pose:MemberPose, lx0:Float, lx1:Float, ly0:Float, ly1:Float, lz0:Float,
      lz1:Float):WorldBounds {
    final center = pose.toWorld(Vec3((lx0 + lx1) / 2, (ly0 + ly1) / 2, (lz0 + lz1) / 2));
    final hx = Math.abs(lx1 - lx0) / 2;
    final hy = Math.abs(ly1 - ly0) / 2;
    final hz = Math.abs(lz1 - lz0) / 2;
    final rx = Math.abs(pose.xDirection.x) * hx + Math.abs(pose.yDirection.x) * hy + Math.abs(pose.normal.x) * hz;
    final ry = Math.abs(pose.xDirection.y) * hx + Math.abs(pose.yDirection.y) * hy + Math.abs(pose.normal.y) * hz;
    final rz = Math.abs(pose.xDirection.z) * hx + Math.abs(pose.yDirection.z) * hy + Math.abs(pose.normal.z) * hz;
    return WorldBounds(center.x - rx, center.y - ry, center.z - rz, center.x + rx, center.y + ry, center.z + rz);
  }
}

/** 3D solid geometry for a service pipe, conduit, rectangular duct or equipment enclosure (world mm). */
enum ServiceShape {
  /** Circular pipe, conduit or round duct spanning `start` to `end` with outer `diameter`. */
  Pipe(start:Vec3, end:Vec3, diameter:Float);
  /** Axis-aligned rectangular box or service enclosure with min corner `origin` and positive `size`. */
  Box(origin:Vec3, size:Vec3);
  /** Rectangular duct or tray centred on segment `start..end`, cross-section `width` x `height`, optional `up`. */
  Duct(start:Vec3, end:Vec3, width:Float, height:Float, up:Null<Vec3>);
  /** Arbitrarily oriented box centred on `pose` spanning `[-size/2, +size/2]` along each pose axis. */
  OrientedBox(pose:MemberPose, size:Vec3);
}

/** Optional segment, system, label, and level metadata for `ServiceVolume` factories. */
typedef ServiceMeta = {
  ?segment:Int,
  ?system:String,
  ?label:String,
  ?level:String
}

/** Rectangular duct cross-section dimensions and optional up-axis hint. */
typedef DuctSection = {
  width:Float,
  height:Float,
  ?up:Vec3
}

/** Framing member identity fields for `SolidClashReview.profileTarget`. */
typedef FramingMemberIdentity = {
  pieceId:String,
  storeyId:String,
  hostId:String,
  memberId:String,
  role:String
}

/** Channel cross-section dimensions and length for `SolidClashReview.profileTarget`. */
typedef ProfileDimensions = {
  web:Float,
  flange:Float,
  lip:Float,
  thickness:Float,
  length:Float
}

/** A service segment or enclosure screened against machined steel framing solids. */
struct ServiceVolume {
  public final id:String;
  public final segment:Int;
  public final system:String;
  public final label:String;
  public final shape:ServiceShape;
  public final level:String = "";

  public static function pipe(id:String, start:Vec3, end:Vec3, diameter:Float, ?meta:ServiceMeta):ServiceVolume
    return ServiceVolume(id, meta?.segment ?? 1, meta?.system ?? "", meta?.label ?? "", Pipe(start, end, diameter),
      meta?.level ?? "");

  public static function box(id:String, origin:Vec3, size:Vec3, segment:Int = 0, system:String = "",
      label:String = "", level:String = ""):ServiceVolume
    return ServiceVolume(id, segment, system, label, Box(origin, size), level);

  public static function duct(id:String, start:Vec3, end:Vec3, section:DuctSection, ?meta:ServiceMeta):ServiceVolume
    return ServiceVolume(id, meta?.segment ?? 1, meta?.system ?? "", meta?.label ?? "",
      Duct(start, end, section.width, section.height, section.up), meta?.level ?? "");

  public static function orientedBox(id:String, pose:MemberPose, size:Vec3, segment:Int = 0, system:String = "",
      label:String = "", level:String = ""):ServiceVolume
    return ServiceVolume(id, segment, system, label, OrientedBox(pose, size), level);

  public static function fromServiceBox(box:ServiceBox):ServiceVolume
    return ServiceVolume(box.id, 0, box.spaces > 0 ? "electrical" : "telecom", box.label,
      Box(Vec3(box.x, box.y, box.z), Vec3(box.width, box.depth, box.height)), box.level);
}

/** Source specification for a framing member solid in world coordinates. */
enum FramingSolidKind {
  Schedule(entry:MemberSchedule, pose:MemberPose);
  Profile(web:Float, flange:Float, lip:Float, thickness:Float, length:Float,
    operations:Array<MachiningOperation>, pose:MemberPose);
  RoofSteel(part:RoofSteelPart);
  GeneralRoofMember(member:RoofFrameMember);
}

/** One steel framing member eligible for broadphase + exact solid clash review. */
struct FramingSolidSpec {
  public final pieceId:String;
  public final storeyId:String;
  public final hostId:String;
  public final memberId:String;
  public final role:String;
  public final kind:FramingSolidKind;
}

/** Configuration for a solid clash review run. */
struct SolidClashOptions {
  public final volumeTolerance:Float = 0.000001;
  public final broadphaseMargin:Float = 0.0;
  public final includeWalls:Bool = true;
  public final includeFloors:Bool = true;
  public final includeCassettes:Bool = true;
  public final includeGeneralRoofs:Bool = true;
  public final includePurlins:Bool = true;
  public final includeServiceFrames:Bool = true;
  /** Confirm cleared broadphase pairs near machining ops against the unmachined blank. */
  public final verifyMachiningClearance:Bool = true;
}

/** A confirmed solid-vs-solid intersection between a service volume and a machined framing member. */
struct SolidClash {
  public final serviceId:String;
  public final serviceSegment:Int;
  public final serviceSystem:String;
  public final pieceId:String;
  public final storeyId:String;
  public final hostId:String;
  public final memberId:String;
  public final memberRole:String;
  public final volumeMm3:Float;
  public final penetrationMm:Float;
  public final bounds:WorldBounds;

  public function key():String return '$serviceId#$serviceSegment vs $pieceId';

  public function detail():String {
    final vol = volumeMm3.roundTo(3);
    final pen = penetrationMm.roundTo(3);
    return '${key()} ($vol mm3, penetration $pen mm)';
  }
}

/** A broadphase overlap cleared by machining (e.g. a punched service hole, web notch, lip notch or chamfer). */
struct MachiningClearance {
  public final serviceId:String;
  public final serviceSegment:Int;
  public final serviceSystem:String;
  public final pieceId:String;
  public final storeyId:String;
  public final hostId:String;
  public final memberId:String;
  public final memberRole:String;
  public final operations:Array<OperationKind>;
  public final clearedVolumeMm3:Float;

  public function key():String return '$serviceId#$serviceSegment cleared $pieceId';
}

/** Full result of a two-phase broadphase AABB + exact OCCT solid clash review. */
struct SolidClashReport {
  public final clashes:Array<SolidClash>;
  public final clearedByMachining:Array<MachiningClearance>;
  public final memberCount:Int;
  public final serviceCount:Int;
  public final broadphasePairs:Int;
  public final broadphaseOnly:Int;
  public final builtMemberSolids:Int;
  public final builtServiceSolids:Int;

  public function summary():String
    return 'Solid clash review: ${clashes.length} clashes, ${clearedByMachining.length} cleared by machining, '
      + '$broadphaseOnly cleared by profile ($broadphasePairs broadphase pairs across $memberCount members and '
      + '$serviceCount services; built $builtMemberSolids member solids and $builtServiceSolids service solids)';

  public function clashesCsv():String {
    final out = StringBuilder();
    out.append("service_id,segment,system,piece_id,storey_id,host_id,member_id,role,volume_mm3,penetration_mm,"
      + "min_x_mm,min_y_mm,min_z_mm,max_x_mm,max_y_mm,max_z_mm\r\n");
    for (c in clashes) {
      final b = c.bounds;
      out.append(SolidClashReview.csvField(c.serviceId));
      out.append(',${c.serviceSegment},');
      out.append(SolidClashReview.csvField(c.serviceSystem));
      out.append(',');
      out.append(SolidClashReview.csvField(c.pieceId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.storeyId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.hostId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.memberId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.memberRole));
      out.append(',${SolidClashReview.round3(c.volumeMm3)},${SolidClashReview.round3(c.penetrationMm)}');
      out.append(',${SolidClashReview.round3(b.minX)},${SolidClashReview.round3(b.minY)}');
      out.append(',${SolidClashReview.round3(b.minZ)},${SolidClashReview.round3(b.maxX)}');
      out.append(',${SolidClashReview.round3(b.maxY)},${SolidClashReview.round3(b.maxZ)}\r\n');
    }
    return out.toString();
  }

  public function csv():String {
    final out = StringBuilder();
    out.append("status,service_id,segment,system,piece_id,storey_id,host_id,member_id,role,volume_mm3,penetration_mm,"
      + "cleared_volume_mm3,operations,min_x_mm,min_y_mm,min_z_mm,max_x_mm,max_y_mm,max_z_mm\r\n");
    for (c in clashes) {
      final b = c.bounds;
      out.append("clash,");
      out.append(SolidClashReview.csvField(c.serviceId));
      out.append(',${c.serviceSegment},');
      out.append(SolidClashReview.csvField(c.serviceSystem));
      out.append(',');
      out.append(SolidClashReview.csvField(c.pieceId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.storeyId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.hostId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.memberId));
      out.append(',');
      out.append(SolidClashReview.csvField(c.memberRole));
      out.append(',${SolidClashReview.round3(c.volumeMm3)},${SolidClashReview.round3(c.penetrationMm)},0,');
      out.append(',${SolidClashReview.round3(b.minX)},${SolidClashReview.round3(b.minY)}');
      out.append(',${SolidClashReview.round3(b.minZ)},${SolidClashReview.round3(b.maxX)}');
      out.append(',${SolidClashReview.round3(b.maxY)},${SolidClashReview.round3(b.maxZ)}\r\n');
    }
    for (m in clearedByMachining) {
      final ops = [for (op in m.operations)(op:String)].join(" ");
      out.append("cleared_by_machining,");
      out.append(SolidClashReview.csvField(m.serviceId));
      out.append(',${m.serviceSegment},');
      out.append(SolidClashReview.csvField(m.serviceSystem));
      out.append(',');
      out.append(SolidClashReview.csvField(m.pieceId));
      out.append(',');
      out.append(SolidClashReview.csvField(m.storeyId));
      out.append(',');
      out.append(SolidClashReview.csvField(m.hostId));
      out.append(',');
      out.append(SolidClashReview.csvField(m.memberId));
      out.append(',');
      out.append(SolidClashReview.csvField(m.memberRole));
      out.append(',0,0,${SolidClashReview.round3(m.clearedVolumeMm3)},');
      out.append(SolidClashReview.csvField(ops));
      out.append(",0,0,0,0,0,0\r\n");
    }
    return out.toString();
  }
}

private struct MachiningProfileMetrics {
  public final pose:MemberPose;
  public final web:Float;
  public final flange:Float;
  public final lip:Float;
  public final thickness:Float;
  public final operations:Array<MachiningOperation>;
}

private class CachedMember {
  var machined:Null<Part>;
  var unmachined:Null<Part>;

  public function new(public final spec:FramingSolidSpec, public final bounds:WorldBounds,
      public final metrics:Null<MachiningProfileMetrics>) {}

  public function hasBuiltMachined():Bool return machined != null;

  public function machinedSolid():Part {
    final existing = machined;
    if (existing != null) return existing;
    final built = build(false);
    machined = built;
    return built;
  }

  public function unmachinedSolid():Part {
    final existing = unmachined;
    if (existing != null) return existing;
    final built = build(true);
    unmachined = built;
    return built;
  }

  static function placeUnnamed(stock:Part, pose:MemberPose):Part {
    defer stock.close();
    final placed = stock.placed(MachinedProfile.toPlane(pose).location());
    defer placed.close();
    return placed.withoutNames();
  }

  function build(plain:Bool):Part {
    switch spec.kind {
      case Schedule(entry, pose):
        return placeUnnamed(MachinedProfile.forMember(plain ? MemberSchedule(entry.member, []) : entry), pose);
      case Profile(web, flange, lip, thickness, length, operations, pose):
        return placeUnnamed(MachinedProfile.build(web, flange, lip, thickness, length, plain ? [] : operations), pose);
      case RoofSteel(part):
        final raw = PurlinGeometry.solid(part);
        defer raw.close();
        return raw.withoutNames();
      case GeneralRoofMember(member):
        final raw = switch GeneralRoofGeometry.solid(member) {
          case Ok(part): part;
          case Err(reason): throw Exception(reason);
        };
        defer raw.close();
        return raw.withoutNames();
    }
  }

  public function close():Void {
    final m = machined;
    if (m != null) {
      m.close();
      machined = null;
    }
    final u = unmachined;
    if (u != null) {
      u.close();
      unmachined = null;
    }
  }
}

private class CachedService {
  var solid:Null<Part>;

  public function new(public final volume:ServiceVolume, public final bounds:WorldBounds, final buildFn:() -> Part) {}

  public function hasBuiltSolid():Bool return solid != null;

  public function part():Part {
    final existing = solid;
    if (existing != null) return existing;
    final raw = buildFn();
    defer raw.close();
    final unnamed = raw.withoutNames();
    solid = unnamed;
    return unnamed;
  }

  public function close():Void {
    final s = solid;
    if (s != null) {
      s.close();
      solid = null;
    }
  }
}

/** Two-phase broadphase AABB + exact CadKit/OCCT solid clash checker for services against machined steel framing. */
class SolidClashReview {
  public static function serviceBoxVolumes(building:Building):Array<ServiceVolume>
    return [for (box in building.serviceBoxes) ServiceVolume.fromServiceBox(box)];

  public static function profileTarget(identity:FramingMemberIdentity, dims:ProfileDimensions,
      operations:Array<MachiningOperation>, pose:MemberPose):FramingSolidSpec
    return FramingSolidSpec(identity.pieceId, identity.storeyId, identity.hostId, identity.memberId, identity.role,
      Profile(dims.web, dims.flange, dims.lip, dims.thickness, dims.length, operations, pose));

  public static function wallTargets(run:ResolvedWallFraming):Array<FramingSolidSpec>
    return [for (entry in run.schedule) FramingSolidSpec(entry.member.pieceId(run.storey.id, run.wall.id),
      run.storey.id,
      run.wall.id,
      entry.member.component.id,
      entry.member.role,
      Schedule(entry, MemberPose.forWallMember(run.wall, run.storey, entry.member)))];

  public static function generalRoofTargets(roof:GeneralRoofFraming):Array<FramingSolidSpec>
    return [for (member in roof.members) FramingSolidSpec(member.pieceId(roof.roof.spec.level, roof.id),
      roof.roof.spec.level,
      roof.id,
      member.id,
      member.role,
      GeneralRoofMember(member))];

  public static function frameTargets(frame:ResolvedFraming, ?options:SolidClashOptions):Array<FramingSolidSpec> {
    final cfg = options ?? SolidClashOptions();
    final targets:Array<FramingSolidSpec> = [];
    if (cfg.includeWalls) {
      for (run in frame.walls) {
        for (target in wallTargets(run)) targets.push(target);
      }
    }
    if (cfg.includeFloors) {
      for (floor in frame.floors) {
        for (entry in floor.schedule) {
          targets.push(FramingSolidSpec(entry.member.pieceId(floor.storey.id, floor.panel.id),
            floor.storey.id,
            floor.panel.id,
            entry.member.component.id,
            entry.member.role,
            Schedule(entry, MemberPose.forFloorMember(floor, entry.member))));
        }
      }
    }
    if (cfg.includeCassettes) {
      for (unit in frame.cassettes) {
        for (entry in unit.schedule) {
          targets.push(FramingSolidSpec(entry.member.pieceId(unit.roof.spec.level, unit.id),
            unit.roof.spec.level,
            unit.id,
            entry.member.component.id,
            entry.member.role,
            Schedule(entry, MemberPose.forCassetteMember(unit, entry.member))));
        }
      }
    }
    if (cfg.includeGeneralRoofs) {
      for (roof in frame.generalRoofs) {
        for (target in generalRoofTargets(roof)) targets.push(target);
      }
    }
    if (cfg.includePurlins) {
      for (roof in frame.purlins) {
        for (part in roof.parts) {
          targets.push(FramingSolidSpec(part.pieceId(roof.roof.spec.level, roof.roof.spec.id),
            roof.roof.spec.level,
            roof.roof.spec.id,
            part.id,
            part.role,
            RoofSteel(part)));
        }
      }
    }
    if (cfg.includeServiceFrames) {
      for (made in frame.serviceFrames) {
        for (part in made.parts) {
          targets.push(FramingSolidSpec(PieceIdentity.serviceSteel(made.spec.level, made.spec.id, part.id),
            made.spec.level,
            made.spec.id,
            part.id,
            part.role,
            RoofSteel(part)));
        }
      }
    }
    return targets;
  }

  public static function checkFrame(frame:ResolvedFraming, services:Array<ServiceVolume>,
      ?options:SolidClashOptions):Result<SolidClashReport, String>
    return check(frameTargets(frame, options), services, options);

  public static function checkWall(run:ResolvedWallFraming, services:Array<ServiceVolume>,
      ?options:SolidClashOptions):Result<SolidClashReport, String>
    return check(wallTargets(run), services, options);

  /** Run broadphase AABB screening followed by exact OCCT solid intersection on overlapping pairs. */
  public static function check(targets:Array<FramingSolidSpec>, services:Array<ServiceVolume>,
      ?options:SolidClashOptions):Result<SolidClashReport, String> {
    final cfg = options ?? SolidClashOptions();
    if (!cfg.volumeTolerance.isFinite() || cfg.volumeTolerance < 0)
      return Err("Invalid volume tolerance");
    if (!cfg.broadphaseMargin.isFinite() || cfg.broadphaseMargin < 0)
      return Err("Invalid broadphase margin");
    final members:Array<CachedMember> = [];
    defer for (m in members) m.close();
    for (spec in targets) members.push(try prepareMember(spec));
    final preparedServices:Array<CachedService> = [];
    defer for (s in preparedServices) s.close();
    for (service in services) preparedServices.push(try prepareService(service));
    try {
      return Ok(runNarrowphase(members, preparedServices, cfg));
    } catch (error:Exception) {
      return Err('Solid clash check failed: ${error.message}');
    }
  }

  static function runNarrowphase(members:Array<CachedMember>, services:Array<CachedService>,
      cfg:SolidClashOptions):SolidClashReport {
    final clashes:Array<SolidClash> = [];
    final clearedByMachining:Array<MachiningClearance> = [];
    var broadphasePairs = 0;
    var broadphaseOnly = 0;
    for (service in services) {
      for (member in members) {
        if (!service.bounds.overlaps(member.bounds, cfg.broadphaseMargin)) continue;
        broadphasePairs++;
        final serviceSolid = service.part();
        final common = member.machinedSolid().combineKept(serviceSolid, Intersect);
        defer common.close();
        final volume = common.isEmpty() ? 0.0 : Math.abs(common.volume());
        if (!volume.isFinite())
          throw Exception('Non-finite intersection volume for ${service.volume.id} vs ${member.spec.pieceId}');
        if (volume > cfg.volumeTolerance) {
          final commonBounds = WorldBounds.fromCadBounds(common.shape.bounds());
          final penetration = penetrationDepth(service.bounds, commonBounds);
          clashes.push(SolidClash(service.volume.id,
            service.volume.segment,
            service.volume.system,
            member.spec.pieceId,
            member.spec.storeyId,
            member.spec.hostId,
            member.spec.memberId,
            member.spec.role,
            volume,
            penetration,
            commonBounds));
          continue;
        }
        final matchedOps = matchingMachiningOps(member.metrics, service.bounds);
        if (matchedOps.length == 0) {
          broadphaseOnly++;
          continue;
        }
        var clearedVolume = 0.0;
        if (cfg.verifyMachiningClearance) {
          final rawCommon = member.unmachinedSolid().combineKept(serviceSolid, Intersect);
          defer rawCommon.close();
          clearedVolume = rawCommon.isEmpty() ? 0.0 : Math.abs(rawCommon.volume());
          if (!clearedVolume.isFinite())
            throw Exception('Non-finite unmachined volume for ${service.volume.id} vs ${member.spec.pieceId}');
          if (clearedVolume <= cfg.volumeTolerance) {
            broadphaseOnly++;
            continue;
          }
        }
        clearedByMachining.push(MachiningClearance(service.volume.id,
          service.volume.segment,
          service.volume.system,
          member.spec.pieceId,
          member.spec.storeyId,
          member.spec.hostId,
          member.spec.memberId,
          member.spec.role,
          matchedOps,
          clearedVolume));
      }
    }
    var builtMembers = 0;
    for (m in members) {
      if (m.hasBuiltMachined()) builtMembers++;
    }
    var builtServices = 0;
    for (s in services) {
      if (s.hasBuiltSolid()) builtServices++;
    }
    return SolidClashReport(clashes, clearedByMachining, members.length, services.length, broadphasePairs,
      broadphaseOnly, builtMembers, builtServices);
  }

  static function prepareMember(spec:FramingSolidSpec):Result<CachedMember, String> {
    switch spec.kind {
      case Schedule(entry, pose):
        final member = entry.member;
        final item = member.component;
        final section = item.section;
        if (section == null) return Err('Missing section for framing member ${spec.pieceId}');
        final piece = member.sheetPiece;
        if (piece != null) {
          final bounds = WorldBounds.fromPoseBox(pose, -member.length / 2, member.length / 2, -piece.width / 2,
            piece.width / 2, -piece.height / 2, piece.height / 2);
          return Ok(CachedMember(spec, bounds, null));
        }
        if (member.role == "opening-header") {
          final bounds = WorldBounds.fromPoseBox(pose, 0, item.width, 0, member.length, 0, item.height);
          final metrics = entry.operations.length == 0 ? null
            : MachiningProfileMetrics(pose, item.width, item.height, section.lip, section.thickness,
            entry.operations);
          return Ok(CachedMember(spec, bounds, metrics));
        }
        final flange = section.horizontal ? item.height : item.width;
        final start = Math.min(0, -member.trackSlope * flange);
        final end = start + member.length + Math.abs(member.trackSlope) * flange;
        final bounds = WorldBounds.fromPoseBox(pose, 0, item.depth, start, end, 0, flange);
        final metrics = entry.operations.length == 0 ? null
          : MachiningProfileMetrics(pose, item.depth, flange, section.lip, section.thickness, entry.operations);
        return Ok(CachedMember(spec, bounds, metrics));
      case Profile(web, flange, lip, thickness, length, operations, pose):
        if (!positive(web) || !positive(flange) || !nonNegative(lip) || !positive(thickness) || !positive(length))
          return Err('Invalid profile dimensions for ${spec.pieceId}');
        final bounds = WorldBounds.fromPoseBox(pose, 0, web, 0, length, 0, flange);
        final metrics = operations.length == 0 ? null
          : MachiningProfileMetrics(pose, web, flange, lip, thickness, operations);
        return Ok(CachedMember(spec, bounds, metrics));
      case RoofSteel(part):
        if (!positive(part.length) || part.section.outline.length < 3)
          return Err('Invalid roof steel section for ${spec.pieceId}');
        final pose = MemberPose.forPurlin(part);
        var minY = Math.POSITIVE_INFINITY;
        var maxY = Math.NEGATIVE_INFINITY;
        var minZ = Math.POSITIVE_INFINITY;
        var maxZ = Math.NEGATIVE_INFINITY;
        for (p in part.section.outline) {
          minY = Math.min(minY, p.y);
          maxY = Math.max(maxY, p.y);
          minZ = Math.min(minZ, p.z);
          maxZ = Math.max(maxZ, p.z);
        }
        final bounds = WorldBounds.fromPoseBox(pose, minY, maxY, minZ, maxZ, 0, part.length);
        return Ok(CachedMember(spec, bounds, null));
      case GeneralRoofMember(member):
        final bounds = try GeneralRoofGeometry.worldBounds(member);
        return Ok(CachedMember(spec, bounds, null));
    }
  }

  static function prepareService(service:ServiceVolume):Result<CachedService, String> {
    switch service.shape {
      case Pipe(start, end, diameter):
        if (!finiteVec(start) || !finiteVec(end))
          return Err('Non-finite endpoint on service #${service.id} segment ${service.segment}');
        if (!positive(diameter))
          return Err('Non-positive diameter on service #${service.id} segment ${service.segment}');
        final delta = end.subtract(start);
        final len = delta.length();
        if (!len.isFinite() || len <= 1e-6)
          return Err('Zero-length pipe on service #${service.id} segment ${service.segment}');
        final r = diameter / 2;
        final ux = delta.x / len;
        final uy = delta.y / len;
        final uz = delta.z / len;
        final ex = r * Math.sqrt(Math.max(0, 1 - ux * ux));
        final ey = r * Math.sqrt(Math.max(0, 1 - uy * uy));
        final ez = r * Math.sqrt(Math.max(0, 1 - uz * uz));
        final bounds = WorldBounds(Math.min(start.x, end.x) - ex,
          Math.min(start.y, end.y) - ey,
          Math.min(start.z, end.z) - ez,
          Math.max(start.x, end.x) + ex,
          Math.max(start.y, end.y) + ey,
          Math.max(start.z, end.z) + ez);
        return Ok(CachedService(service, bounds, () -> Part.cylinderAlong(r, MachinedProfile.toVector(start),
          MachinedProfile.toVector(delta), len)));
      case Box(origin, size):
        if (!finiteVec(origin) || !finiteVec(size))
          return Err('Non-finite box coordinates on service #${service.id}');
        if (!positive(size.x) || !positive(size.y) || !positive(size.z))
          return Err('Non-positive box size on service #${service.id}');
        final bounds = WorldBounds(origin.x, origin.y, origin.z, origin.x + size.x, origin.y + size.y,
          origin.z + size.z);
        return Ok(CachedService(service, bounds, () -> {
          final blank = Part.box(size.x, size.y, size.z, Min, Min, Min);
          defer blank.close();
          return blank.translated(MachinedProfile.toVector(origin));
        }));
      case Duct(start, end, width, height, up):
        if (!finiteVec(start) || !finiteVec(end))
          return Err('Non-finite duct endpoint on service #${service.id} segment ${service.segment}');
        if (!positive(width) || !positive(height))
          return Err('Non-positive duct cross-section on service #${service.id} segment ${service.segment}');
        final delta = end.subtract(start);
        final len = delta.length();
        if (!len.isFinite() || len <= 1e-6)
          return Err('Zero-length duct on service #${service.id} segment ${service.segment}');
        final axis = delta.scale(1 / len);
        final ref = up ?? (if (Math.abs(axis.z) < 0.9) Vec3.Z else Vec3.X);
        if (!finiteVec(ref))
          return Err('Non-finite up vector on duct #${service.id} segment ${service.segment}');
        final proj = ref.subtract(axis.scale(ref.dot(axis)));
        final projLen = proj.length();
        if (!projLen.isFinite() || projLen <= 1e-6)
          return Err('Duct up vector is parallel to axis on service #${service.id} segment ${service.segment}');
        final zDir = proj.scale(1 / projLen);
        final xDir = axis.cross(zDir).normalized();
        final pose = MemberPose(start, xDir, zDir);
        final bounds = WorldBounds.fromPoseBox(pose, -width / 2, width / 2, 0, len, -height / 2, height / 2);
        return Ok(CachedService(service, bounds, () -> {
          final blank = Part.box(width, len, height, Center, Min, Center);
          defer blank.close();
          return blank.placed(MachinedProfile.toPlane(pose).location());
        }));
      case OrientedBox(pose, size):
        if (!finiteVec(size) || !positive(size.x) || !positive(size.y) || !positive(size.z))
          return Err('Non-positive oriented box size on service #${service.id}');
        final bounds = WorldBounds.fromPoseBox(pose, -size.x / 2, size.x / 2, -size.y / 2, size.y / 2,
          -size.z / 2, size.z / 2);
        return Ok(CachedService(service, bounds, () -> {
          final blank = Part.box(size.x, size.y, size.z, Center, Center, Center);
          defer blank.close();
          return blank.placed(MachinedProfile.toPlane(pose).location());
        }));
    }
  }

  /** Transform a world AABB into member-local coordinates and find machining operations whose cutout zone overlaps it. */
  static function matchingMachiningOps(metrics:Null<MachiningProfileMetrics>,
      serviceWorld:WorldBounds):Array<OperationKind> {
    if (metrics == null || metrics.operations.length == 0) return [];
    final local = worldBoundsToLocal(metrics.pose, serviceWorld);
    final found:Array<OperationKind> = [];
    final web = metrics.web;
    final flange = metrics.flange;
    final lip = metrics.lip;
    final t = metrics.thickness;
    function record(kind:OperationKind):Void if (!found.contains(kind)) found.push(kind);
    for (op in metrics.operations) {
      final y = op.station;
      final size = op.length ?? 0.0;
      switch op.kind {
        case ServiceHole:
          final r = (op.diameter ?? 0.0) / 2;
          if (r > 0 && overlapsBox(local, Math.max(0, web / 2 - r), Math.min(web, web / 2 + r), y - r, y + r, 0, t))
            record(ServiceHole);
        case WebNotch:
          if (size > 0 && overlapsBox(local, t, web - t, y, y + size, 0, t))
            record(WebNotch);
        case LipNotch:
          final step = op.step ?? 0.0;
          if (size > 0 && lip > t && (overlapsBox(local, t, lip, y - step, y + size + step, flange - t, flange)
            || overlapsBox(local, web - lip, web - t, y - step, y + size + step, flange - t, flange))) {
            record(LipNotch);
          }
        case Chamfer:
          if (size > 0 && overlapsBox(local, 0, web, y, y + size, 0, flange))
            record(Chamfer);
        case Swage:
          final step = op.step ?? 0.0;
          final lead = op.lead ?? 0.0;
          if (size > 0 && step > 0 && (overlapsBox(local, 0, step, y - lead, y + size + lead, 0, flange)
            || overlapsBox(local, web - step, web, y - lead, y + size + lead, 0, flange))) {
            record(Swage);
          }
        case FlangeDimple:
          final r = (op.diameter ?? 0.0) / 2;
          final lift = flange / 2 + op.flangeLift();
          if (r > 0 && (overlapsBox(local, 0, t, y - r, y + r, lift - r, lift + r)
            || overlapsBox(local, web - t, web, y - r, y + r, lift - r, lift + r))) {
            record(FlangeDimple);
          }
        case ConnectionHole:
          final r = (op.diameter ?? 0.0) / 2;
          if (r > 0 && overlapsBox(local, 0, web, y - r, y + r, 0, flange))
            record(ConnectionHole);
      }
    }
    return found;
  }

  static function worldBoundsToLocal(pose:MemberPose, b:WorldBounds):WorldBounds {
    final center = pose.toLocal(Vec3((b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2, (b.minZ + b.maxZ) / 2));
    final hx = b.sizeX() / 2;
    final hy = b.sizeY() / 2;
    final hz = b.sizeZ() / 2;
    final rx = Math.abs(pose.xDirection.x) * hx + Math.abs(pose.xDirection.y) * hy + Math.abs(pose.xDirection.z) * hz;
    final ry = Math.abs(pose.yDirection.x) * hx + Math.abs(pose.yDirection.y) * hy + Math.abs(pose.yDirection.z) * hz;
    final rz = Math.abs(pose.normal.x) * hx + Math.abs(pose.normal.y) * hy + Math.abs(pose.normal.z) * hz;
    return WorldBounds(center.x - rx, center.y - ry, center.z - rz, center.x + rx, center.y + ry, center.z + rz);
  }

  static function overlapsBox(b:WorldBounds, x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):Bool
    return b.minX < x1 && b.maxX > x0 && b.minY < y1 && b.maxY > y0 && b.minZ < z1 && b.maxZ > z0;

  static function penetrationDepth(serviceBounds:WorldBounds, commonBounds:WorldBounds):Float {
    final dx = Math.min(commonBounds.maxX - serviceBounds.minX, serviceBounds.maxX - commonBounds.minX);
    final dy = Math.min(commonBounds.maxY - serviceBounds.minY, serviceBounds.maxY - commonBounds.minY);
    final dz = Math.min(commonBounds.maxZ - serviceBounds.minZ, serviceBounds.maxZ - commonBounds.minZ);
    return Math.max(0, Math.min(dx, Math.min(dy, dz)));
  }

  static function finiteVec(v:Vec3):Bool return v.x.isFinite() && v.y.isFinite() && v.z.isFinite();

  static function positive(v:Float):Bool return v.isFinite() && v > 0;

  static function nonNegative(v:Float):Bool return v.isFinite() && v >= 0;

  internal static function round3(v:Float):Float return v.roundTo(3);

  internal static function csvField(value:String):String
    return value.contains(",") || value.contains('"') || value.contains("\n") || value.contains("\r")
      ? '"' + value.replace('"', '""') + '"' : value;
}
