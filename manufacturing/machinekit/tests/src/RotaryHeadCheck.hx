import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import machinekit.gantry.Gantry;
import machinekit.gantry.GantrySpec;
import machinekit.gantry.GantrySpec.GantryHead;
import machinekit.gantry.RotaryHead;
import machinekit.gantry.RotaryHead.CHead;
import machinekit.gantry.RotaryHead.CaHead;
import machinekit.motion.MotorDriver;
import machinekit.motion.PowerSupply;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;

class RotaryHeadCheck {
  static function near(value:Float, expected:Float,
      message:String):Void if (Math.abs(value - expected) > 1e-7) throw '$message: $value, expected $expected';

  static function powered(head:RotaryHead):MachineAssembly {
    final machine = MachineAssembly();
    machine.addComponent("supply",
      PowerSupply(machinekit.motion.ServoMotor.LOW_VOLTAGE_BUS,
      machinekit.power.DcCurrent(20),
      head.rotaryJoints.length,
      120,
      60,
      30,
      head.regenerativePower),
      AssemblyFrames.translation(-300, 0, 0));
    machine.include("head", head);
    final drivers:Array<String> = [];
    for (index in 0...head.rotaryJoints.length) {
      final id = 'driver$index';
      machine.addComponent(id,
        MotorDriver("GENERIC-SERVO-AMP", head.driverPhaseCurrent),
        AssemblyFrames.translation(-250, index * 80, 0));
      machine.connectPorts('power$index', "supply", 'power${index + 1}', id, "power");
      drivers.push(id);
    }
    head.bindDrives(machine, "head", drivers);
    final model = AssemblyModel();
    machine.addTo(model, "");
    final actuators = model.definition().actuators;
    if (actuators == null) throw "Head drives are missing from the assembly export";
    if (actuators.length != head.rotaryJoints.length) throw "Each head joint must have its own derived drive";
    for (actuator in actuators) {
      if (actuator.drive != "servo" || !(actuator.maxEffort > 0)
        || !(actuator.maxRate > 0)) {
        throw "Head limits must come from servo and gearbox ratings";
      }
    }
    return machine;
  }

  public static function run():Void {
    final c = CHead();
    powered(c);
    var state = AssemblyState(c.definition());
    final zeroPin = AssemblyFrames.transformVector(state.worldConnector("outputFlange", "face"), 1, 0, 0);
    state.setJoint("c", Math.PI / 2);
    var face = state.worldConnector("outputFlange", "face");
    near(face.z, c.flangeZero.z, "C rotation keeps flange height");
    final pin = AssemblyFrames.transformVector(face, 1, 0, 0);
    near(pin.x, -zeroPin.y, "C rotates the locating pin X");
    near(pin.y, zeroPin.x, "C rotates the locating pin Y");
    final ca = CaHead();
    powered(ca);
    state = AssemblyState(ca.definition());
    state.setJoint("a", Math.PI / 4);
    state.setJoint("c", Math.PI / 2);
    face = state.worldConnector("outputFlange", "face");
    near(face.x, RotaryHead.A_REACH / Math.sqrt(2), "C carries the tilted flange X");
    near(face.y, 0, "C carries the tilted flange Y");
    near(face.z, RotaryHead.A_AXIS + RotaryHead.A_REACH / Math.sqrt(2), "A pivots around its shaft");
    final normal = AssemblyFrames.transformVector(face, 0, 1, 0);
    near(normal.x, 1 / Math.sqrt(2), "CA flange normal X");
    near(normal.y, 0, "CA flange normal Y");
    near(normal.z, 1 / Math.sqrt(2), "CA flange normal Z");
    stopGeometry(ca);
    integratedHeads();
    println("Rotary heads: C/CA FK, gearbox drives and physical tilt stops passed");
  }

  static function integratedHeads():Void {
    final plain = Gantry(GantrySpec(300, 300, 150));
    for (selection in [GantryHead.C, GantryHead.CA]) {
      final gantry = Gantry(GantrySpec(300,
        300,
        150,
        null,
        null,
        null,
        true,
        "MGN12C",
        23,
        "HFS5-4040",
        "HFS5-4040",
        false,
        selection,
        0.5,
        machinekit.motion.ServoMotor.LOW_VOLTAGE_BUS));
      final head = gantry.head;
      if (head == null || head.hasTilt != (selection == GantryHead.CA)) throw "GantrySpec selects its rotary head";
      final flange = gantry.connector("toolFlange");
      if (flange.instanceId != "head/outputFlange"
        || flange.connectorName != "face") {
        throw "The tool must use the head's output flange";
      }
      final model = AssemblyModel();
      gantry.addTo(model, "");
      final definition = model.definition();
      if (definition.actuators == null || definition.actuators.length
        != 4 + head.rotaryJoints.length) {
        throw "The rotary head and every translational motor need a cabinet drive";
      }
      for (actuator in definition.actuators) {
        if (actuator.joint.startsWith("head/") && (!(actuator.maxRate
          > 0) || !(actuator.maxEffort > 0))) {
          throw "Integrated head limits come from its drive ratings";
        }
      }
      final state = AssemblyState(definition);
      final zero = state.worldConnector("head/outputFlange", "face");
      near(zero.z, plain.flangeZero.z, "Frame elevation preserves the tool's nominal Z envelope");
      for (x in [0.0, 300.0]) {
        for (y in [0.0, 300.0]) {
          for (z in [0.0, 150.0]) {
            state.setJoint("x", x);
            state.setJoint("y", y);
            state.setJoint("z", z);
            state.setJoint("head/c", Math.PI / 2);
            if (head.hasTilt) state.setJoint("head/a", Math.PI / 4);
            final face = state.worldConnector("head/outputFlange", "face");
            near(face.z,
              zero.z - z + (head.hasTilt ? RotaryHead.A_REACH * (1 - 1 / Math.sqrt(2)) : 0),
              "XYZ carries the rotating tool in Z");
            final origin = state.worldPose("head/mount");
            near(origin.x, x, "X carries the complete head");
            near(origin.y, gantry.flangeZero.y + y, "Y carries the complete head");
          }
        }
      }
      headClearance(gantry, state);
      final report = gantry.check();
      report.throwIfErrors();
    }
  }

  /** Solid checks at XYZ corners and both rotary cable limits. */
  static function headClearance(gantry:Gantry, state:AssemblyState):Void {
    final head:RotaryHead = gantry.head ?? throw Exception("Missing head");
    final parts = PosedParts();
    final carriers = [
      "frameFront",
      "frameBack",
      "frameLeft",
      "frameRight",
      "beam",
      "railX",
      "zColumn",
      "railZ",
      "xCarriage",
      "zCarriage"
    ];
    final moving = [for (member in gantry.components()) if (member.id.startsWith("head/")) member];
    defer parts.close();
    for (x in [0.0, 300.0]) {
      for (y in [0.0, 300.0]) {
        for (z in [0.0, 150.0]) {
          state.setJoint("x", x);
          state.setJoint("y", y);
          state.setJoint("z", z);
          for (c in [-Math.PI, 0.0, Math.PI]) {
            for (a in (head.hasTilt ? [-Math.PI / 2, 0.0, Math.PI / 2] : [0.0])) {
              state.setJoint("head/c", c);
              if (head.hasTilt) state.setJoint("head/a", a);
              for (member in moving) {
                for (id in carriers) {
                  final overlap = parts.overlap(member.component,
                    state.worldPose(member.id),
                    gantry.component(id),
                    state.worldPose(id));
                  if (overlap > 1e-3) throw 'Head collision ${member.id}/$id at $x,$y,$z C=$c A=$a: $overlap mm³';
                }
              }
            }
          }
        }
      }
    }
  }

  static function stopGeometry(head:CaHead):Void {
    final a = head.rotaryJoints[1];
    if (a.hardStop == null || a.hardStop <= a.upper) throw "Cable-limited A travel needs clearance before its stop";
    final hardStop:Float = a.hardStop;
    final definition = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(head.definition()));
    for (i in 0...definition.joints.length) {
      final joint = definition.joints[i];
      if (joint.id == "a") {
        final l = joint.limits;
        definition.joints[i] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: {
            lower: -hardStop - 0.05,
            upper: hardStop + 0.05,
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
    final state = AssemblyState(definition);
    final parts = PosedParts();
    defer parts.close();
    for (side in [-1, 1]) {
      for (outside in [false, true]) {
        state.setJoint("a", side * (outside ? hardStop + 0.02 : a.upper));
        final flange = parts.posed(head.flange, state.worldPose("outputFlange"));
        final id = side > 0 ? "aStopNegative" : "aStopPositive";
        final stop = parts.posed(head.component(id), state.worldPose(id));
        final common = flange.intersect(stop);
        final overlap = common.volume();
        common.close();
        flange.close();
        stop.close();
        if (outside ? overlap <= 1e-3 : overlap
          > 1e-3) {
          throw 'Tilt stop geometry disagrees with travel: side=$side outside=$outside overlap=$overlap';
        }
      }
    }
  }

  static function main():Void run();
}
