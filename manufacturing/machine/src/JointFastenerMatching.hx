package materia.machine.assembly;

import materia.machine.assembly.JointFasteners.FastenerDerivation;
import materia.machine.assembly.JointFasteners.FastenerOptions;
import materia.machine.assembly.JointFasteners.FastenedJoint;
import materia.machine.assembly.JointSlip;
import materia.machine.assembly.JointSlip.JointLoad;
import materia.machine.assembly.JointSlip.SlipPin;
import materia.machine.assembly.JointSlip.SlipScrew;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.BoltHole;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.component.MachineComponent;
import materia.machine.standard.DowelPin;
import materia.machine.standard.PropertyClass;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

typedef Placed = {member:String, face:BoltedFace, world:AssemblyFrame};

/** Face-matching, dowel-pairing, spacing, and slip orchestration for `JointFasteners`. */
class JointFastenerMatching {
  public static function derive(assembly:MachineAssembly, ?options:FastenerOptions):FastenerDerivation {
    final result = FastenerDerivation();
    final tolerance = options == null || options.tolerance == null ? JointFasteners.TOLERANCE : options.tolerance;
    final propertyClass = (options == null
      || options.propertyClass == null) ? PropertyClass.Steel129 : options.propertyClass;
    final access = options == null || options.accessLength == null
      ? JointFasteners.ACCESS_LENGTH : options.accessLength;
    final selection = options?.clampedMembers;
    if (selection != null) {
      final names = [for (entry in assembly.components()) entry.id];
      for (id in selection) {
        if (!names.contains(id))
          result.diagnostics.error("fasteners.selection", id, 'Unknown clamped member "$id"');
      }
    }
    final poses = assembly.solvedPoses();
    final group = JointFasteners.rigidGroups(assembly);
    final clamped:Array<Placed> = [];
    final receiving:Array<Placed> = [];
    for (entry in assembly.components()) {
      final pose = poses.get(entry.id);
      if (pose == null) continue;
      final seen = Map<String, Bool>();
      for (face in entry.component.fasteningFaces()) {
        if (seen.exists(face.id)) {
          result.diagnostics.error("fasteners.face", entry.id, 'Member ${entry.id} declares face "${face.id}" twice');
          continue;
        }
        seen.set(face.id, true);
        final placed = {member: entry.id, face: face, world: AssemblyFrames.compose(pose, face.frame)};
        if (!face.isClamped() || selection == null || selection.contains(entry.id))
          (face.isClamped() ? clamped : receiving).push(placed);
      }
    }
    final members = Map<String, MachineComponent>();
    for (entry in assembly.components()) members.set(entry.id, entry.component);
    final matchedAlternatives = Map<String, Bool>();
    final unmatched:Array<{placed:Placed, subject:String}> = [];
    final used = Map<String, String>();
    final derived = Map<String, Array<{x:Float, y:Float, joint:String}>>();
    final joinContext:JointFastenerJoin.FaceJoinContext = {
      result: result,
      tolerance: tolerance,
      propertyClass: propertyClass,
      accessLength: access,
      group: group,
      members: members,
      used: used,
      derived: derived
    };
    for (a in clamped) {
      final subject = a.member + "#" + a.face.id;
      var candidates = [for (b in receiving) if (b.member != a.member && meets(a, b, tolerance)) b];
      if (candidates.length == 0) {
        unmatched.push({placed: a, subject: subject});
        continue;
      }
      if (a.face.alternative != null) matchedAlternatives.set(a.member + "#" + a.face.alternative, true);
      if (a.face.holes == null) {
        // Drilled to suit: it takes the pattern of each receiving face under it (a seat for several rail blocks).
        for (b in candidates) {
          final bHoles = b.face.holes;
          if (bHoles == null) {
            result.diagnostics.error("fasteners.suit",
              subject,
              '$subject is drilled to suit and so is ${b.member}#${b.face.id}: neither knows the hole pattern');
            continue;
          }
          final seat = AssemblyFrames.compose(AssemblyFrames.inverse(a.world), b.world);
          final mapped:Array<BoltHole> = [for (hole in bHoles) {
            final at = AssemblyFrames.transformPoint(seat, hole.x, hole.y, 0);
            {
              x: at.x, y: at.y
            };
          }];
          final paired = {member: a.member, face: a.face.paired(mapped), world: a.world};
          final joint = JointFastenerJoin.joinFaces(joinContext, paired, b);
          if (joint != null) result.joints.push(joint);
        }
        continue;
      }
      if (candidates.length > 1) {
        // Several receiving faces in the plane (one per thread size of a cast insert): the one whose tapped holes the pattern lands on.
        final covering = [for (b in candidates) if (covers(a, b, tolerance)) b];
        if (covering.length == 1) candidates = covering;
      }
      if (candidates.length > 1) {
        result.diagnostics.error("fasteners.ambiguous",
          subject,
          '$subject meets several receiving faces: ${[for (b in candidates) b.member + "#" + b.face.id].join(", ")}');
        continue;
      }
      final b = candidates[0];
      final joint = JointFastenerJoin.joinFaces(joinContext, a, b);
      if (joint != null) result.joints.push(joint);
    }
    // A face is unmatched unless it is one of a set of alternatives and another of them is bolted on.
    for (entry in unmatched) {
      final alternative = entry.placed.face.alternative;
      if (alternative != null && matchedAlternatives.exists(entry.placed.member + "#" + alternative)) continue;
      result.diagnostics.error("fasteners.unmatched",
        entry.subject,
        '${entry.subject} has clearance holes but no receiving face where it lies: its fasteners have nothing to thread into');
    }
    for (key => value in derived) spacing(result, key, value, result.joints);
    derivePins(result, assembly, poses, group, members, tolerance, selection);
    if (options != null && options.loads != null) slip(result, options.loads, members);
    return result;
  }

  public static function slip(result:FastenerDerivation, loads:Array<JointLoad>,
      ?members:Map<String, MachineComponent>):Void {
    for (load in loads) {
      if (load.between == null || load.between.length != 2) {
        result.diagnostics.error("fasteners.slip", load.label,
          '${load.label}: a joint load names the two members it joins');
        continue;
      }
      function pair(a:String, b:String):Bool return (a == load.between[0] && b == load.between[1])
        || (a == load.between[1] && b == load.between[0]);
      function facePasses(a:String, b:String):Bool return load.face == null || a == load.face || b == load.face;
      final screws:Array<SlipScrew> = [];
      final pins:Array<SlipPin> = [];
      final keys:Array<JointSlip.SlipKey> = [];
      for (joint in result.joints) {
        if (pair(joint.clampedMember, joint.receivingMember)
          && facePasses(joint.clampedFace, joint.receivingFace)) {
          screws.push({
            id: joint.id,
            size: joint.size,
            propertyClass: joint.propertyClass,
            points: [for (p in joint.worldHoles) materia.machine.assembly.JointSlip.SlipPoint(p.x, p.y, p.z)]
          });
          // The shoulders and keys a member declares for the face of this joint locate it (counted once per joint).
          if (members != null) {
            for (side in [
              {m: joint.clampedMember, f: joint.clampedFace},
              {m: joint.receivingMember, f: joint.receivingFace}
            ]) {
              final component = members.get(side.m);
              if (component != null) {
                for (k in component.locatingKeys()) {
                  if (k.face == side.f
                    && [for (e in keys) if (e.id == side.m + "#" + k.face) e].length == 0) {
                    keys.push({id: side.m + "#" + k.face, height: k.height, length: k.length, thickness: k.thickness});
                  }
                }
              }
            }
          }
        }
      }
      for (joint in result.dowels) {
        if (pair(joint.memberA, joint.memberB) && facePasses(joint.faceA, joint.faceB)) {
          pins.push({
            id: joint.id,
            diameter: joint.diameter,
            engagement: Math.min(joint.engagementA, joint.engagementB),
            points: [for (p in joint.worldHoles) materia.machine.assembly.JointSlip.SlipPoint(p.x, p.y, p.z)]
          });
        }
      }
      final checked = JointSlip.check(load, screws, pins, keys);
      if (checked.length == 0) {
        result.diagnostics.error("fasteners.slip",
          load.label,
          '${load.label}: no bolted or dowelled joint between ${load.between[0]} and ${load.between[1]}${load.face == null ? "" : " at face " + load.face}, or no load declared');
      }
      for (slip in checked) {
        result.slips.push(slip);
        if (!slip.passes) {
          result.diagnostics.error("fasteners.slip",
            load.label,
            JointSlip.describe(slip)
            + ' (needs x${JointSlip.PEAK_FACTOR} on the peak and x${JointSlip.MOMENTARY_FACTOR} on a momentary load)');
        }
      }
    }
  }

  /**
  /**
   * The dowelled joints: pinned faces that meet (opposed normals on one plane) pair when their holes coincide. A face with some
   * holes in common with another but not all, or of another diameter, is an error; a face with no partner is one too.
   */
  static function derivePins(result:FastenerDerivation, assembly:MachineAssembly, poses:Map<String, AssemblyFrame>,
      group:Map<String, Int>,
      members:Map<String, MachineComponent>, tolerance:Float, selection:Null<Array<String>>):Void {
    final diagnostics = result.diagnostics;
    final pins:Array<{member:String, face:PinnedFace, world:AssemblyFrame}> = [];
    for (entry in assembly.components()) {
      final pose = poses.get(entry.id);
      if (pose == null) continue;
      final seen = Map<String, Bool>();
      for (face in entry.component.pinnedFaces()) {
        if (seen.exists(face.id)) {
          diagnostics.error("fasteners.face", entry.id, 'Member ${entry.id} declares pinned face "${face.id}" twice');
          continue;
        }
        seen.set(face.id, true);
        pins.push({member: entry.id, face: face, world: AssemblyFrames.compose(pose, face.frame)});
      }
    }
    final paired = [for (_ in pins) false];
    for (i in 0...pins.length) {
      for (j in i + 1...pins.length) {
        final a = pins[i];
        final b = pins[j];
        if (a.member == b.member) continue;
        if (selection != null && !selection.contains(a.member) && !selection.contains(b.member)) continue;
        final local = AssemblyFrames.compose(AssemblyFrames.inverse(b.world), a.world);
        final normal = AssemblyFrames.transformVector(local, 0, 0, 1);
        if (normal.z > -0.9999 || Math.abs(local.z) > tolerance) continue;
        final at = [for (hole in a.face.holes) AssemblyFrames.transformPoint(local, hole.x, hole.y, 0)];
        function onB(x:Float, y:Float):Bool {
          for (hole in b.face.holes) {
            if (Math.abs(hole.x - x) <= tolerance
              && Math.abs(hole.y - y) <= tolerance) {
              return true;
            }
          }
          return false;
        }
        var shared = 0;
        for (p in at) {
          if (onB(p.x, p.y)) shared++;
        }
        if (shared == 0) continue;
        final id = a.member + "#" + a.face.id + " ~ " + b.member + "#" + b.face.id;
        if (paired[i] || paired[j]) {
          diagnostics.error("fasteners.pin-duplicate", id, '$id: a pinned face is already paired with another');
          continue;
        }
        if (shared != at.length || at.length != b.face.holes.length) {
          diagnostics.error("fasteners.pin-pattern", id,
            '$id: the dowel holes differ (${at.length} and ${b.face.holes.length} holes, $shared in common)');
          continue;
        }
        if (Math.abs(a.face.diameter - b.face.diameter) > 1e-9) {
          diagnostics.error("fasteners.pin-diameter", id,
            '$id: the dowel holes are ${JointFastenerJoin.round(a.face.diameter)} and ${JointFastenerJoin.round(b.face.diameter)} mm');
          continue;
        }
        paired[i] = true;
        paired[j] = true;
        if (group.get(a.member) != group.get(b.member)) {
          diagnostics.error("fasteners.not-fixed",
            id,
            '$id: the members are not held together by fixed mates, so a dowelled joint between them contradicts the model');
        }
        var spec:Null<materia.machine.standard.DowelPinSpec> = null;
        for (designation in DowelPin.catalog().designations()) {
          final candidate = DowelPin.catalog().get(designation);
          if (Math.abs(candidate.diameter - a.face.diameter) < 1e-9) spec = candidate;
        }
        if (spec == null) {
          diagnostics.error("fasteners.size", id,
            '$id: no ISO 8734 dowel pin of ${JointFastenerJoin.round(a.face.diameter)} mm');
          continue;
        }
        final minEngagement = PinnedFace.ENGAGEMENT_DIAMETERS * spec.diameter;
        final usableA = a.face.usable();
        final usableB = b.face.usable();
        if (usableA + 1e-9 < minEngagement || usableB + 1e-9 < minEngagement) {
          diagnostics.error("fasteners.dowel-depth",
            id,
            '$id: a ${JointFastenerJoin.round(spec.diameter)} mm dowel needs ${JointFastenerJoin.round(minEngagement)} mm in each part but the holes allow ${JointFastenerJoin.round(usableA)} and ${JointFastenerJoin.round(usableB)} mm');
          continue;
        }
        final length = DowelPin.standardLengthAtLeast(2 * minEngagement);
        if (length == null || length > usableA + usableB + 1e-9) {
          diagnostics.error("fasteners.dowel-depth",
            id,
            '$id: no standard dowel length fits holes of ${JointFastenerJoin.round(usableA)} and ${JointFastenerJoin.round(usableB)} mm (at least ${JointFastenerJoin.round(2 * minEngagement)} mm needed)');
          continue;
        }
        final engagementA = Math.min(usableA, Math.max(length / 2, length - usableB));
        final engagementB = length - engagementA;
        final pin = DowelPin.metric(spec.size, length);
        final cuts = [{p: a, member: a.member}, {p: b, member: b.member}];
        for (side in cuts) {
          if (!side.p.face.drawn) {
            final sideMember = members.get(side.member);
            if (sideMember == null || !sideMember.machinable()) {
              diagnostics.error("fasteners.machining", id,
                '$id: ${side.member} has dowel holes its geometry does not draw and does not cut derived holes');
              continue;
            }
            final holes = side.p == a ? a.face.holes : b.face.holes;
            var dowelHole = 0;
            for (hole in holes) {
              JointFastenerJoin.cutsOf(result, side.member).push({
                name: JointFasteners.cutName(id, ++dowelHole, "dowel"),
                frame: side.p.face.frame,
                x: hole.x,
                y: hole.y,
                diameter: spec.diameter,
                depth: side.p.face.depth,
                kind: Dowel,
                fit: side.p.face.fit,
                through: side.p.face.through
              });
            }
          }
        }
        final margin = 0.01;
        result.dowels.push({
          id: id,
          memberA: a.member,
          faceA: a.face.id,
          memberB: b.member,
          faceB: b.face.id,
          standard: "ISO 8734",
          size: spec.size,
          diameter: spec.diameter,
          length: length,
          fit: b.face.fit,
          count: at.length,
          depthA: a.face.depth,
          depthB: b.face.depth,
          engagementA: engagementA,
          engagementB: engagementB,
          hostHoles: [for (hole in b.face.holes) {x: hole.x, y: hole.y}],
          worldHoles: [for (hole in b.face.holes) AssemblyFrames.transformPoint(b.world, hole.x, hole.y, 0)],
          item: pin.bom,
          volumes: [{
            name: "dowel pin",
            code: "fasteners.hole",
            diameter: JointFasteners.HOLE_SHARE * spec.diameter,
            from: -engagementA + margin,
            to: engagementB - margin,
            access: false
          }]
        });
      }
    }
    for (i in 0...pins.length) {
      if (!paired[i]
        && (selection == null || selection.contains(pins[i].member))) {
        diagnostics.error("fasteners.pin-unmatched",
          pins[i].member + "#" + pins[i].face.id,
          '${pins[i].member}#${pins[i].face.id} has dowel holes but no pinned face meets it with the same holes');
      }
    }
  }

  static function meets(a:Placed, b:Placed, tolerance:Float):Bool {
    final local = AssemblyFrames.compose(AssemblyFrames.inverse(b.world), a.world);
    final normal = AssemblyFrames.transformVector(local, 0, 0, 1);
    if (normal.z > -0.9999 || Math.abs(local.z) > tolerance) return false;
    if (a.face.holes == null) {
      // A footprint takes the receiving face whose holes are centred inside it: a face that is merely beside it is another.
      final tappedHoles = b.face.holes;
      if (tappedHoles == null) return true;
      var cx = 0.0;
      var cy = 0.0;
      for (hole in tappedHoles) {
        cx += hole.x / tappedHoles.length;
        cy += hole.y / tappedHoles.length;
      }
      final at = AssemblyFrames.transformPoint(AssemblyFrames.inverse(local), cx, cy, 0);
      return Math.abs(at.x) <= a.face.width / 2 + tolerance && Math.abs(at.y) <= a.face.height / 2 + tolerance;
    }
    // The holes' extent overlaps the receiving extent: a face that merely lies on the plane elsewhere is another face.
    var lowX = Math.POSITIVE_INFINITY;
    var highX = Math.NEGATIVE_INFINITY;
    var lowY = Math.POSITIVE_INFINITY;
    var highY = Math.NEGATIVE_INFINITY;
    for (hole in a.face.holes) {
      final at = AssemblyFrames.transformPoint(local, hole.x, hole.y, 0);
      lowX = Math.min(lowX, at.x);
      highX = Math.max(highX, at.x);
      lowY = Math.min(lowY, at.y);
      highY = Math.max(highY, at.y);
    }
    final tapped = b.face.holes;
    var bLowX = -b.face.width / 2;
    var bHighX = b.face.width / 2;
    var bLowY = -b.face.height / 2;
    var bHighY = b.face.height / 2;
    if (tapped != null) {
      bLowX = Math.POSITIVE_INFINITY;
      bHighX = Math.NEGATIVE_INFINITY;
      bLowY = Math.POSITIVE_INFINITY;
      bHighY = Math.NEGATIVE_INFINITY;
      for (hole in tapped) {
        bLowX = Math.min(bLowX, hole.x);
        bHighX = Math.max(bHighX, hole.x);
        bLowY = Math.min(bLowY, hole.y);
        bHighY = Math.max(bHighY, hole.y);
      }
    }
    return lowX <= bHighX + tolerance && highX >= bLowX - tolerance && lowY <= bHighY + tolerance
      && highY >= bLowY - tolerance;
  }

  /** Whether every hole of `a` lands on a tapped hole of `b` (a receiving face that lists its holes). */
  static function covers(a:Placed, b:Placed, tolerance:Float):Bool {
    final tapped = b.face.holes;
    final holes = a.face.holes;
    if (tapped == null || holes == null) return false;
    final local = AssemblyFrames.compose(AssemblyFrames.inverse(b.world), a.world);
    for (hole in holes) {
      final at = AssemblyFrames.transformPoint(local, hole.x, hole.y, 0);
      var found = false;
      for (t in tapped) {
        if (Math.abs(t.x - at.x) <= tolerance && Math.abs(t.y - at.y) <= tolerance) found = true;
      }
      if (!found) return false;
    }
    return true;
  }

  /** Whether (x, y) in `face` is on one of its holes, or inside its footprint inset by `edge`. */
  internal static function over(face:BoltedFace, x:Float, y:Float, tolerance:Float, edge:Float):Bool {
    if (face.holes != null) {
      for (hole in face.holes) {
        if (Math.abs(hole.x - x) <= tolerance && Math.abs(hole.y - y) <= tolerance) return true;
      }
      return false;
    }
    return Math.abs(x) <= face.width / 2 - edge + 1e-9 && Math.abs(y) <= face.height / 2 - edge + 1e-9;
  }

  static function spacing(result:FastenerDerivation, host:String, holes:Array<{x:Float, y:Float, joint:String}>,
      joints:Array<FastenedJoint>):Void {
    var diameter = 0.0;
    for (joint in joints) {
      if (joint.drilledToSuit && joint.receivingMember + "#" + joint.receivingFace == host) {
        diameter = Math.max(diameter,
          Float.parse(joint.size == "" ? "" : joint.size.slice(joint.size.indexAfter(joint.size.startIndex())).trim())
          .unwrapOr(Float.NaN));
      }
    }
    for (i in 0...holes.length) {
      for (j in i + 1...holes.length) {
        final dx = holes[i].x - holes[j].x, dy = holes[i].y - holes[j].y, distance = Math.sqrt(dx * dx + dy * dy);
        if (distance < 1e-3) {
          result.diagnostics.error("fasteners.duplicate",
            host,
            'Two fasteners (${holes[i].joint}; ${holes[j].joint}) are derived for the same hole of $host');
        }
        else if (holes[i].joint != holes[j].joint
          && distance < JointFasteners.SPACING_DIAMETERS * diameter) {
          result.diagnostics.error("fasteners.spacing",
            host,
            'Derived holes of $host are only ${JointFastenerJoin.round(distance)} mm apart (${holes[i].joint}; ${holes[j].joint})');
        }
      }
    }
  }

}
