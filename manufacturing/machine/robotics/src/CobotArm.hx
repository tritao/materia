package materia.machine.robotics;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.PowerSupply;
import materia.machine.standard.SocketHeadCapScrew;

/** Offset six-axis arm assembled from source modules and the published class DH
 * geometry. Zero is the DH zero pose. The control hardware is offboard and is
 * excluded from the arm's stated mechanical mass.
 */
class CobotArm extends MachineAssembly {
  public final reference:CobotReference.CobotReferenceRow;
  public final modules:Array<CobotJoint>;
  public final links:Array<MachineComponent>;
  public final baseFlange:RobotFlange;
  public final toolFlange:RobotFlange;
  public final tool:Null<EndEffector>;

  function drawing(role:String):String {
    final namespace = switch cls {
      case Reach500: "CB500";
      case Reach850: "CB850";
      case Reach900: "CB900";
      case Reach1300: "CB1300";
    };
    return namespace + "-" + role.toUpperCase();
  }

  public function new(public final cls:CobotClass, ?armTool:ArmTool) {
    super();
    reference = CobotReference.of(cls);
    modules = [];
    links = [];
    baseFlange = RobotFlange(63);
    for (i in 0...6) {
      modules.push(CobotJoint(reference.modules[i],
        reference.speeds[i],
        i == 0 ? baseFlange.pilotHeight : 0,
        i >= 1,
        true));
    }
    toolFlange = RobotFlange(50);
    addComponent("baseFlange", baseFlange, AssemblyFrames.translation(0, 0, baseFlange.thickness));
    addMemberConnector("baseFlange", "moduleSeat", AssemblyFrames.axial(0, 0, 0));
    addMemberConnector("baseFlange", "floor", AssemblyFrames.axial(0, 0, -baseFlange.thickness));
    addComponent("joint1", modules[0]);
    addMate("base-joint1", "fixed", "baseFlange", "moduleSeat", "joint1", "stator");
    for (i in 0...6) {
      final d = reference.d[i] - (i == 5 ? toolFlange.thickness : 0);
      final linkId = 'link${i + 1}';
      final link:MachineComponent = if (i == 0 || i == 3 || i == 4) CobotWristLink(drawing(linkId),
        d,
        reference.alpha[i],
        modules[i],
        modules[i + 1]) else if (i == 5) CobotToolLink(drawing(linkId),
        reference.d[i],
        modules[i],
        toolFlange) else CobotArmLink(drawing(linkId),
        reference.a[i],
        d,
        modules[i],
        modules[i + 1]);
      links.push(link);
      final jointId = 'j${i + 1}';
      final moduleId = 'joint${i + 1}';
      addComponent(linkId, link);
      addMateOnAxis(jointId,
        "revolute",
        moduleId,
        "rotor",
        linkId,
        "start",
        {
          axis: AssemblyVector(0, 1, 0),
          value: 0,
          limits: {lower: -2 * Math.PI, upper: 2 * Math.PI, velocity: null, effort: null}
        });
      if (i < 5) {
        addComponent('joint${i + 2}', modules[i + 1]);
        addMate('$linkId-next', "fixed", linkId, "end", 'joint${i + 2}', "stator");
      } else {
        addComponent("toolFlange", toolFlange);
        addMemberConnector("toolFlange", "back", AssemblyFrames.axial(0, 0, -toolFlange.thickness));
        addMate("tool-flange", "fixed", linkId, "end", "toolFlange", "back");
      }
      {
        final rotorId = if (i == 0) "shoulderRotor" else if (i < 3) 'armRotor${i + 1}' else 'wristRotor${i + 1}';
        addComponent(rotorId, CobotWristRotor(drawing(rotorId), modules[i], i == 5 ? CobotToolLink.CLOCKING : 0));
        addMate('$rotorId-mount', "fixed", linkId, "start", rotorId, "face");
      }
      for (side in (i == 5 ? ["input"] : ["input", "output"])) {
        for (bolt in 1...CobotWristMount.COUNT + 1) {
          final id = (if (i == 0) "shoulderBolt" else if (i < 3) 'armBolt${i + 1}' else 'wristBolt${i + 1}')
            + '-${side}-$bolt';
          addComponent(id, SocketHeadCapScrew.metric("M4", CobotWristLink.HUB_DEPTH + CobotWristMount.ENGAGEMENT));
          addMate('$id-mount', "fixed", linkId, '${side}Bolt$bolt', id, "head");
        }
      }
      if (i == 1 || i == 2) {
        final shell = link as? CobotArmLink ?? throw Exception('Expected CobotArmLink for link ${i + 1}');
        final coverId = 'linkCover${i + 1}';
        final gasketId = 'linkGasket${i + 1}';
        addComponent(coverId, CobotLinkCover(drawing(coverId), shell.serviceLength, shell.serviceWidth));
        addComponent(gasketId, CobotLinkCover(drawing(gasketId), shell.serviceLength, shell.serviceWidth, true));
        addMate('$coverId-mount', "fixed", linkId, "service", coverId, "back");
        addMate('$gasketId-mount', "fixed", linkId, "service", gasketId, "back");
        for (bolt in 1...5) {
          final id = '${coverId}Bolt$bolt';
          addComponent(id, SocketHeadCapScrew.metric("M3", 8));
          addMate('$id-mount', "fixed", coverId, 'bolt$bolt', id, "head");
        }
      }
      final gearboxId = 'gearbox${i + 1}';
      modules[i].gearbox.includedInPurchase(modules[i].bom.partNumber);
      addComponent(gearboxId, modules[i].gearbox);
      addMate('$gearboxId-mount', "fixed", moduleId, "gearheadSeat", gearboxId, "input");
    }
    // The supply and drives are offboard service hardware. Put them beyond
    // the published arm reach, rather than in the robot's swept workspace.
    final serviceX = reference.reach + 2 * baseFlange.flangeDiameter;
    addComponent("powerSupply",
      PowerSupply(materia.machine.control.power.DcVoltage(48), materia.machine.control.power.DcCurrent(150), 6, 240,
      120, 100, 6000),
      AssemblyFrames.translation(serviceX, -180, 0));
    for (i in 0...6) {
      final driverId = 'driver${i + 1}';
      final moduleId = 'joint${i + 1}';
      final jointId = 'j${i + 1}';
      addComponent(driverId,
        MotorDriver("GENERIC-LV-SERVO-AMP", modules[i].driverCurrent),
        AssemblyFrames.translation(serviceX, i * 80, 0));
      connectPorts('$driverId-power', "powerSupply", 'power${i + 1}', driverId, "power");
      addMotor('drive_$jointId', jointId, moduleId, driverId, 0.5, {gearbox: 'gearbox${i + 1}'});
      addEncoder('encoder_$jointId', jointId, moduleId, 'drive_$jointId');
    }
    if (armTool == null) {
      tool = null;
    }
    else {
      final builtTool = armTool.build(toolFlange);
      tool = builtTool;
      include("tool", builtTool);
      final mount = builtTool.mountReference();
      addMate("tool-mount", "fixed", "toolFlange", "face", "tool/" + mount.instanceId, mount.connectorName);
      armTool.expose(this);
    }
    exposeConnector("floor", "baseFlange", "floor");
    exposeConnector("toolFace", "toolFlange", "face");
  }

  /** Add the provisional wrist socket explicitly; existing arms retain their service layout. */
  public function installToolService(spec:ToolServiceSpec):ToolServiceModule return CobotToolServices.install(this,
    spec);

  /** The moving mechanics and base plate, excluding offboard control hardware and a tool. */
  public function armMass():Float {
    var mass = baseFlange.massProperties().mass + toolFlange.massProperties().mass;
    for (module in modules) mass += module.massProperties().mass + module.gearbox.massProperties().mass;
    for (link in links) mass += link.massProperties().mass;
    for (entry in components()) {
      if (entry.id.startsWith("toolService") || entry.id.startsWith("wristBolt")
        || entry.id.startsWith("wristRotor") || entry.id.startsWith("armRotor") || entry.id.startsWith("armBolt")
        || entry.id.startsWith("shoulder") || entry.id.startsWith("linkCover")
        || entry.id.startsWith("linkGasket")) {
        mass += entry.component.massProperties().mass;
      }
    }
    return mass;
  }

  /** Holding torque about each mechanical joint axis, including a point payload
   * at the flange. The assembly supplies every downstream mass and centre.
   * Values are signed N m; positions in the CAD state are millimetres.
   */
  public function holdingTorques(state:materia.cad.modeling.AssemblyState, payloadKg:Float):Array<Float> {
    if (payloadKg < 0 || !Math.isFinite(payloadKg)) throw "Payload needs a finite nonnegative mass";
    final parents = Map<String, String>();
    for (joint in state.definition.joints) {
      if (joint.role
        == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) {
        parents.set(joint.child,
          joint.parent);
      }
    }
    final result:Array<Float> = [];
    for (i in 0...6) {
      final root = 'link${i + 1}';
      final frame = state.worldConnector('joint${i + 1}', "rotor");
      final axis = AssemblyFrames.transformVector(frame, 0, 1, 0);
      final tip = state.worldPose("toolFlange");
      var torque = 9.81 * payloadKg * ((tip.x - frame.x) * axis.y - (tip.y - frame.y) * axis.x) / 1000;
      for (entry in components()) {
        var ancestor:Null<String> = entry.id;
        while (ancestor != null && ancestor != root) ancestor = parents.get(ancestor);
        if (ancestor == null) continue;
        final mass = entry.component.massProperties();
        final centre = mass.centreOfMass;
        final point = AssemblyFrames.transformPoint(state.worldPose(entry.id), centre.x, centre.y, centre.z);
        torque += 9.81 * mass.mass * ((point.x - frame.x) * axis.y - (point.y - frame.y) * axis.x) / 1000;
      }
      result.push(torque);
    }
    return result;
  }

  /** A conventional elbow-down pose with a vertical tool axis. */
  public function ready():Array<Float> return [0, -Math.PI / 2, Math.PI / 2, -Math.PI / 2, -Math.PI / 2, 0];
}
