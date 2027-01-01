package materia.framing;

import materia.bim.core.Dormer;
import materia.framing.GeneralRoofCuts.ScanHit;
import materia.framing.GeneralRoofFraming.DormerFrame;
import materia.framing.GeneralRoofFraming.EndCut;
import materia.framing.GeneralRoofFraming.RoofFrameMember;
import materia.framing.MemberPose.Vec3;
import materia.framing.RoofTopology.RoofEdgeRole;
import materia.framing.RoofTopology.RoofFaceEdgeRef;
import materia.framing.RoofTopology.RoofFaceNode;
import materia.framing.RoofTopology.RoofFaceOpening;
import materia.framing.RoofTopology.RoofLocalPoint;

internal struct FramedOpeningBox {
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
internal struct DormerHostFrame {
  public final leftTrimmer:RoofFrameMember;
  public final rightTrimmer:RoofFrameMember;
  public final lowHeader:RoofFrameMember;
  public final highHeader:RoofFrameMember;
  public final trimmerIds:Array<String>;
  public final headerIds:Array<String>;
}

/** Framing of the penetrations, skylights and shed dormers of a roof face. */
internal class GeneralRoofFeatures {
  internal static function validateAndPlanOpenings(frame:GeneralRoofFraming,
      face:RoofFaceNode):Result<Array<FramedOpeningBox>, String> {
    final boxes:Array<FramedOpeningBox> = [];
    final flange = frame.preset.flange;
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
      var clearance = GeneralRoofFraming.OPENING_CLEARANCE;
      if (op.kind == Penetration && op.round) {
        clearance = frame.options.penetrationClearance;
        if (!clearance.isFinite() || clearance < GeneralRoofFraming.MIN_PENETRATION_CLEARANCE)
          return Err('Circular penetration #${op.id} requires at least ${GeneralRoofFraming.MIN_PENETRATION_CLEARANCE} mm framing clearance');
        diameter = op.source.width * 1.0;
        final halfU = diameter / 2 + clearance;
        final halfV = (diameter / 2) / face.normal.z + frame.roof.spec.thickness * face.slope / 2 + clearance;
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
        final pad = op.kind == Dormer ? 0.0 : GeneralRoofFraming.OPENING_CLEARANCE;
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
        if (!GeneralRoofCuts.pointInLocalPolygon(face, c.u, c.v)
          || GeneralRoofCuts.minEdgeDistance(face, c.u, c.v) < flange - 1e-4) {
          return Err('Opening #${op.id} has insufficient framing clearance from roof face ${face.index} boundaries');
        }
      }
      final leftInnerU = clearMinU - flange / 2;
      final leftOuterU = clearMinU - 1.5 * flange;
      final rightInnerU = clearMaxU + flange / 2;
      final rightOuterU = clearMaxU + 1.5 * flange;
      final lowHeaderV = clearMinV - flange / 2;
      final highHeaderV = clearMaxV + flange / 2;
      // Ensure trimmer lines have full valid roof spans covering the opening headers.
      for (tu in [leftInnerU, leftOuterU, rightInnerU, rightOuterU]) {
        final hits = GeneralRoofCuts.scanFaceAtU(face, tu);
        final span = GeneralRoofCuts.findCoveringSpan(hits, lowHeaderV, highHeaderV);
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

  internal static function buildTrimmer(frame:GeneralRoofFraming, face:RoofFaceNode, openingId:String, slot:String,
      u:Float, lowV:Float,
      highV:Float):Null<RoofFrameMember> {
    final hits = GeneralRoofCuts.scanFaceAtU(face, u);
    final span = GeneralRoofCuts.findCoveringSpan(hits, lowV, highV);
    if (span == null) return null;
    final startPt = face.point(u, span.lo.v, 0);
    final endPt = face.point(u, span.hi.v, 0);
    final trimmer = frame.addMember(RoofFrameMember('opening/$openingId/trimmer/$slot', TrimmerRafter,
      'Opening #$openingId trimmer', frame.preset, {faceIndex: face.index, openingId: openingId}, {
        start: startPt,
        end: endPt,
        normalHint: face.normal,
        startCut: GeneralRoofCuts.rafterEndCut(face, span.lo.edgeRef),
        endCut: GeneralRoofCuts.rafterEndCut(face, span.hi.edgeRef)
      }));
    final loTarget = frame.edgeMember(span.lo.edgeRef.edgeIndex);
    if (loTarget != null) {
      frame.addConnection(GeneralRoofCuts.rafterEdgeConnectionKind(span.lo.edgeRef.role), trimmer, loTarget, startPt,
        face.normal);
    }
    final hiTarget = frame.edgeMember(span.hi.edgeRef.edgeIndex);
    if (hiTarget != null) {
      frame.addConnection(GeneralRoofCuts.rafterEdgeConnectionKind(span.hi.edgeRef.role), trimmer, hiTarget, endPt,
        face.normal);
    }
    return trimmer;
  }

  internal static function clipSpanAroundOpenings(u:Float, loHit:ScanHit, hiHit:ScanHit,
      boxes:Array<FramedOpeningBox>,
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

  internal static function buildShedDormer(frame:GeneralRoofFraming, face:RoofFaceNode, box:FramedOpeningBox, d:Dormer,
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
    final eaveZ = pFrontLeftBot.z + frame.roof.spec.thickness + d.height;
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

    final dormerHost = {faceIndex: face.index, openingId: oid};
    for (side in cheekSides) {
      final botTrack = frame.addMember(RoofFrameMember('dormer/$oid/cheek/${side.name}/bottom-track', DormerCheekTrack,
        'Dormer #$oid ${side.name} cheek bottom track', frame.preset, dormerHost, {
          start: side.frontBot,
          end: side.rearBot,
          normalHint: face.normal,
          startCut: cheekBotCut,
          endCut: cheekBotCut
        }));
      cheekMembers.push(botTrack.id);
      frame.addConnection(DormerToMainRoof, botTrack, side.trimmer, side.frontBot, face.normal);
      frame.addConnection(DormerToMainRoof, botTrack, side.trimmer, side.rearBot, face.normal);

      final topTrack = frame.addMember(RoofFrameMember('dormer/$oid/cheek/${side.name}/top-track', DormerCheekTrack,
        'Dormer #$oid ${side.name} cheek top track', frame.preset, dormerHost, {
          start: side.frontTop,
          end: side.rearTop,
          normalHint: dormerNormal,
          startCut: cheekTopCut,
          endCut: cheekTopCut
        }));
      cheekMembers.push(topTrack.id);
      cheekTopTracks.push(topTrack);

      final studBays:Int = Math.ceil(runHoriz / frame.options.dormerStudSpacing).max(1);
      for (i in 0...(studBays + 1)) {
        final t = i / studBays;
        final bot = side.frontBot.add(side.rearBot.subtract(side.frontBot).scale(t));
        final top = side.frontTop.add(side.rearTop.subtract(side.frontTop).scale(t));
        final h = top.z - bot.z;
        if (i == studBays && h < 50) {
          // Cheek top and bottom tracks meet directly at the main roof upper header.
          frame.addConnection(DormerToMainRoof, topTrack, highHeader, side.rearBot, face.normal);
          frame.addConnection(DormerWallJoint, topTrack, botTrack, side.rearBot, side.outward);
          continue;
        }
        if (h < 50) continue;
        final stud = frame.addMember(RoofFrameMember('dormer/$oid/cheek/${side.name}/stud/${i + 1}', DormerCheekStud,
          'Dormer #$oid ${side.name} cheek stud', frame.preset, dormerHost, {
            start: bot,
            end: top,
            normalHint: side.outward,
            startCut: cheekBotCut,
            endCut: cheekTopCut
          }));
        cheekMembers.push(stud.id);
        frame.addConnection(DormerWallJoint, stud, botTrack, bot, side.outward);
        frame.addConnection(DormerWallJoint, stud, topTrack, top, side.outward);
        if (i == 0) cheekFrontStuds.push(stud);
      }
    }

    // 2. Front wall: bottom track on main lower header, top track at dormer eave, corner studs,
    //    window jambs, window header, window sill, and cripples.
    final frontOutward = uphillPlan.scale(-1);
    final frontBotTrack = frame.addMember(RoofFrameMember('dormer/$oid/front/bottom-track', DormerFrontTrack,
      'Dormer #$oid front bottom track', frame.preset, dormerHost, {
        start: pFrontLeftBot,
        end: pFrontRightBot,
        normalHint: Vec3.Z,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    final frontTopTrack = frame.addMember(RoofFrameMember('dormer/$oid/front/top-track', DormerFrontTrack,
      'Dormer #$oid front top track', frame.preset, dormerHost, {
        start: pFrontLeftTop,
        end: pFrontRightTop,
        normalHint: Vec3.Z,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    frontMembers.push(frontBotTrack.id);
    frontMembers.push(frontTopTrack.id);

    frame.addConnection(DormerToMainRoof, frontBotTrack, lowHeader, pFrontLeftBot, face.normal);
    frame.addConnection(DormerToMainRoof, frontBotTrack, lowHeader, pFrontRightBot, face.normal);

    final frontLeftKing = frame.addMember(RoofFrameMember('dormer/$oid/front/stud/left', DormerFrontStud,
      'Dormer #$oid front left king stud', frame.preset, dormerHost, {
        start: pFrontLeftBot,
        end: pFrontLeftTop,
        normalHint: frontOutward,
        startCut: EndCut.SQUARE,
        endCut: cheekTopCut
      }));
    final frontRightKing = frame.addMember(RoofFrameMember('dormer/$oid/front/stud/right', DormerFrontStud,
      'Dormer #$oid front right king stud', frame.preset, dormerHost, {
        start: pFrontRightBot,
        end: pFrontRightTop,
        normalHint: frontOutward,
        startCut: EndCut.SQUARE,
        endCut: cheekTopCut
      }));
    frontMembers.push(frontLeftKing.id);
    frontMembers.push(frontRightKing.id);

    frame.addConnection(DormerWallJoint, frontLeftKing, frontBotTrack, pFrontLeftBot, frontOutward);
    frame.addConnection(DormerWallJoint, frontLeftKing, frontTopTrack, pFrontLeftTop, frontOutward);
    frame.addConnection(DormerWallJoint, frontRightKing, frontBotTrack, pFrontRightBot, frontOutward);
    frame.addConnection(DormerWallJoint, frontRightKing, frontTopTrack, pFrontRightTop, frontOutward);
    if (cheekFrontStuds.length == 2) {
      frame.addConnection(DormerWallJoint, frontLeftKing, cheekFrontStuds[0], pFrontLeftBot, frontOutward);
      frame.addConnection(DormerWallJoint, frontRightKing, cheekFrontStuds[1], pFrontRightBot, frontOutward);
    }

    // Front window opening framing (jambs, header, sill, cripples).
    final frontWidth = pFrontRightBot.subtract(pFrontLeftBot).length();
    final innerHalf = Math.max(100.0, frontWidth / 2 - d.walls.thickness);
    final winHalf = Math.min(innerHalf * 0.8, frontWidth / 2 - frame.preset.flange * 1.5);
    final sillZ = Math.max(pFrontLeftBot.z + frame.preset.flange + 80,
      pFrontLeftBot.z + frame.roof.spec.thickness + d.height * 0.2);
    final headZ = Math.min(eaveZ - frame.preset.flange - 80, eaveZ - d.height * 0.12);
    if (winHalf > 80 && headZ - sillZ > 150) {
      final midBot = pFrontLeftBot.add(pFrontRightBot).scale(0.5);
      final leftJambBot = midBot.add(face.x.scale(-winHalf));
      final rightJambBot = midBot.add(face.x.scale(winHalf));
      final leftJambTop = Vec3(leftJambBot.x, leftJambBot.y, eaveZ);
      final rightJambTop = Vec3(rightJambBot.x, rightJambBot.y, eaveZ);

      final leftJamb = frame.addMember(RoofFrameMember('dormer/$oid/front/jamb/left', DormerFrontJamb,
        'Dormer #$oid front left jamb', frame.preset, dormerHost, {
          start: leftJambBot,
          end: leftJambTop,
          normalHint: frontOutward,
          startCut: EndCut.SQUARE,
          endCut: cheekTopCut
        }));
      final rightJamb = frame.addMember(RoofFrameMember('dormer/$oid/front/jamb/right', DormerFrontJamb,
        'Dormer #$oid front right jamb', frame.preset, dormerHost, {
          start: rightJambBot,
          end: rightJambTop,
          normalHint: frontOutward,
          startCut: EndCut.SQUARE,
          endCut: cheekTopCut
        }));
      frontMembers.push(leftJamb.id);
      frontMembers.push(rightJamb.id);

      frame.addConnection(DormerWallJoint, leftJamb, frontBotTrack, leftJambBot, frontOutward);
      frame.addConnection(DormerWallJoint, leftJamb, frontTopTrack, leftJambTop, frontOutward);
      frame.addConnection(DormerWallJoint, rightJamb, frontBotTrack, rightJambBot, frontOutward);
      frame.addConnection(DormerWallJoint, rightJamb, frontTopTrack, rightJambTop, frontOutward);

      final pHeadL = Vec3(leftJambBot.x, leftJambBot.y, headZ);
      final pHeadR = Vec3(rightJambBot.x, rightJambBot.y, headZ);
      final frontHeader = frame.addMember(RoofFrameMember('dormer/$oid/front/header', DormerFrontHeader,
        'Dormer #$oid front opening header', frame.preset, dormerHost, {
          start: pHeadL,
          end: pHeadR,
          normalHint: Vec3.Z,
          startCut: EndCut.SQUARE,
          endCut: EndCut.SQUARE
        }));
      frontMembers.push(frontHeader.id);
      frame.addConnection(DormerWallJoint, frontHeader, leftJamb, pHeadL, frontOutward);
      frame.addConnection(DormerWallJoint, frontHeader, rightJamb, pHeadR, frontOutward);

      final pSillL = Vec3(leftJambBot.x, leftJambBot.y, sillZ);
      final pSillR = Vec3(rightJambBot.x, rightJambBot.y, sillZ);
      final frontSill = frame.addMember(RoofFrameMember('dormer/$oid/front/sill', DormerFrontSill,
        'Dormer #$oid front opening sill', frame.preset, dormerHost, {
          start: pSillL,
          end: pSillR,
          normalHint: Vec3.Z,
          startCut: EndCut.SQUARE,
          endCut: EndCut.SQUARE
        }));
      frontMembers.push(frontSill.id);
      frame.addConnection(DormerWallJoint, frontSill, leftJamb, pSillL, frontOutward);
      frame.addConnection(DormerWallJoint, frontSill, rightJamb, pSillR, frontOutward);

      // Cripple studs below sill and above header.
      final winSpan = 2 * winHalf;
      final crippleBays:Int = Math.ceil(winSpan / frame.options.dormerStudSpacing).max(1);
      for (i in 1...crippleBays) {
        final f = i / crippleBays;
        final cx = leftJambBot.add(rightJambBot.subtract(leftJambBot).scale(f));
        if (sillZ - cx.z >= 80) {
          final topPt = Vec3(cx.x, cx.y, sillZ);
          final cripple = frame.addMember(RoofFrameMember('dormer/$oid/front/cripple/below/$i', DormerFrontStud,
            'Dormer #$oid front sill cripple', frame.preset, dormerHost, {
              start: cx,
              end: topPt,
              normalHint: frontOutward,
              startCut: EndCut.SQUARE,
              endCut: EndCut.SQUARE
            }));
          frontMembers.push(cripple.id);
          frame.addConnection(DormerWallJoint, cripple, frontBotTrack, cx, frontOutward);
          frame.addConnection(DormerWallJoint, cripple, frontSill, topPt, frontOutward);
        }
        if (eaveZ - headZ >= 80) {
          final botPt = Vec3(cx.x, cx.y, headZ);
          final topPt = Vec3(cx.x, cx.y, eaveZ);
          final cripple = frame.addMember(RoofFrameMember('dormer/$oid/front/cripple/above/$i', DormerFrontStud,
            'Dormer #$oid front header cripple', frame.preset, dormerHost, {
              start: botPt,
              end: topPt,
              normalHint: frontOutward,
              startCut: EndCut.SQUARE,
              endCut: cheekTopCut
            }));
          frontMembers.push(cripple.id);
          frame.addConnection(DormerWallJoint, cripple, frontHeader, botPt, frontOutward);
          frame.addConnection(DormerWallJoint, cripple, frontTopTrack, topPt, frontOutward);
        }
      }
    }

    // 3. Dormer roof: front eave track, rear ledger track, and sloped dormer rafters.
    final roofFrontTrack = frame.addMember(RoofFrameMember('dormer/$oid/roof/track/front', DormerRoofTrack,
      'Dormer #$oid roof front track', frame.preset, dormerHost, {
        start: pFrontLeftTop,
        end: pFrontRightTop,
        normalHint: dormerNormal,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    final roofRearTrack = frame.addMember(RoofFrameMember('dormer/$oid/roof/track/rear', DormerRoofTrack,
      'Dormer #$oid roof rear ledger', frame.preset, dormerHost, {
        start: pRearLeftTop,
        end: pRearRightTop,
        normalHint: dormerNormal,
        startCut: EndCut.SQUARE,
        endCut: EndCut.SQUARE
      }));
    roofMembers.push(roofFrontTrack.id);
    roofMembers.push(roofRearTrack.id);

    frame.addConnection(DormerRoofJoint, roofFrontTrack, frontTopTrack, pFrontLeftTop, dormerNormal);
    frame.addConnection(DormerRoofJoint, roofFrontTrack, frontTopTrack, pFrontRightTop, dormerNormal);
    if (cheekTopTracks.length == 2) {
      frame.addConnection(DormerRoofJoint, roofFrontTrack, cheekTopTracks[0], pFrontLeftTop, dormerNormal);
      frame.addConnection(DormerRoofJoint, roofFrontTrack, cheekTopTracks[1], pFrontRightTop, dormerNormal);
      frame.addConnection(DormerRoofJoint, roofRearTrack, cheekTopTracks[0], pRearLeftTop, dormerNormal);
      frame.addConnection(DormerRoofJoint, roofRearTrack, cheekTopTracks[1], pRearRightTop, dormerNormal);
    }
    if (rearDrop < 50) {
      frame.addConnection(DormerToMainRoof, roofRearTrack, highHeader, pRearLeftTop, face.normal);
      frame.addConnection(DormerToMainRoof, roofRearTrack, highHeader, pRearRightTop, face.normal);
    }

    final rafterBays:Int = Math.ceil(frontWidth / frame.options.dormerRafterSpacing).max(1);
    for (i in 0...(rafterBays + 1)) {
      final f = i / rafterBays;
      final rStart = pFrontLeftTop.add(pFrontRightTop.subtract(pFrontLeftTop).scale(f));
      final rEnd = pRearLeftTop.add(pRearRightTop.subtract(pRearLeftTop).scale(f));
      final rafter = frame.addMember(RoofFrameMember('dormer/$oid/roof/rafter/${i + 1}', DormerRafter,
        'Dormer #$oid roof rafter', frame.preset, dormerHost, {
          start: rStart,
          end: rEnd,
          normalHint: dormerNormal,
          startCut: cheekTopCut,
          endCut: cheekTopCut
        }));
      roofMembers.push(rafter.id);
      frame.addConnection(DormerRoofJoint, rafter, roofFrontTrack, rStart, dormerNormal);
      frame.addConnection(DormerRoofJoint, rafter, roofRearTrack, rEnd, dormerNormal);
    }

    frame.dormers.push(DormerFrame(oid, face.index, trimmerIds, headerIds, cheekMembers, frontMembers, roofMembers));
    return Ok();
  }
}
