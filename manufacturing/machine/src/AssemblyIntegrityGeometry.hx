package materia.machine.assembly;

import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyIntegrity.FastenerFitOrder;
import materia.machine.assembly.AssemblyIntegrity.IntegrityOptions;
import materia.machine.assembly.AssemblyIntegrity.SweepSample;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.component.MountingFace;
import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.collections.ReadonlyArray;

/**
 * The static analyses of one integrity check and the rules they share: support and contact, interference and
 * clearance, isolation, flange cut-outs and fastener fit.
 */
internal class AssemblyIntegrityGeometry {
  /** How far the contact area probe pushes the child into its parent, mm. */
  static inline final CONTACT_PROBE:Float = 0.5;
  /** Depth of the layer of the host a flange's cut-out is checked in, mm. */
  static inline final FLANGE_PROBE:Float = 1.0;
  /** Share of the footprint's material a flange's host must supply. */
  static inline final FLANGE_SEAT_SHARE:Float = 0.5;

  public final flat:FlatAssembly;
  public final definition:AssemblyDefinition;
  public final contactTolerance:Float;
  public final overlapLimit:Float;
  final meshOverlapLimit:Float;
  public final floorZ:Null<Float>;
  public final runningGap:Null<Float>;
  public final minContactArea:Null<Float>;
  public final flangeCutouts:Bool;
  public final fastenerFit:Bool;
  final removable = Map<String, Bool>();
  var fittedBefore:Array<FastenerFitOrder> = [];
  final apart:Array<{live:String, ground:String}>;
  /** Pairs joined by a moving mate, keyed "a|b" both ways: they run in contact by design. */
  final movingPairs = Map<String, Bool>();
  final gapReported = Map<String, Bool>();
  /** Pairs the model says mesh, with the volume each may share. */
  final interfaces:PairAllowances;
  public final ids:Array<String> = [];
  public final bodyOf = Map<String, String>();
  /** Bodies a revolute or continuous joint turns relative to their parent, to the parent's body. */
  final turning = Map<String, Map<String, Bool>>();

  public function new(final assembly:MachineAssembly, options:IntegrityOptions, public final diagnostics:Diagnostics) {
    flat = assembly.derived();
    definition = flat.definition;
    for (occurrence in definition.occurrences) {
      for (problem in OccurrenceNames.problems(occurrence.id))
        diagnostics.error("assembly.occurrence-name", occurrence.id, problem);
    }
    contactTolerance = options.contactTolerance ?? AssemblyIntegrity.CONTACT_TOLERANCE;
    overlapLimit = options.overlapLimit ?? AssemblyIntegrity.OVERLAP_LIMIT;
    meshOverlapLimit = options.meshOverlapLimit ?? AssemblyIntegrity.MESH_OVERLAP_LIMIT;
    floorZ = options.floorZ;
    final strict = options.strict == true;
    runningGap = options.runningGap ?? (if (strict) AssemblyIntegrity.RUNNING_GAP else null);
    minContactArea = options.minContactArea ?? (if (strict) AssemblyIntegrity.MIN_CONTACT_AREA else null);
    flangeCutouts = options.flangeCutouts ?? strict;
    fastenerFit = options.fasteners ?? strict;
    if (options.removable != null) {
      for (id in options.removable) removable.set(id, true);
    }
    if (options.fittedBefore != null) fittedBefore = options.fittedBefore;
    apart = options.electricallyApart ?? [];
    for (joint in definition.joints) {
      if (joint.type != AssemblyJointType.Fixed) {
        movingPairs.set(joint.parent + "|" + joint.child, true);
        movingPairs.set(joint.child + "|" + joint.parent, true);
      }
    }
    interfaces = PairAllowances.of(flat, meshOverlapLimit, options.processContacts);
    for (member in flat.members) ids.push(member.id);
    for (body in AssemblyBodies.of(definition)) {
      for (id in body.occurrences) bodyOf.set(id, body.id);
    }
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && (joint.type == AssemblyJointType.Continuous || joint.type == AssemblyJointType.Revolute)) {
        final body = bodyOf.get(joint.child);
        final parent = bodyOf.get(joint.parent);
        if (body == null || parent == null) continue;
        var map = turning.get(body);
        if (map == null) {
          map = Map();
          turning.set(body, map);
        }
        map.set(parent, true);
      }
    }
  }

  public function allowed(a:String, b:String):Float {
    final volume = interfaces.volume(a, b);
    return volume == null ? overlapLimit : Math.max(volume, overlapLimit);
  }

  public function poseAll(posed:PosedParts, state:AssemblyState):{parts:Map<String, Part>, boxes:Map<String, PartBox>} {
    final parts = Map<String, Part>(), boxes = Map<String, PartBox>();
    try {
      for (member in flat.members) {
        final part = posed.posed(member.component, state.worldPose(member.id));
        parts.set(member.id, part);
        boxes.set(member.id, PosedParts.boxOf(part));
      }
    } catch (error:Exception) {
      closeAll(parts);
      throw error;
    }
    return {parts: parts, boxes: boxes};
  }

  public static function closeAll(parts:Map<String, Part>):Void for (part in parts) part.close();

  /** The value at `key`, which the check put there. */
  public static function need<T>(map:Map<String, T>, key:String):T {
    final value = map.get(key);
    if (value == null) throw 'Assembly integrity lost track of "$key"';
    return value;
  }

  static function sameMotion(a:AssemblyFrame,
      b:AssemblyFrame):Bool return Math.abs(a.x - b.x) < 1e-9 && Math.abs(a.y - b.y) < 1e-9
    && Math.abs(a.z - b.z) < 1e-9 && Math.abs(a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw) > 1 - 1e-12;

  // ---- support ---------------------------------------------------------------------------------------------------

  final restGapCache = Map<String, Float>();

  static function pairKey(a:String, b:String):String return a < b ? a + "|" + b : b + "|" + a;

  function touching(parts:Map<String, Part>, boxes:Map<String, PartBox>, a:String, b:String):Float {
    final cached = restGapCache.get(pairKey(a, b));
    if (cached != null) return cached;
    if (PosedParts.apart(need(boxes, a), need(boxes, b), contactTolerance)) return Math.POSITIVE_INFINITY;
    final gap = need(parts, a).distance(need(parts, b));
    restGapCache.set(pairKey(a, b), gap);
    return gap;
  }

  function batchRestGaps(parts:Map<String, Part>, boxes:Map<String, PartBox>, pairs:Array<{a:String, b:String}>):Void {
    final shapeIdx = Map<String, Int>();
    final shapes:Array<materia.cad.Shape> = [];
    final indices:Array<Int> = [];
    final keys:Array<String> = [];
    final seen = Map<String, Bool>();
    for (p in pairs) {
      final k = pairKey(p.a, p.b);
      if (restGapCache.exists(k) || seen.exists(k)) continue;
      if (PosedParts.apart(need(boxes, p.a), need(boxes, p.b), contactTolerance)) {
        restGapCache.set(k, Math.POSITIVE_INFINITY);
        continue;
      }
      seen.set(k, true);
      var ia = shapeIdx.get(p.a);
      if (ia == null) {
        ia = shapes.length;
        shapeIdx.set(p.a, ia);
        shapes.push(need(parts, p.a).shape);
      }
      var ib = shapeIdx.get(p.b);
      if (ib == null) {
        ib = shapes.length;
        shapeIdx.set(p.b, ib);
        shapes.push(need(parts, p.b).shape);
      }
      indices.push(ia);
      indices.push(ib);
      keys.push(k);
    }
    if (keys.length == 0) return;
    final dists = materia.cad.Shape.distanceBatch(shapes, indices);
    for (i in 0...keys.length) restGapCache.set(keys[i], dists[i]);
  }

  public function checkSupport(parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    restGapCache.clear();
    final prePairs:Array<{a:String, b:String}> = [];
    final belts = Map<String, Bool>();
    for (path in flat.beltPaths) {
      belts.set(path.belt, true);
      for (wrap in path.wraps) prePairs.push({a: path.belt, b: wrap.instanceId});
      if (path.clamp != null) prePairs.push({a: path.belt, b: path.clamp.instanceId});
    }
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        if (belts.exists(joint.child) && joint.type == AssemblyJointType.Fixed) continue;
        prePairs.push({a: joint.parent, b: joint.child});
      }
    }
    batchRestGaps(parts, boxes, prePairs);

    final parent = Map<String, String>();
    function find(id:String):String {
      var current = id;
      while (true) {
        final next = parent.get(current);
        if (next == null || next == current) return current;
        current = next;
      }
    }
    function join(a:String, b:String):Void parent.set(find(a), find(b));
    for (id in ids) parent.set(id, id);
    // A closed belt's fixed mate places its stationary envelope. Its physical supports are the
    // pulleys/clamp declared by its path, whose real contacts must still reach grounded members.
    for (path in flat.beltPaths) {
      final supports = [for (wrap in path.wraps) wrap.instanceId];
      if (path.clamp != null) supports.push(path.clamp.instanceId);
      for (support in supports) {
        if (touching(parts, boxes, path.belt, support) <= contactTolerance) join(path.belt, support);
        else diagnostics.error("integrity.support.gap", path.belt,
          'Belt ${path.belt} does not touch its declared support $support');
      }
    }
    final carried = Map<String, Bool>();
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        carried.set(joint.child, true);
        if (belts.exists(joint.child) && joint.type == AssemblyJointType.Fixed) continue;
        final gap = touching(parts, boxes, joint.parent, joint.child);
        if (gap <= contactTolerance) join(joint.parent, joint.child);
        else if (joint.type == AssemblyJointType.Fixed
          && interfaceLayers(joint.parent, joint.child, parts, boxes).length > 0) {
          for (layer in interfaceLayers(joint.parent, joint.child, parts, boxes)) {
            join(joint.parent, layer);
            join(layer, joint.child);
          }
        } else {
          diagnostics.error("integrity.support.gap",
            joint.id,
            'Mate ${joint.id} (${joint.type}) holds ${joint.child} on ${joint.parent}, ' + (Math.isFinite(gap)
            ? 'which it does not touch: ${round(gap)} mm apart' : 'which it does not reach'));
        }
      }
    }
    final grounded = Map<String, Bool>();
    final floor = floorZ;
    for (id in ids) {
      final bottom = need(boxes, id).minZ;
      final ground = if (floor == null) !carried.exists(id) else {
        if (bottom < floor - contactTolerance) {
          diagnostics.error("integrity.support.floor",
            id,
            '$id reaches ${round(floor - bottom)} mm below the floor');
        }
        Math.abs(bottom - floor) <= contactTolerance;
      }
      if (ground) grounded.set(find(id), true);
    }
    final loose = Map<String, Array<String>>();
    for (id in ids) {
      final root = find(id);
      if (grounded.exists(root)) continue;
      if (!loose.exists(root)) loose.set(root, []);
      need(loose, root).push(id);
    }
    for (group in loose) {
      diagnostics.error("integrity.support.ground",
        group[0],
        'Nothing holds up ${group.length} member(s) from the ' + (floorZ
        == null ? "ground" : "floor") + ': ${group.slice(0, 6).join(", ")}${group.length > 6 ? ", ..." : ""}');
    }
  }

  // ---- interference -----------------------------------------------------------------------------------------------

  /** Each `electricallyApart` pair, through the members that conduct and touch each other at rest. */
  public function checkIsolation(parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    if (apart.length == 0) return;
    for (pair in apart) {
      for (id in [pair.live, pair.ground]) {
        if (!parts.exists(id))
          throw 'Electrical isolation names "$id", which is not a member';
      }
    }
    final conductors = [for (id in ids) if (flat.member(id).conducts()) id];
    final touches = Map<String, Array<String>>();
    for (id in conductors) touches.set(id, []);
    for (i in 0...conductors.length) {
      for (j in i + 1...conductors.length) {
        final a = conductors[i];
        final b = conductors[j];
        if (touching(parts, boxes, a, b) <= contactTolerance) {
          need(touches, a).push(b);
          need(touches, b).push(a);
        }
      }
    }
    for (pair in apart) {
      if (!touches.exists(pair.live) || !touches.exists(pair.ground)) continue;
      // Breadth first from the live member, so the path reported is a shortest one.
      final from = Map<String, String>();
      from.set(pair.live, pair.live);
      final queue = [pair.live];
      var head = 0;
      while (head < queue.length && !from.exists(pair.ground)) {
        final at = queue[head++];
        for (next in need(touches, at)) {
          if (!from.exists(next)) {
            from.set(next, at);
            queue.push(next);
          }
        }
      }
      if (!from.exists(pair.ground)) continue;
      final path = [pair.ground];
      while (path[0] != pair.live) path.unshift(need(from, path[0]));
      diagnostics.error("integrity.live-path",
        pair.live,
        '${pair.live} is electrically joined to ${pair.ground} through ${path.join(" - ")} (all conducting, touching at rest)');
    }
  }

  /**
   * Pairs that share more volume than they may. At rest (`sweep` null) every pair; in a sweep only pairs whose bodies moved
   * relative to each other, and each pair once.
   */
  public function checkInterference(parts:Map<String, Part>, boxes:Map<String, PartBox>, sweep:Null<SweepSample>):Void {
    final shapes:Array<materia.cad.Shape> = [for (id in ids) need(parts, id).shape];
    final pairIndices:Array<Int> = [];
    final pairMeta:Array<{a:String, b:String}> = [];
    final gapOnly:Array<{a:String, b:String}> = [];
    for (i in 0...ids.length) {
      final a = ids[i];
      final boxA = need(boxes, a);
      for (j in i + 1...ids.length) {
        final b = ids[j];
        if (sweep != null) {
          final bodyA = need(bodyOf, a);
          final bodyB = need(bodyOf, b);
          if (bodyA == bodyB || sameMotion(need(sweep.moved, bodyA), need(sweep.moved, bodyB))) continue;
          if (sweep.reported.exists(a + "|" + b)) continue;
        }
        final boxB = need(boxes, b);
        if (PosedParts.apart(boxA, boxB)) {
          if (sweep != null && runningGap != null) gapOnly.push({a: a, b: b});
          continue;
        }
        pairIndices.push(i);
        pairIndices.push(j);
        pairMeta.push({a: a, b: b});
      }
    }
    final volumes = materia.cad.Shape.commonVolumeBatch(shapes, pairIndices);
    for (idx => pair in pairMeta) {
      final a = pair.a;
      final b = pair.b;
      final shared = volumes[idx];
      final limit = allowed(a, b);
      if (shared <= limit) {
        if (sweep != null && runningGap != null) checkRunningGap(parts, boxes, a, b, sweep);
        continue;
      }
      if (sweep == null) {
        diagnostics.error("integrity.overlap",
          '$a|$b',
          '$a and $b share ${round(shared)} mm³ at rest' + (limit
          > overlapLimit ? ' (their mesh may share ${round(limit)})' : ''));
      }
      else {
        sweep.reported.set(a + "|" + b, true);
        diagnostics.error("integrity.sweep",
          '$a|$b',
          '$a and $b share ${round(shared)} mm³ at ${describe(sweep.sample)} (sampled sweep)');
      }
    }
    if (sweep != null && runningGap != null) {
      for (pair in gapOnly) checkRunningGap(parts, boxes, pair.a, pair.b, sweep);
    }
  }

  /** Bodies that move relative to each other keep `runningGap` apart, unless a moving mate joins them or they mesh. */
  function checkRunningGap(parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      a:String,
      b:String,
      sweep:SweepSample):Void {
    final margin = runningGap;
    if (margin == null || interfaces.has(a, b) || movingPairs.exists(a + "|" + b)
      || gapReported.exists(a + "|" + b) || PosedParts.apart(need(boxes, a), need(boxes, b), margin)) {
      return;
    }
    final gap = need(parts, a).distance(need(parts, b));
    if (gap >= margin) return;
    // A shaft in the bearing it turns in (a turning body next to a part that carries a journal) and a guide block on its rail
    // run close by design; an overlap is still an error, found by the interference check.
    if (journalAgainst(a, b) || journalAgainst(b, a) || guided(a, b)) return;
    gapReported.set(a + "|" + b, true);
    diagnostics.error("integrity.gap",
      '$a|$b',
      '$a and $b move relative to each other and come within ${round(gap)} mm (running gap ${round(margin)} mm) at '
      + describe(sweep.sample) + " (sampled sweep)");
  }

  /**
   * Parts that run close by design: a guide block and its guide rail (the block rides the rail it touches), and a sealed scale's
   * reading head in its housing's slot (they keep the datasheet's running gap and never touch).
   */
  function guided(a:String, b:String):Bool {
    final first = flat.member(a);
    final second = flat.member(b);
    if ((first is materia.machine.motion.SealedScalePart)
      && (second is materia.machine.motion.SealedScalePart)) {
      return first.variant != second.variant;
    }
    return ((first is materia.machine.motion.LinearRail)
      && (second is materia.machine.motion.LinearRailBlock))
      || ((second is materia.machine.motion.LinearRail) && (first is materia.machine.motion.LinearRailBlock));
  }

  /**
   * `bearing` carries a journal and `other` is in a body that turns relative to the bearing's own body: the shaft runs in its
   * bearing. A turning body next to some other part with bearings (another axis's motor) is still a rubbing contact.
   */
  function journalAgainst(bearing:String, other:String):Bool {
    if (!flat.member(bearing).carriesJournal()) return false;
    final body = bodyOf.get(other);
    final host = bodyOf.get(bearing);
    final parents = body == null ? null : turning.get(body);
    return parents != null && host != null && parents.exists(host);
  }

  static function describe(sample:Map<String, Float>):String {
    final entries = [for (key => value in sample) '$key = ${round(value)}'];
    std.Comparison.sort(entries);
    return entries.join(", ");
  }

  public static function round(value:Float):Float return value.roundTo(3);

  // ---- fixed mates ------------------------------------------------------------------------------------------------

  static final PUSHES:ReadonlyArray<ReadonlyArray<Float>> = [
    [1, 0, 0],
    [-1, 0, 0],
    [0, 1, 0],
    [0, -1, 0],
    [0, 0, 1],
    [0, 0, -1]
  ];

  /**
   * A fixed mate whose child carries other members must touch its parent over `minContactArea`: a block on a plate's edge
   * that holds up a frame is a mounting in name only. The area is the volume the child shares with the parent when pushed
   * `CONTACT_PROBE` into it, over the push, summed over the six axis directions.
   */
  public function checkContactAreas(parts:Map<String, Part>, boxes:Map<String, PartBox>):Void {
    final least = minContactArea;
    if (least == null) return;
    final carries = Map<String, Bool>();
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) carries.set(joint.parent, true);
    }

    final batchShapes:Array<materia.cad.Shape> = [];
    final hostSlot = Map<String, Int>();
    final unnamedCache = Map<String, materia.cad.Shape>();
    final shiftedShapes:Array<materia.cad.Shape> = [];
    final pairIndices:Array<Int> = [];
    final pushScale:Array<Float> = [];

    function hostIdx(id:String):Int {
      var idx = hostSlot.get(id);
      if (idx == null) {
        idx = batchShapes.length;
        hostSlot.set(id, idx);
        batchShapes.push(need(parts, id).shape);
      }
      return idx;
    }

    function queueContact(child:String, parent:String, gap:Float):{start:Int, end:Int} {
      final start = pushScale.length;
      final childPart = need(parts, child);
      final childBox = need(boxes, child);
      final parentBox = need(boxes, parent);
      final denom = Math.max(CONTACT_PROBE - gap, 1e-6);
      final pIdx = hostIdx(parent);
      for (push in PUSHES) {
        final dx = push[0] * CONTACT_PROBE;
        final dy = push[1] * CONTACT_PROBE;
        final dz = push[2] * CONTACT_PROBE;
        final ox = Math.min(childBox.maxX + dx, parentBox.maxX) - Math.max(childBox.minX + dx, parentBox.minX);
        final oy = Math.min(childBox.maxY + dy, parentBox.maxY) - Math.max(childBox.minY + dy, parentBox.minY);
        final oz = Math.min(childBox.maxZ + dz, parentBox.maxZ) - Math.max(childBox.minZ + dz, parentBox.minZ);
        if (ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8) continue;
        var base = unnamedCache.get(child);
        if (base == null) {
          final copy = childPart.shape.cloneShape();
          copy.setThreadedFaces([]);
          base = GeometryNamingPolicy.applyToShape(copy, DisplayOnly);
          base.key = null;
          unnamedCache.set(child, base);
        }
        final shifted = base.translate(Vector(dx, dy, dz).native());
        shifted.key = null;
        shiftedShapes.push(shifted);
        final sIdx = batchShapes.length;
        batchShapes.push(shifted);
        pairIndices.push(sIdx);
        pairIndices.push(pIdx);
        pushScale.push(1.0 / denom);
      }
      return {start: start, end: pushScale.length};
    }

    final jobs:Array<{
      jointId:String, child:String, parent:String,
      direct:Null<{start:Int, end:Int}>,
      layers:Array<{a:{start:Int, end:Int}, b:{start:Int, end:Int}}>
    }> = [];
    defer {
      for (s in shiftedShapes) s.close();
      for (s in unnamedCache) s.close();
    }
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
        || !carries.exists(joint.child) || flat.member(joint.child).fastensByForm()) {
        continue;
      }
      final gap = touching(parts, boxes, joint.parent, joint.child);
      if (gap > contactTolerance) {
        final layerJobs:Array<{a:{start:Int, end:Int}, b:{start:Int, end:Int}}> = [];
        for (layer in interfaceLayers(joint.parent, joint.child, parts, boxes)) {
          layerJobs.push({
            a: queueContact(joint.parent, layer, touching(parts, boxes, joint.parent, layer)),
            b: queueContact(joint.child, layer, touching(parts, boxes, joint.child, layer))
          });
        }
        if (layerJobs.length == 0) continue;
        jobs.push({jointId: joint.id, child: joint.child, parent: joint.parent, direct: null, layers: layerJobs});
      } else {
        jobs.push({
          jointId: joint.id,
          child: joint.child,
          parent: joint.parent,
          direct: queueContact(joint.child, joint.parent, gap),
          layers: []
        });
      }
    }
    final volumes = materia.cad.Shape.commonVolumeBatch(batchShapes, pairIndices);
    function rangeArea(r:{start:Int, end:Int}):Float {
      var sum = 0.0;
      for (i in r.start...r.end) sum += volumes[i] * pushScale[i];
      return sum;
    }
    for (job in jobs) {
      var area = 0.0;
      if (job.direct != null) {
        area = rangeArea(job.direct);
      } else {
        for (l in job.layers) area += Math.min(rangeArea(l.a), rangeArea(l.b));
        if (area == 0) continue; // support-gap diagnostic already identifies this mate
      }
      if (area < least) {
        diagnostics.error("integrity.contact.area",
          job.jointId,
          'Mate ${job.jointId} holds ${job.child}, which carries other members, on ${job.parent} over only '
          + '${round(area)} mm² (at least ${round(least)} mm² wanted)');
      }
    }
  }

  /** Only an explicitly declared layer fixed to one mate member can bridge its
   * gap. Both physical contacts are checked in every sampled state. */
  function interfaceLayers(a:String, b:String, parts:Map<String, Part>, boxes:Map<String, PartBox>):Array<String> {
    final result:Array<String> = [];
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed
        || (joint.parent != a && joint.parent != b)) {
        continue;
      }
      final layer = joint.child;
      if (layer == a || layer == b || materia.machine.component.InterfaceLayer.of(flat.member(layer)) == null) continue;
      if (touching(parts, boxes, a, layer) <= contactTolerance
        && touching(parts, boxes, b, layer) <= contactTolerance) {
        result.push(layer);
      }
    }
    return result;
  }

  // ---- flanges ----------------------------------------------------------------------------------------------------

  /** A part with a `mountingFace` fixed to a host: the host is cut for the flange's pilot and bolts, and lies under it. */
  public function checkFlangeCutouts(parts:Map<String, Part>, boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>):Void {
    for (joint in definition.joints) {
      if (joint.role != AssemblyJointRole.Tree || joint.type != AssemblyJointType.Fixed) continue;
      checkFlange(parts, boxes, poses, joint.child, joint.parent, joint.id);
      checkFlange(parts, boxes, poses, joint.parent, joint.child, joint.id);
    }
  }

  function checkFlange(parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>,
      flanged:String,
      host:String,
      mate:String):Void {
    final face:Null<MountingFace> = flat.member(flanged).mountingFace();
    if (face == null) return;
    final pose = AssemblyFrames.compose(need(poses, flanged), face.pose);
    final owned:Array<Part> = [];
    try {
      final localTool = face.hostTool(FLANGE_PROBE);
      owned.push(localTool);
      final tool = PosedParts.moved(localTool, pose);
      owned.push(tool);
      final faceWidth = face.width;
      final faceHeight = face.height;
      final slab = materia.machine.component.PartRecordings.evaluate(b -> b.block(faceWidth, faceHeight, FLANGE_PROBE));
      owned.push(slab);
      final seat = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.block(faceWidth, faceHeight,
        FLANGE_PROBE), pose));
      owned.push(seat);
      final hostPart = need(parts, host);
      final hostBox = need(boxes, host);
      final cut = PosedParts.commonVolume(hostPart, hostBox, tool, PosedParts.boxOf(tool));
      final under = PosedParts.commonVolume(hostPart, hostBox, seat, PosedParts.boxOf(seat));
      // The tools start ahead of the flange face; only their part inside the probed layer takes host material away.
      final available = slab.volume() - PosedParts.commonVolume(slab, PosedParts.boxOf(slab), localTool,
        PosedParts.boxOf(localTool));
      // A host with no material at the flange at all is some other mate of this part (a motor on a mount, a ring on a support).
      if (cut <= overlapLimit && under <= overlapLimit) {
        closeList(owned);
        return;
      }
      if (cut > overlapLimit) {
        diagnostics.error("integrity.mount.cutout",
          mate,
          '$flanged is bolted to $host, which has ${round(cut)} mm³ of material in the pilot and bolt holes the flange needs '
          + "(the host is not cut for it)");
      }
      else if (under < FLANGE_SEAT_SHARE * available) {
        diagnostics.error("integrity.mount.seat",
          mate,
          '$flanged is bolted to $host, which supplies ${round(under)} of the ${round(available)} mm³ under the flange face');
      }
    } catch (error:Exception) {
      closeList(owned);
      throw error;
    }
    closeList(owned);
  }

  // ---- fasteners -----------------------------------------------------------------------------------------------------

  /**
   * The envelope of every derived fastener (`FastenedJoint.volumes`), carried to the receiving face's pose, against the
   * members: the holes must be free of material, heads and nuts must have room, and a driver must reach them.
   */
  public function checkFasteners(parts:Map<String, Part>, boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>):Void {
    final derivation = assembly.derivedFasteners();
    if (derivation == null) return;
    final group = JointFasteners.rigidGroups(assembly);
    // A part cannot be installed after the joint it is a member of: it is part of what the screw clamps or threads into.
    for (joint in derivation.joints) {
      for (rule in fittedBefore) {
        for (member in [
          joint.clampedMember,
          joint.receivingMember
        ]) {
          if (rule.faces != null && !rule.faces.contains(joint.clampedFace)
            && !rule.faces.contains(joint.receivingFace)) {
            continue;
          }
          final matches = rule.member.endsWith("/") ? member.startsWith(rule.member) : member
            == rule.member;
          if (matches && (rule.fastened.contains(joint.clampedMember)
            || rule.fastened.contains(joint.receivingMember))) {
            diagnostics.error("fasteners.order",
              joint.id,
              '${joint.id}: $member is a member of the joint but is declared installed after its fasteners are fitted');
          }
        }
      }
    }
    final faces = Map<String, materia.machine.component.BoltedFace>();
    final edgeEntries:Array<{
      joint:JointFasteners.FastenedJoint,
      receivingFace:materia.machine.component.BoltedFace,
      receivingFrame:AssemblyFrame,
      clampedPart:materia.machine.component.MachineComponent,
      receivingPart:materia.machine.component.MachineComponent
    }> = [];
    final batchShapes:Array<materia.cad.Shape> = [];
    final partSlot = Map<String, Int>();
    final toolsOwned:Array<Part> = [];
    final pairIndices:Array<Int> = [];
    final checks:Array<{
      joint:JointFasteners.FastenedJoint, volume:JointFasteners.FastenerVolume, px:Float, py:Float, id:String
    }> = [];
    defer for (t in toolsOwned) t.close();
    for (joint in derivation.joints) {
      final key = joint.receivingMember + "#" + joint.receivingFace;
      if (!faces.exists(key)) {
        for (face in flat.member(joint.receivingMember).fasteningFaces()) {
          if (face.id
            == joint.receivingFace) {
            faces.set(key, face);
          }
        }
      }
      final face = faces.get(key);
      if (face == null) throw 'Assembly integrity lost the face "$key" of joint ${joint.id}';
      final frame = AssemblyFrames.compose(need(poses, joint.receivingMember), face.frame);
      edgeEntries.push({
        joint: joint,
        receivingFace: face,
        receivingFrame: frame,
        clampedPart: flat.member(joint.clampedMember),
        receivingPart: flat.member(joint.receivingMember)
      });
      for (volume in joint.volumes) {
        final radius = volume.diameter / 2;
        final lo = Math.min(volume.from, volume.to);
        final hi = Math.max(volume.from, volume.to);
        final height = hi - lo;
        final rawCyl = materia.cad.Shape.cylinder(radius, height);
        final baseCyl = GeometryNamingPolicy.applyToShape(rawCyl, DisplayOnly);
        baseCyl.key = null;
        defer baseCyl.close();
        for (point in joint.hostHoles) {
          final box = PosedParts.carried(PartBox(point.x - radius, point.y - radius, lo,
            point.x + radius, point.y + radius, hi), frame);
          var toolIdx = -1;
          for (id => part in parts) {
            if (volume.access && (group.get(id) != group.get(joint.clampedMember) || removable.exists(id)
              || installedLater(id, joint))) {
              continue;
            }
            final otherBox = need(boxes, id);
            if (PosedParts.apart(otherBox, box)) continue;
            if (toolIdx < 0) {
              final localShape = baseCyl.translate(Vector(point.x, point.y, lo).native());
              localShape.key = null;
              final localPart = Part(localShape);
              final tool = PosedParts.moved(localPart, frame);
              localPart.close();
              toolsOwned.push(tool);
              toolIdx = batchShapes.length;
              batchShapes.push(tool.shape);
            }
            var pIdx = partSlot.get(id);
            if (pIdx == null) {
              pIdx = batchShapes.length;
              partSlot.set(id, pIdx);
              batchShapes.push(part.shape);
            }
            pairIndices.push(pIdx);
            pairIndices.push(toolIdx);
            checks.push({joint: joint, volume: volume, px: point.x, py: point.y, id: id});
          }
        }
      }
    }
    JointFasteners.checkAllEdgeSupport(edgeEntries, parts, diagnostics);
    final volumes = materia.cad.Shape.commonVolumeBatch(batchShapes, pairIndices);
    final reported = Map<String, Bool>();
    for (idx => c in checks) {
      final rKey = c.joint.id + "|" + c.volume.name + "|" + c.id;
      if (reported.exists(rKey)) continue;
      final shared = volumes[idx];
      if (shared <= overlapLimit) continue;
      reported.set(rKey, true);
      diagnostics.error(c.volume.code,
        c.joint.id,
        '${c.joint.id}: the ${c.joint.size} x ${Math.round(c.joint.length)} fastener\'s ${c.volume.name} '
        + (c.volume.access
        ? 'cannot be reached: ${c.id} stands in its ${Math.round(c.volume.to - c.volume.from)} mm access'
        : 'meets ${c.id}')
        + ' (${round(shared)} mm³ at (${round(c.px)}, ${round(c.py)}))');
    }
  }

  /** Whether member `id` is installed after the fasteners of `joint` are fitted (`IntegrityOptions.fittedBefore`). */
  function installedLater(id:String, joint:JointFasteners.FastenedJoint):Bool {
    for (rule in fittedBefore) {
      if (rule.faces != null && !rule.faces.contains(joint.clampedFace)
        && !rule.faces.contains(joint.receivingFace)) {
        continue;
      }
      final matches = rule.member.endsWith("/") ? id.startsWith(rule.member) : id
        == rule.member;
      if (matches && (rule.fastened.contains(joint.clampedMember)
        || rule.fastened.contains(joint.receivingMember))) {
        return true;
      }
    }
    return false;
  }

  /** The dowel pins of the dowelled joints: their holes must be free of the other members' material (`fasteners.hole`). */
  public function checkDowels(parts:Map<String, Part>, boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>):Void {
    final derivation = assembly.derivedFasteners();
    if (derivation == null) return;
    for (joint in derivation.dowels) {
      var face:Null<materia.machine.component.BoltedFace.PinnedFace> = null;
      for (candidate in flat.member(joint.memberB).pinnedFaces()) {
        if (candidate.id == joint.faceB) face = candidate;
      }
      if (face == null)
        throw 'Assembly integrity lost the pinned face "${joint.memberB}#${joint.faceB}" of joint ${joint.id}';
      final frame = AssemblyFrames.compose(need(poses, joint.memberB), face.frame);
      for (volume in joint.volumes) {
        final radius = volume.diameter / 2;
        final lo = Math.min(volume.from, volume.to);
        final hi = Math.max(volume.from, volume.to);
        final rawCyl = materia.cad.Shape.cylinder(radius, hi - lo);
        final baseCyl = GeometryNamingPolicy.applyToShape(rawCyl, DisplayOnly);
        baseCyl.key = null;
        defer baseCyl.close();
        for (point in joint.hostHoles) {
          final box = PosedParts.carried(PartBox(point.x - radius, point.y - radius, lo,
            point.x + radius, point.y + radius, hi), frame);
          var tool:Null<Part> = null;
          defer tool?.close();
          for (id => part in parts) {
            // The two parts the pin joins hold it in their own holes (a catalogue foot's is reamed at assembly and not modelled).
            if (id == joint.memberA || id == joint.memberB) continue;
            final otherBox = need(boxes, id);
            if (PosedParts.apart(otherBox, box)) continue;
            if (tool == null) {
              final localShape = baseCyl.translate(Vector(point.x, point.y, lo).native());
              localShape.key = null;
              final localPart = Part(localShape);
              tool = PosedParts.moved(localPart, frame);
              localPart.close();
            }
            final shared = PosedParts.commonVolume(part, otherBox, tool, box);
            if (shared <= overlapLimit) continue;
            diagnostics.error(volume.code,
              joint.id,
              '${joint.id}: the ${joint.diameter} x ${Math.round(joint.length)} dowel pin\'s ${volume.name} meets $id (${round(shared)} mm³ at (${round(point.x)}, ${round(point.y)}))');
          }
        }
      }
    }
  }

  static function closeList(parts:Array<Part>):Void for (part in parts) part.close();
}
