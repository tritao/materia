package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.Dormer;
import materia.bim.core.Roof;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.MemberPose.Vec3;
import materia.framing.RoofTopology.RoofEdgeRole;
import materia.framing.RoofTopology.RoofFaceEdgeRef;
import materia.framing.RoofTopology.RoofFaceNode;
import materia.framing.RoofTopology.RoofFaceOpening;
import materia.framing.RoofTopology.RoofLocalPoint;
import materia.framing.RoofTopology.RoofOpeningKind;
import materia.framing.SteelFraming.CutMember;
import std.text.StringBuilder;

/** Structural role of a member generated over `RoofTopology`. */
enum abstract RoofMemberRole(String) to String {
  var RidgeBeam = "ridge-beam";
  var HipRafter = "hip-rafter";
  var ValleyRafter = "valley-rafter";
  var SeamRafter = "seam-rafter";
  var CommonRafter = "common-rafter";
  var JackRafter = "jack-rafter";
  var EaveTrack = "eave-track";
  var RakeTrack = "rake-track";
  var HighEaveTrack = "high-eave-track";
  var TrimmerRafter = "trimmer-rafter";
  var OpeningHeader = "opening-header";
  var DormerCheekStud = "dormer-cheek-stud";
  var DormerCheekTrack = "dormer-cheek-track";
  var DormerFrontStud = "dormer-front-stud";
  var DormerFrontTrack = "dormer-front-track";
  var DormerFrontJamb = "dormer-front-jamb";
  var DormerFrontHeader = "dormer-front-header";
  var DormerFrontSill = "dormer-front-sill";
  var DormerRafter = "dormer-rafter";
  var DormerRoofTrack = "dormer-roof-track";
}

/** Classification of a member's fabricated end cut. */
enum abstract EndCutKind(String) to String {
  var Square = "SQUARE";
  var Plumb = "PLUMB";
  var Mitre = "MITRE";
  var CompoundBevel = "COMPOUND_BEVEL";
}

/** Fabricated end-cut geometry in degrees. */
struct EndCut implements Equatable {
  public static final SQUARE = EndCut(Square, 0, 0);

  public final kind:EndCutKind;
  public final plumbDeg:Float = 0;
  public final bevelDeg:Float = 0;
}

/** Classification of a structural connection within a general roof frame. */
enum abstract RoofConnectionKind(String) to String {
  var JackToHip = "JACK_TO_HIP";
  var JackToValley = "JACK_TO_VALLEY";
  var RafterToRidge = "RAFTER_TO_RIDGE";
  var RafterToEave = "RAFTER_TO_EAVE";
  var RafterToRake = "RAFTER_TO_RAKE";
  var RafterToHighEave = "RAFTER_TO_HIGH_EAVE";
  var RafterToSeam = "RAFTER_TO_SEAM";
  var HipToRidge = "HIP_TO_RIDGE";
  var HipToHip = "HIP_TO_HIP";
  var ValleyToRidge = "VALLEY_TO_RIDGE";
  var ValleyToHip = "VALLEY_TO_HIP";
  var RidgeToRidge = "RIDGE_TO_RIDGE";
  var FaceToHip = "FACE_TO_HIP";
  var FaceToValley = "FACE_TO_VALLEY";
  var FaceToRidge = "FACE_TO_RIDGE";
  var FaceCorner = "FACE_CORNER";
  var HeaderToTrimmer = "HEADER_TO_TRIMMER";
  var JackToHeader = "JACK_TO_HEADER";
  var DormerToMainRoof = "DORMER_TO_MAIN_ROOF";
  var DormerWallJoint = "DORMER_WALL_JOINT";
  var DormerRoofJoint = "DORMER_ROOF_JOINT";
}

/** Verified structural fastener joining two general roof framing members at a shared world point. */
struct RoofConnection {
  public final id:String;
  public final kind:RoofConnectionKind;
  public final firstMember:String;
  public final secondMember:String;
  public final point:Vec3;
  public final axis:Vec3;
  public final firstStation:Float;
  public final secondStation:Float;
  public final diameter:Float;
  public final grip:Float;
}

/** Configurable parameters for headless general roof framing over `RoofTopology`. */
struct GeneralRoofOptions {
  public final rafterSpacing:Float = 600;
  public final profile:String = "";
  public final penetrationClearance:Float = 25;
  public final dormerStudSpacing:Float = 400;
  public final dormerRafterSpacing:Float = 400;
  public final minJackLength:Float = 120;
}

/** Resolved framing summary for a roof penetration or skylight opening. */
struct PenetrationFrame {
  public final id:String;
  public final faceIndex:Int;
  public final round:Bool;
  public final diameter:Float;
  public final clearance:Float;
  public final clearMinU:Float;
  public final clearMaxU:Float;
  public final clearMinV:Float;
  public final clearMaxV:Float;
  public final trimmers:Array<String>;
  public final headers:Array<String>;
}

/** Resolved framing summary for a shed dormer assembly on its host roof face. */
struct DormerFrame {
  public final id:String;
  public final faceIndex:Int;
  public final trimmers:Array<String>;
  public final headers:Array<String>;
  public final cheekMembers:Array<String>;
  public final frontMembers:Array<String>;
  public final roofMembers:Array<String>;
}

/** Host topology references for a `RoofFrameMember`. */
typedef RoofMemberHost = {
  faceIndex:Int,
  ?edgeIndex:Int,
  ?openingId:String
}

/** 3D endpoints, orientation hint, and end-cut profiles for a `RoofFrameMember`. */
typedef RoofMemberGeometry = {
  start:Vec3,
  end:Vec3,
  normalHint:Vec3,
  startCut:EndCut,
  endCut:EndCut
}

/** One straight structural steel member placed in 3D building coordinates for a general roof. */
class RoofFrameMember {
  public final faceIndex:Int;
  public final edgeIndex:Null<Int>;
  public final openingId:String;
  public final start:Vec3;
  public final end:Vec3;
  public final startCut:EndCut;
  public final endCut:EndCut;
  public final profile:String;
  public final length:Float;
  public final pose:MemberPose;
  public final operations:Array<MachiningOperation> = [];

  public function new(public final id:String, public final role:RoofMemberRole, public final label:String,
      public final preset:SteelPreset, host:RoofMemberHost, geometry:RoofMemberGeometry) {
    faceIndex = host.faceIndex;
    edgeIndex = host.edgeIndex;
    openingId = host.openingId ?? "";
    start = geometry.start;
    end = geometry.end;
    startCut = geometry.startCut;
    endCut = geometry.endCut;
    this.profile = preset.profile;
    length = end.subtract(start).length();
    if (!length.isFinite() || length < 1e-3) throw Exception('Degenerate roof framing member $id');
    pose = MemberPose.fromSegment(start, end, geometry.normalHint);
  }

  public function kg():Float return preset.stockKg(length);

  public function pieceId(storey:String, host:String):String return PieceIdentity.steelMember(storey, host, id);

  public function stationPoint(station:Float):Vec3 return pose.toWorld(Vec3(0, station, 0));

  public function toMemberSchedule():MemberSchedule {
    final section = WallSection(preset.thickness, preset.lip, true, false);
    final component = WallComponent(id, label, 0, 0, length, preset.flange, preset.web, section, 0);
    final cut = CutMember(component, profile, length, role, 0, false, 'face/$faceIndex', openingId);
    return MemberSchedule(cut, operations);
  }
}

private struct ScanHit {
  public final v:Float;
  public final edgeRef:RoofFaceEdgeRef;
}

private struct FramedOpeningBox {
  public final opening:RoofFaceOpening;
  public final clearMinU:Float;
  public final clearMaxU:Float;
  public final clearMinV:Float;
  public final clearMaxV:Float;
  public final outerMinU:Float;
  public final outerMaxU:Float;
  public final outerMinV:Float;
  public final outerMaxV:Float;
  public final leftInnerU:Float;
  public final leftOuterU:Float;
  public final rightInnerU:Float;
  public final rightOuterU:Float;
  public final lowHeaderV:Float;
  public final highHeaderV:Float;
  public final diameter:Float;
  public final clearance:Float;
}

/** Headless general roof framing resolver consuming `RoofTopology` (`RoofFaceGraph`).
    Handles hip, valley, pyramid, multi-wing non-rectangular faces, circular penetrations,
    rectangular openings, and shed dormers with single-owner joint members, clipped jack
    rafters with bevel/mitre cuts, deterministic piece identities, world `MemberPose`s,
    and full `ConnectionAudit` connectivity. */
private typedef DormerHostFrame = {
  final leftTrimmer:RoofFrameMember;
  final rightTrimmer:RoofFrameMember;
  final lowHeader:RoofFrameMember;
  final highHeader:RoofFrameMember;
  final trimmerIds:Array<String>;
  final headerIds:Array<String>;
}

class GeneralRoofFraming {
  public static inline final MIN_PENETRATION_CLEARANCE = 10.0;
  public static inline final OPENING_CLEARANCE = 10.0;
  static inline final COORD_TOL = 1e-3;
  static inline final VERTEX_TOL = 1.0;

  public final id:String;
  public final members:Array<RoofFrameMember> = [];
  public final connections:Array<RoofConnection> = [];
  public final penetrations:Array<PenetrationFrame> = [];
  public final dormers:Array<DormerFrame> = [];

  final jointByEdge:Map<Int, RoofFrameMember> = [];
  final rimByEdge:Map<Int, RoofFrameMember> = [];
  final memberById:Map<String, RoofFrameMember> = [];
  final seenConnections:Map<String, Bool> = [];
  var connectionSeq = 0;

  /** True when `ResolvedFraming` should automatically resolve general roof framing for `roof`.
      Preserves 100% parity on rectangular gable, mono-pitch, cassette and Z-purlin roofs. */
  public static function shouldAutoResolve(roof:Roof):Bool {
    if (roof.spec.cassettePattern != "" || roof.spec.purlins != null) return false;
    if (roof.spec.form == "flat") return false;
    if (roof.spec.dormers.length > 0 || roof.spec.penetrations.exists(p -> p.round())) return true;
    return !RoofTopology.from(roof).isRegularGableOrMono();
  }

  public static function resolveBuilding(building:Building, ?options:GeneralRoofOptions):Array<GeneralRoofFraming>
    return [for (roof in building.roofs) if (shouldAutoResolve(roof)) resolve(roof, options)];

  public static function resolve(roof:Roof, ?options:GeneralRoofOptions):GeneralRoofFraming {
    return switch resolveResult(roof, options) {
      case Ok(frame): frame;
      case Err(reason): throw Exception(reason);
    };
  }

  public static function resolveResult(roof:Roof, ?options:GeneralRoofOptions):Result<GeneralRoofFraming, String> {
    final opts = options
      ?? GeneralRoofOptions(rafterSpacing: roof.spec.cassetteSpacing > 0 ? roof.spec.cassetteSpacing * 1.0 : 600.0);
    if (!opts.rafterSpacing.isFinite() || opts.rafterSpacing < 150)
      return Err('Rafter spacing must be at least 150 mm on roof #${roof.spec.id}');
    if (!opts.dormerStudSpacing.isFinite() || opts.dormerStudSpacing < 150)
      return Err('Dormer stud spacing must be at least 150 mm on roof #${roof.spec.id}');
    if (!opts.dormerRafterSpacing.isFinite() || opts.dormerRafterSpacing < 150)
      return Err('Dormer rafter spacing must be at least 150 mm on roof #${roof.spec.id}');
    if (!opts.minJackLength.isFinite() || opts.minJackLength < 20)
      return Err('Minimum jack rafter length must be at least 20 mm on roof #${roof.spec.id}');
    final preset = resolvePreset(opts.profile);
    if (preset == null) return Err('Unknown framing profile "${opts.profile}" on roof #${roof.spec.id}');
    final graph = RoofTopology.from(roof);
    final frame = GeneralRoofFraming(roof, graph, opts, preset);
    return switch frame.build() {
      case Ok(_): Ok(frame);
      case Err(reason): Err(reason);
    };
  }

  static function resolvePreset(profile:String):Null<SteelPreset> {
    if (profile == "") return SteelPreset.DEFAULT;
    return SteelPreset.catalog().find(p -> p.profile == profile);
  }

  function new(public final roof:Roof, public final topology:RoofTopology, public final options:GeneralRoofOptions,
      public final preset:SteelPreset) {
    this.id = '${roof.spec.id}/frame';
  }

  public function membersByRole(role:RoofMemberRole):Array<RoofFrameMember>
    return members.filter(m -> m.role == role);

  public function membersOnFace(faceIndex:Int):Array<RoofFrameMember>
    return members.filter(m -> m.faceIndex == faceIndex);

  public function jointMemberForEdge(edgeIndex:Int):Null<RoofFrameMember>
    return jointByEdge.get(edgeIndex);

  public function membersForOpening(openingId:String):Array<RoofFrameMember>
    return members.filter(m -> m.openingId == openingId);

  public function connectionsForMember(memberId:String):Array<RoofConnection>
    return connections.filter(c -> c.firstMember == memberId || c.secondMember == memberId);

  public function pieceIds():Array<String> {
    final storey = roof.spec.level;
    return [for (m in members) m.pieceId(storey, id)];
  }

  public function totalKg():Float {
    var sum = 0.0;
    for (m in members) sum += m.kg();
    return sum;
  }

  public function report():String {
    final out = StringBuilder();
    out.append("roof,member,piece_id,role,profile,face,edge,opening,length_mm,kg,start_cut,end_cut,holes\n");
    final storey = roof.spec.level;
    for (m in members) {
      final edgeText = m.edgeIndex == null ? "" : '${m.edgeIndex + 1}';
      out.append('${SteelFraming.quote(id)},${SteelFraming.quote(m.id)},${SteelFraming.quote(m.pieceId(storey, id))},'
        + '${m.role},${SteelFraming.quote(m.profile)},${m.faceIndex},$edgeText,${SteelFraming.quote(m.openingId)},'
        + '${PieceIdentity.coord(m.length)},${PieceIdentity.coord(m.kg())},'
        + '${m.startCut.kind}:${PieceIdentity.coord(m.startCut.plumbDeg)}/${PieceIdentity.coord(m.startCut.bevelDeg)},'
        + '${m.endCut.kind}:${PieceIdentity.coord(m.endCut.plumbDeg)}/${PieceIdentity.coord(m.endCut.bevelDeg)},'
        + '${m.operations.length}\n');
    }
    return out.toString();
  }

  function addMember(member:RoofFrameMember):RoofFrameMember {
    if (memberById.exists(member.id)) throw Exception('Duplicate roof frame member ID ${member.id}');
    memberById.set(member.id, member);
    members.push(member);
    return member;
  }

  function addConnection(kind:RoofConnectionKind, first:RoofFrameMember, second:RoofFrameMember, point:Vec3,
      axisHint:Vec3):Void {
    if (first.id == second.id) return;
    final dirA = first.pose.yDirection;
    final dirB = second.pose.yDirection;
    var sA = point.subtract(first.start).dot(dirA);
    var sB = point.subtract(second.start).dot(dirB);
    if (sA < -VERTEX_TOL || sA > first.length + VERTEX_TOL || sB < -VERTEX_TOL || sB > second.length + VERTEX_TOL)
      return;
    sA = sA.clamp(0.0, first.length);
    sB = sB.clamp(0.0, second.length);
    final pA = first.stationPoint(sA);
    final pB = second.stationPoint(sB);
    if (pA.subtract(point).length() > VERTEX_TOL || pB.subtract(point).length() > VERTEX_TOL) return;
    final mid = pA.add(pB).scale(0.5);
    if (pA.subtract(mid).length() > COORD_TOL * 10 || pB.subtract(mid).length() > COORD_TOL * 10) return;

    final pairKey = (first.id < second.id ? first.id + "|" + second.id : second.id + "|" + first.id) + "@"
      + PieceIdentity.coord(Math.fround(mid.x)) + "," + PieceIdentity.coord(Math.fround(mid.y)) + ","
      + PieceIdentity.coord(Math.fround(mid.z));
    if (seenConnections.exists(pairKey)) return;
    seenConnections.set(pairKey, true);

    final axis = axisHint.length() > 1e-9 ? axisHint.normalized() : Vec3.Z;
    final kindSlug:String = kind;
    final connId = '$id/fastener/${kindSlug.toLowerCase()}/${++connectionSeq}';
    final diameter = ConnectionPattern.hole;
    final grip = first.preset.thickness + second.preset.thickness;

    function addHole(member:RoofFrameMember, station:Float):Void {
      final lx = axis.dot(member.pose.xDirection);
      final ly = axis.dot(member.pose.yDirection);
      final lz = axis.dot(member.pose.normal);
      final bore = Bore(connId, 0, 0, ly, lz, x: 0, dx: lx);
      member.operations.push(MachiningOperation(ConnectionHole, station, diameter:, bore:));
    }
    addHole(first, sA);
    addHole(second, sB);
    connections.push(RoofConnection(connId, kind, first.id, second.id, mid, axis, sA, sB, diameter, grip));
  }

  function build():Result<Void, String> {
    buildJointMembers();
    connectJointVertices();
    buildPerimeterRimTracks();
    for (face in topology.faces) {
      final result = buildFace(face);
      if (result is Err(reason)) {
        return Err(reason);
      }
    }
    return Ok();
  }

  function buildJointMembers():Void {
    for (edge in topology.edges) {
      if (!edge.isShared()) continue;
      final role:RoofMemberRole = switch edge.role {
        case Ridge: RidgeBeam;
        case Hip: HipRafter;
        case Valley: ValleyRafter;
        case Seam: SeamRafter;
        default: continue;
      };
      final slug = switch edge.role {
        case Ridge: "ridge";
        case Hip: "hip";
        case Valley: "valley";
        default: "seam";
      };
      final label = switch edge.role {
        case Ridge: "Ridge beam";
        case Hip: "Hip rafter";
        case Valley: "Valley rafter";
        default: "Seam rafter";
      };
      final ordered = canonicalOrder(edge.start, edge.end, edge.role == Ridge);
      final start = ordered.start;
      final end = ordered.end;
      final dir = end.subtract(start).normalized();
      final faceA = topology.face(edge.ownerFace);
      final secIndex = edge.secondaryFace;
      final faceB = secIndex != null ? topology.face(secIndex) : faceA;
      final bisector = faceA.normal.add(faceB.normal).normalized();

      final plumbDeg = Math.atan2(Math.abs(dir.z), Math.sqrt(dir.x * dir.x + dir.y * dir.y)) * 180 / Math.PI;
      final halfDihedral = edge.dihedralDeg / 2;
      final startCut = switch edge.role {
        case Hip | Valley: EndCut(CompoundBevel, plumbDeg, halfDihedral);
        case Ridge: EndCut.SQUARE;
        default: EndCut.SQUARE;
      };
      final endCut = switch edge.role {
        case Hip | Valley: EndCut(CompoundBevel, plumbDeg, halfDihedral);
        case Ridge: EndCut.SQUARE;
        default: EndCut.SQUARE;
      };
      final member = addMember(RoofFrameMember('joint/edge/${edge.index + 1}/$slug', role, label, preset, {
        faceIndex: edge.ownerFace,
        edgeIndex: edge.index
      }, {
        start: start,
        end: end,
        normalHint: bisector,
        startCut: startCut,
        endCut: endCut
      }));
      jointByEdge.set(edge.index, member);
    }
  }

  static function canonicalOrder(a:Vec3, b:Vec3, horizontalFirst:Bool):{start:Vec3, end:Vec3} {
    if (!horizontalFirst && Math.abs(a.z - b.z) > 1e-5)
      return a.z < b.z ? {start: a, end: b} : {start: b, end: a};
    if (Math.abs(a.x - b.x) > 1e-5) return a.x < b.x ? {start: a, end: b} : {start: b, end: a};
    return a.y <= b.y ? {start: a, end: b} : {start: b, end: a};
  }

  function connectJointVertices():Void {
    final byVertex:Map<Int, Array<RoofFrameMember>> = [];
    for (edge in topology.edges) {
      final member = jointByEdge.get(edge.index);
      if (member == null) continue;
      for (vid in [edge.a, edge.b]) {
        final list = byVertex.get(vid);
        if (list == null) byVertex.set(vid, [member]);
        else if (!list.contains(member)) list.push(member);
      }
    }
    final vids = [for (k in byVertex.keys()) k];
    vids.sort((a, b) -> std.Comparison.compare(a, b));
    for (vid in vids) {
      final list = byVertex.get(vid);
      if (list == null || list.length < 2) continue;
      // Prefer a ridge beam as the hub when hips/valleys converge at a ridge end.
      list.sort((a, b) -> {
        final pa = if (a.role == RidgeBeam) 0 else if (a.role == ValleyRafter) 1 else 2;
        final pb = if (b.role == RidgeBeam) 0 else if (b.role == ValleyRafter) 1 else 2;
        return pa != pb ? pa - pb : std.Comparison.compare(a.id, b.id);
      });
      final hub = list[0];
      final pt = Vec3.fromVertex(roof.surface.vertices[vid]);
      for (i in 1...list.length) {
        final peer = list[i];
        final kind = classifyJointConnection(hub.role, peer.role);
        addConnection(kind, hub, peer, pt, hub.pose.normal.add(peer.pose.normal));
      }
    }
  }

  static function classifyJointConnection(a:RoofMemberRole, b:RoofMemberRole):RoofConnectionKind {
    if (a == RidgeBeam && b == RidgeBeam) return RidgeToRidge;
    if ((a == RidgeBeam && b == HipRafter) || (a == HipRafter && b == RidgeBeam)) return HipToRidge;
    if ((a == RidgeBeam && b == ValleyRafter) || (a == ValleyRafter && b == RidgeBeam)) return ValleyToRidge;
    if ((a == HipRafter && b == ValleyRafter) || (a == ValleyRafter && b == HipRafter)) return ValleyToHip;
    return HipToHip;
  }

  function buildPerimeterRimTracks():Void {
    for (face in topology.faces) {
      var eaveSeq = 0;
      var rakeSeq = 0;
      var highSeq = 0;
      for (i in 0...face.edges.length) {
        final ref = face.edges[i];
        if (ref.role != Eave && ref.role != Rake && ref.role != HighEave) continue;
        final role:RoofMemberRole = switch ref.role {
          case Eave: EaveTrack;
          case HighEave: HighEaveTrack;
          default: RakeTrack;
        };
        final slug = switch ref.role {
          case Eave: 'eave/${++eaveSeq}';
          case HighEave: 'high-eave/${++highSeq}';
          default: 'rake/${++rakeSeq}';
        };
        final label = switch ref.role {
          case Eave: "Eave rim track";
          case HighEave: "High eave rim track";
          default: "Rake rim track";
        };
        final start = face.point(ref.start.u, ref.start.v, 0);
        final end = face.point(ref.end.u, ref.end.v, 0);
        final prevRef = face.edges[(i + face.edges.length - 1) % face.edges.length];
        final nextRef = face.edges[(i + 1) % face.edges.length];
        final startCut = perimeterEndCut(face, ref, prevRef);
        final endCut = perimeterEndCut(face, ref, nextRef);
        final member = addMember(RoofFrameMember('face/${face.index}/rim/$slug', role, label, preset, {
          faceIndex: face.index,
          edgeIndex: ref.edgeIndex
        }, {
          start: start,
          end: end,
          normalHint: face.normal,
          startCut: startCut,
          endCut: endCut
        }));
        rimByEdge.set(ref.edgeIndex, member);
      }
    }
    // Connect every perimeter rim track to its adjacent joint (hip/valley/ridge) and corner rim tracks.
    for (face in topology.faces) {
      for (i in 0...face.edges.length) {
        final ref = face.edges[i];
        final rim = rimByEdge.get(ref.edgeIndex);
        if (rim == null) continue;
        final prevRef = face.edges[(i + face.edges.length - 1) % face.edges.length];
        final nextRef = face.edges[(i + 1) % face.edges.length];
        connectPerimeterEndpoint(face, rim, prevRef, rim.start);
        connectPerimeterEndpoint(face, rim, nextRef, rim.end);
      }
    }
  }

  function connectPerimeterEndpoint(face:RoofFaceNode, rim:RoofFrameMember, neighborRef:RoofFaceEdgeRef,
      vertex:Vec3):Void {
    final joint = jointByEdge.get(neighborRef.edgeIndex);
    if (joint != null) {
      final kind:RoofConnectionKind = switch neighborRef.role {
        case Hip: FaceToHip;
        case Valley: FaceToValley;
        case Ridge: FaceToRidge;
        default: FaceCorner;
      };
      addConnection(kind, rim, joint, vertex, face.normal);
      return;
    }
    final otherRim = rimByEdge.get(neighborRef.edgeIndex);
    if (otherRim != null) addConnection(FaceCorner, rim, otherRim, vertex, face.normal);
  }

  static function perimeterEndCut(face:RoofFaceNode, current:RoofFaceEdgeRef, adjacent:RoofFaceEdgeRef):EndCut {
    final du1 = current.end.u - current.start.u;
    final dv1 = current.end.v - current.start.v;
    final du2 = adjacent.end.u - adjacent.start.u;
    final dv2 = adjacent.end.v - adjacent.start.v;
    final l1 = Math.sqrt(du1 * du1 + dv1 * dv1);
    final l2 = Math.sqrt(du2 * du2 + dv2 * dv2);
    if (l1 < 1e-6 || l2 < 1e-6) return EndCut.SQUARE;
    final cosA = Math.max(-1.0, Math.min(1.0, Math.abs((du1 * du2 + dv1 * dv2) / (l1 * l2))));
    final offSquare = Math.abs(90.0 - Math.acos(cosA) * 180 / Math.PI);
    if (offSquare < 0.5) return EndCut.SQUARE;
    if (adjacent.role == Hip || adjacent.role == Valley) return EndCut(CompoundBevel, face.pitchDeg, offSquare);
    return EndCut(Mitre, 0, offSquare);
  }

  function edgeMember(edgeIndex:Int):Null<RoofFrameMember>
    return jointByEdge.get(edgeIndex) ?? rimByEdge.get(edgeIndex);

  /** Compute all uphill scanline intersections of `u` with `face.edges`, sorted by ascending `v`. */
  static function scanFaceAtU(face:RoofFaceNode, u:Float):Array<ScanHit> {
    final hits:Array<ScanHit> = [];
    for (ref in face.edges) {
      final u1 = ref.start.u;
      final u2 = ref.end.u;
      if ((u1 <= u && u2 > u) || (u2 <= u && u1 > u)) {
        final t = (u - u1) / (u2 - u1);
        final v = ref.start.v + t * (ref.end.v - ref.start.v);
        hits.push(ScanHit(v, ref));
      }
    }
    hits.sort((a, b) -> std.Comparison.compare(a.v, b.v));
    return hits;
  }

  /** Minimum perpendicular distance from `(u, v)` to any boundary edge of `face`. */
  static function minEdgeDistance(face:RoofFaceNode, u:Float, v:Float):Float {
    final poly = face.localPolygon;
    var best = Math.POSITIVE_INFINITY;
    for (i in 0...poly.length) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final du = b.u - a.u;
      final dv = b.v - a.v;
      final lenSq = du * du + dv * dv;
      if (lenSq < 1e-12) continue;
      final t = (((u - a.u) * du + (v - a.v) * dv) / lenSq).clamp(0.0, 1.0);
      final cu = a.u + t * du;
      final cv = a.v + t * dv;
      best = Math.min(best, Math.sqrt((u - cu) * (u - cu) + (v - cv) * (v - cv)));
    }
    return best;
  }

  /** Point-in-polygon check in face-local `(u, v)` coordinates with small inclusive boundary tolerance. */
  static function pointInLocalPolygon(face:RoofFaceNode, u:Float, v:Float, tol:Float = 1e-4):Bool {
    final poly = face.localPolygon;
    // Check edge proximity first so boundary points count as inside.
    for (i in 0...poly.length) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final du = b.u - a.u;
      final dv = b.v - a.v;
      final lenSq = du * du + dv * dv;
      if (lenSq < 1e-12) continue;
      final t = (((u - a.u) * du + (v - a.v) * dv) / lenSq).clamp(0.0, 1.0);
      final cu = a.u + t * du;
      final cv = a.v + t * dv;
      if (Math.sqrt((u - cu) * (u - cu) + (v - cv) * (v - cv)) <= tol) return true;
    }
    var inside = false;
    var a = poly[poly.length - 1];
    for (b in poly) {
      if ((a.v > v) != (b.v > v) && u < a.u + (v - a.v) * (b.u - a.u) / (b.v - a.v)) inside = !inside;
      a = b;
    }
    return inside;
  }

  static function rafterEndCut(face:RoofFaceNode, edgeRef:RoofFaceEdgeRef):EndCut {
    if (face.isFlat()) return EndCut.SQUARE;
    return switch edgeRef.role {
      case Hip | Valley:
        final du = edgeRef.end.u - edgeRef.start.u;
        final dv = edgeRef.end.v - edgeRef.start.v;
        final cheekDeg = Math.atan2(Math.abs(dv), Math.abs(du)) * 180 / Math.PI;
        EndCut(CompoundBevel, face.pitchDeg, cheekDeg);
      case Ridge | Eave | HighEave:
        EndCut(Plumb, face.pitchDeg, 0);
      case Rake | Seam:
        EndCut.SQUARE;
    };
  }

  static function rafterEdgeConnectionKind(role:RoofEdgeRole):RoofConnectionKind return switch role {
    case Hip: JackToHip;
    case Valley: JackToValley;
    case Ridge: RafterToRidge;
    case Eave: RafterToEave;
    case HighEave: RafterToHighEave;
    case Rake: RafterToRake;
    case Seam: RafterToSeam;
  };

  function validateAndPlanOpenings(face:RoofFaceNode):Result<Array<FramedOpeningBox>, String> {
    final boxes:Array<FramedOpeningBox> = [];
    final flange = preset.flange;
    final trimmerBand = 2 * flange;
    for (op in face.openings) {
      if (op.kind == Dormer) {
        final d = op.dormer;
        if (d == null) return Err('Missing dormer definition for opening #${op.id}');
        if (d.form != "shed")
          return Err('Dormer #${op.id} uses unsupported form "${d.form}"; general framing supports shed dormers');
        final dormerSlope = d.pitch / 100.0;
        if (face.isFlat() || dormerSlope >= face.slope - 1e-6)
          return Err('Shed dormer #${op.id} pitch must be less than host face slope');
      }
      var clearMinU = 0.0;
      var clearMaxU = 0.0;
      var clearMinV = 0.0;
      var clearMaxV = 0.0;
      var diameter = 0.0;
      var clearance = OPENING_CLEARANCE;
      if (op.kind == Penetration && op.round) {
        clearance = options.penetrationClearance;
        if (!clearance.isFinite() || clearance < MIN_PENETRATION_CLEARANCE)
          return Err('Circular penetration #${op.id} requires at least $MIN_PENETRATION_CLEARANCE mm framing clearance');
        diameter = op.source.width * 1.0;
        final halfU = diameter / 2 + clearance;
        final halfV = (diameter / 2) / face.normal.z + roof.spec.thickness * face.slope / 2 + clearance;
        clearMinU = op.centerU - halfU;
        clearMaxU = op.centerU + halfU;
        clearMinV = op.centerV - halfV;
        clearMaxV = op.centerV + halfV;
      } else {
        var pMinU = Math.POSITIVE_INFINITY;
        var pMaxU = Math.NEGATIVE_INFINITY;
        var pMinV = Math.POSITIVE_INFINITY;
        var pMaxV = Math.NEGATIVE_INFINITY;
        for (pt in op.polygon) {
          pMinU = Math.min(pMinU, pt.u);
          pMaxU = Math.max(pMaxU, pt.u);
          pMinV = Math.min(pMinV, pt.v);
          pMaxV = Math.max(pMaxV, pt.v);
        }
        final pad = op.kind == Dormer ? 0.0 : OPENING_CLEARANCE;
        clearance = pad;
        clearMinU = pMinU - pad;
        clearMaxU = pMaxU + pad;
        clearMinV = pMinV - pad;
        clearMaxV = pMaxV + pad;
      }
      final outerMinU = clearMinU - trimmerBand;
      final outerMaxU = clearMaxU + trimmerBand;
      final outerMinV = clearMinV - flange;
      final outerMaxV = clearMaxV + flange;
      final corners = [
        RoofLocalPoint(outerMinU, outerMinV),
        RoofLocalPoint(outerMaxU, outerMinV),
        RoofLocalPoint(outerMaxU, outerMaxV),
        RoofLocalPoint(outerMinU, outerMaxV)
      ];
      for (c in corners) {
        if (!pointInLocalPolygon(face, c.u, c.v) || minEdgeDistance(face, c.u, c.v) < flange - 1e-4)
          return Err('Opening #${op.id} has insufficient framing clearance from roof face ${face.index} boundaries');
      }
      final leftInnerU = clearMinU - flange / 2;
      final leftOuterU = clearMinU - 1.5 * flange;
      final rightInnerU = clearMaxU + flange / 2;
      final rightOuterU = clearMaxU + 1.5 * flange;
      final lowHeaderV = clearMinV - flange / 2;
      final highHeaderV = clearMaxV + flange / 2;
      // Ensure trimmer lines have full valid roof spans covering the opening headers.
      for (tu in [leftInnerU, leftOuterU, rightInnerU, rightOuterU]) {
        final hits = scanFaceAtU(face, tu);
        final span = findCoveringSpan(hits, lowHeaderV, highHeaderV);
        if (span == null)
          return Err('Opening #${op.id} trimmers do not clear roof face ${face.index} perimeter edges');
      }
      boxes.push(FramedOpeningBox(op, clearMinU, clearMaxU, clearMinV, clearMaxV, outerMinU, outerMaxU, outerMinV,
        outerMaxV, leftInnerU, leftOuterU, rightInnerU, rightOuterU, lowHeaderV, highHeaderV, diameter, clearance));
    }
    for (i in 0...boxes.length) {
      for (j in (i + 1)...boxes.length) {
        final a = boxes[i];
        final b = boxes[j];
        if (a.outerMinU < b.outerMaxU && a.outerMaxU > b.outerMinU && a.outerMinV < b.outerMaxV
          && a.outerMaxV > b.outerMinV) {
          return Err('Framed openings #${a.opening.id} and #${b.opening.id} overlap on roof face ${face.index}');
        }
      }
    }
    return Ok(boxes);
  }

  static function findCoveringSpan(hits:Array<ScanHit>, lowV:Float, highV:Float):Null<{lo:ScanHit, hi:ScanHit}> {
    var k = 0;
    while (k + 1 < hits.length) {
      final lo = hits[k], hi = hits[k + 1];
      if (lo.v <= lowV + 1e-4 && hi.v >= highV - 1e-4) return {lo: lo, hi: hi};
      k += 2;
    }
    return null;
  }

  function buildFace(face:RoofFaceNode):Result<Void, String> {
    final openingBoxes = validateAndPlanOpenings(face)?;

    // Build trimmer rafters, upper/lower headers, and dormer superstructures for every opening on this face.
    final lowHeaderByOpening:Map<String, RoofFrameMember> = [];
    final highHeaderByOpening:Map<String, RoofFrameMember> = [];
    for (box in openingBoxes) {
      final oid = box.opening.id;
      final trimmers:Array<RoofFrameMember> = [];
      final leftInner = buildTrimmer(face, oid, "left-inner", box.leftInnerU, box.lowHeaderV, box.highHeaderV);
      final leftOuter = buildTrimmer(face, oid, "left-outer", box.leftOuterU, box.lowHeaderV, box.highHeaderV);
      final rightInner = buildTrimmer(face, oid, "right-inner", box.rightInnerU, box.lowHeaderV, box.highHeaderV);
      final rightOuter = buildTrimmer(face, oid, "right-outer", box.rightOuterU, box.lowHeaderV, box.highHeaderV);
      if (leftInner == null || leftOuter == null || rightInner == null || rightOuter == null)
        return Err('Unable to resolve trimmer rafters for opening #$oid on face ${face.index}');
      trimmers.push(leftInner);
      trimmers.push(leftOuter);
      trimmers.push(rightInner);
      trimmers.push(rightOuter);

      // Stitch doubled trimmer pairs together via shared end/mid-span framing connections to the headers/tracks.
      // Note: doubled trimmers already connect at both ends to the same boundary tracks/hips/ridges,
      // and we also add web-to-web headers spanning between outer trimmers where needed.
      final lowHeader = addMember(RoofFrameMember('opening/$oid/header/low', OpeningHeader,
        'Opening #$oid lower header', preset, {faceIndex: face.index, openingId: oid}, {
          start: face.point(box.leftOuterU, box.lowHeaderV, 0),
          end: face.point(box.rightOuterU, box.lowHeaderV, 0),
          normalHint: face.normal,
          startCut: EndCut.SQUARE,
          endCut: EndCut.SQUARE
        }));
      final highHeader = addMember(RoofFrameMember('opening/$oid/header/high', OpeningHeader,
        'Opening #$oid upper header', preset, {faceIndex: face.index, openingId: oid}, {
          start: face.point(box.leftOuterU, box.highHeaderV, 0),
          end: face.point(box.rightOuterU, box.highHeaderV, 0),
          normalHint: face.normal,
          startCut: EndCut.SQUARE,
          endCut: EndCut.SQUARE
        }));
      lowHeaderByOpening.set(oid, lowHeader);
      highHeaderByOpening.set(oid, highHeader);

      for (t in trimmers) {
        final u = face.toLocal(t.start).x;
        addConnection(HeaderToTrimmer, lowHeader, t, face.point(u, box.lowHeaderV, 0), face.normal);
        addConnection(HeaderToTrimmer, highHeader, t, face.point(u, box.highHeaderV, 0), face.normal);
      }

      if (box.opening.kind == Dormer) {
        final d = box.opening.dormer;
        if (d == null) return Err('Missing dormer definition for #$oid');
        final dormerResult = buildShedDormer(face, box, d, {
          leftTrimmer: leftInner,
          rightTrimmer: rightInner,
          lowHeader: lowHeader,
          highHeader: highHeader,
          trimmerIds: [for (t in trimmers) t.id],
          headerIds: [lowHeader.id, highHeader.id]
        });
        if (dormerResult is Err(reason)) {
          return Err(reason);
        }
      } else {
        penetrations.push(PenetrationFrame(oid, face.index, box.opening.round, box.diameter, box.clearance,
          box.clearMinU, box.clearMaxU, box.clearMinV, box.clearMaxV, [for (t in trimmers) t.id],
          [lowHeader.id, highHeader.id]));
      }
    }

    // Generate regular common rafters and clipped hip/valley/opening jack rafters across the face.
    final stations = rafterStations(face);
    var commonSeq = 0;
    var jackSeq = 0;
    for (u in stations) {
      // Skip stations overlapping an opening's doubled trimmer band.
      if (openingBoxes.exists(b -> (u >= b.outerMinU - 10 && u <= b.clearMinU + 10)
        || (u >= b.clearMaxU - 10 && u <= b.outerMaxU + 10))) {
        continue;
      }

      final hits = scanFaceAtU(face, u);
      var k = 0;
      while (k + 1 < hits.length) {
        final loHit = hits[k];
        final hiHit = hits[k + 1];
        k += 2;
        final clipped = clipSpanAroundOpenings(u, loHit, hiHit, openingBoxes, lowHeaderByOpening, highHeaderByOpening);
        for (seg in clipped) {
          final spanLen = seg.vEnd - seg.vStart;
          if (spanLen < options.minJackLength) continue;
          final isJack = seg.loRole == Hip || seg.loRole == Valley || seg.hiRole == Hip || seg.hiRole == Valley
            || seg.loHeader != null || seg.hiHeader != null;
          final role:RoofMemberRole = isJack ? JackRafter : CommonRafter;
          final memberId = isJack ? 'face/${face.index}/jack/${++jackSeq}'
            : 'face/${face.index}/rafter/${++commonSeq}';
          final label = isJack ? "Jack rafter" : "Common rafter";
          final startCut = seg.loHeader != null ? EndCut.SQUARE : rafterEndCut(face, seg.loRef);
          final endCut = seg.hiHeader != null ? EndCut.SQUARE : rafterEndCut(face, seg.hiRef);
          final startPt = face.point(u, seg.vStart, 0);
          final endPt = face.point(u, seg.vEnd, 0);
          final rafter = addMember(RoofFrameMember(memberId, role, label, preset, {faceIndex: face.index}, {
            start: startPt,
            end: endPt,
            normalHint: face.normal,
            startCut: startCut,
            endCut: endCut
          }));

          final loTarget = seg.loHeader ?? edgeMember(seg.loRef.edgeIndex);
          if (loTarget != null) {
            final loKind = seg.loHeader != null ? JackToHeader : rafterEdgeConnectionKind(seg.loRole);
            addConnection(loKind, rafter, loTarget, startPt, face.normal);
          }
          final hiTarget = seg.hiHeader ?? edgeMember(seg.hiRef.edgeIndex);
          if (hiTarget != null) {
            final hiKind = seg.hiHeader != null ? JackToHeader : rafterEdgeConnectionKind(seg.hiRole);
            addConnection(hiKind, rafter, hiTarget, endPt, face.normal);
          }
        }
      }
    }
    return Ok();
  }

  function buildTrimmer(face:RoofFaceNode, openingId:String, slot:String, u:Float, lowV:Float,
      highV:Float):Null<RoofFrameMember> {
    final hits = scanFaceAtU(face, u);
    final span = findCoveringSpan(hits, lowV, highV);
    if (span == null) return null;
    final startPt = face.point(u, span.lo.v, 0);
    final endPt = face.point(u, span.hi.v, 0);
    final trimmer = addMember(RoofFrameMember('opening/$openingId/trimmer/$slot', TrimmerRafter,
      'Opening #$openingId trimmer', preset, {faceIndex: face.index, openingId: openingId}, {
        start: startPt,
        end: endPt,
        normalHint: face.normal,
        startCut: rafterEndCut(face, span.lo.edgeRef),
        endCut: rafterEndCut(face, span.hi.edgeRef)
      }));
    final loTarget = edgeMember(span.lo.edgeRef.edgeIndex);
    if (loTarget != null) {
      addConnection(rafterEdgeConnectionKind(span.lo.edgeRef.role), trimmer, loTarget, startPt,
        face.normal);
    }
    final hiTarget = edgeMember(span.hi.edgeRef.edgeIndex);
    if (hiTarget != null) {
      addConnection(rafterEdgeConnectionKind(span.hi.edgeRef.role), trimmer, hiTarget, endPt,
        face.normal);
    }
    return trimmer;
  }

  function clipSpanAroundOpenings(u:Float, loHit:ScanHit, hiHit:ScanHit, boxes:Array<FramedOpeningBox>,
      lowHeaders:Map<String, RoofFrameMember>, highHeaders:Map<String, RoofFrameMember>):Array<{
        vStart:Float,
        vEnd:Float,
        loRef:RoofFaceEdgeRef,
        hiRef:RoofFaceEdgeRef,
        loRole:RoofEdgeRole,
        hiRole:RoofEdgeRole,
        loHeader:Null<RoofFrameMember>,
        hiHeader:Null<RoofFrameMember>
      }> {
    final affecting = boxes.filter(b -> u > b.clearMinU + 10 && u < b.clearMaxU - 10 && b.highHeaderV > loHit.v
      && b.lowHeaderV < hiHit.v);
    if (affecting.length == 0) {
      return [
        {
          vStart: loHit.v,
          vEnd: hiHit.v,
          loRef: loHit.edgeRef,
          hiRef: hiHit.edgeRef,
          loRole: loHit.edgeRef.role,
          hiRole: hiHit.edgeRef.role,
          loHeader: null,
          hiHeader: null
        }
      ];
    }
    affecting.sort((a, b) -> std.Comparison.compare(a.lowHeaderV, b.lowHeaderV));
    final segments:Array<{
      vStart:Float,
      vEnd:Float,
      loRef:RoofFaceEdgeRef,
      hiRef:RoofFaceEdgeRef,
      loRole:RoofEdgeRole,
      hiRole:RoofEdgeRole,
      loHeader:Null<RoofFrameMember>,
      hiHeader:Null<RoofFrameMember>
    }> = [];
    var curV = loHit.v;
    final curRef = loHit.edgeRef;
    final curRole = loHit.edgeRef.role;
    var curHeader:Null<RoofFrameMember> = null;
    for (box in affecting) {
      final lowH = lowHeaders.get(box.opening.id);
      if (box.lowHeaderV > curV + 1e-3) {
        segments.push({
          vStart: curV,
          vEnd: box.lowHeaderV,
          loRef: curRef,
          hiRef: hiHit.edgeRef,
          loRole: curRole,
          hiRole: hiHit.edgeRef.role,
          loHeader: curHeader,
          hiHeader: lowH
        });
      }
      curV = box.highHeaderV;
      curHeader = highHeaders.get(box.opening.id);
    }
    if (hiHit.v > curV + 1e-3) {
      segments.push({
        vStart: curV,
        vEnd: hiHit.v,
        loRef: curRef,
        hiRef: hiHit.edgeRef,
        loRole: curRole,
        hiRole: hiHit.edgeRef.role,
        loHeader: curHeader,
        hiHeader: null
      });
    }
    return segments;
  }

  function rafterStations(face:RoofFaceNode):Array<Float> {
    final spacing = options.rafterSpacing;
    final margin = Math.max(preset.flange, 50.0);
    final usable = face.length - 2 * margin;
    if (usable <= 1e-3) return [face.length / 2];
    final bays:Int = Math.ceil(usable / spacing).max(1);
    final step = usable / bays;
    final result:Array<Float> = [];
    for (i in 0...(bays + 1)) {
      final u = margin + i * step;
      // Avoid landing directly on a vertical rake/seam edge.
      if (face.edges.exists(e -> Math.abs(e.start.u - e.end.u) < 1e-5 && Math.abs(e.start.u - u) < preset.flange * 0.5))
        continue;
      result.push(u);
    }
    return result;
  }

  function buildShedDormer(face:RoofFaceNode, box:FramedOpeningBox, d:Dormer,
      host:DormerHostFrame):Result<Void, String> {
    final leftTrimmer = host.leftTrimmer;
    final rightTrimmer = host.rightTrimmer;
    final lowHeader = host.lowHeader;
    final highHeader = host.highHeader;
    final trimmerIds = host.trimmerIds;
    final headerIds = host.headerIds;
    final oid = d.id;
    final cheekMembers:Array<String> = [];
    final frontMembers:Array<String> = [];
    final roofMembers:Array<String> = [];

    final pFrontLeftBot = face.point(box.leftInnerU, box.lowHeaderV, 0);
    final pFrontRightBot = face.point(box.rightInnerU, box.lowHeaderV, 0);
    final pRearLeftBot = face.point(box.leftInnerU, box.highHeaderV, 0);
    final pRearRightBot = face.point(box.rightInnerU, box.highHeaderV, 0);

    final runHoriz = (box.highHeaderV - box.lowHeaderV) * face.normal.z;
    final dormerSlope = d.pitch / 100.0;
    final eaveZ = pFrontLeftBot.z + roof.spec.thickness + d.height;
    final rawRearZ = eaveZ + dormerSlope * runHoriz;
    final rearZ = Math.max(pRearLeftBot.z, rawRearZ);
    final rearDrop = rearZ - pRearLeftBot.z;

    final pFrontLeftTop = Vec3(pFrontLeftBot.x, pFrontLeftBot.y, eaveZ);
    final pFrontRightTop = Vec3(pFrontRightBot.x, pFrontRightBot.y, eaveZ);
    final pRearLeftTop = Vec3(pRearLeftBot.x, pRearLeftBot.y, rearDrop < 50 ? pRearLeftBot.z : rearZ);
    final pRearRightTop = Vec3(pRearRightBot.x, pRearRightBot.y, rearDrop < 50 ? pRearRightBot.z : rearZ);

    final uphillPlan = Vec3(face.y.x, face.y.y, 0).normalized();
    final dormerNormal = face.x.cross(pRearLeftTop.subtract(pFrontLeftTop)).normalized();
    final dormerPlumbDeg = Math.atan(dormerSlope) * 180 / Math.PI;
    final cheekTopCut = EndCut(Plumb, dormerPlumbDeg, 0);
    final cheekBotCut = EndCut(Plumb, face.pitchDeg, 0);

    // 1. Left and right cheek walls: raking bottom track on host trimmer, sloping top track, vertical stud pack.
    final cheekFrontStuds:Array<RoofFrameMember> = [];
    final cheekTopTracks:Array<RoofFrameMember> = [];
    final cheekSides = [
      {
        name: "left",
        frontBot: pFrontLeftBot,
        rearBot: pRearLeftBot,
        frontTop: pFrontLeftTop,
        rearTop: pRearLeftTop,
        trimmer: leftTrimmer,
        outward: face.x.scale(-1)
      },
      {
        name: "right",
        frontBot: pFrontRightBot,
        rearBot: pRearRightBot,
        frontTop: pFrontRightTop,
        rearTop: pRearRightTop,
        trimmer: rightTrimmer,
        outward: face.x
      }
    ];

    final dormerHost:RoofMemberHost = {faceIndex: face.index, openingId: oid};
    for (side in cheekSides) {
      final botTrack = addMember(RoofFrameMember('dormer/$oid/cheek/${side.name}/bottom-track', DormerCheekTrack,
        'Dormer #$oid ${side.name} cheek bottom track', preset, dormerHost, {
          start: side.frontBot,
          end: side.rearBot,
          normalHint: face.normal,
          startCut: cheekBotCut,
          endCut: cheekBotCut
        }));
      cheekMembers.push(botTrack.id);
      addConnection(DormerToMainRoof, botTrack, side.trimmer, side.frontBot, face.normal);
      addConnection(DormerToMainRoof, botTrack, side.trimmer, side.rearBot, face.normal);

      final topTrack = addMember(RoofFrameMember('dormer/$oid/cheek/${side.name}/top-track', DormerCheekTrack,
        'Dormer #$oid ${side.name} cheek top track', preset, dormerHost, {
          start: side.frontTop,
          end: side.rearTop,
          normalHint: dormerNormal,
          startCut: cheekTopCut,
          endCut: cheekTopCut
        }));
      cheekMembers.push(topTrack.id);
      cheekTopTracks.push(topTrack);

      final studBays:Int = Math.ceil(runHoriz / options.dormerStudSpacing).max(1);
      for (i in 0...(studBays + 1)) {
        final t = i / studBays;
        final bot = side.frontBot.add(side.rearBot.subtract(side.frontBot).scale(t));
        final top = side.frontTop.add(side.rearTop.subtract(side.frontTop).scale(t));
        final h = top.z - bot.z;
        if (i == studBays && h < 50) {
          // Cheek top and bottom tracks meet directly at the main roof upper header.
          addConnection(DormerToMainRoof, topTrack, highHeader, side.rearBot, face.normal);
          addConnection(DormerWallJoint, topTrack, botTrack, side.rearBot, side.outward);
          continue;
        }
        if (h < 50) continue;
        final stud = addMember(RoofFrameMember('dormer/$oid/cheek/${side.name}/stud/${i + 1}', DormerCheekStud,
          'Dormer #$oid ${side.name} cheek stud', preset, dormerHost, {
            start: bot,
            end: top,
            normalHint: side.outward,
            startCut: cheekBotCut,
            endCut: cheekTopCut
          }));
        cheekMembers.push(stud.id);
        addConnection(DormerWallJoint, stud, botTrack, bot, side.outward);
        addConnection(DormerWallJoint, stud, topTrack, top, side.outward);
        if (i == 0) cheekFrontStuds.push(stud);
      }
    }

    // 2. Front wall: bottom track on main lower header, top track at dormer eave, corner studs,
    //    window jambs, window header, window sill, and cripples.
    final frontOutward = uphillPlan.scale(-1);
    final frontBotTrack = addMember(RoofFrameMember('dormer/$oid/front/bottom-track', DormerFrontTrack,
      'Dormer #$oid front bottom track', preset, dormerHost, {
        start: pFrontLeftBot,
        end: pFrontRightBot,
        normalHint: Vec3.Z,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    final frontTopTrack = addMember(RoofFrameMember('dormer/$oid/front/top-track', DormerFrontTrack,
      'Dormer #$oid front top track', preset, dormerHost, {
        start: pFrontLeftTop,
        end: pFrontRightTop,
        normalHint: Vec3.Z,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    frontMembers.push(frontBotTrack.id);
    frontMembers.push(frontTopTrack.id);

    addConnection(DormerToMainRoof, frontBotTrack, lowHeader, pFrontLeftBot, face.normal);
    addConnection(DormerToMainRoof, frontBotTrack, lowHeader, pFrontRightBot, face.normal);

    final frontLeftKing = addMember(RoofFrameMember('dormer/$oid/front/stud/left', DormerFrontStud,
      'Dormer #$oid front left king stud', preset, dormerHost, {
        start: pFrontLeftBot,
        end: pFrontLeftTop,
        normalHint: frontOutward,
        startCut: EndCut.SQUARE,
        endCut: cheekTopCut
      }));
    final frontRightKing = addMember(RoofFrameMember('dormer/$oid/front/stud/right', DormerFrontStud,
      'Dormer #$oid front right king stud', preset, dormerHost, {
        start: pFrontRightBot,
        end: pFrontRightTop,
        normalHint: frontOutward,
        startCut: EndCut.SQUARE,
        endCut: cheekTopCut
      }));
    frontMembers.push(frontLeftKing.id);
    frontMembers.push(frontRightKing.id);

    addConnection(DormerWallJoint, frontLeftKing, frontBotTrack, pFrontLeftBot, frontOutward);
    addConnection(DormerWallJoint, frontLeftKing, frontTopTrack, pFrontLeftTop, frontOutward);
    addConnection(DormerWallJoint, frontRightKing, frontBotTrack, pFrontRightBot, frontOutward);
    addConnection(DormerWallJoint, frontRightKing, frontTopTrack, pFrontRightTop, frontOutward);
    if (cheekFrontStuds.length == 2) {
      addConnection(DormerWallJoint, frontLeftKing, cheekFrontStuds[0], pFrontLeftBot, frontOutward);
      addConnection(DormerWallJoint, frontRightKing, cheekFrontStuds[1], pFrontRightBot, frontOutward);
    }

    // Front window opening framing (jambs, header, sill, cripples).
    final frontWidth = pFrontRightBot.subtract(pFrontLeftBot).length();
    final innerHalf = Math.max(100.0, frontWidth / 2 - d.walls.thickness);
    final winHalf = Math.min(innerHalf * 0.8, frontWidth / 2 - preset.flange * 1.5);
    final sillZ = Math.max(pFrontLeftBot.z + preset.flange + 80,
      pFrontLeftBot.z + roof.spec.thickness + d.height * 0.2);
    final headZ = Math.min(eaveZ - preset.flange - 80, eaveZ - d.height * 0.12);
    if (winHalf > 80 && headZ - sillZ > 150) {
      final midBot = pFrontLeftBot.add(pFrontRightBot).scale(0.5);
      final leftJambBot = midBot.add(face.x.scale(-winHalf));
      final rightJambBot = midBot.add(face.x.scale(winHalf));
      final leftJambTop = Vec3(leftJambBot.x, leftJambBot.y, eaveZ);
      final rightJambTop = Vec3(rightJambBot.x, rightJambBot.y, eaveZ);

      final leftJamb = addMember(RoofFrameMember('dormer/$oid/front/jamb/left', DormerFrontJamb,
        'Dormer #$oid front left jamb', preset, dormerHost, {
          start: leftJambBot,
          end: leftJambTop,
          normalHint: frontOutward,
          startCut: EndCut.SQUARE,
          endCut: cheekTopCut
        }));
      final rightJamb = addMember(RoofFrameMember('dormer/$oid/front/jamb/right', DormerFrontJamb,
        'Dormer #$oid front right jamb', preset, dormerHost, {
          start: rightJambBot,
          end: rightJambTop,
          normalHint: frontOutward,
          startCut: EndCut.SQUARE,
          endCut: cheekTopCut
        }));
      frontMembers.push(leftJamb.id);
      frontMembers.push(rightJamb.id);

      addConnection(DormerWallJoint, leftJamb, frontBotTrack, leftJambBot, frontOutward);
      addConnection(DormerWallJoint, leftJamb, frontTopTrack, leftJambTop, frontOutward);
      addConnection(DormerWallJoint, rightJamb, frontBotTrack, rightJambBot, frontOutward);
      addConnection(DormerWallJoint, rightJamb, frontTopTrack, rightJambTop, frontOutward);

      final pHeadL = Vec3(leftJambBot.x, leftJambBot.y, headZ);
      final pHeadR = Vec3(rightJambBot.x, rightJambBot.y, headZ);
      final frontHeader = addMember(RoofFrameMember('dormer/$oid/front/header', DormerFrontHeader,
        'Dormer #$oid front opening header', preset, dormerHost, {
          start: pHeadL,
          end: pHeadR,
          normalHint: Vec3.Z,
          startCut: EndCut.SQUARE,
          endCut: EndCut.SQUARE
        }));
      frontMembers.push(frontHeader.id);
      addConnection(DormerWallJoint, frontHeader, leftJamb, pHeadL, frontOutward);
      addConnection(DormerWallJoint, frontHeader, rightJamb, pHeadR, frontOutward);

      final pSillL = Vec3(leftJambBot.x, leftJambBot.y, sillZ);
      final pSillR = Vec3(rightJambBot.x, rightJambBot.y, sillZ);
      final frontSill = addMember(RoofFrameMember('dormer/$oid/front/sill', DormerFrontSill,
        'Dormer #$oid front opening sill', preset, dormerHost, {
          start: pSillL,
          end: pSillR,
          normalHint: Vec3.Z,
          startCut: EndCut.SQUARE,
          endCut: EndCut.SQUARE
        }));
      frontMembers.push(frontSill.id);
      addConnection(DormerWallJoint, frontSill, leftJamb, pSillL, frontOutward);
      addConnection(DormerWallJoint, frontSill, rightJamb, pSillR, frontOutward);

      // Cripple studs below sill and above header.
      final winSpan = 2 * winHalf;
      final crippleBays:Int = Math.ceil(winSpan / options.dormerStudSpacing).max(1);
      for (i in 1...crippleBays) {
        final f = i / crippleBays;
        final cx = leftJambBot.add(rightJambBot.subtract(leftJambBot).scale(f));
        if (sillZ - cx.z >= 80) {
          final topPt = Vec3(cx.x, cx.y, sillZ);
          final cripple = addMember(RoofFrameMember('dormer/$oid/front/cripple/below/$i', DormerFrontStud,
            'Dormer #$oid front sill cripple', preset, dormerHost, {
              start: cx,
              end: topPt,
              normalHint: frontOutward,
              startCut: EndCut.SQUARE,
              endCut: EndCut.SQUARE
            }));
          frontMembers.push(cripple.id);
          addConnection(DormerWallJoint, cripple, frontBotTrack, cx, frontOutward);
          addConnection(DormerWallJoint, cripple, frontSill, topPt, frontOutward);
        }
        if (eaveZ - headZ >= 80) {
          final botPt = Vec3(cx.x, cx.y, headZ);
          final topPt = Vec3(cx.x, cx.y, eaveZ);
          final cripple = addMember(RoofFrameMember('dormer/$oid/front/cripple/above/$i', DormerFrontStud,
            'Dormer #$oid front header cripple', preset, dormerHost, {
              start: botPt,
              end: topPt,
              normalHint: frontOutward,
              startCut: EndCut.SQUARE,
              endCut: cheekTopCut
            }));
          frontMembers.push(cripple.id);
          addConnection(DormerWallJoint, cripple, frontHeader, botPt, frontOutward);
          addConnection(DormerWallJoint, cripple, frontTopTrack, topPt, frontOutward);
        }
      }
    }

    // 3. Dormer roof: front eave track, rear ledger track, and sloped dormer rafters.
    final roofFrontTrack = addMember(RoofFrameMember('dormer/$oid/roof/track/front', DormerRoofTrack,
      'Dormer #$oid roof front track', preset, dormerHost, {
        start: pFrontLeftTop,
        end: pFrontRightTop,
        normalHint: dormerNormal,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    final roofRearTrack = addMember(RoofFrameMember('dormer/$oid/roof/track/rear', DormerRoofTrack,
      'Dormer #$oid roof rear ledger', preset, dormerHost, {
        start: pRearLeftTop,
        end: pRearRightTop,
        normalHint: dormerNormal,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    roofMembers.push(roofFrontTrack.id);
    roofMembers.push(roofRearTrack.id);

    addConnection(DormerRoofJoint, roofFrontTrack, frontTopTrack, pFrontLeftTop, dormerNormal);
    addConnection(DormerRoofJoint, roofFrontTrack, frontTopTrack, pFrontRightTop, dormerNormal);
    if (cheekTopTracks.length == 2) {
      addConnection(DormerRoofJoint, roofFrontTrack, cheekTopTracks[0], pFrontLeftTop, dormerNormal);
      addConnection(DormerRoofJoint, roofFrontTrack, cheekTopTracks[1], pFrontRightTop, dormerNormal);
      addConnection(DormerRoofJoint, roofRearTrack, cheekTopTracks[0], pRearLeftTop, dormerNormal);
      addConnection(DormerRoofJoint, roofRearTrack, cheekTopTracks[1], pRearRightTop, dormerNormal);
    }
    if (rearDrop < 50) {
      addConnection(DormerToMainRoof, roofRearTrack, highHeader, pRearLeftTop, face.normal);
      addConnection(DormerToMainRoof, roofRearTrack, highHeader, pRearRightTop, face.normal);
    }

    final rafterBays:Int = Math.ceil(frontWidth / options.dormerRafterSpacing).max(1);
    for (i in 0...(rafterBays + 1)) {
      final f = i / rafterBays;
      final rStart = pFrontLeftTop.add(pFrontRightTop.subtract(pFrontLeftTop).scale(f));
      final rEnd = pRearLeftTop.add(pRearRightTop.subtract(pRearLeftTop).scale(f));
      final rafter = addMember(RoofFrameMember('dormer/$oid/roof/rafter/${i + 1}', DormerRafter,
        'Dormer #$oid roof rafter', preset, dormerHost, {
          start: rStart,
          end: rEnd,
          normalHint: dormerNormal,
          startCut: cheekTopCut,
          endCut: cheekTopCut
        }));
      roofMembers.push(rafter.id);
      addConnection(DormerRoofJoint, rafter, roofFrontTrack, rStart, dormerNormal);
      addConnection(DormerRoofJoint, rafter, roofRearTrack, rEnd, dormerNormal);
    }

    dormers.push(DormerFrame(oid, face.index, trimmerIds, headerIds, cheekMembers, frontMembers, roofMembers));
    return Ok();
  }
}
