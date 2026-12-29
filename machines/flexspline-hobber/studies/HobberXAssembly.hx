import hobber.HobberCarriageRib;
import hobber.HobberSkeleton;
import hobber.HobberXCarriage;
import std.collections.ReadonlyArray;

/** Assembly instructions are keyed to the actual derived joints, never a second bolt list.
 * Tool IDs are shared with the LM6 tooling BOM. Support seat layers are held by the same through-stack fasteners. */
typedef XAssemblyStep = {
  id:String, parts:Array<String>, tools:Array<String>, measurement:String,
  joints:Array<{member:String, face:String, method:String}>
}
class HobberXAssembly {
  public static final METHODS:ReadonlyArray<String> = [
    "reference edge",
    "indicate then match-pin",
    "shim or adjust",
    "drawing dowels",
    "fixture-replicated"
  ];
  public static function steps():Array<XAssemblyStep> return [
    {
      id: "A1 bed",
      parts: ["bed/casting"],
      tools: ["precision-level"],
      measurement: "Level datum P in both directions; lock three feet without rocking.",
      joints: []
    },
    {
      id: "A2 ground bars",
      parts: ["XdriveFixedBar", "XdriveFloatingBar"],
      tools: ["dial-indicator", "magnetic-base", "torque-driver"],
      measurement: "Buy matched thickness from one ground parent bar; inspect pair within0.01 mm. Tighten the flush recessed bar screws before fitting supports. Their covered heads are deliberate: remove the support only for rare bar replacement/regrinding; ordinary motor service leaves the bars installed.",
      joints: [for (id in ["XdriveFixedBar", "XdriveFloatingBar"]) {
        member: id,
        face: "insert",
        method: "shim or adjust"
      }]
    },
    {
      id: "A2 rails",
      parts: ["railXLeft", "railXRight"],
      tools: ["straightedge-granite", "dial-indicator", "magnetic-base"],
      measurement: "Reference rail against its edge; indicate second rail parallel over full travel.",
      joints: [for (id in ["railXLeft", "railXRight"]) {member: id, face: "*", method: "reference edge"}]
    },
    {
      id: "A2 blocks",
      parts: ["blockXLeft", "blockXLeftFront", "blockXRight", "blockXRightFront"],
      tools: ["block-transfer-sleeves", "dial-indicator", "magnetic-base"],
      measurement: "Slide the matched blocks from their sleeves onto clean rails; protect their wipers. Check free running before lowering the carriage.",
      joints: []
    },
    {
      id: "A3 supports",
      parts: ["Xfixed", "Xfloating"],
      tools: ["dial-indicator", "magnetic-base", "torque-driver"],
      measurement: "Indicate supports coaxial with the actual screw and parallel to the rails; check the nut at both travel ends, torque, then match-ream/pin the supports to their own ground bars. No alignment arbor or epoxy seat.",
      joints: [for (id in ["Xfixed", "Xfloating"]) {member: id, face: "*", method: "indicate then match-pin"}]
    },
    {
      id: "A4 screw and nut",
      parts: ["Xscrew", "XnutBlock", "Xnut"],
      tools: ["af4-long-key", "dial-indicator", "magnetic-base"],
      measurement: "Support screw during insertion; retain nut on transfer sleeve; check free rotation.",
      joints: [{member: "Xnut", face: "*", method: "indicate then match-pin"}]
    },
    {
      id: "A4 carriage",
      parts: ["Xbridge"].concat([for (role in HobberCarriageRib.ROLES) "Xrib-" + role]),
      tools: ["torque-driver", "dial-indicator", "magnetic-base"],
      measurement: "Inspect/select the ground plate or finish-grind its four block lands together to0.01 mm before assembly; no small epoxy pads. Mask those datums and blast-clean both steel rib lands. Qualify mu>=0.40 with a slip coupon; keep oil, paint and adhesive off the lands. Bolt ribs before lowering carriage. Indicate nut block to screw at BOTH travel ends, tighten, then match-drill/ream; never pre-drill its dowels from drawing coordinates.",
      joints: [for (face in ["blockL1", "blockL2", "blockR1", "blockR2"]) {
        member: "Xbridge",
        face: face,
        method: "shim or adjust"
      }]
        .concat([{member: "Xbridge", face: "nut-block", method: "indicate then match-pin"}])
        .concat([for (role in HobberCarriageRib.ROLES) {
          member: "Xrib-" + role,
          face: "*",
          method: "drawing dowels"
        }])
    },
    {
      id: "A6 sole",
      parts: [for (pad in HobberSkeleton.reference().columnSolePads()) "column/" + pad.id],
      tools: ["c-test-mandrel", "dial-indicator", "magnetic-base", "square-granite"],
      measurement: "Indicate Z parallel to C mandrel in two planes; A6 sole matching/indication and match-pin release remains open. No pin or bond credit in slip/stiffness.",
      joints: [for (pad in HobberSkeleton.reference().columnSolePads()) {
        member: "Xbridge",
        face: "column-sole-" + pad.id,
        method: "shim or adjust"
      }]
    },
    {
      id: "A11 scale",
      parts: ["XscaleSeat", "Xscale", "XscaleHead"],
      tools: ["dial-indicator", "magnetic-base", "feeler-gauges", "af3-low-profile-key"],
      measurement: "Adjust at head to scale supplier parallelism and 1 +/-0.3 mm gap; check full reading travel before guards. Service uses an ASSUMED AF3 key envelope: 6 mm projection plus 3.5 mm diameter bend/handle, 90 mm reach along X; a straight 20 mm driver hits the bed. Confirm the tool before release.",
      joints: [for (id in ["XscaleSeat", "Xscale", "XscaleHead"]) {
        member: id,
        face: "*",
        method: "shim or adjust"
      }]
    },
    {
      id: "guards and tray",
      parts: [
        "XcoverFrontLeft",
        "XcoverFrontRight",
        "XcoverRearLeft",
        "XcoverRearRight",
        "XfrontCover",
        "XrearCover",
        "Xskirt"
      ],
      tools: ["torque-driver", "af5.5-long-spanner", "af2.5-key"],
      measurement: "Fit guard nuts on bench; hold rear nuts through the open rear channel with the long flat spanner for lid service. Fit tray last; check each blank and motor-bay lid removal path.",
      joints: []
    }
  ];
  public static function main():Void {
    final machine = FlexsplineHobber();
    check(machine);
    final carriage = ["Xbridge"].concat([for (role in HobberCarriageRib.ROLES) "Xrib-" + role]);
    println("XC measured deck+ribs mass kg: " + HobberJointLoads.massOf(machine, carriage)
      + "; sole pads kg: " + HobberJointLoads.massOf(machine,
      [for (pad in HobberSkeleton.reference().columnSolePads()) "column/" + pad.id]));
  }
  /** Installed scale-head screws must be reachable with guards removed,
   * including the stationary bed (which moves relative to the head). */
  static function headAccess(machine:FlexsplineHobber, cache:materia.machine.assembly.PosedParts):Int {
    final derived = machine.derivedFasteners();
    if (derived == null) throw "Missing X head joints";
    final poses = machine.solvedPoses();
    final members = machine.components();
    var count = 0;
    final guards = hobber.HobberChipCover.fixedMembers(HobberSkeleton.reference()).concat(["Xskirt"]);
    for (joint in derived.joints) {
      if (joint.clampedMember == "XscaleHead") {
        final host = members.filter(p -> p.id == joint.receivingMember)[0];
        final face = host.component.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0];
        final hostPose = poses.get(host.id);
        if (hostPose == null) throw "Missing pose for " + host.id;
        final frame = materia.assembly.AssemblyFrames.compose(hostPose, face.frame);
        for (volume in joint.volumes) {
          if (volume.access) {
            for (hole in joint.hostHoles) {
              // ASSUMED low-profile AF3 key: circumscribed D3.5, 6 mm exposed
              // stub and a 90 mm handle along the scale, clear of the inner rib.
              final stub = materia.machine.component.PartRecordings
                .evaluate(b -> b.placeFrame(b.cylinderZ(1.75, volume.to - 6, volume.to, hole.x, hole.y), frame));
              final elbow = materia.assembly.AssemblyFrames.transformPoint(frame, hole.x, hole.y, volume.to - 6);
              final handle = materia.machine.component.PartRecordings
                .evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(elbow.x, elbow.y, elbow.z),
                materia.cad.modeling.Vector.Y(), 1.75, 0, 90));
              for (tool in [stub, handle]) {
                final box = materia.machine.assembly.PosedParts.boxOf(tool);
                for (other in members) {
                  if (!guards.contains(other.id)) {
                    final pose = poses.get(other.id);
                    if (pose == null) throw "Missing pose for " + other.id;
                    if (materia.machine.assembly.PosedParts.apart(box, cache.box(other.component, pose), 0)) continue;
                    final part = cache.posed(other.component, pose);
                    final overlap = part.intersectionVolume(tool);
                    part.close();
                    if (overlap > 0.001) {
                      stub.close();
                      handle.close();
                      throw 'X scale head driver meets ${other.id}: $overlap mm3';
                    }
                  }
                }
              }
              stub.close();
              handle.close();
              count++;
            }
          }
        }
      }
    }
    if (count != 2) throw "Expected two X scale head driver corridors";
    println('X scale head: $count low-profile AF3 key corridors clear with guards removed, including bed; ASSUMED D3.5 / 6 mm stub / 90 mm reach.');
    return count;
  }
  /** Ordinary nuts remain reachable from the open channel end: no invisible
   * captive nut or unmodelled retention hardware is credited. */
  static function bayNutAccess(machine:FlexsplineHobber, cache:materia.machine.assembly.PosedParts):Int {
    final derived = machine.derivedFasteners();
    if (derived == null) throw "Missing bay lid joints";
    final poses = machine.solvedPoses();
    final members = machine.components();
    var count = 0;
    final back = materia.assembly.AssemblyFrames.inverse(HobberSkeleton.reference().workFrame());
    for (joint in derived.joints) {
      if (joint.clampedMember == "XrearCover") {
        final host = members.filter(p -> p.id == joint.receivingMember)[0];
        final face = host.component.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0];
        final hostPose = poses.get(host.id);
        if (hostPose == null) throw "Missing pose for " + host.id;
        final frame = materia.assembly.AssemblyFrames.compose(hostPose, face.frame);
        for (volume in joint.volumes) {
          if (volume.name == "nut") {
            for (targetIndex => hole in joint.hostHoles) {
              final centre = materia.assembly.AssemblyFrames.transformPoint(frame, hole.x, hole.y,
                (volume.from + volume.to) / 2);
              final point = materia.assembly.AssemblyFrames.transformPoint(back, centre.x, centre.y, centre.z);
              final x0 = point.x - 5;
              final x1 = hobber.HobberChipCover.REAR_END + 5;
              // ASSUMED AF5.5 offset spanner: D10 jaw, 5-wide handle offset 7, 2 thick, >=140 reach.
              final outward = point.y < 0 ? -1 : 1;
              final handleY = point.y + outward * 7;
              function envelope(minX:Float, maxX:Float, y0:Float, y1:Float):materia.cad.modeling.Part {
                return materia.machine.component.PartRecordings
                  .evaluate(b -> b.placeFrame(b.boxBetween(minX, maxX, y0, y1, point.z - 1, point.z + 1),
                  HobberSkeleton.reference().workFrame()));
              }
              final tools = [
                envelope(x0, point.x + 5, point.y - 5, point.y + 5),
                envelope(point.x + 5, point.x + 15, Math.min(point.y, handleY) - 2.5,
                  Math.max(point.y, handleY) + 2.5),
                envelope(point.x + 10, x1, handleY - 2.5, handleY + 2.5)
              ];
              for (tool in tools) {
                final box = materia.machine.assembly.PosedParts.boxOf(tool);
                for (other in members) {
                  final pose = poses.get(other.id);
                  if (pose == null) throw "Missing pose for " + other.id;
                  if (materia.machine.assembly.PosedParts.apart(box, cache.box(other.component, pose), 0)) continue;
                  final part = cache.posed(other.component, pose);
                  final overlap = part.intersectionVolume(tool);
                  part.close();
                  if (overlap > 0.001) {
                    for (t in tools) t.close();
                    throw 'Bay lid spanner meets ${other.id}: $overlap mm3';
                  }
                }
                // Other hardware also occupies the corridor, including the second nut
                // in this very joint. Only the engaged target nut/bolt is exempt.
                for (other in derived.joints) {
                  final receiving = members.filter(p -> p.id == other.receivingMember)[0];
                  final otherFace = receiving.component.fasteningFaces().filter(f -> f.id
                    == other.receivingFace)[0];
                  final otherFramePose = poses.get(receiving.id);
                  if (otherFramePose == null) throw "Missing pose for " + receiving.id;
                  final otherFrame = materia.assembly.AssemblyFrames.compose(otherFramePose,
                    otherFace.frame);
                  for (physical in other.volumes) {
                    if ((switch physical.name {
                      case "head" | "head washer" | "nut" | "nut washer": true;
                      default: false;
                    })) {
                      final r = physical.diameter / 2;
                      final lo = Math.min(physical.from, physical.to);
                      final hi = Math.max(physical.from, physical.to);
                      for (index => at in other.hostHoles) {
                        if (other.id == joint.id && index == targetIndex) continue;
                        final hwBox =
                          materia.machine.assembly.PosedParts
                          .carried(materia.machine.assembly.PosedParts.PartBox(at.x - r,
                          at.y - r, lo, at.x + r, at.y + r, hi),
                          otherFrame);
                        if (materia.machine.assembly.PosedParts.apart(box, hwBox, 0)) continue;
                        final hardware = materia.machine.component.PartRecordings
                          .evaluate(b -> b.placeFrame(b.cylinderZ(r, physical.from, physical.to, at.x, at.y),
                          otherFrame));
                        final overlap = tool.intersectionVolume(hardware);
                        hardware.close();
                        if (overlap > 0.001) {
                          for (t in tools) t.close();
                          throw 'Bay spanner meets hardware ${other.id}: $overlap mm3';
                        }
                      }
                    }
                  }
                }
              }
              for (tool in tools) tool.close();
              count++;
            }
          }
        }
      }
    }
    if (count != 4) throw "Expected four bay nut spanner corridors";
    println('Motor bay: $count rear-entry AF5.5 spanner corridors clear; ASSUMED D10 jaw / 5 x 2 mm handle / 7 mm offset / >=140 mm reach.');
    return count;
  }
  /** Long AF2.5 leg through the actual roof ports with only their plugs off.
   * Front/rear tool access uses the same opposite-end X parking as the manual. */
  static function guardFootAccess(machine:FlexsplineHobber, cache:materia.machine.assembly.PosedParts):Int {
    final derived = machine.derivedFasteners();
    if (derived == null) throw "Missing guard joints";
    final members = machine.components();
    var count = 0;
    final plugs = [for (p in hobber.HobberChipCover.plugs(HobberSkeleton.reference())) p.id];
    final travel = machine.travel.filter(t -> t.id == "X")[0];
    for (front in [true, false]) {
      final state = materia.cad.modeling.AssemblyState(machine.definition());
      state.setJoint("X", front ? travel.upper : travel.lower);
      state.setJoint("Z", HobberSkeleton.reference().zTravelMax);
      state.forwardKinematics();
      final poses = machine.solvedPoses(state);
      for (joint in derived.joints) {
        if (joint.clampedFace == "pad"
          && joint.clampedMember.startsWith(front ? "XcoverFront" : "XcoverRear")) {
          final host = members.filter(m -> m.id == joint.receivingMember)[0];
          final hp = poses.get(host.id);
          if (hp == null) throw "Missing guard receiver pose";
          final face = host.component.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0];
          final frame = materia.assembly.AssemblyFrames.compose(hp, face.frame);
          for (index => point in joint.hostHoles) {
            for (head in joint.volumes) {
              if (head.name == "head") {
                final tool = materia.machine.component.PartRecordings
                  .evaluate(b -> b.placeFrame(b.cylinderZ(1.75, head.from - 100, head.from, point.x, point.y), frame));
                final toolBox = materia.machine.assembly.PosedParts.boxOf(tool);
                for (other in members) {
                  if (other.component.hasGeometry() && !plugs.contains(other.id)) {
                    final pose = poses.get(other.id);
                    if (pose == null) throw "Missing guard tool obstacle";
                    if (materia.machine.assembly.PosedParts.apart(toolBox, cache.box(other.component, pose))) continue;
                    final body = cache.posed(other.component, pose);
                    final volume = tool.intersectionVolume(body);
                    body.close();
                    if (volume > 0.001) {
                      tool.close();
                      throw 'Guard AF2.5 corridor ${joint.id} / ${other.id}: $volume mm3';
                    }
                  }
                }
                // The engaged target head is the sole hardware exemption.
                for (other in derived.joints) {
                  final receiver = members.filter(m -> m.id == other.receivingMember)[0];
                  final rp = poses.get(receiver.id);
                  if (rp == null) throw "Missing hardware pose";
                  final rf = receiver.component.fasteningFaces().filter(f -> f.id == other.receivingFace)[0];
                  final world = materia.assembly.AssemblyFrames.compose(rp, rf.frame);
                  for (v in other.volumes) {
                    if ((switch v.name {
                      case "head" | "head washer" | "nut" | "nut washer": true;
                      default: false;
                    })) {
                      final r = v.diameter / 2;
                      final lo = Math.min(v.from, v.to);
                      final hi = Math.max(v.from, v.to);
                      for (k => p in other.hostHoles) {
                        if (other.id != joint.id || k != index) {
                          final hwBox =
                            materia.machine.assembly.PosedParts
                            .carried(materia.machine.assembly.PosedParts.PartBox(p.x - r,
                            p.y - r, lo, p.x + r, p.y + r, hi),
                            world);
                          if (materia.machine.assembly.PosedParts.apart(toolBox, hwBox)) continue;
                          final body = materia.machine.component.PartRecordings
                            .evaluate(b -> b.placeFrame(b.cylinderZ(r, v.from, v.to, p.x, p.y), world));
                          final volume = tool.intersectionVolume(body);
                          body.close();
                          if (volume > 0.001) {
                            tool.close();
                            throw "Guard key meets hardware: " + other.id;
                          }
                        }
                      }
                    }
                  }
                }
                tool.close();
                count++;
              }
            }
          }
        }
      }
    }
    if (count != 4) throw "Expected four guard-foot tool corridors";
    println('X guard feet: $count AF2.5 D3.5 x100 mm corridors clear, plugs removed, front at X retract/rear at X minimum; tool envelope ASSUMED.');
    return count;
  }

  /** Friction-only VQ/I screen. Charge the full X mass to the beam shear,
   * with 2x uneven sharing ASSUMED; no bond or assembly-dowel capacity. */
  static function ribSlip(machine:FlexsplineHobber):Int {
    final bottom = HobberXCarriage.xCarriageBottom(HobberSkeleton.reference());
    final thickness = HobberSkeleton.reference().xCarriageThickness;
    final sections = [{
      width: 2 * HobberXCarriage.xCarriageHalfWidth(machine.skeleton),
      height: thickness,
      z: bottom + thickness / 2
    }];
    final ribs = [for (p in machine.components()) if (p.id.startsWith("Xrib-")) p];
    for (entry in ribs) {
      final rib = entry.component as? HobberCarriageRib
        ?? throw Exception('Expected HobberCarriageRib for ${entry.id}');
      final band = rib.band();
      sections.push({width: band.high - band.low, height: bottom - band.bottom, z: (bottom + band.bottom) / 2});
    }
    var area = 0.0;
    var first = 0.0;
    for (section in sections) {
      area += section.width * section.height;
      first += section.width * section.height * section.z;
    }
    final neutral = first / area;
    var inertia = 0.0;
    for (section in sections) {
      inertia += section.width * Math.pow(section.height, 3) / 12
        + section.width * section.height * Math.pow(section.z - neutral, 2);
    }
    final crash = HobberCrashProtection.axis(machine, "X");
    final shear = crash.movingKg * (9.80665 + 0.5) + HobberJointLoads.CUTTING_FORCE;
    final derived = machine.derivedFasteners();
    if (derived == null) throw "Rib slip needs derived screws";
    final cache = materia.machine.assembly.PosedParts();
    var count = 0;
    for (i => entry in ribs) {
      final section = sections[i + 1];
      final box = cache.box(entry.component, materia.assembly.AssemblyFrames.identity());
      final force = 2 * shear * section.width * section.height * Math.abs(section.z - neutral) / inertia
        * (box.maxX - box.minX);
      final screws = [for (joint in derived.joints) if (joint.clampedMember == entry.id
        && joint.receivingMember == "Xbridge") {
          id: joint.id,
          size: joint.size,
          propertyClass: joint.propertyClass,
          points: [for (p in joint.worldHoles) materia.machine.assembly.JointSlip.SlipPoint(p.x, p.y, p.z)]
        }];
      final checks = materia.machine.assembly.JointSlip.check({
        label: "Rib friction-only " + entry.id,
        between: [entry.id, "Xbridge"],
        shear: {peak: force, momentary: force + crash.limit.thrust + HobberJointLoads.CUTTING_FORCE},
        friction: HobberCarriageRib.ASSUMED_FAYING_FRICTION
      }, screws, []);
      if (checks.length != 1) throw "Missing rib friction check: " + entry.id;
      for (result in checks) {
        println(materia.machine.assembly.JointSlip.describe(result));
        final momentary = result.momentaryFactor;
        if (!result.passes || result.peakFactor < 3 || momentary == null || momentary < 3) {
          cache.close();
          throw "Rib lacks factor 3: " + entry.id;
        }
        count++;
      }
    }
    cache.close();
    if (count != 4) throw "Expected four rib slip checks";
    return count;
  }
  public static function check(machine:FlexsplineHobber):Int {
    final parts = [for (p in machine.components()) p.id];
    final declarations = steps();
    var count = 0;
    for (step in declarations) {
      if (step.tools.length == 0 || step.measurement.trim() == "")
        throw "Assembly step needs tools and measurement: " + step.id;
      for (part in step.parts) {
        if (!parts.contains(part)) throw 'Assembly step ${step.id} names missing $part';
      }
      for (rule in step.joints) {
        if (!METHODS.contains(rule.method))
          throw 'Unknown alignment method ${rule.method}';
      }
    }
    final derived = machine.derivedFasteners();
    if (derived == null) throw "X sequence needs derived joints";
    final precision = [
      "railXLeft",
      "railXRight",
      "XdriveFixedBar",
      "XdriveFloatingBar",
      "Xfixed",
      "Xfloating",
      "Xnut",
      "Xbridge",
      "XscaleSeat",
      "Xscale",
      "XscaleHead"
    ]
      .concat([for (role in HobberCarriageRib.ROLES) "Xrib-" + role]);
    for (joint in derived.joints) {
      if (precision.contains(joint.clampedMember)) {
        var matches = 0;
        for (step in declarations) {
          for (rule in step.joints) {
            if (rule.member == joint.clampedMember
              && (rule.face == "*" || rule.face == joint.clampedFace)) {
              matches++;
            }
          }
        }
        if (matches != 1) throw 'Precision joint ${joint.id} needs exactly one alignment declaration, got $matches';
        count++;
      }
    }
    println('X assembly: $count precision joints have alignment methods; ${declarations.length} steps name tools and measurement. Short matched ground bars; A6 release remains open.');
    final cache = materia.machine.assembly.PosedParts();
    defer cache.close();
    return count + headAccess(machine, cache) + bayNutAccess(machine, cache) + guardFootAccess(machine, cache)
      + ribSlip(machine);
  }
}
