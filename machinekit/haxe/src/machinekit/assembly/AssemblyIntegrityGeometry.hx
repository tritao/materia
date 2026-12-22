package machinekit.assembly;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.assembly.AssemblyIntegrity.SweepSample;
import machinekit.assembly.PosedParts.PartBox;
import machinekit.component.MountingFace;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Support, isolation, interference, running-gap, contact-area, and flange-cutout checks for `AssemblyIntegrity`. */
@:allow(machinekit.assembly.AssemblyIntegrity)
class AssemblyIntegrityGeometry {
  static inline var CONTACT_PROBE:Float = 0.5;
  static inline var FLANGE_PROBE:Float = 1.0;
  static inline var FLANGE_SEAT_SHARE:Float = 0.5;
  static final PUSHES:Array<Array<Float>> = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]];

  static function checkSupport(c:AssemblyIntegrity, parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    var parent = new Map<String, String>();
    function find(id:String):String {
      var current = id;
      while (true) {
        var next = parent.get(current);
        if (next == null || next == current) return current;
        current = next;
      }
    }
    function join(a:String, b:String):Void parent.set(find(a), find(b));
    for (id in c.ids) parent.set(id, id);
    // A closed belt's fixed mate places its stationary envelope. Its physical supports are the
    // pulleys/clamp declared by its path, whose real contacts must still reach grounded members.
    var belts = new Map<String, Bool>();
    for (path in c.flat.beltPaths) {
      belts.set(path.belt, true);
      var supports = [for (wrap in path.wraps) wrap.instanceId];
      if (path.clamp != null) supports.push(path.clamp.instanceId);
      for (support in supports) {
        if (c.touching(parts, boxes, path.belt, support) <= c.contactTolerance) join(path.belt, support);
        else c.diagnostics.error("integrity.support.gap", path.belt,
          'Belt ${path.belt} does not touch its declared support $support');
      }
    }
    var carried = new Map<String, Bool>();
    for (joint in c.definition.joints) if (joint.role == AssemblyJointRole.Tree) {
      carried.set(joint.child, true);
      if (belts.exists(joint.child) && joint.type == AssemblyJointType.Fixed) continue;
      var gap = c.touching(parts, boxes, joint.parent, joint.child);
      if (gap <= c.contactTolerance) join(joint.parent, joint.child);
      else if (joint.type == AssemblyJointType.Fixed
        && interfaceLayers(c, joint.parent, joint.child, parts, boxes).length > 0) {
        for (layer in interfaceLayers(c, joint.parent, joint.child, parts, boxes)) {
          join(joint.parent, layer);
          join(layer, joint.child);
        }
      } else c.diagnostics.error("integrity.support.gap",
        joint.id,
        'Mate ${joint.id} (${joint.type}) holds ${joint.child} on ${joint.parent}, ' + (Math.isFinite(gap)
        ? 'which it does not touch: ${AssemblyIntegrity.round(gap)} mm apart' : 'which it does not reach'));
    }
    var grounded = new Map<String, Bool>();
    var floor = c.floorZ;
    for (id in c.ids) {
      var bottom = AssemblyIntegrity.need(boxes, id).minZ;
      var ground = if (floor == null) !carried.exists(id) else {
        if (bottom < floor - c.contactTolerance) c.diagnostics.error("integrity.support.floor",
          id,
          '$id reaches ${AssemblyIntegrity.round(floor - bottom)} mm below the floor');
        Math.abs(bottom - floor) <= c.contactTolerance;
      }
      if (ground) grounded.set(find(id), true);
    }
    var loose = new Map<String, Array<String>>();
    for (id in c.ids) {
      var root = find(id);
      if (grounded.exists(root)) continue;
      if (!loose.exists(root)) loose.set(root, []);
      AssemblyIntegrity.need(loose, root).push(id);
    }
    for (group in loose) c.diagnostics.error("integrity.support.ground",
      group[0],
      'Nothing holds up ${group.length} member(s) from the ' + (c.floorZ
      == null ? "ground" : "floor") + ': ${group.slice(0, 6).join(", ")}${group.length > 6 ? ", ..." : ""}');
  }

  static function checkIsolation(c:AssemblyIntegrity, parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    if (c.apart.length == 0) return;
    for (pair in c.apart) for (id in [pair.live, pair.ground]) if (!parts.exists(id))
      throw 'Electrical isolation names "$id", which is not a member';
    var conductors = [for (id in c.ids) if (c.flat.member(id).conducts()) id];
    var touches = new Map<String, Array<String>>();
    for (id in conductors) touches.set(id, []);
    for (i in 0...conductors.length) for (j in i + 1...conductors.length) {
      var a = conductors[i], b = conductors[j];
      if (c.touching(parts, boxes, a, b) <= c.contactTolerance) {
        AssemblyIntegrity.need(touches, a).push(b);
        AssemblyIntegrity.need(touches, b).push(a);
      }
    }
    for (pair in c.apart) {
      if (!touches.exists(pair.live) || !touches.exists(pair.ground)) continue;
      // Breadth first from the live member, so the path reported is a shortest one.
      var from = new Map<String, String>();
      from.set(pair.live, pair.live);
      var queue = [pair.live], head = 0;
      while (head < queue.length && !from.exists(pair.ground)) {
        var at = queue[head++];
        for (next in AssemblyIntegrity.need(touches, at)) if (!from.exists(next)) {
          from.set(next, at);
          queue.push(next);
        }
      }
      if (!from.exists(pair.ground)) continue;
      var path = [pair.ground];
      while (path[0] != pair.live) path.unshift(AssemblyIntegrity.need(from, path[0]));
      c.diagnostics.error("integrity.live-path",
        pair.live,
        '${pair.live} is electrically joined to ${pair.ground} through ${path.join(" - ")} (all conducting, touching at rest)');
    }
  }

  static function checkInterference(c:AssemblyIntegrity,
      parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      sweep:Null<SweepSample>):Void {
    for (i in 0...c.ids.length) for (j in i + 1...c.ids.length) {
      var a = c.ids[i], b = c.ids[j];
      if (sweep != null) {
        var bodyA = AssemblyIntegrity.need(c.bodyOf, a), bodyB = AssemblyIntegrity.need(c.bodyOf, b);
        if (bodyA == bodyB
          || AssemblyIntegrity.sameMotion(AssemblyIntegrity.need(sweep.moved, bodyA),
          AssemblyIntegrity.need(sweep.moved, bodyB))) continue;
        if (sweep.reported.exists(a + "|" + b)) continue;
      }
      var shared = PosedParts.commonVolume(AssemblyIntegrity.need(parts, a),
        AssemblyIntegrity.need(boxes, a),
        AssemblyIntegrity.need(parts, b),
        AssemblyIntegrity.need(boxes, b));
      var limit = c.allowed(a, b);
      if (shared <= limit) {
        if (sweep != null && c.runningGap != null) checkRunningGap(c, parts, boxes, a, b, sweep);
        continue;
      }
      if (sweep == null) c.diagnostics.error("integrity.overlap",
        '$a|$b',
        '$a and $b share ${AssemblyIntegrity.round(shared)} mm³ at rest' + (limit
        > c.overlapLimit ? ' (their mesh may share ${AssemblyIntegrity.round(limit)})' : ''));
      else {
        sweep.reported.set(a + "|" + b, true);
        c.diagnostics.error("integrity.sweep",
          '$a|$b',
          '$a and $b share ${AssemblyIntegrity.round(shared)} mm³ at ${AssemblyIntegrity.describe(sweep.sample)} (sampled sweep)');
      }
    }
  }

  static function checkRunningGap(c:AssemblyIntegrity,
      parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      a:String,
      b:String,
      sweep:SweepSample):Void {
    var margin = c.runningGap;
    if (margin == null || c.interfaces.exists(a + "|" + b) || c.movingPairs.exists(a + "|" + b)
      || c.gapReported.exists(a + "|" + b)
      || PosedParts.apart(AssemblyIntegrity.need(boxes, a), AssemblyIntegrity.need(boxes, b), margin)) return;
    var gap = AssemblyIntegrity.need(parts, a).distance(AssemblyIntegrity.need(parts, b));
    if (gap >= margin) return;
    // A shaft in the bearing it turns in (a turning body next to a part that carries a journal) and a guide block on its rail
    // run close by design; an overlap is still an error, found by the interference check.
    if (journalAgainst(c, a, b) || journalAgainst(c, b, a) || guided(c, a, b)) return;
    c.gapReported.set(a + "|" + b, true);
    c.diagnostics.error("integrity.gap",
      '$a|$b',
      '$a and $b move relative to each other and come within ${AssemblyIntegrity.round(gap)} mm (running gap ${AssemblyIntegrity.round(margin)} mm) at '
      + AssemblyIntegrity.describe(sweep.sample) + " (sampled sweep)");
  }

  static function guided(c:AssemblyIntegrity, a:String, b:String):Bool {
    var first = c.flat.member(a), second = c.flat.member(b);
    if ((first is machinekit.motion.SealedScalePart)
      && (second is machinekit.motion.SealedScalePart)) {
      var one:machinekit.motion.SealedScalePart = cast first, two:machinekit.motion.SealedScalePart = cast second;
      return one.variant != two.variant;
    }
    return ((first is machinekit.motion.LinearRail)
      && (second is machinekit.motion.LinearRailBlock))
      || ((second is machinekit.motion.LinearRail) && (first is machinekit.motion.LinearRailBlock));
  }

  static function journalAgainst(c:AssemblyIntegrity, bearing:String, other:String):Bool {
    if (!c.flat.member(bearing).carriesJournal()) return false;
    var body = c.bodyOf.get(other), host = c.bodyOf.get(bearing);
    var parents = body == null ? null : c.turning.get(body);
    return parents != null && host != null && parents.exists(host);
  }

  static function checkContactAreas(c:AssemblyIntegrity, parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    var least = c.minContactArea;
    if (least == null) return;
    var carries = new Map<String, Bool>();
    for (joint in c.definition.joints) if (joint.role == AssemblyJointRole.Tree) carries.set(joint.parent, true);
    for (joint in c.definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
        || !carries.exists(joint.child) || c.flat.member(joint.child).fastensByForm()) continue;
      var gap = c.touching(parts, boxes, joint.parent, joint.child);
      var area = 0.0;
      if (gap > c.contactTolerance) {
        for (layer in interfaceLayers(c, joint.parent, joint.child, parts, boxes))
          area += Math.min(contactArea(parts, boxes, joint.parent, layer,
            c.touching(parts, boxes, joint.parent, layer)),
            contactArea(parts, boxes, joint.child, layer, c.touching(parts, boxes, joint.child, layer)));
        if (area == 0) continue; // support-gap diagnostic already identifies this mate
      } else area = contactArea(parts, boxes, joint.child, joint.parent, gap);
      if (area < least) c.diagnostics.error("integrity.contact.area",
        joint.id,
        'Mate ${joint.id} holds ${joint.child}, which carries other members, on ${joint.parent} over only '
        + '${AssemblyIntegrity.round(area)} mm² (at least ${AssemblyIntegrity.round(least)} mm² wanted)');
    }
  }

  static function interfaceLayers(c:AssemblyIntegrity,
      a:String,
      b:String,
      parts:Map<String, Part>,
      boxes:Map<String, PartBox>):Array<String> {
    var result:Array<String> = [];
    for (joint in c.definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
        || (joint.parent != a && joint.parent != b)) continue;
      var layer = joint.child;
      if (layer == a || layer == b || machinekit.component.InterfaceLayer.of(c.flat.member(layer)) == null) continue;
      if (c.touching(parts, boxes, a, layer) <= c.contactTolerance
        && c.touching(parts, boxes, b, layer) <= c.contactTolerance) result.push(layer);
    }
    return result;
  }

  static function contactArea(parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      child:String,
      parent:String,
      gap:Float):Float {
    var total = 0.0;
    for (push in PUSHES) {
      var moved = AssemblyIntegrity.need(parts, child).translated(new Vector(push[0] * CONTACT_PROBE,
        push[1] * CONTACT_PROBE,
        push[2] * CONTACT_PROBE));
      defer moved.close();
      var shared = PosedParts.commonVolume(moved, PosedParts.boxOf(moved), AssemblyIntegrity.need(parts, parent),
        AssemblyIntegrity.need(boxes, parent));
      total += shared / Math.max(CONTACT_PROBE - gap, 1e-6);
    }
    return total;
  }

  static function checkFlangeCutouts(c:AssemblyIntegrity,
      parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>):Void {
    for (joint in c.definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed) continue;
      checkFlange(c, parts, boxes, poses, joint.child, joint.parent, joint.id);
      checkFlange(c, parts, boxes, poses, joint.parent, joint.child, joint.id);
    }
  }

  static function checkFlange(c:AssemblyIntegrity,
      parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>,
      flanged:String,
      host:String,
      mate:String):Void {
    var face:Null<MountingFace> = c.flat.member(flanged).mountingFace();
    if (face == null) return;
    var pose = AssemblyFrames.compose(AssemblyIntegrity.need(poses, flanged), face.pose);
    var owned:Array<Part> = [];
    try {
      var localTool = face.hostTool(FLANGE_PROBE);
      owned.push(localTool);
      var tool = PosedParts.moved(localTool, pose);
      owned.push(tool);
      var slab = Part.box(face.width, face.height, FLANGE_PROBE);
      owned.push(slab);
      var seat = PosedParts.moved(slab, pose);
      owned.push(seat);
      var hostPart = AssemblyIntegrity.need(parts, host), hostBox = AssemblyIntegrity.need(boxes, host);
      var cut = PosedParts.commonVolume(hostPart, hostBox, tool, PosedParts.boxOf(tool));
      var under = PosedParts.commonVolume(hostPart, hostBox, seat, PosedParts.boxOf(seat));
      // The tools start ahead of the flange face; only their part inside the probed layer takes host material away.
      var available = slab.volume() - PosedParts.commonVolume(slab, PosedParts.boxOf(slab), localTool,
        PosedParts.boxOf(localTool));
      // A host with no material at the flange at all is some other mate of this part (a motor on a mount, a ring on a support).
      if (cut <= c.overlapLimit && under <= c.overlapLimit) {
        AssemblyIntegrity.closeList(owned);
        return;
      }
      if (cut > c.overlapLimit) c.diagnostics.error("integrity.mount.cutout",
        mate,
        '$flanged is bolted to $host, which has ${AssemblyIntegrity.round(cut)} mm³ of material in the pilot and bolt holes the flange needs '
        + "(the host is not cut for it)");
      else if (under < FLANGE_SEAT_SHARE * available) c.diagnostics.error("integrity.mount.seat",
        mate,
        '$flanged is bolted to $host, which supplies ${AssemblyIntegrity.round(under)} of the ${AssemblyIntegrity.round(available)} mm³ under the flange face');
    } catch (error:Exception) {
      AssemblyIntegrity.closeList(owned);
      throw error;
    }
    AssemblyIntegrity.closeList(owned);
  }
}
