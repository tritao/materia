package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.Dormer;
import materia.bim.core.Roof;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.GeneralRoofFeatures.DormerHostFrame;
import materia.framing.MemberPose.Vec3;
import materia.framing.RoofTopology.RoofFaceEdgeRef;
import materia.framing.RoofTopology.RoofFaceNode;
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

/** Headless general roof framing resolver consuming `RoofTopology` (`RoofFaceGraph`).
    Handles hip, valley, pyramid, multi-wing non-rectangular faces, circular penetrations,
    rectangular openings, and shed dormers with single-owner joint members, clipped jack
    rafters with bevel/mitre cuts, deterministic piece identities, world `MemberPose`s,
    and full `ConnectionAudit` connectivity. */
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

  internal function addMember(member:RoofFrameMember):RoofFrameMember {
    if (memberById.exists(member.id)) throw Exception('Duplicate roof frame member ID ${member.id}');
    memberById.set(member.id, member);
    members.push(member);
    return member;
  }

  internal function addConnection(kind:RoofConnectionKind, first:RoofFrameMember, second:RoofFrameMember, point:Vec3,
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
      final ordered = GeneralRoofCuts.canonicalOrder(edge.start, edge.end, edge.role == Ridge);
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
        final kind = GeneralRoofCuts.classifyJointConnection(hub.role, peer.role);
        addConnection(kind, hub, peer, pt, hub.pose.normal.add(peer.pose.normal));
      }
    }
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
        final startCut = GeneralRoofCuts.perimeterEndCut(face, ref, prevRef);
        final endCut = GeneralRoofCuts.perimeterEndCut(face, ref, nextRef);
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

  internal function edgeMember(edgeIndex:Int):Null<RoofFrameMember>
    return jointByEdge.get(edgeIndex) ?? rimByEdge.get(edgeIndex);

  function buildFace(face:RoofFaceNode):Result<Void, String> {
    final openingBoxes = GeneralRoofFeatures.validateAndPlanOpenings(this, face)?;

    // Build trimmer rafters, upper/lower headers, and dormer superstructures for every opening on this face.
    final lowHeaderByOpening:Map<String, RoofFrameMember> = [];
    final highHeaderByOpening:Map<String, RoofFrameMember> = [];
    for (box in openingBoxes) {
      final oid = box.opening.id;
      final trimmers:Array<RoofFrameMember> = [];
      final leftInner = GeneralRoofFeatures.buildTrimmer(this, face, oid, "left-inner", box.leftInnerU, box.lowHeaderV,
        box.highHeaderV);
      final leftOuter = GeneralRoofFeatures.buildTrimmer(this, face, oid, "left-outer", box.leftOuterU, box.lowHeaderV,
        box.highHeaderV);
      final rightInner = GeneralRoofFeatures.buildTrimmer(this, face, oid, "right-inner", box.rightInnerU,
        box.lowHeaderV, box.highHeaderV);
      final rightOuter = GeneralRoofFeatures.buildTrimmer(this, face, oid, "right-outer", box.rightOuterU,
        box.lowHeaderV, box.highHeaderV);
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
        final dormerResult = GeneralRoofFeatures.buildShedDormer(this, face, box, d,
          DormerHostFrame(leftInner, rightInner, lowHeader, highHeader,
          [for (t in trimmers) t.id], [lowHeader.id, highHeader.id]));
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

      final hits = GeneralRoofCuts.scanFaceAtU(face, u);
      var k = 0;
      while (k + 1 < hits.length) {
        final loHit = hits[k];
        final hiHit = hits[k + 1];
        k += 2;
        final clipped = GeneralRoofFeatures.clipSpanAroundOpenings(u, loHit, hiHit, openingBoxes,
          lowHeaderByOpening, highHeaderByOpening);
        for (seg in clipped) {
          final spanLen = seg.vEnd - seg.vStart;
          if (spanLen < options.minJackLength) continue;
          final isJack = seg.loRole == Hip || seg.loRole == Valley || seg.hiRole == Hip || seg.hiRole == Valley
            || seg.loHeader != null || seg.hiHeader != null;
          final role:RoofMemberRole = isJack ? JackRafter : CommonRafter;
          final memberId = isJack ? 'face/${face.index}/jack/${++jackSeq}'
            : 'face/${face.index}/rafter/${++commonSeq}';
          final label = isJack ? "Jack rafter" : "Common rafter";
          final startCut = seg.loHeader != null ? EndCut.SQUARE : GeneralRoofCuts.rafterEndCut(face, seg.loRef);
          final endCut = seg.hiHeader != null ? EndCut.SQUARE : GeneralRoofCuts.rafterEndCut(face, seg.hiRef);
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
            final loKind = seg.loHeader != null ? JackToHeader : GeneralRoofCuts.rafterEdgeConnectionKind(seg.loRole);
            addConnection(loKind, rafter, loTarget, startPt, face.normal);
          }
          final hiTarget = seg.hiHeader ?? edgeMember(seg.hiRef.edgeIndex);
          if (hiTarget != null) {
            final hiKind = seg.hiHeader != null ? JackToHeader : GeneralRoofCuts.rafterEdgeConnectionKind(seg.hiRole);
            addConnection(hiKind, rafter, hiTarget, endPt, face.normal);
          }
        }
      }
    }
    return Ok();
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
}
