import hobber.HobberComponents;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.JointFasteners;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.ScrewLinearModule;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.ScrewLinearModulePart;
import materia.machine.motion.ScrewLinearModuleSpec;
import materia.machine.motion.SealedScaleData;
import materia.machine.testing.SupplierCadAvailability;

class ScrewLinearModuleChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  // ASSUMED AF3 key: D3.5, 5.5 mm exposed leg, 90 mm reach along travel.
  static function scaleAccess(axis:ScrewLinearModule):Void {
    final derived = axis.derivedFasteners();
    if (derived == null) throw "Missing scale hardware";
    final poses = axis.solvedPoses();
    final cache = PosedParts();
    var count = 0;
    for (joint in derived.joints) {
      if (joint.clampedMember == "scaleHead") {
        final host = axis.component(joint.receivingMember);
        final face = host.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0];
        final receivingPose = poses.get(joint.receivingMember);
        if (receivingPose == null) throw 'Missing pose for ${joint.receivingMember}';
        final frame = F.compose(receivingPose, face.frame);
        for (volume in joint.volumes) {
          if (volume.access) {
            for (targetIndex => hole in joint.hostHoles) {
              final stub = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cylinderZ(1.75,
                volume.to - ScrewLinearModuleSpec.KEY_LEG, volume.to, hole.x, hole.y), frame));
              final elbow = F.transformPoint(frame, hole.x, hole.y, volume.to - ScrewLinearModuleSpec.KEY_LEG);
              final handle =
                materia.machine.component.PartRecordings
                .evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(elbow.x,
                elbow.y, elbow.z), materia.cad.modeling.Vector(-1, 0, 0), 1.75, 0, 90));
              for (tool in [stub, handle]) {
                final box = PosedParts.boxOf(tool);
                for (other in axis.components()) {
                  final pose = poses.get(other.id);
                  if (pose == null) throw 'Missing pose for ${other.id}';
                  if (PosedParts.apart(box, cache.box(other.component, pose), 0)) continue;
                  final part = cache.posed(other.component, pose);
                  final common = part.intersect(tool);
                  final overlap = common.volume();
                  common.close();
                  part.close();
                  check(overlap < 0.001, "Scale head key clears " + other.id);
                }
                for (otherJoint in derived.joints) {
                  final receiving = axis.component(otherJoint.receivingMember);
                  final otherFace = receiving.fasteningFaces().filter(f -> f.id == otherJoint.receivingFace)[0];
                  final otherReceivingPose = poses.get(otherJoint.receivingMember);
                  if (otherReceivingPose == null) throw 'Missing pose for ${otherJoint.receivingMember}';
                  final otherFrame = F.compose(otherReceivingPose, otherFace.frame);
                  for (physical in otherJoint.volumes) {
                    if ((switch physical.name {
                      case "head" | "head washer" | "nut" | "nut washer": true;
                      default: false;
                    })) {
                      for (index => atHole in otherJoint.hostHoles) {
                        if (otherJoint.id == joint.id && index == targetIndex) continue;
                        final hardware =
                          materia.machine.component.PartRecordings
                          .evaluate(b -> b.placeFrame(b.cylinderZ(physical.diameter
                          / 2, physical.from, physical.to, atHole.x, atHole.y), otherFrame));
                        if (!PosedParts.apart(box, PosedParts.boxOf(hardware), 0)) {
                          final common = tool.intersect(hardware);
                          final overlap = common.volume();
                          common.close();
                          check(overlap < 0.001, "Head key clears hardware " + otherJoint.id);
                        }
                        hardware.close();
                      }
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
    check(count == 2, "Two serviceable scale head screws");
    final port = F.compose(axis.spec.scalePose(), axis.spec.scaleHousing.connector("air").frame);
    final direction = F.transformVector(port, 0, 0, 1);
    final air =
      materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(port.x,
      port.y, port.z), materia.cad.modeling.Vector(direction.x, direction.y, direction.z), 7, 0, 35));
    final airBox = PosedParts.boxOf(air);
    for (other in axis.components()) {
      if (other.id != "scaleHousing") {
        final pose = poses.get(other.id);
        if (pose == null) throw 'Missing pose for ${other.id}';
        if (PosedParts.apart(airBox, cache.box(other.component, pose), 0)) continue;
        final part = cache.posed(other.component, pose);
        final common = part.intersect(air);
        final overlap = common.volume();
        common.close();
        part.close();
        check(overlap < 0.001, "ASSUMED D14 air-fitting tool clears " + other.id);
      }
    }
    air.close();
    cache.close();
  }
  public static function main():Void run(std.process.Environment.arguments());

  public static function run(?requested:Array<String>):Void {
    if (!SupplierCadAvailability.hasHzMotion(["M60D-BK12-C", "BF12"], "ScrewLinearModuleChecks")
      || !SupplierCadAvailability.hasHg(["HGH15CA"], "ScrewLinearModuleChecks")) {
      return;
    }
    HobberComponents.install();
    final filter = requested ?? [];
    var selected = 0;
    for (size in [
      {profile: "HGH15CA", stroke: 20.0, spacing: 150.0, blocks: 80.0},
      {profile: "HGH15CA", stroke: 30.0, spacing: 150.0, blocks: 80.0}
    ]) {
      if (filter.length == 0
        || filter.contains("stroke=" + materia.machine.component.Dimension.format(size.stroke))) {
        selected++;
        final spec = size.stroke == 30 ? hobber.HobberSkeleton.reference().moduleSpec()
          : ScrewLinearModuleSpec(size.profile, size.stroke, size.spacing, size.blocks);
        final host = ScrewLinearModulePart(spec.values().setToken("role", "carriage"));
        final axis = ScrewLinearModule(spec, null, host);
        check(axis.component("carriage") == host, "Containing machine supplies its carriage interface");
        check(axis.validate().length == 0, "Module assembly validation");
        final fasteners = axis.deriveFasteners();
        check(!fasteners.diagnostics.hasErrors(), "Joint-derived module hardware");
        check([for (method in axis.alignment()) method].length == fasteners.joints.length,
          "Every module joint declares alignment");
        for (step in axis.assemblySteps()) {
          check(step.parts.length > 0 && step.tools.length > 0 && step.measurement.length > 0,
            "Assembly step declares parts tools and measurement");
          for (id in step.parts) check(axis.component(id) != null, "Assembly step references a modelled part: " + id);
        }
        // Match-pins are installer holes: verify the chosen sites in the bought feet.
        final pinPoses = axis.solvedPoses();
        final pinCache = PosedParts();
        defer pinCache.close();
        for (id in ["motorMount", "floatingBearing"]) {
          final pinPose = pinPoses.get(id);
          if (pinPose == null) throw 'Missing pose for $id';
          final resolvedPinPose = pinPose;
          final component = axis.component(id);
          final foot = pinCache.posed(component, resolvedPinPose);
          for (face in component.pinnedFaces()) {
            for (hole in face.holes) {
              final probe =
                materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.subtract(b.cylinderZ(face.diameter
                / 2 + 1, spec.supportLift + 0.05, face.depth - 0.05, hole.x, hole.y),
                b.cylinderZ(face.diameter / 2 + 0.01, spec.supportLift, face.depth + 1, hole.x, hole.y)),
                F.compose(resolvedPinPose, face.frame)));
              final material = foot.intersect(probe);
              final share = material.volume() / probe.volume();
              check(share > 0.99999, 'Match-pin bearing material in $id at ${hole.x},${hole.y}: $share');
              material.close();
              probe.close();
            }
          }
          foot.close();
        }
        // The virtual foot joint includes packing: subtract it for actual foot bearing.
        for (joint in fasteners.dowels) {
          if (joint.memberA == "motorMount" || joint.memberB == "motorMount") {
            final actualA = joint.engagementA - (joint.memberA == "motorMount" ? spec.supportLift : 0);
            final actualB = joint.engagementB - (joint.memberB == "motorMount" ? spec.supportLift : 0);
            final load = axis.loads({peak: 1000.0, momentary: 2000.0}).filter(l -> l.label == "Fixed screw support")[0];
            final result = materia.machine.assembly.JointSlip.check(load, [], [{
              id: joint.id,
              diameter: joint.diameter,
              engagement: Math.min(actualA, actualB),
              points: [for (p in joint.worldHoles) materia.machine.assembly.JointSlip.SlipPoint(p.x, p.y, p.z)]
            }])[0];
            check(result.peakFactor >= materia.machine.assembly.JointSlip.PEAK_FACTOR,
              "Fixed support pins pass with packing excluded from bearing engagement");
            final momentary = result.momentaryFactor;
            check(momentary != null && momentary >= materia.machine.assembly.JointSlip.MOMENTARY_FACTOR,
              "Fixed support pins pass peak motor thrust with actual foot engagement");
            println('Packed support pin actual foot engagement ' + Math.min(actualA,
              actualB) + ' mm; bearing factors ' + result.peakFactor + ' / ' + momentary + ' (strengths ASSUMED).');
          }
        }
        axis.checkJointLoads(axis.loads({peak: 1000.0, momentary: 2000.0}));
        var normalFactor = Math.POSITIVE_INFINITY;
        var crashFactor = Math.POSITIVE_INFINITY;
        var scaleFactor = Math.POSITIVE_INFINITY;
        for (slip in fasteners.slips) {
          normalFactor = Math.min(normalFactor, slip.peakFactor);
          final momentary = slip.momentaryFactor;
          if (momentary != null) crashFactor = Math.min(crashFactor, momentary);
          if (slip.label.startsWith("Scale ")) scaleFactor = Math.min(scaleFactor, slip.peakFactor);
        }
        println('Joint slip minimum factors normal $normalFactor / momentary $crashFactor; scale-only normal $scaleFactor (20/40 N ASSUMED).');
        for (finding in fasteners.diagnostics.items) println(finding.code + " " + finding.message);
        println('Module ${size.profile} stroke ${size.stroke}: screw ${spec.screwLength}, rail ${spec.railLength}, walls ${spec.wallWidth} x ${spec.wallHeight}, carriage plane ${spec.carriageBottom()}, ${fasteners.count()} screws / ${fasteners.dowelCount()} pins.');
        final report = AssemblyIntegrity.check(axis, {
          strict: true,
          runningGap: 2.0,
          fittedBefore: axis.fittingOrder(),
          processContacts: axis.stopContacts()
        });
        for (finding in report.diagnostics.items) println(finding.code + " " + finding.message);
        check([for (finding in report.diagnostics.items) if (finding.code == "fasteners.edge-support") finding].length
          == 0, "Made module parts pass edge support");
        check(report.errors().length == 0, "Module integrity/clearance/fastener access");
        scaleAccess(axis);
        if (size.stroke <= 20) {
          final rotated = AxisBuilder();
          rotated.include("module", axis, F.fromRotationMatrix(0, 0, 0, [0.0, -1, 0, 1, 0, 0, 0, 0, 1]));
          final removal = AssemblyIntegrity.service(rotated, {serviceProcedures: ["module/motor"]});
          check(removal.errors().length == 0, "Rotated module motor withdraws along its included axis");
        }
        final fit = axis.scaleAdjustment();
        check(fit.normalFit >= fit.normalStack, "Head fitting covers ASSUMED normal stack");
        check(fit.gapAdjustment >= fit.gapStack, "Head gap setting covers ASSUMED lateral stack");
        check(axis.hasPort("position-feedback"), "Sealed scale BiSS feedback exposed");
        check(spec.scaleHousing.measuringLength >= size.stroke + 2 * spec.overtravel, "Scale window covers overtravel");
        final lengths = SealedScaleData.series("JFT-40").lengths;
        check([for (length in lengths) if (length < spec.scaleHousing.measuringLength
          && length >= size.stroke + 2 * spec.overtravel) length].length == 0, "Smallest standard measuring length");
        println('Scale ML ${spec.scaleHousing.measuringLength}, housing ${spec.scaleHousing.overallLength()}, outside wall ${spec.wallWidth} x ${spec.wallHeight}, head normal stack ${fit.normalStack} / fit +/-${fit.normalFit}, gap stack ${fit.gapStack} / adjustment +/-${fit.gapAdjustment} mm; stack assumptions unqualified.');
        final cache = PosedParts();
        final carriage = axis.component("nutCarrier");
        for (role in ["stopFront", "stopRear"]) {
          final coordinate = (role.startsWith("stopFront") ? -1 : 1) * (size.stroke / 2 + spec.overtravel);
          final moving = cache.posed(carriage, F.translation(coordinate, 0, 0));
          final fixed = cache.posed(axis.component(role), F.identity());
          check(moving.shape.distance(fixed.shape) < 0.001, "Hard stop contact at overtravel: " + role);
          final common = moving.intersect(fixed);
          check(common.volume() < 0.001, "Stop has no penetration: " + role);
          common.close();
          moving.close();
          fixed.close();
        }
        check(axis.components().count(m -> m.id.startsWith("wall")) == 2,
          "Two structural side walls");
        for (id in ["wallLeft", "wallRight"]) {
          final wall = axis.component(id).geometry();
          final bounds = PosedParts.boxOf(wall);
          wall.close();
          check(Math.abs(bounds.minX - spec.baseMin) < 0.001 && Math.abs(bounds.maxX - spec.baseMax) < 0.001,
            "Walls span full body length");
        }
        final floor = axis.component("base").geometry();
        for (offset in [-spec.stroke / 2 - spec.overtravel, 0.0, spec.stroke / 2 + spec.overtravel]) {
          final probe = materia.machine.component.PartRecordings.evaluate(b -> b.translate(b.block(1, 1, 0.25),
            spec.centre + offset, 0, spec.baseThickness - 0.5));
          final common = floor.intersect(probe);
          check(common.volume() > 0.2499, "Full floor thickness under the nut-carrier travel; no relief pocket");
          common.close();
          probe.close();
        }
        floor.close();
        // Packing is an intermediate clamped layer: inspect its real bolt lands too.
        for (support in ["fixed", "floating"]) {
          final pad = axis.component(support == "fixed" ? "fixedPad" : "floatingPad").geometry();
          for (h in spec.drive.seatHoles(spec.axis(), spec.screwLength)) {
            if (h.support == support && h.kind == "tapped") {
              final thread = h.thread;
              if (thread == null) throw "Missing seat hole thread";
              final bolt = materia.machine.standard.SocketHeadCapScrew.catalog().get(thread);
              final ring =
                materia.machine.component.PartRecordings
                .evaluate(b -> b.subtract(b.cylinderZ(JointFasteners.EDGE_DIAMETERS
                * bolt.diameter, spec.baseThickness + 0.01, spec.baseThickness + 0.21, h.position.x, h.position.y),
                b.cylinderZ(bolt.clearanceMedium / 2 + 0.01, spec.baseThickness, spec.baseThickness + 1, h.position.x,
                h.position.y)));
              final supported = pad.intersect(ring);
              check(supported.volume() / ring.volume() > 0.99999,
                "Support pad has the required 1.5d clearance-hole land");
              supported.close();
              ring.close();
            }
          }
          pad.close();
        }
        for (id in ["fixedPad", "floatingPad"]) {
          final pad = axis.component(id).geometry();
          final bounds = PosedParts.boxOf(pad);
          pad.close();
          check(Math.abs(bounds.maxZ - bounds.minZ - 2) < 1e-6, "Matched 2 mm screw-support pad");
        }
        for (member in axis.components()) {
          check(!member.id.startsWith("riser")
            && !member.id.startsWith("lip") && !member.id.startsWith("retainer"),
            "No replaced v1 parts");
        }
        cache.close();
        final rebuilt = MachineAssembly.decode(axis.encode());
        check(rebuilt.components().length == axis.components().length, "Module round trip");
        check(rebuilt.components().filter(m -> m.id == "scaleHousing")[0].component.values().number("mountSpacer") == 7,
          "Scale housing packing survives persistence");
        check(axis.component("scaleSpacerFront").bom.partNumber == axis.component("scaleSpacerRear").bom.partNumber,
          "Both scale spacers are one manufactured part design");
        for (id in ["motorMount", "floatingBearing"]) {
          check(rebuilt.components().filter(m -> m.id
            == id)[0].component.values().number("footSpacer") == 2, "Support clamp packing survives persistence");
        }
        var savedPinEnds = 0;
        for (member in rebuilt.components()) {
          for (face in member.component.pinnedFaces()) {
            savedPinEnds +=
              face.holes.length;
          }
        }
        check(savedPinEnds == 2 * fasteners.dowelCount(),
          "Both ends of every match-pin survive snapshot and persistence");
        final model = materia.cad.modeling.AssemblyModel("mm");
        axis.addTo(model, "");
        final state = model.initialState();
        final line = state.worldConnector("scaleHousing", "axis");
        final mount = state.worldConnector("carriage", "interface");
        println('Scale Abbe from carriage interface: ${Math.abs(line.y-mount.y)} across / ${Math.abs(line.z-mount.z)} normal mm; cable R${SealedScaleData.CABLE_BEND_RADIUS}.');
        final overDefinition = model.definition("physical-overtravel");
        for (i in 0...overDefinition.joints.length) {
          final joint = overDefinition.joints[i];
          if (joint.id == "travel") {
            final l = joint.limits;
            overDefinition.joints[i] = {
              id: joint.id,
              type: joint.type,
              role: joint.role,
              parent: joint.parent,
              parentConnector: joint.parentConnector,
              child: joint.child,
              childConnector: joint.childConnector,
              axis: joint.axis,
              limits: {
                lower: -size.stroke / 2 - spec.overtravel,
                upper: size.stroke / 2 + spec.overtravel,
                velocity: l.velocity,
                effort: l.effort,
                overtravel: l.overtravel,
                acceleration: l.acceleration,
                jerk: l.jerk,
                rackingTolerance: l.rackingTolerance,
                assumptions: l.assumptions,
                detents: l.detents,
                rest: l.rest
              },
              defaultValue: joint.defaultValue,
              closureTolerance: joint.closureTolerance,
              driven: joint.driven,
              includePath: joint.includePath,
              passive: joint.passive,
              stop: joint.stop,
              biasForce: joint.biasForce
            };
          }
        }
        final overState = materia.cad.modeling.AssemblyState(overDefinition);
        for (endpoint in [-size.stroke / 2 - spec.overtravel, size.stroke / 2 + spec.overtravel]) {
          overState.setJoint("travel", endpoint);
          overState.forwardKinematics();
          final reading = overState.worldPose("scaleHousing").x - overState.worldPose("scaleHead").x;
          check(reading >= spec.scaleHousing.startOffset() - 1e-7 && reading <= spec.scaleHousing.startOffset()
            + spec.scaleHousing.measuringLength + 1e-7, "Actual head stays inside reading window through overtravel");
        }
        for (x in [-size.stroke / 2, size.stroke / 2]) {
          state.setJoint("travel", x);
          state.forwardKinematics();
          check(Math.abs(state.worldPose("carriage").x - x) < 1e-7, "Carriage follows module travel");
        }
        axis.place("test-driver",
          MotorDriver("GENERIC-400V-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(5), 1,
          materia.machine.control.power.DcVoltage(565)), F.translation(1000, 1000, 1000));
        axis.place("test-supply",
          materia.machine.control.power.ThreePhaseRectifier(materia.machine.control.power.AcMains(ThreePhase,
          materia.machine.control.power.AcRmsVoltage(400), 50), materia.machine.control.power.DcCurrent(40), 1, 240,
          120, 100, 15000),
          F.translation(1500, 1000, 1000));
        axis.exposePort("test-mains", "test-supply", "mains");
        axis.connectPorts("test-power", "test-supply", "power1", "test-driver", "power");
        axis.addMotor("test-drive", "screw-turn", "motor", "test-driver", 1);
        final controlled = materia.cad.modeling.AssemblyModel("mm");
        axis.addTo(controlled, "");
        final definition = controlled.definition("dual-loop");
        final encoders = definition.encoders;
        if (encoders == null) throw "Missing encoders";
        check([for (encoder in encoders) if (encoder.id == "position" && encoder.joint == "travel") encoder]
          .length == 1, "Independent load position encoder");
        check([for (encoder in encoders) if (encoder.id == "test-drive.encoder"
          && encoder.joint == "screw-turn") encoder].length == 1, "Native motor velocity feedback survives load scale");
        println(axis.stockAcceptance());
      }
    }
    check(selected > 0, "Requested module size exists");
    println('ScrewLinearModuleChecks: $assertions assertions passed');
  }
}
