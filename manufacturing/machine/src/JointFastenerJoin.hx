package materia.machine.assembly;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.HoleSpec;
import materia.machine.assembly.Diagnostics.DiagnosticSeverity;
import materia.machine.assembly.JointFastenerMatching.Placed;
import materia.machine.assembly.JointFasteners.FastenedJoint;
import materia.machine.assembly.JointFasteners.FastenerDerivation;
import materia.machine.assembly.JointFasteners.FastenerVolume;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.BoltHole;
import materia.machine.component.BoltedFace.BoltRecess;
import materia.machine.component.BoltedFace.ThreadMaterial;
import materia.machine.component.BomItem;
import materia.machine.component.MachineComponent;
import materia.machine.component.MountingHoles;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexNut;
import materia.machine.standard.PropertyClass;
import materia.machine.standard.SocketHeadCapScrew;

/** Shared state for matching and validating bolted faces across an assembly. */
typedef FaceJoinContext = {
  result:FastenerDerivation,
  tolerance:Float,
  propertyClass:PropertyClass,
  accessLength:Float,
  group:Map<String, Int>,
  members:Map<String, MachineComponent>,
  used:Map<String, String>,
  derived:Map<String, Array<{x:Float, y:Float, joint:String}>>
}

/** Fastener selection, hole validation, machining emission, and volume generation for a bolted face pair. */
class JointFastenerJoin {
  internal static function joinFaces(context:FaceJoinContext, a:Placed, b:Placed):Null<FastenedJoint> {
    final result = context.result;
    final tolerance = context.tolerance;
    final propertyClass = context.propertyClass;
    final accessLength = context.accessLength;
    final group = context.group;
    final members = context.members;
    final used = context.used;
    final derived = context.derived;
    final diagnostics = result.diagnostics;
    final id = a.member + "#" + a.face.id + " -> " + b.member + "#" + b.face.id;
    final before = diagnostics.items.length;
    if (group.get(a.member) != group.get(b.member)) {
      diagnostics.error("fasteners.not-fixed",
        id,
        '$id: the members are not held together by fixed mates, so a bolted joint between them contradicts the model');
    }
    var clampedSize:Null<String> = null;
    var clearance = 0.0;
    var grip = 0.0;
    var recess:Null<BoltRecess> = null;
    if (a.face.role is Clamped(size, c, g, r)) {
      clampedSize = size;
      clearance = c;
      grip = g;
      recess = r;
    }
    var receivingSize:Null<String> = null;
    var depth = 0.0;
    var thickness = 0.0;
    var through = false;
    var material:ThreadMaterial = ThreadMaterial.Steel;
    var nutted = false;
    var plateClearance = 0.0;
    switch b.face.role {
      case Through(size, c, t):
        receivingSize = size;
        thickness = t;
        nutted = true;
        plateClearance = c;
      case Receiving(size, d, t, th, m):
        receivingSize = size;
        depth = d;
        thickness = t;
        through = th;
        material = m;
      case _:
    }
    if (clampedSize != null && receivingSize != null
      && clampedSize != receivingSize) {
      diagnostics.error("fasteners.thread",
        id,
        '$id: the clearance holes are for $clampedSize but the thread is $receivingSize');
    }
    final size = clampedSize ?? receivingSize;
    if (size == null) {
      diagnostics.error("fasteners.size", id, '$id: neither face names the fastener size');
      return null;
    }
    final catalog = SocketHeadCapScrew.catalog();
    if (!catalog.exists(size)) {
      diagnostics.error("fasteners.size", id, '$id: no catalogue screw of size $size');
      return null;
    }
    final spec = a.face.lowHead ? SocketHeadCapScrew.lowHeadSpec(size) : catalog.get(size);
    // Pattern correspondence, in the receiving face frame.
    final local = AssemblyFrames.compose(AssemblyFrames.inverse(b.world), a.world);
    final points:Array<BoltHole> = [];
    final matched = Map<Int, Int>();
    final tappedHoles = b.face.holes;
    final drilled = tappedHoles == null;
    final aFaceHoles = a.face.holes ?? [];
    var index = 0;
    for (hole in aFaceHoles) {
      final at = AssemblyFrames.transformPoint(local, hole.x, hole.y, 0);
      points.push({x: at.x, y: at.y});
      if (tappedHoles == null) {
        final requiredEdge = JointFasteners.receivingEdgeRadius(b.face, spec.diameter);
        if (!JointFastenerMatching.over(b.face, at.x, at.y, tolerance,
          requiredEdge)) {
          diagnostics.error("fasteners.edge",
            id,
            '$id: hole ${index + 1} at (${round(at.x)}, ${round(at.y)}) needs ${round(requiredEdge)} mm to the edge of the '
            + 'receiving footprint ${round(b.face.width)} x ${round(b.face.height)} or outside it');
        }
      } else {
        var found = -1;
        for (i in 0...tappedHoles.length) {
          final candidate = tappedHoles[i];
          if (Math.abs(candidate.x - at.x) <= tolerance && Math.abs(candidate.y - at.y) <= tolerance) found = i;
        }
        if (found < 0) {
          diagnostics.error("fasteners.pattern",
            id,
            '$id: hole ${index + 1} at (${round(at.x)}, ${round(at.y)}) has no tapped hole under it; the patterns differ');
        }
        else if (matched.exists(found)) {
          diagnostics.error("fasteners.pattern",
            id,
            '$id: holes ${matched.get(found) + 1} and ${index + 1} fall on the same tapped hole');
        }
        else {
          matched.set(found, index);
        }
        if (found >= 0) {
          final key = b.member + "#" + b.face.id + "#" + found;
          if (used.exists(key)) {
            diagnostics.error("fasteners.duplicate",
              id,
              '$id: tapped hole ${found + 1} of ${b.member}#${b.face.id} already holds a fastener of ${used.get(key)}');
          }
          else {
            used.set(key, id);
          }
        }
      }
      index++;
    }
    // A clamped face drilled to suit: its holes keep an edge distance from its footprint.
    if (a.face.width > 0) {
      final edge = JointFasteners.EDGE_DIAMETERS * spec.diameter;
      var holeIndex = 0;
      for (hole in aFaceHoles) {
        holeIndex++;
        if (Math.abs(hole.x) > a.face.width / 2 - edge + 1e-9
          || Math.abs(hole.y) > a.face.height / 2 - edge + 1e-9) {
          diagnostics.error("fasteners.edge",
            id,
            '$id: hole $holeIndex at (${round(hole.x)}, ${round(hole.y)}) is within ${JointFasteners.EDGE_DIAMETERS} diameters of the edge of the clamped '
            + 'footprint ${round(a.face.width)} x ${round(a.face.height)} or outside it');
        }
      }
    }
    // The fastener.
    if (clearance + 1e-9 < spec.clearanceFine) {
      diagnostics.error("fasteners.clearance",
        id,
        '$id: ${round(clearance)} mm clearance holes do not pass an $size screw (${round(spec.clearanceFine)} mm needed)');
    }
    if (nutted && plateClearance + 1e-9 < spec.clearanceFine) {
      diagnostics.error("fasteners.clearance",
        id,
        '$id: ${round(plateClearance)} mm holes in the plate do not pass an $size screw (${round(spec.clearanceFine)} mm needed)');
    }
    // Washers: under the head where the clamped face asks for one, and always under the nut of a bolt.
    final headWasher = a.face.washer ? washerOf(diagnostics, id, size) : null;
    final nutWasher = nutted ? washerOf(diagnostics, id, size) : null;
    final nut = nutted ? nutOf(diagnostics, id, size) : null;
    final lift = headWasher == null ? 0.0 : headWasher.thickness;
    final headWasherOuter = headWasher == null ? 0.0 : headWasher.outerDiameter;
    final headWidth = Math.max(spec.headDiameter, headWasherOuter);
    if (recess != null && (headWidth > recess.diameter + 1e-9
      || spec.headHeight + lift > recess.depth + 1e-9)) {
      diagnostics.error("fasteners.head-clearance",
        id,
        '$id: an $size head${headWasher == null ? "" : " on its washer"} (${round(headWidth)} dia x ${round(spec.headHeight + lift)}) does not fit its '
        + '${round(recess.diameter)} dia x ${round(recess.depth)} recess');
    }
    if (hasErrorSince(diagnostics, before)) return null;
    final washerT = nutWasher == null ? 0.0 : nutWasher.thickness;
    final washerOuter = nutWasher == null ? 0.0 : nutWasher.outerDiameter;
    final nutHeight = nut == null ? 0.0 : nut.height;
    final nutAcross = nut == null ? 0.0 : nut.acrossFlats;
    var minEngagement:Float;
    var length:Null<Float>;
    var engagement:Float;
    var stack = grip + lift;
    var tipGap = 0.0;
    var reach = 0.0;
    if (nutted) {
      stack += thickness + washerT;
      minEngagement = nutHeight + JointFasteners.NUT_PROTRUSION_PITCHES * spec.pitch;
      length = SocketHeadCapScrew.standardLengthAtLeast(stack + minEngagement);
      if (length == null) {
        diagnostics.error("fasteners.length", id,
          '$id: no standard length reaches stack ${round(stack)} + nut ${round(minEngagement)}');
        return null;
      }
      engagement = length - stack;
    } else {
      minEngagement = BoltedFace.engagementFactor(b.face.rated ? ThreadMaterial.Steel : material) * spec.diameter;
      if (b.face.rated && BoltedFace.engagementFactor(material) > 1.0) {
        diagnostics.warning("fasteners.rated-thread",
          id,
          '$id: the maker rates a ${round(depth)} mm $size thread in ${material}; the material rule asks for '
          + '${round(BoltedFace.engagementFactor(material) * spec.diameter)} mm of engagement, the screw is chosen for ${round(minEngagement)}');
      }
      tipGap = through ? 0.0 : spec.pitch;
      reach = depth - tipGap;
      if (minEngagement > reach + 1e-9) {
        diagnostics.error("fasteners.engagement",
          id,
          '$id: ${material} needs ${round(minEngagement)} mm of $size thread engagement but the receiving thread allows '
          + '${round(reach)} mm (depth ${round(depth)}${through ? "" : ", less a tip gap of " + round(tipGap)})');
      }
      length = SocketHeadCapScrew.standardLengthAtLeast(stack + minEngagement);
      if (length == null) {
        diagnostics.error("fasteners.length", id,
          '$id: no standard length reaches grip ${round(stack)} + engagement ${round(minEngagement)}');
        return null;
      }
      engagement = length - stack;
      if (engagement > reach + 1e-9 && minEngagement <= reach + 1e-9) {
        diagnostics.error("fasteners.length",
          id,
          '$id: the shortest standard length ${round(length)} gives ${round(engagement)} mm of engagement; the thread takes '
          + '${round(reach)} mm. No standard length fits grip ${round(stack)}');
      }
    }
    if (length - spec.threadLength > stack + 1e-9) {
      diagnostics.error("fasteners.shank",
        id,
        '$id: the unthreaded shank of an $size x ${round(length)} screw (${round(length - spec.threadLength)} mm) is longer than the grip '
        + '${round(stack)} mm, so it enters the ${nutted ? "nut" : "thread"}');
    }
    final threadDepth = nutted ? 0.0 : Math.min(depth, Math.fceil((engagement + tipGap) * 2) / 2);
    final drillDepth = if (nutted) 0.0 else if (through) thickness else threadDepth + 2 * spec.pitch
      + 0.3 * spec.diameter;
    var wall = thickness;
    final wallAt = b.face.thicknessAt;
    if (wallAt != null) {
      for (point in points) wall = Math.min(wall, wallAt(point.x, point.y));
    }
    if (drilled && !through
      && drillDepth + JointFasteners.BACK_WALL > wall + 1e-9) {
      diagnostics.error("fasteners.back-wall",
        id,
        '$id: a ${round(drillDepth)} mm tapped hole leaves less than ${JointFasteners.BACK_WALL} mm of back wall in ${round(wall)} mm of material');
    }
    if (hasErrorSince(diagnostics, before)) return null;
    final screw = a.face.lowHead ? SocketHeadCapScrew.lowHead(size, length,
      propertyClass) : SocketHeadCapScrew.metric(size, length, propertyClass);
    final host = b.member + "#" + b.face.id;
    if (drilled) {
      var hostList = derived.get(host);
      if (hostList == null) {
        hostList = [];
        derived.set(host, hostList);
      }
      for (point in points) hostList.push({x: point.x, y: point.y, joint: id});
    }
    final memberB = members.get(b.member);
    final memberA = members.get(a.member);
    // The holes the parts are cut with, in their own frames.
    if (drilled) {
      if (memberB == null || !memberB.machinable()) {
        diagnostics.error("fasteners.machining",
          id,
          '$id: ${b.member} is drilled to suit the joint but its geometry does not cut derived holes');
      }
      else {
        for (k => point in points) {
          cutsOf(result, b.member).push({
            name: JointFasteners.cutName(id, k + 1, "tap"),
            frame: b.face.frame,
            x: point.x,
            y: point.y,
            diameter: spec.tapDrill,
            depth: through ? thickness : drillDepth,
            through: through,
            // The thread is cut to its depth and must keep the engagement the screw was chosen for, cavities or not.
            kind: MountingHoles.tappedKind(size, threadDepth, minEngagement)
          });
        }
      }
    }
    if (nutted && !b.face.drawn) {
      if (memberB == null || !memberB.machinable()) {
        diagnostics.error("fasteners.machining",
          id,
          '$id: ${b.member} has clearance holes its geometry does not draw and does not cut derived holes');
      }
      else {
        for (k => point in points) {
          cutsOf(result, b.member).push({
            name: JointFasteners.cutName(id, k + 1, "clearance"),
            frame: b.face.frame,
            x: point.x,
            y: point.y,
            diameter: plateClearance,
            depth: thickness,
            through: true,
            kind: Clearance({screw: size})
          });
        }
      }
    }
    final aHoles:Array<BoltHole> = a.face.holes ?? [];
    if (!a.face.drawn) {
      if (memberA == null || !memberA.machinable()) {
        diagnostics.error("fasteners.machining",
          id,
          '$id: ${a.member} has clearance holes its geometry does not draw and does not cut derived holes');
      }
      else {
        for (k => hole in aHoles) {
          final back = grip + (recess == null ? 0.0 : recess.depth);
          // The screw head's counterbore opens from the far face, back to the grip.
          cutsOf(result, a.member).push({
            name: JointFasteners.cutName(id, k + 1, "clearance"),
            frame: a.face.frame,
            x: hole.x,
            y: hole.y,
            diameter: clearance,
            depth: back,
            through: true,
            kind: Clearance({screw: size}),
            recess: recess == null ? null : {
              diameter: recess.diameter,
              depth: recess.depth,
              name: JointFasteners.cutName(id, k + 1, "counterbore")
            }
          });
        }
      }
    }
    if (hasErrorSince(diagnostics, before)) return null;
    // The fastener's envelope, per hole, in the receiving frame; the clamped part lies at negative z. Each end is drawn a
    // hair short of the faces it touches, so touching is not overlap.
    final volumes:Array<FastenerVolume> = [];
    final margin = 0.01;
    // The shank's hole through the clamped part, and the thread's (or the plate's) hole in the receiving part.
    volumes.push({
      name: "clamped hole",
      code: "fasteners.hole",
      diameter: JointFasteners.HOLE_SHARE * spec.diameter,
      from: -grip + margin,
      to: -margin,
      access: false
    });
    volumes.push({
      name: nutted ? "plate hole" : "threaded hole",
      code: "fasteners.hole",
      diameter: JointFasteners.HOLE_SHARE * (nutted ? spec.diameter : spec.tapDrill),
      from: margin,
      to: (nutted ? thickness : threadDepth) - margin,
      access: false
    });
    var seat = -grip;
    if (headWasher != null) {
      volumes.push({
        name: "head washer",
        code: "fasteners.head-clearance",
        diameter: headWasherOuter,
        from: seat - lift + margin,
        to: seat - margin,
        access: false
      });
      seat -= lift;
    }
    volumes.push({
      name: "head",
      code: "fasteners.head-clearance",
      diameter: spec.headDiameter,
      from: seat - spec.headHeight + margin,
      to: seat - margin,
      access: false
    });
    // A recess is the driver's way in: it must be clear to its mouth, and then the driver's own length beyond it.
    final pocket = recess == null ? 0.0 : Math.max(0.0, recess.depth - spec.headHeight - lift);
    volumes.push({
      name: "driver access",
      code: "fasteners.access",
      diameter: spec.headDiameter,
      from: seat - spec.headHeight - accessLength - pocket,
      to: seat - spec.headHeight - margin,
      access: true
    });
    final extras:Array<{item:BomItem, count:Int}> = [];
    if (headWasher != null) extras.push({item: FlatWasher.metric(size).bom, count: points.length});
    if (nutted) {
      final far = thickness + margin;
      volumes.push({
        name: "nut washer",
        code: "fasteners.head-clearance",
        diameter: washerOuter,
        from: far,
        to: thickness + washerT - margin,
        access: false
      });
      final corners = nutAcross / Math.cos(Math.PI / 6);
      volumes.push({
        name: "nut",
        code: "fasteners.head-clearance",
        diameter: corners,
        from: thickness + washerT + margin,
        to: thickness + washerT + nutHeight - margin,
        access: false
      });
      volumes.push({
        name: "wrench access",
        code: "fasteners.access",
        diameter: corners,
        from: thickness + washerT + nutHeight + margin,
        to: thickness + washerT + nutHeight + accessLength,
        access: true
      });
      extras.push({item: FlatWasher.metric(size).bom, count: points.length});
      extras.push({item: HexNut.metric(size).bom, count: points.length});
    }
    return {
      id: id,
      clampedMember: a.member,
      clampedFace: a.face.id,
      receivingMember: b.member,
      receivingFace: b.face.id,
      standard: "ISO 4762",
      size: size,
      length: length,
      propertyClass: propertyClass,
      count: points.length,
      grip: grip,
      engagement: engagement,
      minEngagement: minEngagement,
      hostHoles: points,
      worldHoles: [for (p in points) AssemblyFrames.transformPoint(b.world, p.x, p.y, 0)],
      drilledToSuit: drilled,
      tapDrill: spec.tapDrill,
      threadDepth: threadDepth,
      drillDepth: drillDepth,
      item: screw.bom,
      stack: stack,
      nutted: nutted,
      extras: extras,
      volumes: volumes
    };
  }

  static function washerOf(diagnostics:Diagnostics, id:String,
      size:String):Null<materia.machine.standard.FlatWasherSpec> {
    final spec = FlatWasher.catalog().get(size);
    if (spec == null) {
      diagnostics.error("fasteners.washer", id, '$id: no ISO 7089 washer of size $size');
      return null;
    }
    return spec;
  }

  static function nutOf(diagnostics:Diagnostics, id:String, size:String):Null<materia.machine.standard.HexNutSpec> {
    final spec = HexNut.catalog().get(size);
    if (spec == null) {
      diagnostics.error("fasteners.nut", id, '$id: no ISO 4032 nut of size $size');
      return null;
    }
    return spec;
  }

  internal static function cutsOf(result:FastenerDerivation, member:String):Array<HoleSpec> {
    var cuts = result.machining.get(member);
    if (cuts == null) {
      cuts = [];
      result.machining.set(member, cuts);
    }
    return cuts;
  }

  static function hasErrorSince(diagnostics:Diagnostics, from:Int):Bool {
    for (i in from...diagnostics.items.length) {
      if (diagnostics.items[i].severity == DiagnosticSeverity.Error)
        return true;
    }
    return false;
  }

  internal static function round(value:Float):Float return value.roundTo(2);
}
