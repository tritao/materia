import hobber.HobberCastingPockets;
import hobber.HobberComponents;
import hobber.HobberDrives;
import hobber.HobberFeResults;
import hobber.HobberMotorCradle;
import hobber.HobberScales;
import hobber.HobberSkeleton;
import hobber.HobberSpindleRelief;
import hobber.HobberSpindleSeat;
import hobber.MineralCastBed;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.design.DesignRequirement;
import materia.machine.hobbing.HobSpindle;
import materia.machine.hobbing.SpindleHousing;

/** Frame, drive and integrity checks on the assembled hobber (FRAME_PLAN.md H1-H6). */
class HobberFrameChecks {
  static function requirePose(poses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>,
      id:String):materia.assembly.AssemblyRecord.AssemblyFrame {
    final pose = poses.get(id);
    if (pose == null) throw 'missing pose for $id';
    return pose;
  }
  /** `AssemblyIntegrity` in strict mode on the whole machine; `sweep` false checks the rest state only. */
  static function integrityOptions(machine:FlexsplineHobber, sweep:Bool, gap:Float = 2.0):IntegrityOptions {
    // The column is lowered onto the carriage after the carriage's block and nut-block screws are fitted: those screws are reached before it is in place
    // (the assembly order, per fastener: the column still blocks every other screw's driver and counts for holes and heads).
    final baseFitted:Array<materia.machine.assembly.AssemblyIntegrity.FastenerFitOrder> = [
      // Fit the belt after fastening the servo flange; the stationary loop covers its wrench access.
      {member: "spindle/belt", fastened: ["spindle/motor"]},
      {member: "column/", fastened: ["Xbridge"], faces: ["blockL1", "blockL2", "blockR1", "blockR2", "nut-block"]},
      {member: "XscaleHead", fastened: ["Xrib-scale"], faces: ["plate"]},
      // Tighten the sole after lowering the column, before fitting its removable skirt.
      {
        member: "Xskirt",
        fastened: ["Xbridge"],
        faces: [for (pad in HobberSkeleton.reference().columnSolePads()) "column-sole-" + pad.id]
      },
      // Indicate the housing on its carrier before mounting the carriage.
      {member: "Ymodule/carriage", fastened: ["outboard"]},
      // The servo goes on the cradle after the cradle is bolted to the seat (the floor bolts' heads are under the servo).
      {member: "spindle/motor", fastened: ["spindleSeat"]},
      // The Z scale head's screws are driven from the arm's inner face, where the eRob housing will stand: the head is screwed on before the actuator is fitted.
      {member: "swivel/housing", fastened: ["ZscaleArm"]}
    ];
    // Assemble the fixed shield/lid joints on the bench, lower that assembly
    // onto the bed and fit its foot screws through capped tool ports, then fit
    // the carriage. The casting otherwise obstructs the lid-nut driver's axis.
    final order = baseFitted.concat([
      // XA: supports are tightened before the carriage and guard sheets go on.
      {member: "Xbridge", fastened: ["Xfixed", "Xfloating"]},
      {member: "XrearCover", fastened: ["Xfixed", "Xfloating"]},
      {member: "bed/casting", fastened: ["XfrontCover", "XrearCover"]},
      {member: "Xbridge", fastened: ["XcoverFrontLeft", "XcoverFrontRight", "XcoverRearLeft", "XcoverRearRight"]}
    ]).concat([
      // The scale heads' M4 enter from the seat side (their slots run through the head), so each head is fitted last on its carrier, with the carrier's neighbours already
      // bolted on: the Y head after the outboard support's screws (its access runs where the head stands), the Z head before the guide blocks that stand beside its arm (a driver
      // from the wall side passes the blocks' row), and, once the carrier is a separate part on the bench, the X head with the carriage off the rails.
      {member: "Ymodule/scaleHead", fastened: HobberBSpindle.outboardMembers()},
      {member: "blockZLeft", fastened: ["ZscaleArm"]},
      {member: "blockZLeftUpper", fastened: ["ZscaleArm"]}
    ]);
    // Bar clamps are torqued before the drive subassembly covers their heads.
    for (axis in ["X", "Z"]) {
      for (support in ["fixed", "floating"]) {
        for (later in [
          axis + "fixed",
          axis + "floating",
          axis + "motor",
          axis + "motor-shaft",
          axis + "screw",
          axis + "coupling",
          axis + "floatingRing"
        ]) {
          order.push({member: later, fastened: [HobberDrives.barMember(axis, support)], faces: ["insert"]});
        }
      }
    }

    for (rule in machine.yModule.fittingOrder()) {
      final faces = rule.faces;
      final mapped:materia.machine.assembly.AssemblyIntegrity.FastenerFitOrder = faces != null ? {
        member: "Ymodule/" + rule.member,
        fastened: [for (id in rule.fastened) "Ymodule/" + id],
        faces: faces.copy()
      } : {
        member: "Ymodule/" + rule.member,
        fastened: [for (id in rule.fastened) "Ymodule/" + id]
      };
      order.push(mapped);
    }
    for (member in ["scaleHousing", "wallLeft", "wallRight"]) {
      order.push({
        member: "Ymodule/" + member,
        fastened: ["Ymodule/base"],
        faces: ["actuator-output"]
      });
    }
    for (member in ["spindleSeat", "outboardCarrier"]) {
      order.push({
        member: member,
        fastened: ["Ymodule/carriage"],
        faces: ["block-1-1", "block-11", "block1-1", "block11", "nut-carrier"]
      });
    }
    // Bench-fit the scale bracket before the spindle seat and cartridge.
    for (member in ["spindleSeat", "spindle/housing"]) {
      order.push({
        member: member,
        fastened: ["Ymodule/carriage"],
        faces: ["scale-head-carrier"]
      });
    }
    order.push({member: "Ymodule/scaleHead", fastened: ["Ymodule/carriage"], faces: ["seat", "outboard-carrier"]});
    for (cover in machine.zBellows) {
      if (cover.id.contains("Upper")) {
        for (member in [
          cover.fixedMember,
          cover.id + "FixedMount"
        ]) {
          order.push({member: member, fastened: ["railZLeft", "railZRight"]});
        }
      }
    }
    for (member in machine.zBellowsMounts) {
      if (member.contains("Moving")) {
        order.push({
          member: "column/",
          fastened: [member],
          faces: ["saddle"]
        });
      }
    }
    final options:IntegrityOptions = sweep ? {
      strict: true,
      processContacts: machine.processContacts(),
      runningGap: gap,
      fittedBefore: order
    } : {
      strict: true,
      processContacts: machine.processContacts(),
      runningGap: gap,
      fittedBefore: order,
      sweepStates: []
    };
    return options;
  }

  public static function integrity(machine:FlexsplineHobber, sweep:Bool, gap:Float = 2.0):Array<String> {
    final report = AssemblyIntegrity.check(machine, integrityOptions(machine, sweep, gap));
    for (item in report.diagnostics.items) {
      if (item.code == "fasteners.edge-support")
        println(item.code + " " + item.message);
    }
    return [for (item in report.errors()) item.code + " " + item.message].concat([for (item in report.diagnostics.items)
      if (item.code == "fasteners.edge-support" && (item.message.contains("Ymodule/")
      || item.message.contains("ZdriveFloatingBar"))) item.code + " " + item.message]);
  }

  /** Every declared service path is checked against the parts left installed.
   * Reuse main's completed strict check only for that same unchanged instance. */
  public static function service(machine:FlexsplineHobber, ?checkedIntegrity:Array<String>):Array<String> {
    final lines = [];
    final declared = [for (r in machine.serviceRemovals()) switch r {
      case ServiceRemoval(id, _, _, _, _): id;
      default: "";
    }];
    final errors = checkedIntegrity
      ?? [for (e in AssemblyIntegrity.service(machine).errors()) e.code + " " + e.message];
    for (id in declared) {
      final mine = [for (e in errors) if (e.startsWith("integrity.service." + id + " ")) e];
      lines.push(mine.length == 0 ? 'service $id: clear' : 'service $id: BLOCKED ${mine.join("; ")}');
    }
    if (errors.length > 0) throw "Declared service removals are blocked: " + errors.join("; ");
    return lines;
  }

  /** The open v2 body has two full-length walls and no moving seals. */
  public static function yModuleSeats(machine:FlexsplineHobber):Int {
    final s = machine.yModule.spec;
    var count = 0;
    for (id in ["wallLeft", "wallRight"]) {
      final part = machine.yModule.component(id).geometry();
      final b = PosedParts.boxOf(part);
      part.close();
      if (Math.abs(b.minX - s.baseMin) > 1e-6
        || Math.abs(b.maxX - s.baseMax) > 1e-6) {
        throw "Y wall does not span the body";
      }
      count++;
    }
    return count;
  }
  /** Rigid stock/metal envelopes use the old plate's work-Y width. Cable and
   * purge-hose routing are reported separately, not mistaken for plate width. */
  public static function v2GeometryGates(machine:FlexsplineHobber):Array<String> {
    final poses = machine.solvedPoses();
    final back = F.inverse(HobberSkeleton.reference().workFrame());
    var widest = "";
    var rigidMax = 0.0;
    var routing = "";
    var routingMax = 0.0;
    PosedParts.scope(cache -> {
      for (member in machine.components()) {
        if (member.id.startsWith("Ymodule/")
          || member.id == "outboardCarrier") {
          final at = poses.get(member.id);
          if (at == null) throw "Missing v2 member pose";
          final frame = F.compose(back, at), bounds = cache.box(member.component, frame);
          var full = bounds.maxY - bounds.minY, width = full;
          if (full > routingMax) {
            routingMax = full;
            routing = member.id;
          }
          if ((member.component is materia.machine.motion.SealedScalePart)) {
            final scale = cast(member.component, materia.machine.motion.SealedScalePart);
            final box = scale.bodyBox();
            if (scale.variant == materia.machine.motion.SealedScalePart.HEAD) {
              final boot = scale.bootBox();
              for (i in [0, 2, 4]) box[i] = Math.min(box[i], boot[i]);
              for (i in [1, 3, 5]) box[i] = Math.max(box[i], boot[i]);
            } else if (scale.airPort != "none") {
              if (scale.airPort == "start") box[4] -= materia.machine.motion.SealedScaleData.AIR_FITTING_LENGTH;
              else box[5] += materia.machine.motion.SealedScaleData.AIR_FITTING_LENGTH;
            }
            var lo = 1e9, hi = -1e9;
            for (x in [box[0], box[1]]) {
              for (y in [box[2], box[3]]) {
                for (z in [box[4], box[5]]) {
                  final point = F.transformPoint(frame, x, y, z);
                  lo = Math.min(lo, point.y);
                  hi = Math.max(hi, point.y);
                }
              }
            }
            width = hi - lo;
          }
          if (width > rigidMax) {
            rigidMax = width;
            widest = member.id;
          }
          if (width > 230 + 1e-6) throw 'v2 rigid Y width exceeds LM0 plate230 mm: ${member.id} $width';
        }
      }
    });
    // The housing is fixed to Z, not to A or Y. Its conservative capsule
    // envelope swept continuously through physical Z overtravel proves the
    // running gap for every Z, and is invariant under common X travel.
    var escaped = 0.0;
    PosedParts.scope(posed -> {
      final placed = posed.posed(machine.swivel.housing, HobberSkeleton.reference().swivelDatum());
      final env = HobberSkeleton.reference().envelope(0, 0, 0);
      final outside = placed.subtract(env);
      escaped = outside.volume();
      outside.close();
      env.close();
      placed.close();
    });
    if (escaped > 0.001) throw 'Actual eRob housing escapes the Z clearance envelope: $escaped mm3';
    final range = HobberScales.stroke(HobberSkeleton.reference(), "Z");
    final over = HobberSkeleton.reference().overtravel;
    final swept = HobberSkeleton.reference().envelope(range.lower - over, range.upper + over, 0);
    final bars = machine.components().filter(m -> m.id == "ZdriveFloatingBar");
    if (bars.length != 1) throw "Missing Z floating bar";
    final bar = bars[0].component.geometry();
    final gap = bar.shape.distance(swept.shape);
    bar.close();
    swept.close();
    if (gap < 2 - 1e-6) throw 'v2 Z bar/eRob continuous-sweep gap $gap mm is below2';
    return [
      'v2 Y rigid width ${rigidMax.roundTo(3)} mm ($widest), limit230; largest flexible routing envelope ${routingMax.roundTo(3)} mm ($routing).',
      'v2 Z floating bar/eRob gap ${gap.roundTo(6)} mm through continuous Z${range.lower-over}..${range.upper+over}; actual housing contained in the swept envelope.'
    ];
  }

  /** Match LM0's inventory scope: joint descendants, component purchase lines,
   * hardware on clamped descendants, and dowels whose two ends are inside.
   * The full machine total also includes inventory/tooling, unlike a subtree. */
  public static function v2Inventory(machine:FlexsplineHobber):Array<String> {
    final definition = machine.definition();
    final hardware = machine.derivedFasteners();
    if (hardware == null) throw "Missing v2 hardware inventory";
    final lines =
      ['v2 global inventory: ${machine.components().length} members, ${machine.billOfMaterials().lines().length} BOM lines including inventory/tooling, ${hardware.count()} screws, ${hardware.dowelCount()} pins; LM0 global BOM total unrecorded.'];
    for (root in ["Ymodule/base", "Ymodule/blockLeftFront"]) {
      final members:Map<String, Bool>= [];
      members.set(root, true);
      var changed = true;
      while (changed) {
        changed = false;
        for (joint in definition.joints) {
          if (members.exists(joint.parent) && !members.exists(joint.child)) {
            members.set(joint.child, true);
            changed = true;
          }
        }
      }
      final bom = materia.machine.component.Bom();
      var count = 0;
      var mass = 0.0;
      var screws = 0;
      var pins = 0;
      for (member in machine.components()) {
        if (members.exists(member.id)) {
          count++;
          mass += member.component.massProperties().mass;
          bom.addComponent(member.component);
        }
      }
      final componentLines = bom.lines().length;
      for (joint in hardware.joints) {
        if (members.exists(joint.clampedMember)) {
          screws += joint.count;
          bom.add(joint.item, joint.count);
          for (extra in joint.extras) bom.add(extra.item, extra.count);
        }
      }
      for (joint in hardware.dowels) {
        if (members.exists(joint.memberA) && members.exists(joint.memberB)) {
          pins += joint.count;
          bom.add(joint.item, joint.count);
        }
      }
      lines.push('v2 inventory $root: $count members, ${mass.roundTo(6)} kg, $componentLines component BOM lines, ${bom.lines().length} BOM lines with clamped fasteners, $screws screws, $pins pins.');
    }
    return lines;
  }

  /** Thickness of a cover end wall and of a carrier on the moving member, mm (the bench mill's `COVER_PLATE`). */
  static inline final COVER_PLATE = 14.0;
  /** Gap kept between a cover's plates and the supports and nut around them, mm (the running gap of the integrity check). */
  static inline final COVER_GAP = 2.0;

  /** The least free length, mm, at which a box cover of the lamella row folds and reaches `stroke`, with its opening `width` x `height`; also the half width of its fixed flange there. */
  static function leastCoverSpace(stroke:Float, width:Float, height:Float):{space:Float, folds:Int, half:Float} {
    var space = 20.0;
    while (space < 400) {
      try {
        final plan =
          materia.machine.enclosure
          .cover.WayCoverPlan(materia.machine.enclosure.cover.WayCoverCatalog.get("BELLOWS-LAMELLA-8x8"),
          width,
          height, stroke, space, materia.machine.enclosure.cover.WayCoverPlan.boxCover());
        return {space: space, folds: plan.folds, half: plan.fullPlateHalf()};
      } catch (_:Exception) space += 1;
    }
    throw "no cover space found";
  }

  /** Park each opposite end away rather than assuming a straight driver can
   * reach through it. The derived P5 access cylinders include the driver/head
   * diameter, recess and reach. Check every installed part, including hardware. */
  public static function zBellowsTools(machine:FlexsplineHobber):Array<String> {
    final derived = machine.derivedFasteners();
    if (derived == null) throw "Missing Z bellows fasteners";
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    final state = materia.cad.modeling.AssemblyState(model.definition("z-bellows-tools"));
    final members = machine.components();
    var count = 0;
    state.setJoint("X", HobberSkeleton.reference().xRetract);
    final resolvedDerived = derived;
    PosedParts.scope(cache -> {
      for (joint in resolvedDerived.joints) {
        if (joint.clampedMember.startsWith("Zbellows")
          && (joint.clampedMember.endsWith("-fixed")
          || joint.clampedMember.endsWith("-moving"))) {
          final q = joint.clampedMember.contains("Upper")
            ? HobberSkeleton.reference().zTravelMin : HobberSkeleton.reference().zTravelMax;
          state.setJoint("Z", q);
          state.forwardKinematics();
          final poses = machine.solvedPoses(state),
            host = members.filter(m -> m.id == joint.receivingMember)[0],
            pose = poses.get(host.id);
          if (pose == null) throw "Missing bellows receiver pose";
          final face = host.component.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0],
            frame = F.compose(pose, face.frame);
          for (volume in joint.volumes) {
            if (volume.access) {
              for (hole in joint.hostHoles) {
                final tool =
                  materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cylinderZ(volume.diameter / 2,
                  volume.from, volume.to, hole.x, hole.y), frame));
                final bounds = PosedParts.boxOf(tool);
                for (other in members) {
                  final at = poses.get(other.id);
                  if (at == null) throw "Missing tool obstruction pose";
                  if (PosedParts.apart(bounds, cache.box(other.component, at), 0)) continue;
                  final body = cache.posed(other.component, at),
                    overlap = PosedParts.commonVolume(tool, bounds, body, PosedParts.boxOf(body));
                  body.close();
                  if (overlap > 0.001) {
                    tool.close();
                    throw 'Z bellows driver ${joint.clampedMember} meets ${other.id} at Z$q: $overlap mm3';
                  }
                }
                tool.close();
                count++;
              }
            }
          }
        }
      }
    });
    if (count != 32) throw "Expected32 bellows end-flange driver corridors, got " + count;
    return ['Z bellows: $count derived driver corridors clear at Z${HobberSkeleton.reference().zTravelMin}/${HobberSkeleton.reference().zTravelMax}; bench-fit moving brackets before the column.'];
  }

  public static function coverFit(machine:FlexsplineHobber):Array<String> {
    final poses = machine.solvedPoses();
    final lines = [];
    PosedParts.scope(posed -> {
      function box(id:String) {
        final member = [for (c in machine.components()) if (c.id == id) c.component][0];
        final p = posed.posed(member, requirePose(poses, id)), b = PosedParts.boxOf(p);
        p.close();
        return b;
      }
      function row(name:String, free:Float, stroke:Float, channelHalf:Float):Void {
        final need = leastCoverSpace(stroke, 40, 50);
        final verdict = free >= need.space ? 'fits' : 'SHORT by ${(need.space - free).roundTo(1)} mm';
        lines.push('cover $name: stroke ${stroke} mm, free ${free.roundTo(1)} mm, needs ${need.space} mm (${need.folds} folds), flange half width ${need.half.roundTo(1)} of ${channelHalf} mm: $verdict');
      }
      // X: work x is world y. The nut and its block move with the carriage by the joint value from its initial one.
      final x = machine.travel.filter(t -> t.id == "X")[0], z = machine.travel.filter(t -> t.id == "Z")[0];
      final nut = box("Xnut"), floating = box("Xfloating"), fixedSupport = box("Xfixed");
      final xStroke = x.upper - x.lower;
      final nutFront = nut.minY + (x.lower - x.initial), nutBack = nut.maxY + (x.upper - x.initial);
      row("X front (floating support to nut)", (nutFront - COVER_GAP - COVER_PLATE)
        - (floating.maxY + COVER_GAP + COVER_PLATE), xStroke, MineralCastBed.DRIVE_CHANNEL_WIDTH / 2);
      row("X rear (nut to fixed support)", (fixedSupport.minY - COVER_GAP - COVER_PLATE)
        - (nutBack + COVER_GAP + COVER_PLATE), xStroke, MineralCastBed.DRIVE_CHANNEL_WIDTH / 2);
      // Z: work z is world z. The nut moves with the saddle.
      final znut = box("Znut"), zfloating = box("Zfloating"), zfixed = box("Zfixed");
      final zStroke = z.upper - z.lower;
      final nutLow = znut.minZ + (z.lower - z.initial), nutHigh = znut.maxZ + (z.upper - z.initial);
      row("Z bottom (floating support to nut)",
        (nutLow - COVER_GAP - COVER_PLATE) - (zfloating.maxZ + COVER_GAP + COVER_PLATE), zStroke, 60);
      row("Z top (nut to fixed support)", (zfixed.minZ - COVER_GAP - COVER_PLATE) - (nutHigh + COVER_GAP + COVER_PLATE),
        zStroke, 60);
    });
    return lines;
  }

  /** Assumed guide pitch/yaw error over the travel, arcseconds (no measurement yet): sets the uncompensated Abbe error printed by `scales`. */
  static inline final GUIDE_ANGLE_ERROR_ARCSEC = 5.0;
  static inline final GUIDE_ANGLE_ERROR_RAD = GUIDE_ANGLE_ERROR_ARCSEC * Math.PI / 648000;

  /**
   * The members whose strict-integrity findings are open, with the reason for each. A finding on any other member fails the check, so the
   * frames, drives, guides, casting and anchors stay covered.
   * Empty: the last one, the spindle servo against the bed casting, is fixed by the relief in the casting (`HobberSpindleRelief`).
   */
  static final OPEN_MEMBERS:Array<String> = [];

  /** Integrity errors that do not touch an open member (see `OPEN_MEMBERS`). */
  public static function newErrors(machine:FlexsplineHobber, sweep:Bool):Array<String> {
    final found = integrity(machine, sweep);
    function open(error:String):Bool {
      return OPEN_MEMBERS.any(member -> error.contains(member));
    }
    return [for (error in found) if (!open(error)) error];
  }

  /** The joint's positive direction in the work frame, per axis. */
  static function jointDirection(id:String):Array<Float> return if (id == "X") [1.0, 0, 0] else if (id == "Y") [
    0.0,
    -1,
    0
  ] else [
    0.0,
    0,
    1
  ];

  /**
   * The sealed scales (FRAME_PLAN H4): the measuring length is the smallest standard one for the stroke, the head's centre stays inside
   * the measuring window over the whole stroke plus overtravel, and the Abbe offsets are reported. The Abbe offset of an axis is the
   * distance from the housing's line (the face toward the head, along the travel) to the hob centre, across the travel, in the work
   * frame at the initial joint values: two components, along the two work axes that are not the travel, and their length. Returns
   * one line per axis; throws when the head can leave the window or the scale is not where the machine says.
   */
  public static function scales(machine:FlexsplineHobber):Array<String> {
    final poses = machine.solvedPoses();
    final lines = [];
    final back = F.inverse(HobberSkeleton.reference().workFrame());
    final tool = F.compose(requirePose(poses, "hob"), machine.hob.connector("centre").frame);
    final toolWork = F.transformPoint(back, tool.x, tool.y, tool.z);
    for (a in HobberScales.all(HobberSkeleton.reference())) {
      final travel = machine.travel.filter(t -> t.id == a.id)[0];
      final housing = poses.get(HobberScales.member(a.id));
      final head = poses.get(HobberScales.member(a.id, true));
      if (housing == null || head == null) throw 'axis ${a.id} has no scale members';
      final origin = F.transformPoint(back, housing.x, housing.y, housing.z);
      final worldAlong = F.transformVector(housing, 0, 0, 1);
      final along = F.transformVector(back, worldAlong.x, worldAlong.y, worldAlong.z);
      final centre = F.transformPoint(back, head.x, head.y, head.z);
      // From the measuring line (the housing's `axis` connector, under the reading face's groove floor), not the hole line the housing is bolted on.
      final ax = F.compose(housing, a.housing.connector("axis").frame);
      final mline = F.transformPoint(back, ax.x, ax.y, ax.z);
      final d = [toolWork.x - mline.x, toolWork.y - mline.y, toolWork.z - mline.z];
      final u = [along.x, along.y, along.z];
      final along0 = d[0] * u[0] + d[1] * u[1] + d[2] * u[2];
      final across = [for (i in 0...3) d[i] - along0 * u[i]];
      final sense = jointDirection(a.id);
      final sign = sense[0] * u[0] + sense[1] * u[1] + sense[2] * u[2];
      // Head position along the scale: at the initial joint value, then over the stroke with the guide overtravel (5 mm each end).
      final here = (centre.x - origin.x) * u[0] + (centre.y - origin.y) * u[1] + (centre.z - origin.z) * u[2];
      final from = here + sign * (travel.lower - 5 - travel.initial);
      final to = here + sign * (travel.upper + 5 - travel.initial);
      final low = Math.min(from, to);
      final high = Math.max(from, to);
      final start = a.housing.startOffset();
      final end = start + a.housing.measuringLength;
      final names = ["x", "y", "z"];
      final parts = [for (i in 0...3) if (Math.abs(u[i]) < 0.5) '${names[i]} ${Math.abs(across[i]).roundTo(1)}'];
      final total = Math.sqrt(across[0] * across[0] + across[1] * across[1] + across[2] * across[2]);
      final line =
        '${a.id} scale ${a.housing.designation}: Abbe offset ${parts.join(", ")} mm (${total.roundTo(1)} mm), uncompensated Abbe error ${Math.fround(total * GUIDE_ANGLE_ERROR_RAD * 1e4) / 10} um at an assumed ${GUIDE_ANGLE_ERROR_ARCSEC}" guide angular error (assumed; compensated by the tilt table, see the compensate-tilt procedures), head '
        + 'window ${low.roundTo(1)}..${high.roundTo(1)} of ${start.roundTo(1)}..${end.roundTo(1)}';
      lines.push(line);
      if (low < start - 1e-6 || high > end + 1e-6) throw "scale head leaves its measuring window: " + line;
    }
    return lines;
  }

  /**
   * The head on the A axis (FRAME_PLAN R3): the mass that turns with the actuator's output flange and its centre of mass, and what that
   * puts on the output bearing and the brake, at the middle position and at A +-15 deg. Work frame, N m. The actuator's bearing moment
   * rating and brake holding torque are not published (asked from ZeroErr); a missing one is reported as unknown, and an assumed one
   * is labelled. Gravity is -z; the output bearing's tilting moment is taken about the output face (the internal bearing location is unpublished; the reported demand is at the output face). The cutting force is 100 N at the hob, in the direction that loads the bearing most.
   * Returns one line per quantity; throws when the demand exceeds a rating that is known.
   */
  public static function swivelLoad(machine:FlexsplineHobber,
      ?worldPoses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>):Array<String> {
    final def = machine.definition();
    final poses = worldPoses ?? machine.solvedPoses();
    final back = F.inverse(HobberSkeleton.reference().workFrame());
    final turning = Map<String, Bool>();
    turning.set("swivel/output", true);
    var changed = true;
    while (changed) {
      changed = false;
      for (j in def.joints) {
        if (turning.exists(j.parent) && !turning.exists(j.child)) {
          turning.set(j.child, true);
          changed = true;
        }
      }
    }
    var mass = 0.0;
    var mx = 0.0;
    var my = 0.0;
    var mz = 0.0;
    var count = 0;
    for (m in machine.components()) {
      if (turning.exists(m.id)) {
        final props = m.component.massProperties();
        final at = F.transformPoint(F.compose(back, requirePose(poses, m.id)), props.centreOfMass.x,
          props.centreOfMass.y,
          props.centreOfMass.z);
        mass += props.mass;
        mx += props.mass * at.x;
        my += props.mass * at.y;
        mz += props.mass * at.z;
        count++;
      }
    }
    if (mass > 39.2 + 1e-6) throw 'v2 A rotating head $mass kg exceeds39.2 kg';
    final outputFace = F.compose(back, requirePose(poses, "swivel/output"));
    final com = {x: mx / mass - outputFace.x, y: my / mass - outputFace.y, z: mz / mass - outputFace.z};
    final g = 9.80665;
    final face = outputFace.x;
    final overhang = -com.x / 1000;
    final tilt = mass * g * overhang;
    // Gravity torque about A: the centre of mass is (dy, dz) from the axis; turned by theta its lever on the vertical force is dy cos - dz sin.
    function gravityTorque(theta:Float):Float return mass * g * (com.y * Math.cos(theta) - com.z * Math.sin(theta))
      / 1000;
    var worst = 0.0;
    final at0 = gravityTorque(0);
    for (i in -15...16) worst = Math.max(worst, Math.abs(gravityTorque(i * Math.PI / 180)));
    final tool = F.transformPoint(F.compose(back,
      F.compose(requirePose(poses, "hob"), machine.hob.connector("centre").frame)), 0,
      0, 0);
    final hobOverhang = (face - tool.x) / 1000;
    final hobLever = Math.sqrt(Math.pow(tool.y - outputFace.y, 2) + Math.pow(tool.z - outputFace.z, 2)) / 1000;
    final cutting = 100.0;
    final cutTilt = cutting * hobOverhang;
    final cutTorque = cutting * hobLever;
    final demandTorque = worst + cutTorque;
    final bearingMoment = tilt + cutTilt;
    final row = machine.swivel.housing.ratioRow;
    final moment = machine.swivel.housing.momentRating();
    final holding = machine.swivel.housing.brakeHoldingTorque();
    function r(v:Float, digits:Int = 2):Float return Math.fround(v * Math.pow(10, digits)) / Math.pow(10, digits);
    final old =
      materia.machine.hobbing.SwivelHead(materia.machine.motion.TorqueMotor(materia.machine.component.ComponentValues()
      .setNumber("height", 20)
      .setNumber("ratedSpeed", Math.PI / 12).setNumber("maxSpeed", Math.PI / 6).setNumber("torqueConstant", 2)
      .setNumber("backEmfConstant", 2 / Math.sqrt(3))), null, Math.PI / 12);
    var oldMass = 0.0;
    for (m in old.components()) oldMass += m.component.massProperties().mass;
    var newMass = 0.0;
    for (id in ["swivel/housing", "swivel/output", "Ymodule/base"]) {
      for (m in machine.components()) {
        if (m.id == id)
          newMass += m.component.massProperties().mass;
      }
    }
    final lines = [
      'A head: ${r(mass)} kg on the output flange (${count} members), centre of mass x ${r(com.x, 1)} y ${r(com.y, 1)} z ${r(com.z, 1)} mm relative to the output face; '
        + 'overhang ${r(overhang * 1000, 1)} mm in front of the output face',
      'A head change: swivel stack was ${r(oldMass)} kg (torque motor, crossed roller, clamp, housing, platen), now actuator ${r(machine.swivel.housing.massProperties().mass + machine.swivel.output.massProperties().mass)} kg '
        + '+ profiled ground module base, ${r(newMass - machine.swivel.housing.massProperties().mass - machine.swivel.output.massProperties().mass)} kg',
      'A output bearing: gravity tilting moment ${r(tilt)} N m, cutting ${cutting} N at the hob (${r(hobOverhang * 1000, 1)} mm out) ${r(cutTilt)} N m, together ${r(bearingMoment)} N m; '
        + (moment == null ? "moment rating: unknown (asked ZeroErr)"
        : 'moment rating ${moment} N m (assumed), margin ${r(moment / bearingMoment)}x'),
      'A torque about the axis: gravity ${r(at0)} N m at 0, ${r(worst)} N m at most over +-15 deg; cutting ${r(cutTorque)} N m (${cutting} N at a ${r(hobLever * 1000, 1)} mm lever); '
        + 'demand ${r(demandTorque)} N m against rated ${row.ratedTorque} / peak ${row.peakTorque} N m (${r(row.ratedTorque / demandTorque, 1)}x rated)',
      'A brake: must hold ${r(demandTorque)} N m with the power off; '
        + (holding == null ? "holding torque: unknown (asked ZeroErr)"
        : 'holding torque ${holding} N m (ASSUMED, not vendor data), ${r(holding / demandTorque, 1)}x the demand')
    ];
    if (demandTorque > row.ratedTorque) throw "A head demand exceeds the actuator's rated torque: " + lines.join("; ");
    if (moment != null && bearingMoment > moment) {
      throw "A head moment exceeds the output bearing rating: "
        + lines.join("; ");
    }
    if (holding != null && demandTorque > holding) throw "A brake cannot hold the head: " + lines.join("; ");
    return lines;
  }

  /** Worst-case radial budget; all terms are radial, not TIR or diametral. */
  public static function outboard(machine:FlexsplineHobber):Array<String> {
    final poses = machine.solvedPoses();
    final arbor = machine.spindle.arbor;
    final inv = F.inverse(requirePose(poses, "spindle/arbor"));
    final radial = materia.machine.hobbing.OutboardSupport.INDICATED_RADIAL
      + materia.machine.hobbing.OutboardSupport.SEAT_RADIAL
      + materia.machine.hobbing.OutboardSupport.BEARING_RADIAL + materia.machine.hobbing.OutboardSupport.THERMAL_RADIAL;
    for (id in ["outboard", "outboardSleeve", "outboardBearingFront", "outboardBearingRear"]) {
      final p = F.compose(inv, requirePose(poses, id));
      final axis = F.transformVector(p, 0, 0, 1);
      if (Math.sqrt(p.x * p.x + p.y * p.y) > 1e-7
        || Math.abs(Math.abs(axis.z) - 1) > 1e-8) {
        throw "outboard is not on spindle axis: " + id;
      }
    }
    final front = F.compose(inv, requirePose(poses, "outboardBearingFront"));
    final rear = F.compose(inv, requirePose(poses, "outboardBearingRear"));
    if (Math.abs(front.z - (arbor.parameterNumber("height") - arbor.parameterNumber("supportLength"))) > 1e-8
      || Math.abs(rear.z - front.z - 18) > 1e-8
      || F.transformVector(F.compose(F.inverse(requirePose(poses, "outboardBearingFront")),
      requirePose(poses, "outboardBearingRear")), 0,
      0, 1).z > -0.999999) {
      throw "outboard DB pair does not seat against journal shoulder";
    }
    if (radial > materia.machine.hobbing.OutboardSupport.RADIAL_BUDGET + 1e-12)
      throw "outboard coaxiality budget exceeded";
    final thermal = materia.machine.hobbing.OutboardSupport.STEEL_EXPANSION * arbor.parameterNumber("height")
      * materia.machine.hobbing.OutboardSupport.TEMPERATURE_RISE;
    final floatMargin = 1 - thermal - materia.machine.hobbing.OutboardSupport.ASSEMBLY_AXIAL;
    final nutClearance = (30 - 22 / Math.cos(Math.PI / 6)) / 2;
    if (floatMargin <= 0 || nutClearance < 2) throw "outboard thermal travel or nut access insufficient";
    return ['Outboard: SKF 7002 CDGA/P4A DB pair, 15x32x9 each, class-A 20 N unmounted preload; installed radial budget 5 um '
      + '(2 indicated + 1 seats + 1.5 bearing + 0.5 thermal, all ASSUMED requirements); thermal growth ${thermal.roundTo(4)} mm at assumed 30 K, '
      + 'float +/-1 mm, remaining margin ${floatMargin.roundTo(4)} mm; nut/cap radial clearance ${nutClearance.roundTo(3)} mm.'];
  }

  /** BT30 retention/load interface. Material allowables and drawbar force are
   * explicit assumptions, not ratings inferred from the cartridge listing. */
  public static function bt30(machine:FlexsplineHobber):Array<String> {
    final keyBearing = 240.0 * 3 * 2 * 9.5 / 1000;
    final keyRoot = 600.0 / Math.sqrt(3) * 3 * 5 * 9.5 / 1000;
    final capacity = Math.min(keyBearing, keyRoot);
    final designTorque = 1.6;
    final jamTorque = machine.spindle.motor.rating.peakTorque;
    if (capacity / designTorque < 1.5 || capacity / jamTorque < 1.2) throw "BT30 arbor face key fails torque reserve";
    if (machine.spindle.maxSpeed() * 60 / (2 * Math.PI) > materia.machine.hobbing.Bt30SpindleData.MAX_RPM)
      throw "B exceeds bought BT30 speed limit";
    if (machine.hob.parameterNumber("faceKeyWidth") < 5.2
      || machine.hob.parameterNumber("faceKeyDepth") < 2.2) {
      throw "hob end slot does not clear arbor key";
    }
    if (machine.billOfMaterials().quantity(materia.machine.hobbing.Bt30SpindleData.DESIGNATION) != 1)
      throw "BT30 purchase is not unique";
    return ['BT30 arbor: face-key bearing capacity ${keyBearing.roundTo(2)} N m, root ${keyRoot.roundTo(2)} N m '
      + '(240 MPa bearing, 600/sqrt(3) MPa shear ASSUMED), factors ${(capacity / designTorque).roundTo(1)} design / ${(capacity / jamTorque).roundTo(2)} motor peak; '
      + 'MAS taper-only location, M12 pull stud; bought gripper retention force and stud-head outline require confirmation.'];
  }

  /**
   * The B spindle belt drive (head redesign): the belt's pull on the cartridge's rear bearing, and the first mode of the servo on its
   * cradle against the hob's tooth-pass frequency over the hob speed range. ESTIMATES from the model's masses and sections with stated joint
   * assumptions (preloaded, dowelled bolted joints: axial stiffness 3 x the bolt's); they say where the mode is, not that the part is released.
   * Lines: belt tangential force and pretension (slack side kept at a quarter of the peak force, an assumed rule), the radial pull and
   * what it does to the 6205 tail bearing (catalogue ratings assumed from the maker), then the servo group's mass and centre, each stiffness
   * and mode, and the tooth-pass band (hob rpm x gashes / 60, from 100 m/min to the cartridge's top speed) with +-20 %. Throws when the first
   * mode lies inside that band.
   */
  public static function spindleDrive(machine:FlexsplineHobber):{
    lines:Array<String>,
    modes:Array<{name:String, f:Float}>,
    modalMass:Float
  } {
    final spindle = machine.spindle,
      rating = spindle.motor.rating,
      poses = machine.solvedPoses(),
      back = F.inverse(HobberSkeleton.reference().workFrame());
    function r(v:Float, digits:Int = 2):Float return Math.fround(v * Math.pow(10, digits)) / Math.pow(10, digits);
    final lines = [];
    // Belt pull on the cartridge pulley.
    final rm = spindle.motorPulley.pitchDiameter / 2000,
      rs = spindle.spindlePulley.pitchDiameter / 2000,
      c = HobSpindle.centres() / 1000;
    final fRated = rating.ratedTorque / rm,
      fPeak = rating.peakTorque / rm,
      t0 = HobSpindle.pretension(rating.peakTorque, spindle.motorPulley.pitchDiameter);
    final radial = 2 * t0 * Math.cos(Math.asin((rs - rm) / c));
    lines.push('B belt: HTD5M ${spindle.motorPulley.teeth}T/${spindle.spindlePulley.teeth}T, ${r(spindle.belt.length, 1)} mm belt on ${r(c * 1000, 1)} mm centres, motor turns ${r(spindle.ratio, 3)}x the hob; tangential force ${r(fRated)} N rated / ${r(fPeak)} N motor peak, '
      + 'pretension ${r(t0)} N per strand (assumed rule), tight side ${r(t0 + fPeak / 2)} N at peak; '
      + 'free span rings at ${r(HobSpindle.spanFrequency(t0), 0)} Hz (${HobSpindle.BELT_MASS_PER_M} kg/m assumed), tension travel ${r(HobSpindle.tensioningTravel(t0, spindle.belt.length), 2)} mm; slots +-${HobSpindle.TENSION_TRAVEL} mm');
    lines.push('Purchased BT30 cartridge: ${r(radial)} N radial belt pull; require ${Math.ceil(radial * 1.5 / 50) * 50} N at the pulley. Allowable load unpublished (ASSUMED acceptance requirement); no life calculation from invented internal bearing positions/ratings.');
    final nTop = spindle.maxSpeed() * 60 / (2 * Math.PI);
    // The servo group on its cradle: members without the cradle (the FE carries the cradle's own mass in its mesh), and a third of the cradle for the load lines.
    var ids = ["spindle/motor", "spindle/motorShaft", "spindle/motorPulley", "spindle/motorEncoder"],
      mass = 0.0,
      mx = 0.0,
      my = 0.0,
      mz = 0.0,
      cradle = 0.0,
      servo:Array<{
        m:Float,
        x:Float,
        y:Float,
        z:Float
      }> = [];
    for (m in machine.components()) {
      final weight = if (ids.contains(m.id)) 1.0 else if (m.id == "motorCradle") 1.0 / 3 else 0.0;
      if (weight == 0) continue;
      final props = m.component.massProperties(),
        at = F.transformPoint(F.compose(back, requirePose(poses, m.id)), props.centreOfMass.x, props.centreOfMass.y,
          props.centreOfMass.z);
      mass += weight * props.mass;
      mx += weight * props.mass * at.x;
      my += weight * props.mass * at.y;
      mz += weight * props.mass * (at.z - HobberSkeleton.reference().nativeHobCentreZ);
      if (m.id == "motorCradle") cradle = props.mass;
      else servo.push({m: props.mass, x: at.x, y: at.y, z: at.z - HobberSkeleton.reference().nativeHobCentreZ});
    }
    final sec = HobberMotorCradle.cradleSection(HobberSkeleton.reference()),
      dims = HobberMotorCradle.cradleDimensions(HobberSkeleton.reference()),
      rest = HobberMotorCradle.cradleRest(),
      faceY = HobberMotorCradle.cradleFaceY(HobberSkeleton.reference());
    final com = {x: mx / mass, y: my / mass, z: mz / mass}, ahead = faceY - com.y, height = com.z - sec.floorTop;
    final motor = machine.spindle.motor, face = motor.rating.bodyDiameter, bodyLength = motor.rating.bodyLength;
    // ---- Hand model of the servo group on the cradle, validated against the C3D10 FE (HobberFeResults, fem/): two coupled-pair modes.
    //  rocking  the wall bends as a cantilever (the section of `cradleSlabs` at each height: wall at full thickness, the rib at a fitted participation) from the foot's top to the upper
    //           flange bolt row, where the servo is attached; the base turns about x (floor joint, seat: FE-derived rotation stiffness); the rest block adds a vertical spring ahead of the wall.
    //           DOFs: y displacement and rotation about x of the attachment point, 2 x 2 generalised eigenproblem with the servo's mass and inertia.
    //  lateral  the same cantilever bending in x, the base rolling about y, the rest block's width as a roll spring.
    var e = 210000.0, g = e / 2.6, kappa = 5.0 / 6.0, base = sec.floorTop, flange = machine.spindle.motor.mounting();
    if (flange == null) flange = materia.machine.motion.ServoMotor.assumedMounting(motor.rating.designation);
    var zq = HobSpindle.motorHeight(), zTop = zq;
    for (h in flange.holes) zTop = Math.max(zTop, zq + h.y);
    final eta = HobberFeResults.RIB_PARTICIPATION, hq = zTop - base, steps = Math.round(hq);
    function props(z:Float, withRib:Bool, axis:Int) {
      var area = 0.0;
      var sx = 0.0;
      final slabs = HobberMotorCradle.cradleSlabs(HobberSkeleton.reference(), z, withRib);
      for (sl in slabs) {
        final a = (sl.x1 - sl.x0) * (sl.y1 - sl.y0);
        area += a;
        sx += a * (axis == 0 ? 0.5 * (sl.y0 + sl.y1) : 0.5 * (sl.x0 + sl.x1));
      }
      final centroid = sx / area;
      var inertia = 0.0;
      for (sl in slabs) {
        final a = (sl.x1 - sl.x0) * (sl.y1 - sl.y0);
        final d = (axis == 0 ? 0.5 * (sl.y0 + sl.y1) : 0.5 * (sl.x0 + sl.x1)) - centroid;
        inertia += (axis == 0 ? (sl.x1 - sl.x0) * Math.pow(sl.y1 - sl.y0, 3) : (sl.y1 - sl.y0) * Math.pow(sl.x1 - sl.x0,
          3)) / 12 + a * d * d;
      }
      return {area: area, inertia: inertia};
    }
    // Flexibility of the wall cantilever at the attachment height: [[v, v-theta], [v-theta, theta]] per unit load / moment (1 mm slices).
    function wallFlex(axis:Int) {
      var f11 = 0.0;
      var f12 = 0.0;
      var f22 = 0.0;
      for (i in 0...steps) {
        final s = (i + 0.5) * hq / steps;
        final z = base + s;
        final with = props(z, true, axis);
        final without = props(z, false, axis);
        final a = without.area + eta * (with.area - without.area);
        final inertia = without.inertia + eta * (with.inertia - without.inertia);
        final arm = hq - s;
        final ds = hq / steps;
        f11 += (arm * arm / (e * inertia) + 1 / (kappa * g * a)) * ds;
        f12 += arm / (e * inertia) * ds;
        f22 += ds / (e * inertia);
      }
      return [f11, f12, f22];
    }
    // The servo's inertias about its centre of mass (the motor body as a box, the members as points), tonne mm2.
    var ixx = 0.0, iyy = 0.0, mServo = 0.0, cx = 0.0, cy = 0.0, cz = 0.0;
    for (m in servo) {
      mServo += m.m;
      cx += m.m * m.x;
      cy += m.m * m.y;
      cz += m.m * m.z;
    }
    cx /= mServo;
    cy /= mServo;
    cz /= mServo;
    for (m in servo) {
      ixx += m.m * ((m.y - cy) * (m.y - cy) + (m.z - cz) * (m.z - cz));
      iyy += m.m * ((m.x - cx) * (m.x - cx) + (m.z - cz) * (m.z - cz));
    }
    final body = servo.filter(m -> m.m > 2.0)[0];
    ixx += body.m / 12 * (face * face + bodyLength * bodyLength);
    iyy += body.m / 12 * (face * face + face * face);
    final tonne = 1e-3, mt = mServo * tonne, ry = cy - faceY, rz = cz - zTop;
    function eigen2(k:Array<Float>, m:Array<Float>):Float {
      // det(K - l M) = 0 for symmetric 2x2: a l^2 + b l + c = 0
      final a = m[0] * m[2] - m[1] * m[1];
      final b = -(k[0] * m[2] + k[2] * m[0] - 2 * k[1] * m[1]);
      final coeffC = k[0] * k[2] - k[1] * k[1];
      final l = (-b - Math.sqrt(Math.max(0.0, b * b - 4 * a * coeffC))) / (2 * a);
      return Math.sqrt(Math.max(0.0, l)) / (2 * Math.PI);
    }
    function invert(f:Array<Float>):Array<Float> {
      final d = f[0] * f[2] - f[1] * f[1];
      return [f[2] / d, -f[1] / d, f[0] / d];
    }
    final packSeries = 1 / (1 / HobberFeResults.REST_PACK_N_PER_MM + 1 / HobberFeResults.SEAT_UNDER_REST_N_PER_MM);
    // rocking: u_y(cg) = v - theta rz, u_z(cg) = theta ry
    final fr = wallFlex(0), kb = HobberFeResults.BASE_ROCKING_N_MM_PER_RAD;
    final kRock = invert([fr[0] + hq * hq / kb, fr[1] + hq / kb, fr[2] + 1 / kb]);
    final restArm = faceY - 0.5 * (rest.y0 + rest.y1), kRest = packSeries * restArm * restArm;
    kRock[2] += kRest;
    final mRock = [mt, -mt * rz, mt * (rz * rz + ry * ry) + ixx * tonne];
    final fRock = eigen2(kRock, mRock);
    // lateral: u_x(cg) = u + phi rz
    final fl = wallFlex(1), kbl = HobberFeResults.BASE_ROLL_N_MM_PER_RAD;
    final kLat = invert([fl[0] + hq * hq / kbl, fl[1] + hq / kbl, fl[2] + 1 / kbl]);
    final restWidth = rest.x1 - rest.x0, restOffset = 0.5 * (rest.x0 + rest.x1) - HobberMotorCradle.cradleMotorX();
    kLat[2] += packSeries * (restWidth * restWidth / 12 + restOffset * restOffset);
    final mLat = [mt, mt * rz, mt * rz * rz + iyy * tonne];
    final fLat = eigen2(kLat, mLat);
    final modes = [
      {name: "rocking about x (wall, base, rest block)", f: fRock},
      {name: "lateral roll about y (wall, base, rest block width)", f: fLat}
    ];
    var first = modes[0];
    for (m in modes) {
      if (m.f < first.f) first = m;
    }
    // Tooth-pass band: hobbing runs from 100 to 300 m/min (the servo's rated speed caps it, below); the cartridge itself turns up to its own limit.
    final gashes = machine.hob.parameterCount("gashes"), diameter = machine.hob.design.outsideDiameter;
    final nLow = 100000 / (Math.PI * diameter),
      hobRpmTop = 3 * nLow,
      fLow = nLow * gashes / 60,
      fOp = hobRpmTop * gashes / 60,
      fHigh = nTop * gashes / 60;
    final lo = 0.8 * fLow, opHi = 1.2 * fOp, hi = 1.2 * fHigh;
    final feSig = HobberFeResults.CRADLE_DESIGN, signature = HobberMotorCradle.cradleSignature();
    final fePre = Math.min(HobberFeResults.CRADLE_PRELOADED_HZ[0], HobberFeResults.CRADLE_PRELOADED_HZ[1]),
      feUnpre = HobberFeResults.CRADLE_UNPRELOADED_HZ[0],
      feOpen = HobberFeResults.CRADLE_UNPRELOADED_HZ[1];
    lines.push('B servo group: ${r(mass)} kg (motor, shaft, pulley, encoder and a third of the ${r(cradle)} kg cradle), centre ${r(ahead, 1)} mm ahead of the flange, ${r(height, 1)} mm above the floor; '
      + 'hand-model servo ${r(mServo)} kg, inertia ${Math.round(ixx)} kg mm2 about x / ${Math.round(iyy)} about y, attachment at the upper flange bolt row, ${r(hq, 1)} mm above the foot; rest block ${r(restWidth, 0)} x ${r(rest.y1 - rest.y0, 0)} mm, '
      + '${r(restArm, 0)} mm ahead of the wall, spring ${Math.round(packSeries / 1000)} N/um (shim pack ${Math.round(HobberFeResults.REST_PACK_N_PER_MM / 1000)} in series with the seat ${Math.round(HobberFeResults.SEAT_UNDER_REST_N_PER_MM / 1000)} N/um)');
    lines.push('B servo first-mode hand model (calibrated to the FE of 15 cradle variants): '
      + [for (m in modes) m.name + " " + Math.round(m.f) + " Hz"].join("; ") + '; first ${Math.round(first.f)} Hz '
      + 'against FE (C3D10, flange on its four bolts: ${HobberFeResults.CRADLE_PRELOADED_HZ.map(Math.round)} Hz preloaded (joint closed / open), ${HobberFeResults.CRADLE_UNPRELOADED_HZ.map(Math.round)} Hz unpreloaded (contact closed / open), '
      + '${Math.round(HobberFeResults.CRADLE_BONDED_HZ)} Hz bonded, ${HobberFeResults.CRADLE_FACE_FLANGE_PRELOADED_HZ.map(Math.round)} Hz with the whole flange coupled; ${HobberFeResults.CRADLE_NO_REST_PRELOADED_HZ.map(Math.round)} Hz without the rest block, '
      + '${HobberFeResults.CRADLE_JACK_SCREW_PRELOADED_HZ.map(Math.round)} Hz with jack screws instead of the shim pack): hand / FE preloaded (lowest) = ${r(first.f / fePre, 2)}');
    if (signature != feSig) {
      throw "the cradle's geometry changed since the FE reference was run (fem/run_fem.sh): FE \""
        + feSig + "\" now \"" + signature + "\"";
    }
    if (Math.abs(first.f / fePre - 1) > 0.25)
      throw 'the cradle hand model (${Math.round(first.f)} Hz) and the FE (${Math.round(fePre)} Hz) disagree by more than 25 %: refit HobberFeResults constants or fix the model';
    lines.push('B servo vs the tooth-pass band (hob Ø${r(diameter, 1)}, ${gashes} gashes): operating range 100..300 m/min = ${Math.round(nLow)}..${Math.round(hobRpmTop)} rpm (the servo\'s ${Math.round(rating.ratedSpeed * 60 / (2 * Math.PI))} rpm rated speed caps it) = tooth-pass ${Math.round(fLow)}..${Math.round(fOp)} Hz, '
      + 'avoid ${Math.round(lo)}..${Math.round(opHi)} Hz (+-20 %); FE first mode ${Math.round(fePre)} Hz preloaded / ${Math.round(feUnpre)} Hz unpreloaded (contact closed) is ${r(fePre / opHi, 2)} x / ${r(feUnpre / opHi, 2)} x the top of that band; '
      + 'with the joint open (no preload, contact lost) ${Math.round(feOpen)} Hz, ${feOpen > opHi ? "still above" : "INSIDE"} the band, excited at ${Math.round(feOpen * 60 / gashes)} rpm (${Math.round(feOpen * 60 / gashes * Math.PI * diameter / 1000)} m/min): not a gate (the procedure torques the floor bolts), the reason to re-check their torque; '
      + 'the mode is excited by the tooth-pass at ${Math.round(fePre * 60 / gashes)} rpm (${Math.round(fePre * 60 / gashes * Math.PI * diameter / 1000)} m/min) and its +-20 % window begins at ${Math.round(0.8 * fePre * 60 / gashes)} rpm, ${r(0.8 * fePre * 60 / gashes / hobRpmTop, 2)} x the 300 m/min limit; '
      + 'the cartridge turns up to ${Math.round(nTop)} rpm (tooth-pass ${Math.round(fHigh)} Hz, avoid to ${Math.round(hi)} Hz): hobbing above ${Math.round(0.8 * fePre * 60 / gashes)} rpm would cross the mode');
    if (first.f <= opHi || fePre <= opHi || feUnpre <= opHi)
      throw "the servo's first mode lies within 20 % of the operating tooth-pass band: " + lines.join("; ");
    final margin = 1.3;
    lines.push('B servo first-mode margin against the cartridge-limit band: FE ${r(fePre / hi, 2)} x the top of the avoid band (${Math.round(hi)} Hz), required ${margin} x (${Math.round(margin * hi)} Hz): '
      + (fePre >= margin * hi ? "met"
      : "NOT MET (open decision: limit hobbing to the servo's rated speed, as the speed check already does, or stiffen the seat; see FRAME_PLAN 2026-11-06)"));
    // Cradle mass and the lightening.
    lines.push('Motor cradle: ${r(cradle, 3)} kg (1.321 kg before the rest block and the floor extension; 2.036 kg with a 15 mm wall, 12 mm floor and solid rib); wall ${dims.wall}, floor ${dims.floor} (${dims.floorThin} ahead of y 195, foot ${dims.foot} under the wall), windowed rib, jack lug ${dims.lug} mm above the foot, rest block top ${r(rest.top, 1)} mm');
    // The servo's speed and torque over the hob's speed range (1:1 belt).
    final ratio = spindle.ratio,
      motorRatedRpm = rating.ratedSpeed * 60 / (2 * Math.PI),
      motorRpmTop = hobRpmTop * ratio;
    final cuttingBound = 100.0, efficiency = 0.97, reserve = 1.2;
    final cuttingTorque = cuttingBound * diameter / 2000,
      motorTorque = cuttingTorque / ratio / efficiency,
      motorPower = motorTorque * motorRpmTop * 2 * Math.PI / 60;
    lines.push('B speed and torque over the hob range (Ø${r(diameter, 1)}, 100..300 m/min = ${Math.round(nLow)}..${Math.round(hobRpmTop)} rpm): servo ${Math.round(nLow * ratio)}..${Math.round(motorRpmTop)} rpm against ${Math.round(motorRatedRpm)} rpm rated (${r(100 * motorRpmTop / motorRatedRpm, 1)} %), '
      + 'the cartridge limit ${Math.round(nTop)} rpm is above the rated speed (torque falls there: not for continuous cutting); cutting torque bound ${r(cuttingTorque, 2)} N m at the hob '
      + '(tangential force ${cuttingBound} N: ASSUMED upper bound, above the repo\'s load studies: 46.7 N peak on the reference part, 72.1 N on the m0.3 z40 1 mm smoke; at 16 mm radius those are 0.75 and 1.15 N m) = ${r(motorTorque, 2)} N m at the servo through the belt '
      + '(${efficiency} efficiency, ratio ${r(ratio, 2)}); servo rated ${r(rating.ratedTorque, 2)} N m (${r(rating.ratedTorque / motorTorque, 2)} x, ${reserve} x required), peak ${r(rating.peakTorque, 2)} N m; power ${Math.round(motorPower)} W against ${Math.round(rating.ratedTorque * rating.ratedSpeed)} W');
    if (motorRpmTop > motorRatedRpm)
      throw "the servo would run above its rated speed at the top of the hob speed range: " + lines.join("; ");
    if (motorTorque * reserve > rating.ratedTorque || motorPower > rating.ratedTorque * rating.ratedSpeed)
      throw "the servo's rated torque or power does not cover the hob's cutting load: " + lines.join("; ");
    // The flange bolts hold the servo against the belt (slots in the wall): friction of four M6 8.8 at 60 % of proof (assumed), steel on steel.
    final preload = 0.6 * 580 * 20.1, grip = 4 * preload * 0.12, pull = 2 * t0;
    lines.push('B servo flange grip: 4 M6 8.8 at 60 % of proof (${Math.round(preload)} N each, assumed), friction 0.12 steel on steel (assumed) holds ${Math.round(grip)} N along the slots against the belt\'s net pull ${Math.round(pull)} N (2 x pretension): ${r(grip / pull, 1)} x; '
      + 'the jack screw also bears on the flange from below against that pull');
    if (grip < 3 * pull) {
      throw "the flange bolts' friction does not hold the belt pull with a factor of 3: "
        + lines.join("; ");
    }
    return {lines: lines, modes: modes, modalMass: mass};
  }

  /**
   * The Z saddle plate's first modes (C3D10 FE, `HobberFeResults`, the head as a rigid mass on the eRob seat: upper bounds, the eRob's bearing and housing compliance are not in the model)
   * against the tooth-pass of the hob at the cutting speeds used. The tooth-pass f = n gashes / 60 reaches a mode of frequency m at the hob speed n = 60 m / gashes; the mode is "hit" over
   * +-20 % of that speed. Lines only (no throw): the 13 mm plate is fixed by the swivel seat (x 135) and the block faces (x 148), so a stiffer plate is a redesign, not a parameter.
   */
  public static function zSaddleModes(machine:FlexsplineHobber):Array<String> {
    function r(v:Float, d:Int = 0):Float return Math.fround(v * Math.pow(10, d)) / Math.pow(10, d);
    final gashes = machine.hob.parameterCount("gashes");
    final diameter = machine.hob.design.outsideDiameter;
    final perMetre = 1000 / (Math.PI * diameter);
    final nLow = 100 * perMetre;
    final nTop = 300 * perMetre;
    final lines =
      ['Z saddle plate modes (FE, head rigid on the eRob seat, upper bounds; supports at the block bolts / whole block footprints): '
      + [for (i in 0...3)
      '${r(HobberFeResults.SADDLE_MODES_BOLTS_HZ[i])}..${r(HobberFeResults.SADDLE_MODES_BLOCKS_HZ[i])}'].join(", ")
      + ' Hz (head tilting about y on the plate, then two translation-yaw modes); seat tilt stiffness about y ${r(HobberFeResults.SADDLE_TILT_KNM_PER_RAD[0])}..${r(HobberFeResults.SADDLE_TILT_KNM_PER_RAD[1])} kN m/rad, '
      + 'hob tip ${HobberFeResults.SADDLE_TIP_UM_PER_100N} um per 100 N of cutting force'];
    final hit = [];
    for (i in 0...3) {
      final f = HobberFeResults.SADDLE_MODES_BOLTS_HZ[i];
      final n = 60 * f / gashes;
      final v = n / perMetre;
      final lowV = 0.8 * v;
      final highV = 1.2 * v;
      final inside = !(highV < 100 || lowV > 300);
      lines.push('  mode ${i + 1} (${r(f)} Hz): tooth-pass reaches it at ${r(n)} rpm = ${r(v)} m/min (hob Ø${r(diameter, 1)}, ${gashes} gashes); window ${r(lowV)}..${r(highV)} m/min against the used range 100..300 m/min (${r(nLow)}..${r(nTop)} rpm): '
        + (if (inside) "INSIDE the range" else if (highV < 100) "below the range" else "above the range"));
      if (inside) hit.push(i + 1);
    }
    final verbSuffix = hit.length == 1 ? "s" : "";
    lines.push('Z saddle conclusion: ' + (if (hit.length == 0) "no saddle mode lies in the used speed range."
      else 'saddle mode ${hit.join(", ")} lie$verbSuffix in the 100..300 m/min range as an upper bound (the head on the eRob bearing is softer, so the true modes are lower and may sit '
      + 'in other windows). Proposal, not implemented: avoid the speed windows above when finishing; or stiffen the plate where the seat tilts (box the plate with ribs along the block rows on the swivel side, a steel stiffener under the eRob pocket) '
      + 'and re-run fem/saddle_fem.py; a thicker plate needs the swivel seat or the block planes moved (decision).'));
    return lines;
  }

  /** The members that move with the Z joint (the Z saddle and everything carried on it), and their mass and centre of mass in the work frame. */
  static function zMoving(machine:FlexsplineHobber):{mass:Float, x:Float, y:Float, z:Float, ids:Array<String>} {
    final def = machine.definition(),
      poses = machine.solvedPoses(),
      back = F.inverse(HobberSkeleton.reference().workFrame());
    final moving = Map<String, Bool>();
    moving.set("blockZLeft", true);
    var changed = true;
    while (changed) {
      changed = false;
      for (j in def.joints) {
        if (moving.exists(j.parent) && !moving.exists(j.child)) {
          moving.set(j.child, true);
          changed = true;
        }
      }
    }
    var mass = 0.0, mx = 0.0, my = 0.0, mz = 0.0, ids = [];
    for (m in machine.components()) {
      if (moving.exists(m.id)) {
        final props = m.component.massProperties(),
          at = F.transformPoint(F.compose(back, requirePose(poses, m.id)), props.centreOfMass.x, props.centreOfMass.y,
            props.centreOfMass.z);
        mass += props.mass;
        mx += props.mass * at.x;
        my += props.mass * at.y;
        mz += props.mass * at.z;
        ids.push(m.id);
      }
    }
    return {mass: mass, x: mx / mass, y: my / mass, z: mz / mass, ids: ids};
  }

  /**
   * The Z screw stands off the rail pair's middle (`HobberSkeleton`), so its thrust and the moving mass's weight, which acts at the mass's
   * centre of mass, are `e` apart across the machine and form a moment about the rail normal (x), the blocks' yaw. The sign of the offset must be
   * the side of the centre of mass. The moment is shared by the four blocks and set against the block row's rated yaw moment (static: the
   * weight, held by the brake; dynamic: the sizing's peak thrust, the rated moment scaled by C/C0 because the catalogue lists static moments
   * only). Returns the lines; throws when the sign is wrong or a block is over its rating.
   */
  public static function zOffsetMoments(machine:FlexsplineHobber):Array<String> {
    final z = zMoving(machine);
    final g = 9.80665;
    final offset = HobberSkeleton.reference().zAxisY();
    final result = HobberSkeleton.reference().zOffset();
    if (offset * (z.y - 0) <= 0)
      throw 'Z screw at y ${offset} is on the opposite side of the moving mass centre (y ${z.y})';
    FlexsplineHobberLayoutReport.measure(machine);
    final mass = z.mass;
    final q = 0.005 / (2 * Math.PI);
    final nut = cast(machine.components().filter(m -> m.id == "Znut")[0].component, materia.machine.motion.BallNut);
    final motor = cast(machine.components().filter(m -> m.id == "Zmotor")[0].component,
      materia.machine.motion.ServoMotor);
    final demand = materia.machine.motion.LinearDriveSizing.demand({
      massKg: mass, motors: 1, metresPerRadian: q, efficiency: nut.efficiency(), rotaryInertiaKgM2: 0.4e-4,
      acceleration: 0.5, velocity: 0.2, strokeM: 0.2,
      cuttingForceN: 100, dragForceN: 100, gravityForceN: mass * g, rotaryDragNm: 0.1, reserve: 1.5
    }, motor.rating);
    final peakThrust = demand.peakNm * nut.efficiency() / q;
    final weight = mass * g;
    final arm = Math.abs(offset - z.y) / 1000;
    final mirrored = Math.abs(-offset - z.y) / 1000;
    final block = cast(machine.components().filter(m -> m.id
      == "blockZLeft")[0].component, materia.machine.motion.LinearRailBlock);
    var rating:Null<materia.machine.motion.LinearRailProfile.LinearRailRating> = null;
    for (item in block.spec.ratings) {
      if (item.yawMoment != null && rating == null) rating = item;
    }
    if (rating == null) throw "Z block row " + block.spec.designation + " has no rated yaw moment";
    final blocks = 4;
    final staticMoment = weight * arm / blocks;
    final dynamicMoment = peakThrust * arm / blocks;
    final yawBase:Float = rating.yawMoment ?? 0.0;
    final yawStatic:Float = yawBase;
    final yawDynamic:Float = yawBase * rating.dynamicLoad / rating.staticLoad;
    function r(v:Float, d:Int = 2):Float return Math.fround(v * Math.pow(10, d)) / Math.pow(10, d);
    final lines = [
      'Z screw offset: y ${offset} (minimum ${result.minimum} mm set by ${result.governing}; casting allows at most ${result.maximum} mm); Z moving mass ${r(mass)} kg, centre of mass y ${r(z.y, 1)}',
      'Z offset moments on ${blocks} ${block.spec.designation} blocks (${rating.source}): arm ${r(arm * 1000, 1)} mm (on the other side it would be ${r(mirrored * 1000, 1)} mm); '
        + 'static weight ${r(weight)} N: ${r(staticMoment, 3)} N m per block against yaw ${yawStatic} N m (safety factor ${r(yawStatic / Math.max(staticMoment, 1e-9), 1)}); '
        + 'peak thrust ${r(peakThrust)} N: ${r(dynamicMoment, 3)} N m per block against ${r(yawDynamic, 1)} N m (dynamic, scaled by C/C0; safety factor ${r(yawDynamic / Math.max(dynamicMoment, 1e-9), 1)}); roll about the rail axis: none (thrust and weight are along it)'
    ];
    if (staticMoment > yawStatic || dynamicMoment > yawDynamic) {
      throw "Z blocks exceed their yaw rating: "
        + lines.join("; ");
    }
    return lines;
  }

  /**
   * The spindle seat against the cartridge (FRAME_PLAN R2): in the housing's own z (tool face at 180, encoder stator at 0..-14), the seat's
   * bore must lie inside the assumed cartridge clamp land (`SpindleHousing.CLAMP_FROM..CLAMP_TO`) and carry its clamp screws inside that
   * length. Internal bearing seats are part of the purchase, not an invented housing design. Returns the line; throws otherwise.
   */
  public static function spindleSeat(machine:FlexsplineHobber):Array<String> {
    final poses = machine.solvedPoses();
    final housing = requirePose(poses, "spindle/housing");
    final back = F.inverse(HobberSkeleton.reference().workFrame());
    final seat = HobberSpindleSeat.spindleSeatRange(HobberSkeleton.reference());
    final toHousing = F.inverse(F.compose(back, housing));
    function zOf(y:Float):Float return F.transformPoint(toHousing, 0, y, HobberSkeleton.reference().nativeHobCentreZ).z;
    final a = zOf(seat.y0);
    final b = zOf(seat.y1);
    final from = Math.min(a, b);
    final to = Math.max(a, b);
    final screws = [for (y in seat.clampYs) zOf(y)];
    final lines =
      ['Spindle seat grips housing z ${from.roundTo(1)}..${to.roundTo(1)} (${(to - from).roundTo(1)} mm) of the clamping length ${SpindleHousing.CLAMP_FROM}..${SpindleHousing.CLAMP_TO} (assumed); '
      + 'BT30 cartridge; clamp screws at z ${screws.join(", ")}; rear encoder and front flange at 170..180 stay outside the clamp (axial envelope ASSUMED)'];
    if (from < SpindleHousing.CLAMP_FROM - 1e-6 || to > SpindleHousing.CLAMP_TO + 1e-6)
      throw "spindle seat leaves the housing's clamping length: " + lines.join("; ");
    if (to - from < 120) throw "spindle clamp engagement below the assumed 120 mm requirement";
    for (z in screws) {
      if (z < from || z > to) throw "spindle seat clamp screw outside the seat: " + lines.join("; ");
    }
    return lines;
  }

  /**
   * The relief in the bed casting under the spindle servo (`HobberSpindleRelief`). Checks (1) the relief's pose chain against the solved
   * machine at three joint states (servo frame within 1e-6 mm and radians), (2) the servo, with its connector envelopes, keeps the running
   * gap from the finished casting at the extreme poses including the overtravel on every axis, and (3) the casting keeps `WALL` of solid
   * material under the pocket's floor. Returns the report lines; throws with the numbers otherwise.
   */
  public static function spindleRelief(machine:FlexsplineHobber):Array<String> {
    final relief = HobberSpindleRelief.result(HobberSkeleton.reference());
    final lines = [];
    function r(v:Float, d:Int = 2):Float return Math.fround(v * Math.pow(10, d)) / Math.pow(10, d);
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    final state = model.initialState();
    final toMachine = HobberSkeleton.reference().workFrame();
    final zero = HobberSpindleRelief.motorZeroPose(HobberSkeleton.reference(), HobSpindle.MOTOR_CLOCKING);
    function analytic(x:Float, y:Float, z:Float, a:Float) return F.compose(toMachine,
      F.compose(HobberSpindleRelief.motion(HobberSkeleton.reference(), x, y, z, a), zero));
    // (1) the chain.
    final xl = machine.travel.filter(t -> t.id == "X")[0].lower;
    final xu = machine.travel.filter(t -> t.id == "X")[0].upper;
    for (s in [
      {x: xl, y: 0.0, z: 0.0, a: 0.0},
      {x: xl, y: -10.0, z: -10.0, a: 15 * Math.PI / 180},
      {x: (xl + xu) / 2, y: 7.0, z: 120.0, a: -9 * Math.PI / 180}
    ]) {
      state.setJoint("X", s.x);
      state.setJoint(FlexsplineHobber.Y, s.y);
      state.setJoint("Z", s.z);
      state.setJoint("swivel/A", s.a);
      state.forwardKinematics();
      final actual = state.worldPose("spindle/motor");
      final expected = analytic(s.x, s.y, s.z, s.a);
      var worst = 0.0;
      worst = Math.max(worst, Math.max(Math.abs(actual.x - expected.x),
        Math.max(Math.abs(actual.y - expected.y), Math.abs(actual.z - expected.z))));
      final ma = F.toRotationMatrix(actual);
      final me = F.toRotationMatrix(expected);
      for (i in 0...9) worst = Math.max(worst, Math.abs(ma[i] - me[i]));
      if (worst > 1e-6)
        throw 'spindle relief pose chain differs from the machine by ${worst} at X ${s.x}, Y ${s.y}, Z ${s.z}, A ${r(s.a * 180 / Math.PI, 1)} deg';
    }
    for (t in machine.travel) {
      if (t.id == "X"
        && t.lower < HobberScales.stroke(HobberSkeleton.reference(), "X").lower - 1e-9) {
        throw 'X lower limit ${t.lower} is below the design stroke ${HobberScales.stroke(HobberSkeleton.reference(), "X").lower} the relief is derived for';
      }
    }
    state.setJoint("X", xl);
    state.forwardKinematics();
    final cache = PosedParts();
    final members = machine.components();
    final castingPose = state.worldPose("bed/casting");
    final expectedCasting = F.compose(toMachine, HobberSkeleton.reference().foundationDatum("bed"));
    final cp = F.toRotationMatrix(castingPose);
    final ce = F.toRotationMatrix(expectedCasting);
    var offset = Math.max(Math.abs(castingPose.x - expectedCasting.x),
      Math.max(Math.abs(castingPose.y - expectedCasting.y), Math.abs(castingPose.z - expectedCasting.z)));
    for (i in 0...9) offset = Math.max(offset, Math.abs(cp[i] - ce[i]));
    if (offset > 1e-6) throw 'the bed casting is not at the bed frame the relief assumes (off by ${offset})';
    final casting = cache.posed(members.filter(m -> m.id == "bed/casting")[0].component, castingPose);
    final motor = members.filter(m -> m.id == "spindle/motor")[0].component;
    // (2) the gap at the extremes with the overtravel.
    final ot = HobberSkeleton.reference().overtravel;
    var worstGap = 1e9;
    var worstAt = "";
    final x = HobberScales.stroke(HobberSkeleton.reference(), "X");
    final y = HobberScales.stroke(HobberSkeleton.reference(), "Y");
    final z = HobberScales.stroke(HobberSkeleton.reference(), "Z");
    for (xv in [x.lower - ot, x.upper + ot]) {
      for (yv in [y.lower - ot, y.upper + ot]) {
        for (zv in [
          z.lower - ot,
          z.lower,
          0.0
        ]) {
          for (a in [
            -HobberSkeleton.reference().swivelRange,
            0.0,
            HobberSkeleton.reference().swivelRange
          ]) {
            final posed = cache.posed(motor, analytic(xv, yv, zv, a));
            final gap = posed.distance(casting);
            posed.close();
            if (gap < worstGap) {
              worstGap = gap;
              worstAt = 'X ${xv}, Y ${yv}, Z ${zv}, A ${r(a * 180 / Math.PI, 1)} deg';
            }
          }
        }
      }
    }
    if (worstGap < HobberSpindleRelief.RUNNING_GAP - 1e-6)
      throw 'spindle servo comes ${r(worstGap, 3)} mm from the bed casting at ${worstAt} (running gap ${HobberSpindleRelief.RUNNING_GAP} mm) with the relief in place';
    // (3) the wall under the floor, in the casting's frame (the casting is posed at the bed frame). With the servo standing above the
    // cartridge it never reaches the casting and there is no relief.
    if (relief == null) {
      cache.close();
      lines.push('Spindle servo (${HobSpindle.MOTOR}, connectors to LH assumed positions) stands above the cartridge and never comes within the ${HobberSpindleRelief.RUNNING_GAP} mm running gap of the bed casting: '
        + 'no relief in the casting; least gap to the finished casting over the extremes with overtravel ${r(worstGap, 2)} mm at ${worstAt}');
      return lines;
    }
    final wall = HobberCastingPockets.WALL;
    final d = HobberSkeleton.reference().foundationDimensions("bed");
    final resolvedRelief = relief;
    final slabPosed =
      materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(resolvedRelief.x0,
      resolvedRelief.x1, resolvedRelief.y0, resolvedRelief.y1,
      resolvedRelief.z0 - wall, resolvedRelief.z0),
      castingPose));
    final solid = slabPosed.intersect(casting);
    final missing = (relief.x1 - relief.x0) * (relief.y1 - relief.y0) * wall - solid.volume();
    solid.close();
    slabPosed.close();
    cache.close();
    if (missing > 1.0)
      throw 'the bed casting is not solid for ${wall} mm under the spindle relief floor (z ${relief.z0}): ${r(missing)} mm3 missing in the footprint x ${relief.x0}..${relief.x1}, y ${relief.y0}..${relief.y1}';
    lines.push('Spindle servo relief in the bed casting (${HobSpindle.MOTOR}, connectors to LH assumed positions): pocket x ${relief.x0}..${relief.x1}, y ${relief.y0}..${relief.y1} in the casting frame '
      + '(${r(relief.width, 1)} x ${r(relief.depth, 1)} mm), floor z ${relief.z0} (${r(d[2] - relief.z0, 1)} mm below the top), '
      + 'box volume ${r(relief.volume / 1000, 1)} cm3, opens through ${relief.faces.join(", ")}; set by ${relief.governing} (${relief.poses} poses); '
      + 'least gap to the finished casting over the extremes with overtravel ${r(worstGap, 2)} mm at ${worstAt}; ${wall} mm of material under the floor');
    return lines;
  }

  /** Procedures, drive sizing and strict integrity of the assembled machine; returns the number of checks. */
  public static function run(machine:FlexsplineHobber, sweep:Bool = false):Int {
    final basePresentation = materia.project.presentation.Presentations.assembled(machine.definition(), -1.1, 0.35,
      "hobber");
    final presentation:materia.presentation.AssemblyPresentation = {
      schemaVersion: basePresentation.schemaVersion,
      definition: basePresentation.definition,
      defaultView: basePresentation.defaultView,
      views: basePresentation.views,
      explode: basePresentation.explode,
      procedures: HobberAssemblyProcedures.build(machine)
    };
    materia.presentation.PresentationCodec.validate(machine.definition(), presentation);
    final moduleChecks = yModuleSeats(machine);
    final headReport = swivelLoad(machine);
    // A common translation of the entire machine cannot change head load on
    // the output face. This catches mixing posed COM with a construction datum.
    final translated:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> = [];
    for (id => pose in machine.solvedPoses()) translated.set(id, F.compose(F.translation(17, 29, 31), pose));
    if (headReport.join("\n") != swivelLoad(machine, translated).join("\n"))
      throw "head demands depend on the machine's world origin";
    final lines = v2GeometryGates(machine).concat(HobberServiceDesignChecks.run(machine)).concat(bt30(machine))
      .concat(outboard(machine)).concat(sizing(machine)).concat(scales(machine)).concat(headReport)
      .concat(zOffsetMoments(machine)).concat(spindleSeat(machine)).concat(spindleDrive(machine).lines)
      .concat(zSaddleModes(machine)).concat(spindleRelief(machine));
    final errors = newErrors(machine, sweep);
    for (line in lines) println(line);
    if (errors.length > 0) throw 'hobber strict integrity: ${errors.length} findings\n  ' + errors.join("\n  ");
    return presentation.procedures.length + lines.length + moduleChecks + 2;
  }

  /** The machine survives encode and decode with its member recipes and collision hulls. */
  public static function roundTrip(machine:FlexsplineHobber):Void {
    final rebuilt = MachineAssembly.decode(machine.encode(), HobberComponents.registry());
    if (rebuilt.components().length != machine.components().length) throw "the machine lost members in persistence";
  }

  /**
   * Drive sizing on the assembled machine at 400 W: the layout report's continuous thrust margin (rated torque, 20 % reserve,
   * 0.5 m/s2, 100 N process + 100 N friction, gravity on Z) and the full duty envelope of `LinearDriveSizing` (peak and RMS
   * torque with a 1.5 reserve, speed, inertia ratio). Returns one line per axis; throws when an axis fails.
   */
  public static function sizing(machine:FlexsplineHobber):Array<String> {
    final report = FlexsplineHobberLayoutReport.measure(machine);
    final lines:Array<String> = [];
    for (entry in report.drives) {
      final id = entry.axis;
      final members = machine.components();
      final motor = cast(members.filter(m -> m.id == HobberDrives.member(id,
        "motor"))[0].component, materia.machine.motion.ServoMotor);
      final nut = cast(members.filter(m -> m.id == HobberDrives.member(id, "nut"))[0].component,
        materia.machine.motion.BallNut);
      final lead = 0.005;
      final q = lead / (2 * Math.PI);
      final mass = entry.movingMassKg;
      final demand = materia.machine.motion.LinearDriveSizing.demand({
        massKg: mass, motors: 1, metresPerRadian: q, efficiency: nut.efficiency(), rotaryInertiaKgM2: 0.4e-4,
        acceleration: 0.5, velocity: 0.2, strokeM: if (id == "Y") 0.03 else if (id == "X") 0.095 else 0.2,
        cuttingForceN: 100, dragForceN: 100,
        gravityForceN: if (id == "Z") mass * 9.80665 else if (id == "Y") mass * 9.80665 * Math.sin(Math.PI / 12) else 0,
        rotaryDragNm: 0.1, reserve: 1.5
      }, motor.rating);
      final line =
        '$id ${motor.rating.designation}: moving ${mass.roundTo(2)} kg, thrust margin ${Math.round(entry.thrustMarginN)} N, '
        + 'peak ${demand.peakNm.roundTo(3)} N m (peak rating ${motor.rating.peakTorque}), rms ${demand.rmsNm.roundTo(3)} N m '
        + '(rated ${motor.rating.ratedTorque}), inertia ratio ${demand.inertiaRatio.roundTo(2)}, failures: ${demand.failures.join("; ")}';
      lines.push(line);
      if (demand.failures.length > 0) throw "drive sizing fails: " + line;
      if (id == "Z") {
        // The braked servo holds the axis with the power off: the brake is bound to the motor's drive and holds the screw torque of the weight.
        final brake = machine.actuatorFor("Zdrive").brake;
        final load = mass * 9.80665 * q;
        if (brake == null) throw "Z drive has no brake bound";
        if (brake.holdingEffort < 1.5 * load)
          throw 'Z brake holds ${brake.holdingEffort} N m against ${load.roundTo(3)} N m of weight';
        lines.push('Z brake: holds ${brake.holdingEffort.roundTo(2)} N m (assumed) against ${load.roundTo(3)} N m of weight, release ${brake.releaseChannel} read back on ${brake.releasedSensor}');
      }
    }
    return lines;
  }

  public static function main():Void {
    final args = std.process.Environment.arguments();
    final began = std.time.Clock.unixTime();
    if (args.contains("spindlepose")) {
      final names = [];
      final spindles:Array<HobSpindle> = [];
      for (k in 0...4) {
        names.push("k" + k);
        spindles.push(HobSpindle(null, null, k));
      }
      names.push("default");
      spindles.push(HobSpindle());
      for (i in 0...names.length) {
        final poses = spindles[i].solvedPoses();
        final m:materia.assembly.AssemblyRecord.AssemblyFrame = requirePose(poses, "motor");
        println(names[i] + " motor " + [m.x, m.y,
          m.z] + " rot " + F.toRotationMatrix(m).map(v -> v.roundTo(3)));
      }
      final spin = HobberSpindleRelief.motorZeroPose(HobberSkeleton.reference(), HobSpindle.MOTOR_CLOCKING);
      println("zero pose " + [spin.x, spin.y,
        spin.z] + " rot " + F.toRotationMatrix(spin).map(v -> v.roundTo(3)));
      if (args.length == 1) return;
    }
    if (args.contains("clocking")) {
      for (k in 0...4) {
        final r = HobberSpindleRelief.reliefFor(HobberSkeleton.reference(), k);
        println(r == null ? 'clocking $k: no relief'
          : 'clocking $k: x ${r.x0}..${r.x1} y ${r.y0}..${r.y1} floor ${r.z0} (box ${Math.round(r.volume / 1000)} cm3) faces ${r.faces.join(",")} governed by ${r.governing}');
      }
      if (args.length == 1) return;
    }
    final machine = FlexsplineHobber();
    println('machine built: ${machine.components().length} members in ${Math.round(std.time.Clock.unixTime() - began)} s (${Math.round(std.time.Clock.processCpuTime())} s CPU)');
    if (args.contains("ymodule")) {
      println("Y full-length walls: " + yModuleSeats(machine) + " checks passed");
      for (entry in machine.components()) {
        if (entry.id.startsWith("Ymodule/"))
          println(entry.id + " " + entry.component.massProperties().mass + " kg");
      }
    }
    if (args.contains("memos")) {
      for (line in materia.machine.cache.Memos.report()) println(line);
    }
    if (args.contains("procedures")) {
      final basePresentation = materia.project.presentation.Presentations.assembled(machine.definition(), -1.1, 0.35,
        "hobber");
      final presentation:materia.presentation.AssemblyPresentation = {
        schemaVersion: basePresentation.schemaVersion,
        definition: basePresentation.definition,
        defaultView: basePresentation.defaultView,
        views: basePresentation.views,
        explode: basePresentation.explode,
        procedures: HobberAssemblyProcedures.build(machine)
      };
      materia.presentation.PresentationCodec.validate(machine.definition(), presentation);
      println('procedures valid: ${[for (p in presentation.procedures) p.id].join(", ")}');
    }
    if (args.contains("sizing")) {
      for (line in sizing(machine)) println(line);
    }
    if (args.contains("scales")) {
      for (line in scales(machine)) println(line);
    }
    if (args.contains("swivel")) {
      for (line in swivelLoad(machine)) println(line);
    }
    if (args.contains("v2")) {
      for (line in v2GeometryGates(machine)) println(line);
    }
    if (args.contains("v2inventory")) {
      for (line in v2Inventory(machine)) println(line);
    }
    if (args.contains("zoffset")) {
      for (line in zOffsetMoments(machine)) println(line);
    }
    if (args.contains("servicedesign")) {
      for (line in HobberServiceDesignChecks.run(machine)) println(line);
    }
    if (args.contains("chipguards")) {
      for (line in HobberChipGuardChecks.run(machine)) println(line);
    }
    if (args.contains("motorstudy")) {
      for (line in HobberMotorStudy.run(machine)) println(line);
    }
    if (args.contains("outboard")) {
      for (line in outboard(machine)) println(line);
    }
    if (args.contains("bt30")) {
      for (line in bt30(machine)) println(line);
    }
    if (args.contains("spindleseat")) {
      for (line in spindleSeat(machine)) println(line);
    }
    if (args.contains("roundtrip")) {
      roundTrip(machine);
      println("round trip ok");
    }
    if (args.contains("spindledrive")) {
      for (line in spindleDrive(machine).lines) println(line);
    }
    if (args.contains("zsaddle")) {
      for (line in zSaddleModes(machine)) println(line);
    }
    if (args.contains("spindlerelief")) {
      for (line in spindleRelief(machine)) println(line);
    }
    if (args.contains("nutblocks")) {
      for (d in HobberDrives.all(HobberSkeleton.reference()).filter(axis -> axis.id != "Y")) {
        final nut = materia.machine.motion.BallNut();
        final b = HobberDrives.nutBlock(d, nut);
        final pose = HobberDrives.nutBlockPose(d, nut);
        function w(x:Float, y:Float, z:Float) {
          final p = F.transformPoint(pose, x, y, z);
          return [p.x.roundTo(1), p.y.roundTo(1), p.z.roundTo(1)];
        }
        println('${d.id}: block ${b.width} x ${b.thickness} x ${b.length}, centre height ${b.centreHeight}, base xs ${b.baseHoleXs()}, base depth ${b.baseDepth}');
        println('  flange holes ${[for (h in nut.mountingHoles()) [h.x.roundTo(1), h.y.roundTo(1)]]}, tap drill ${nut.mountingTapDrill()}, flange dia ${nut.flangeDiameter}, bolt circle ${nut.boltCircleDiameter}');
        println('  world: origin ${w(0, 0, 0)} x ${w(1, 0, 0)} y ${w(0, 1, 0)} z ${w(0, 0, 1)} base centre ${w(0, -b.centreHeight, b.thickness / 2)}');
      }
    }
    if (args.contains("tooling")) HobberAssemblyTooling.check(machine);
    if (args.contains("bellows-travel")) {
      // Expand only the validation snapshot to the declared Z overtravel.
      // The machine's operating limits and its saved design remain unchanged.
      final record = machine.describe();
      for (i in 0...record.mechanical.joints.length) {
        final j = record.mechanical.joints[i];
        if (j.id == "Z") {
          final limits = j.limits;
          record.mechanical.joints[i] = {
            id: j.id,
            type: j.type,
            role: j.role,
            parent: j.parent,
            parentConnector: j.parentConnector,
            child: j.child,
            childConnector: j.childConnector,
            axis: j.axis,
            limits: {
              lower: HobberSkeleton.reference().zBellowsLowerLimit(),
              upper: HobberSkeleton.reference().zBellowsUpperLimit(),
              velocity: limits.velocity,
              effort: limits.effort,
              overtravel: limits.overtravel,
              acceleration: limits.acceleration,
              jerk: limits.jerk,
              rackingTolerance: limits.rackingTolerance,
              assumptions: limits.assumptions,
              detents: limits.detents,
              rest: limits.rest
            },
            defaultValue: j.defaultValue,
            closureTolerance: j.closureTolerance,
            driven: j.driven,
            includePath: j.includePath,
            passive: j.passive,
            stop: j.stop,
            biasForce: j.biasForce
          };
        }
      }
      final copy = MachineAssembly.fromDescription(record, HobberComponents.registry());
      final states:Array<Map<String, Float>>= [];
      final x = machine.travel.filter(t -> t.id == "X")[0];
      final y = machine.travel.filter(t -> t.id == "Y")[0];
      for (xx in [x.lower, x.upper]) {
        for (yy in [y.lower, y.upper]) {
          for (zz in [
            HobberSkeleton.reference().zBellowsLowerLimit(),
            HobberSkeleton.reference().zBellowsUpperLimit()
          ]) {
            for (a in [
              -HobberSkeleton.reference().swivelRange,
              0.0,
              HobberSkeleton.reference().swivelRange
            ]) {
              states.push(["X" => xx, FlexsplineHobber.Y => yy, "Z" => zz, FlexsplineHobber.A => a]);
            }
          }
        }
      }
      final report = AssemblyIntegrity.check(copy, {
        sweepStates: states,
        runningGap: 2.0,
        processContacts: machine.processContacts(),
        serviceProcedures: [],
        fasteners: false
      });
      final own = [for (e in report.errors()) if (e.message.contains("Zbellows")) e];
      for (e in report.errors()) println(e.code + " " + e.message);
      println('ZB travel: ${states.length} specified poses including Z overtravel; ${own.length} Z-bellows errors; ${report.errors().length} whole-machine findings (Y fit remains an LM5 gate).');
      if (own.length > 0) throw "Z bellows travel interference";
    }
    if (args.contains("bellows")) {
      final contacts = machine.processContacts();
      for (line in zBellowsTools(machine)) println(line);
      println('Z bellows: ${machine.zBellows.length} covers; actual-solid internal overlap gate PASS at travel/overtravel limits and zero. ${contacts.length} declared process/internal pairs.');
      for (c in machine.zBellows)
        println('${c.id}: stroke ${c.plan.stroke}, compressed ${c.plan.compressed}, space ${c.plan.space}, levels ${c.plan.levels}, end height ${c.plan.shape.hostMax}; all product values ASSUMED custom RFQ.');
    }
    if (args.contains("crash")) {
      for (line in HobberCrashProtection.report(machine)) println(line);
    }
    if (args.contains("fasteners")) {
      println(hobber.HobberCarriageStockCheck.report(HobberSkeleton.reference()));
      for (line in HobberFastenerChecks.report(machine)) println(line);
    }
    var checkedIntegrity:Null<Array<String>> = null;
    if (args.contains("fastenerfit")) {
      final report = AssemblyIntegrity.fasteners(machine, integrityOptions(machine, false));
      for (item in report.diagnostics.items) {
        if (item.code == "fasteners.edge-support")
          println(item.code + " " + item.message);
      }
      for (e in report.errors()) println(e.code + " " + e.message);
      println('fastener fit: ${report.errors().length} errors');
      for (item in report.diagnostics.items) {
        if (item.code == "fasteners.edge-support"
          && (item.message.contains("Ymodule/") || item.message.contains("ZdriveFloatingBar"))) {
          throw "Made Y module edge support: " + item.message;
        }
      }
      report.require();
    }
    if (args.contains("integrity")) {
      final errors = integrity(machine, args.contains("sweep"));
      checkedIntegrity = errors;
      final counts = Map<String, Int>();
      for (error in errors) {
        final code = error.split(" ")[0];
        counts.set(code, (counts.exists(code) ? counts.get(code) : 0) + 1);
      }
      for (code => count in counts) println('$code: $count');
      for (error in errors) println("  " + error);
      println('integrity: ${errors.length} errors in ${Math.round(std.time.Clock.unixTime() - began)} s');
      if (errors.length > 0) std.process.Environment.exit(1);
    }
    // Service reports the declared paths without changing the machine.
    if (args.contains("coverfit")) {
      for (line in coverFit(machine)) println(line);
    }
    if (args.contains("service")) {
      for (line in service(machine, checkedIntegrity)) println(line);
    }
  }
}
