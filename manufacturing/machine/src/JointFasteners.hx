package materia.machine.assembly;

import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Part;
import materia.cad.parametric.HoleSpec;
import materia.machine.assembly.Diagnostics.DiagnosticSeverity;
import materia.machine.assembly.JointSlip.JointLoad;
import materia.machine.assembly.JointSlip.JointSlipResult;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.BoltHole;
import materia.machine.component.BomItem;
import materia.machine.component.MachineComponent;
import materia.machine.standard.PropertyClass;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.text.StringBuilder;

typedef FastenerOptions = {
  /** Derive only these clamped members, with all assembly hosts visible. Absent means every joint. */
  @:optional var clampedMembers:Array<String>;
  /** The fastener class; 12.9, as the catalogue screws are drawn, when absent. */
  @:optional var propertyClass:PropertyClass;
  /** How far (mm) a hole may stand from its partner, and a face from the other's plane. */
  @:optional var tolerance:Float;
  /** Length (mm) of the driver access cylinder along the axis beyond a head or nut; `JointFasteners.ACCESS_LENGTH` when absent. */
  @:optional var accessLength:Float;
  /** The loads the machine declares its joints carry; each is checked for slip (`JointSlip`, findings `fasteners.slip`). */
  @:optional var loads:Array<JointLoad>;
};

/**
 * A cylinder along a fastener's axis, per hole, in the receiving face frame (+Z into the receiving part, the clamped part
 * at negative z): `from` to `to` mm, `diameter` wide. `AssemblyIntegrity` checks that it is clear of the members: of every
 * member, or for an `access` volume only of those held rigidly with the clamped part (a moving member can be moved away).
 * `code` names the finding (`fasteners.head-clearance`, `fasteners.hole`, `fasteners.access`).
 */
typedef FastenerVolume = {name:String, code:String, diameter:Float, from:Float, to:Float, access:Bool};

/** One bolted joint: two faces that meet, the fastener derived for them and the host drilling it needs. */
typedef FastenedJoint = {
  var id:String;
  var clampedMember:String;
  var clampedFace:String;
  var receivingMember:String;
  var receivingFace:String;
  /** The fastener standard and designation of one fastener, and how many the joint takes. */
  var standard:String;
  var size:String;
  var length:Float;
  var propertyClass:PropertyClass;
  var count:Int;
  /** Clamped material under the head, thread engagement and the least engagement the receiving material needs, mm. */
  var grip:Float;
  var engagement:Float;
  var minEngagement:Float;
  /** The holes in the receiving face frame, and whether the joint made them (the host is drilled to suit). */
  var hostHoles:Array<BoltHole>;
  /** The same holes in world coordinates, mm. */
  var worldHoles:Array<{x:Float, y:Float, z:Float}>;
  var drilledToSuit:Bool;
  /** The tap-drill diameter and the depths of thread and of drilling the host needs for them, mm. */
  var tapDrill:Float;
  var threadDepth:Float;
  var drillDepth:Float;
  var item:BomItem;
  /** Clamped material, washer under the head and (for a bolt) the plate and nut washer: the length the thread must clear, mm. */
  var stack:Float;
  /** A bolt: the receiving face is a plate, and a washer and nut hold it. */
  var nutted:Bool;
  /** Washers and nuts the joint adds, one line each, counted over all its holes. */
  var extras:Array<{item:BomItem, count:Int}>;
  var volumes:Array<FastenerVolume>;
}

/** One dowelled joint: two pinned faces that meet with the same holes, and the pins derived for them. */
typedef DowelJoint = {
  var id:String;
  var memberA:String;
  var faceA:String;
  var memberB:String;
  var faceB:String;
  var standard:String;
  var size:String;
  var diameter:Float;
  var length:Float;
  var fit:String;
  var count:Int;
  /** How deep each part's reamed hole is and how far the pin stands in each, mm. */
  var depthA:Float;
  var depthB:Float;
  var engagementA:Float;
  var engagementB:Float;
  /** The holes in the frame of member B's face, and in world coordinates. */
  var hostHoles:Array<BoltHole>;
  var worldHoles:Array<{x:Float, y:Float, z:Float}>;
  var item:BomItem;
  /** The pin in its holes, in member B's face frame (A lies at negative z). */
  var volumes:Array<FastenerVolume>;
}

/** What `JointFasteners.derive` found: the joints, every finding, and the purchase lines the joints add up to. */
class FastenerDerivation {
  public final joints:Array<FastenedJoint> = [];
  /** The dowelled joints (`PinnedFace`), beside the bolted ones. */
  public final dowels:Array<DowelJoint> = [];
  public final diagnostics = Diagnostics();
  /** The slip check of every declared load (`FastenerOptions.loads`), in the order declared. */
  public final slips:Array<JointSlipResult> = [];
  /**
   * The holes the joints need cut into their parts, by member id, in each part's frame: the tap-drill holes of a host
   * drilled to suit and the clearance holes of a clamped face whose holes the part does not draw. They are derived once,
   * here, from the solved joint; `MachineAssembly.deriveFasteners` hands them to the parts (`MachineComponent.machine`).
   */
  public final machining = Map<String, Array<HoleSpec>>();

  public function new() {}

  /** Throws every error found, one per line. */
  public function require():Void diagnostics.throwIfErrors();

  public function codes():Array<String> return [for (item in diagnostics.items) if (item.severity
    == DiagnosticSeverity.Error) item.code];

  /** The purchase lines: joints that use the same fastener are one line, counted once per hole. */
  public function lines():Array<{item:BomItem, quantity:Int}> {
    final out:Array<{item:BomItem, quantity:Int}> = [];
    final at = Map<String, Int>();
    for (joint in joints) {
      for (line in [{item: joint.item, count: joint.count}].concat(joint.extras)) {
        final key = line.item.partNumber;
        if (at.exists(key)) {
          final index = at.get(key);
          final prev = out[index];
          out[index] = {item: prev.item, quantity: prev.quantity + line.count};
        }
        else {
          at.set(key, out.length);
          out.push({item: line.item, quantity: line.count});
        }
      }
    }
    for (joint in dowels) {
      final key = joint.item.partNumber;
      if (at.exists(key)) {
        final index = at.get(key);
        final prev = out[index];
        out[index] = {item: prev.item, quantity: prev.quantity + joint.count};
      }
      else {
        at.set(key, out.length);
        out.push({item: joint.item, quantity: joint.count});
      }
    }
    return out;
  }

  /** The dowel pins over all dowelled joints. */
  public function dowelCount():Int {
    var total = 0;
    for (joint in dowels) total += joint.count;
    return total;
  }

  public function count():Int {
    var total = 0;
    for (joint in joints) total += joint.count;
    return total;
  }

  /** Immutable per-instance machining overlay for all holes derived in this result. */
  public function overlay():MachiningOverlay return MachiningOverlay.fromMap(machining);
}

/** Pure result of `JointFasteners.deriveOverlay`: immutable hole overlay, derived fasteners, and diagnostics. */
typedef FastenerOverlayResult = {
  var overlay:MachiningOverlay;
  var fasteners:FastenerDerivation;
  var diagnostics:Diagnostics;
}

/**
 * Derives the screws of the bolted joints of an assembly from the faces its parts declare (`MachineComponent.fasteningFaces`),
 * so no assembly lists fasteners by hand. A clamped face must meet exactly one receiving face: the planes coincide with
 * opposed normals, and the members are held together by fixed mates. The two are then validated against each other:
 *
 * - every hole of the clamped face lands on a tapped hole of the receiving face, or inside its footprint (with an edge
 *   distance) where the host is drilled to suit; a receiving hole is used once;
 * - the fastener size agrees where both sides name one, the clearance hole passes it, and its head fits the recess;
 * - the length is the shortest ISO 4762 length whose engagement in the receiving material (`BoltedFace.engagementFactor`
 *   nominal diameters) is met beyond the grip, and the thread, with a tip gap in a blind hole, takes that engagement.
 *
 * A host drilled to suit gets its holes, tap drill and depths in the result. Findings use the codes `fasteners.*`.
 */
class JointFasteners {
  public static inline final TOLERANCE:Float = 0.05;
  /** Centre-to-edge distance of a derived hole in a footprint, in nominal diameters. */
  public static inline final EDGE_DIAMETERS:Float = materia.machine.component.MountingFace.EDGE_DIAMETERS;
  /** Lead's 2026-11-07 made-steel thread rule: centre >=d and wall beyond major >=d/2. */
  public static inline final TAPPED_EDGE_DIAMETERS:Float = 1.0;

  /** Supplier-designed holes are outside the made-part edge rule, by procurement kind. */
  public static function requiresEdgeCheck(part:MachineComponent):Bool return switch part.bom.procurement {
    case Buy(_, _, _): false;
    case _: true;
  };

  public static function receivingEdgeRadius(face:BoltedFace, diameter:Float):Float return switch face.role {
    case Receiving(_, _, _, _, Steel): TAPPED_EDGE_DIAMETERS * diameter;
    case _: EDGE_DIAMETERS * diameter;
  };
  /** Centre-to-centre distance of holes derived in one footprint, in nominal diameters. */
  public static inline final SPACING_DIAMETERS:Float = 2.5;
  /** Back wall left behind a blind drilling, mm. */
  public static inline final BACK_WALL:Float = 1.0;
  /** The driver's way in along the axis beyond a head or nut: a hex key's short arm, mm. */
  public static inline final ACCESS_LENGTH:Float = 25;
  /** Nuts stand this many pitches beyond the plate's washer: the screw shows at least this far past the nut. */
  public static inline final NUT_PROTRUSION_PITCHES:Float = 2;

  /** Actual-solid edge support for every hole of a derived joint. The caller
   * supplies both finished, posed members after joint machining. No supplier
   * hole-pattern exceptions are inferred here. Bought members are excluded by
   * procurement kind; their made mating members are still checked. */
  public static function checkEdgeSupport(joint:FastenedJoint, receivingFace:BoltedFace,
      receivingFrame:AssemblyFrame, clampedPart:MachineComponent, receivingPart:MachineComponent,
      parts:Map<String, Part>, diagnostics:Diagnostics):Void {
    checkAllEdgeSupport([{
      joint: joint,
      receivingFace: receivingFace,
      receivingFrame: receivingFrame,
      clampedPart: clampedPart,
      receivingPart: receivingPart
    }], parts, diagnostics);
  }

  /** Batched edge-support check across multiple derived joints so shared host parts are
   * evaluated in a single parallel native query instead of once per joint. */
  public static function checkAllEdgeSupport(entries:Array<{
    joint:FastenedJoint,
    receivingFace:BoltedFace,
    receivingFrame:AssemblyFrame,
    clampedPart:MachineComponent,
    receivingPart:MachineComponent
  }>, parts:Map<String, Part>, diagnostics:Diagnostics):Void {
    final batchShapes:Array<materia.cad.Shape> = [];
    final bodySlot = Map<String, Int>();
    final probes:Array<Part> = [];
    final jobs:Array<{
      jointId:String, size:String, section:String, member:String, outer:Float, px:Float, py:Float, expected:Float
    }> = [];
    final pairIndices:Array<Int> = [];
    defer for (p in probes) p.close();
    for (entry in entries) {
      final joint = entry.joint, receivingFace = entry.receivingFace, receivingFrame = entry.receivingFrame;
      final clampedPart = entry.clampedPart, receivingPart = entry.receivingPart;
      // Edge distance is a property of the actual member, not the declared rectangular
      // fastening footprint. Inspect each hole on both sides of every derived joint.
      final screwSpec = materia.machine.standard.SocketHeadCapScrew.catalog().get(joint.size);
      var clampedClearance = screwSpec.clearanceMedium;
      var receivingClearance = joint.nutted ? screwSpec.clearanceMedium : joint.tapDrill;
      var recessDepth = 0.0;
      var counterboreDiameter = 0.0;
      var bearingDiameter = screwSpec.headDiameter;
      var clampedSlot:Null<materia.machine.component.BoltedFace.BoltSlot> = null;
      for (face in clampedPart.fasteningFaces()) {
        if (face.id == joint.clampedFace) clampedSlot = face.slot;
      }
      for (clampedFace in clampedPart.fasteningFaces()) {
        if (clampedFace.id == joint.clampedFace) {
          if (clampedFace.role is Clamped(_, clearance, _, recess)) {
            clampedClearance = clearance;
            if (recess != null) {
              bearingDiameter = Math.max(bearingDiameter, recess.diameter);
              recessDepth = recess.depth;
              counterboreDiameter = recess.diameter;
            }
          }
        }
      }
      if (joint.nutted) {
        if (receivingFace.role is Through(_, clearance, _)) {
          receivingClearance = clearance;
        }
      }
      for (v in joint.volumes) {
        if (v.name == "head" || v.name == "head washer")
          bearingDiameter = Math.max(bearingDiameter, v.diameter);
      }
      var receiverRadius = receivingEdgeRadius(receivingFace, screwSpec.diameter);
      var receiverFrom = 0.01;
      var receiverTo = 0.2;
      var receiverBearingRadius = 0.0;
      // A through plate is loaded under its far-side nut/washer, as a clamped
      // counterbore is loaded at its floor. A front pilot recess is not that seat.
      if (receivingFace.role is Through(_, _, thickness)) {
        receiverFrom = thickness - Math.min(0.2, thickness / 2);
        receiverTo = thickness - 0.01;
        for (v in joint.volumes) {
          if (v.name == "nut" || v.name == "nut washer") {
            receiverBearingRadius = Math.max(receiverBearingRadius, v.diameter / 2 + HEAD_EDGE_WALL);
            receiverRadius = Math.max(receiverRadius, receiverBearingRadius);
          }
        }
      }
      final supportSections = [
        {
          section: "head bearing",
          member: joint.clampedMember,
          inner: clampedClearance / 2 + 0.01,
          outer: requiredEdgeRadius(screwSpec.diameter, bearingDiameter),
          from: -joint.grip + 0.01,
          to: -joint.grip + Math.min(0.2, joint.grip / 2)
        },
        {
          section: "receiving face",
          member: joint.receivingMember,
          inner: receivingClearance / 2 + 0.01,
          outer: receiverRadius,
          from: receiverFrom,
          to: receiverTo
        }
      ];
      if (recessDepth > 0) {
        supportSections.push({
          section: "counterbore mouth",
          member: joint.clampedMember,
          inner: counterboreDiameter / 2 + 0.01,
          outer: requiredEdgeRadius(screwSpec.diameter, counterboreDiameter),
          from: -joint.grip - recessDepth + 0.01,
          to: -joint.grip - recessDepth + Math.min(0.2, recessDepth / 2)
        });
      }
      for (side in supportSections) {
        if (!requiresEdgeCheck(side.member == joint.clampedMember ? clampedPart : receivingPart)) continue;
        final body = parts.get(side.member);
        if (body == null) throw 'Missing fastener edge-check member ${side.member}';
        final slot = side.member == joint.receivingMember ? receivingFace.slot : clampedSlot;
        final ring = edgeRing(side.inner, side.outer, side.from, side.to, slot);
        defer ring.close();
        final expected = ring.volume();
        var bIdx = bodySlot.get(side.member);
        if (bIdx == null) {
          bIdx = batchShapes.length;
          bodySlot.set(side.member, bIdx);
          batchShapes.push(body.shape);
        }
        for (point in joint.hostHoles) {
          final at = AssemblyFrames.compose(receivingFrame, AssemblyFrames.translation(point.x, point.y, 0));
          final probe = PosedParts.moved(ring, at);
          probes.push(probe);
          final pIdx = batchShapes.length;
          batchShapes.push(probe.shape);
          pairIndices.push(bIdx);
          pairIndices.push(pIdx);
          jobs.push({
            jointId: joint.id,
            size: joint.size,
            section: side.section,
            member: side.member,
            outer: side.outer,
            px: point.x,
            py: point.y,
            expected: expected
          });
        }
      }
    }
    final overlaps = materia.cad.Shape.commonVolumeBatch(batchShapes, pairIndices);
    for (idx => job in jobs) {
      final support = Math.max(0.0, Math.min(1.0, overlaps[idx] / job.expected));
      if (support < 0.99999) {
        diagnostics.warning("fasteners.edge-support", job.jointId,
          '${job.jointId}: ${job.member} lacks actual face support around ${job.size} hole '
          + '(${edgeRound(job.px)}, ${edgeRound(job.py)}), ${job.section}: ${edgeRound(100 * support)}% of required wall; '
          + 'required supported radius ${job.outer} mm; made-part clearance edge >=1.5d, steel thread edge >=d '
          + '(wall beyond thread major >=0.5d), head/counterbore wall >=${HEAD_EDGE_WALL} mm');
      }
    }
  }

  /** Minimum material beyond a head/counterbore; stated design requirement, mm. */
  public static inline final HEAD_EDGE_WALL = 1.0;

  public static function requiredEdgeRadius(screwDiameter:Float, bearingDiameter:Float):Float {
    if (!(screwDiameter > 0) || !(bearingDiameter > 0)
      || !Math.isFinite(screwDiameter + bearingDiameter)) {
      throw "Invalid fastener edge dimensions";
    }
    return Math.max(EDGE_DIAMETERS * screwDiameter, bearingDiameter / 2 + HEAD_EDGE_WALL);
  }

  @:processWide("bounded thread-safe process-wide memo cache")
  static final edgeRingCache = materia.machine.cache.Memos.parts("fastener-edge-rings", 256);

  static function edgeRing(innerRadius:Float, outerRadius:Float, from:Float, to:Float,
      ?slot:materia.machine.component.BoltedFace.BoltSlot):Part {
    if (!(innerRadius > 0) || !(outerRadius > innerRadius) || !(to > from)
      || !Math.isFinite(innerRadius + outerRadius + from + to)) {
      throw "Invalid edge-support annulus";
    }
    if (slot != null && slot.width / 2 + 0.01 >= outerRadius) throw "Slot leaves no edge-support section";
    final ringKey = innerRadius + "|" + outerRadius + "|" + from + "|" + to + "|"
      + (slot == null ? "" : slot.axis + "|" + slot.width + "|" + slot.halfTravel);
    return edgeRingCache.get(ringKey, () -> {
      if (slot == null) {
        final outerRaw = materia.cad.Shape.cylinder(outerRadius, to - from);
        final outerUnnamed = GeometryNamingPolicy.applyToShape(outerRaw, DisplayOnly);
        final outer = outerUnnamed.translate(materia.cad.modeling.Vector(0, 0, from).native());
        outerUnnamed.close();
        outer.key = null;
        final innerRaw = materia.cad.Shape.cylinder(innerRadius, to - from + 2);
        final innerUnnamed = GeometryNamingPolicy.applyToShape(innerRaw, DisplayOnly);
        final inner = innerUnnamed.translate(materia.cad.modeling.Vector(0, 0, from - 1).native());
        innerUnnamed.close();
        inner.key = null;
        final cut = outer.cut(inner);
        outer.close();
        inner.close();
        cut.key = null;
        return Part(cut);
      }
      final evaluated =
        materia.machine.component.PartRecordings.evaluate(b -> b.cutAll(edgeCapsule(b, outerRadius, slot, from, to),
        [edgeCapsule(b, Math.max(innerRadius, slot.width / 2 + 0.01), slot, from - 1, to + 1)]));
      final stripped = GeometryNamingPolicy.applyToPart(evaluated, DisplayOnly);
      stripped.shape.key = null;
      return stripped;
    });
  }

  /** Fraction of the required annular wall present in the actual solid.
   * A section just inside the face avoids counting a neighbouring part as support.
   * The input body is borrowed; every temporary native shape is released. */
  public static function edgeSupportFraction(body:Part, frame:AssemblyFrame, innerRadius:Float,
      outerRadius:Float, from:Float, to:Float, ?slot:materia.machine.component.BoltedFace.BoltSlot):Float {
    final ring = edgeRing(innerRadius, outerRadius, from, to, slot);
    defer ring.close();
    final probe = PosedParts.moved(ring, frame);
    defer probe.close();
    final expected = ring.volume();
    final overlap = body.intersectionVolume(probe);
    return Math.max(0.0, Math.min(1.0, overlap / expected));
  }

  static function edgeCapsule(b:materia.cad.parametric.recording.DocumentBuilder, radius:Float,
      slot:materia.machine.component.BoltedFace.BoltSlot, from:Float, to:Float):materia.cad.parametric.Feature {
    final h = slot.halfTravel;
    final alongX = slot.axis == "x";
    final halfX = alongX ? h : radius;
    final halfY = alongX ? radius : h;
    return b.unionAll([
      b.boxBetween(-halfX, halfX, -halfY, halfY, from, to),
      b.cylinderZ(radius, from, to, alongX ? -h : 0, alongX ? 0 : -h),
      b.cylinderZ(radius, from, to, alongX ? h : 0, alongX ? 0 : h)
    ]);
  }

  static function edgeRound(value:Float):Float return value.roundTo(3);

  /** The share of a hole's diameter the clearance volumes take, so a modelled hole's polygons and rounding do not catch. */
  public static inline final HOLE_SHARE:Float = 0.9;

  /**
   * Purely derives the fasteners and per-instance hole machining overlay for `assembly` without mutating any
   * `MachineComponent` in place. Callers realize machined solids via `component.geometryWithOverlay(result.overlay.cutsFor(id))`.
   */
  public static function deriveOverlay(assembly:MachineAssembly, ?options:FastenerOptions):FastenerOverlayResult {
    final derivation = JointFastenerMatching.derive(assembly, options);
    return {
      overlay: MachiningOverlay.fromMap(derivation.machining),
      fasteners: derivation,
      diagnostics: derivation.diagnostics
    };
  }

  public static function derive(assembly:MachineAssembly, ?options:FastenerOptions):FastenerDerivation
    return deriveOverlay(assembly, options).fasteners;

  /** The slip check of the declared loads (`JointSlip`): each meets the joints of its member pair; a load that meets none is an error. */
  public static function slip(result:FastenerDerivation, loads:Array<JointLoad>,
      ?members:Map<String, MachineComponent>):Void
    JointFastenerMatching.slip(result, loads, members);

  /**
   * The stable name of hole `hole` (from 1) of joint `joint`, cut as `role` (tap, clearance, counterbore, dowel): `host.top..cover.bottom.h2.tap`.
   * The joint id's member and face separators become dots and everything else outside a name's alphabet an underscore, so the
   * cylinder's faces are named strongly under it (`HoleSpec.name`).
   */
  public static function cutName(joint:String, hole:Int, role:String):String {
    final id = joint.replace(" -> ", "..").replace(" ~ ", "..").replace("#", ".");
    final out = StringBuilder();
    for (c in id.codePoints()) {
      final ok = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 46 || c == 95 || c == 43
        || c == 45;
      out.appendChar(ok ? c : "_".code);
    }
    return out.toString() + ".h" + hole + "." + role;
  }

  /** The rigid body each member belongs to, joined by its fixed tree mates. */
  public static function rigidGroups(assembly:MachineAssembly):Map<String, Int> {
    final flat = assembly.derived();
    final parent = Map<String, String>();
    function find(id:String):String {
      final p = parent.get(id);
      if (p == null || p == id) return id;
      final root = find(p);
      parent.set(id, root);
      return root;
    }
    for (member in flat.members) parent.set(member.id, member.id);
    for (joint in flat.definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && joint.type == AssemblyJointType.Fixed) {
        parent.set(find(joint.child), find(joint.parent));
      }
    }
    final roots = Map<String, Int>();
    final out = Map<String, Int>();
    for (member in flat.members) {
      final root = find(member.id);
      var group = roots.get(root);
      if (group == null) {
        group = [for (_ in roots) 0].length;
        roots.set(root, group);
      }
      out.set(member.id, group);
    }
    return out;
  }
}
