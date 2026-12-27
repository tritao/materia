import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.MachineAssemblyDescription;
import machinekit.assembly.MachineAssemblyDescription.SavedValue;
import machinekit.assembly.Transmission;
import machinekit.component.Same;
import machinekit.document.MachineAssemblyDocuments;
import machinekit.motion.LeadScrew;
import machinekit.motion.LeadScrewNut;
import machinekit.motion.LeadScrewThread;
import machinekit.motion.MotorDriver;
import machinekit.motion.NemaStepper;
import machinekit.robotics.RobotFlange;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.wire.JsonWire;

/** Motors, drivers and trip switches as saved with an assembly, and the electrical sizing they give. */
class MachineAssemblyDriveTests {
  public static function tripSwitchRoundTrip():Void {
    machinekit.robotics.RoboticsComponents.registerDefault();
    var inner = new MachineAssembly();
    inner.addComponent("base", new RobotFlange(50));
    var slider = new RobotFlange(50);
    var collision = machinekit.component.CollisionHullFacet.fromBoxes([
      [-20, -20, 0, -10, 20, 5],
      [10, -20, 0, 20, 20, 5]
    ]);
    @:privateAccess slider.addFacet(collision);
    inner.addComponent("slider", slider);
    inner.addMateOnAxis("slide",
      "prismatic",
      "base",
      "face",
      "slider",
      "face",
      new AssemblyVector(1, 0, 0),
      0,
      {lower: 0, upper: 10, velocity: null, effort: null, overtravel: 2, rackingTolerance: 0.5});
    var state = new AssemblyState(inner.definition());
    var trigger = state.worldConnector("slider", "face");
    var axis = AssemblyFrames.transformVector(state.worldConnector("base", "face"), 1, 0, 0);
    var contact = new machinekit.motion.LimitSwitch();
    var trip = contact.connector("trip").frame;
    var basePose = AssemblyFrames.identity();
    var pose = new AssemblyFrame(trigger.x - axis.x - trip.x, trigger.y - axis.y - trip.y, trigger.z - axis.z - trip.z,
      basePose.qx, basePose.qy, basePose.qz, basePose.qw);
    inner.addComponent("switch", contact, pose);
    inner.addTripSwitch("home", "slide", "switch", {instanceId: "slider", connectorName: "face"}, -1);
    inner.addSwitch("in-window", "slide", {lower: 0, upper: 1, velocity: null, effort: null});
    var outer = new MachineAssembly();
    outer.include("axis", inner);
    var saved = outer.describe();
    if (saved.machine.switches.length != 0
      || saved.subassemblies.length != 1 || saved.subassemblies[0].machine.switches[0].joint != "slide"
      || saved.mechanical.switches != null) {
      throw "Trip switches must be saved locally in their owning machine level";
    }
    var restored = MachineAssembly.decode(outer.encode());
    var flat = restored.definition();
    var sliderDefinition = [for (entry in flat.definitions) if (entry.collisionHulls != null) entry][0];
    if (materia.project.CanonicalJson.write(sliderDefinition.collisionHulls)
      != materia.project.CanonicalJson.write(collision.hulls)) {
      throw "Authored collision pieces must survive nested assembly round trip";
    }
    var switches = flat.switches;
    if (switches == null || switches.length != 1
      || switches[0].id != "axis/home" || switches[0].part != "axis/switch" || Math.abs(switches[0].trip + 1)
      > 1e-9) {
      throw "Nested trip switch references and geometry must survive wire round trip";
    }
    if (restored.describe().subassemblies[0].machine.sensors.length
      != 1) {
      throw "Window sensors must coexist with geometry trip switches";
    }
    var model = new AssemblyModel();
    restored.addTo(model, "machine");
    var exported = model.definition().switches;
    if (exported == null
      || exported[0].joint != "machine/axis/slide") {
      throw "Trip switch export must map the containing model prefix";
    }
  }

  /** A stepper's actuator comes from its ratings and supply, and follows the motor part. */
  public static function motorsDriveJoints():Void {
    machinekit.robotics.RoboticsComponents.registerDefault();
    function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-12):Void if (!(Math.abs(actual
      - expected) < tolerance)) throw '$what: $actual, expected $expected';
    var genericServo = machinekit.motion.ServoMotor.model("GENERIC-SERVO-50W");
    var genericActuator = genericServo.actuator("generic", "joint", 24, 0.5);
    if (genericActuator.assumed == null
      || !genericActuator.assumed.contains("servo ratings")) {
      throw "Generic servo ratings must say they are assumed";
    }
    var statedServo = new machinekit.motion.ServoMotor(genericServo.rating);
    if (statedServo.actuator("stated",
      "joint", 24, 0.5).assumed != null) {
      throw "Explicit servo ratings must retain their stated basis";
    }
    var motor = NemaStepper.frame(23);
    // 1.26 N m holding; on 24 V its 2.5 mH winding passes rated 2.8 A up to 24 / (50 x 2.5 mH x 2.8 A).
    var corner = 24 / (50 * 2.5e-3 * 2.8);
    near(motor.pullOutTorque(corner / 2, 24), 1.26, "below the corner speed a stepper pulls its holding torque");
    near(motor.pullOutTorque(2 * corner, 24), 0.63, "above it, its torque falls as 1 / speed");
    near(motor.usableTorque(), 0.63, "half the holding torque is the usable torque");
    near(motor.usableSpeed(24), 2 * corner, "and it holds that up to twice the corner speed");
    near(motor.usableSpeed(48), 4 * corner, "a higher supply keeps the torque to a higher speed");
    if (NemaStepper.frame(23, 70).rating() != null) throw "A generic-length motor has no rating";
    // A Tr10 x 2 thread with a 0.1 friction nut passes about 40% of the motor's work to the nut.
    var thread = new LeadScrewThread(MetricTrapezoidal, 10, 2);
    near(thread.efficiency(), 0.403, "a Tr10 x 2 screw is about 40% efficient", 0.002);
    near(thread.efficiency(0), 1, "a frictionless screw is lossless", 1e-12);
    if (!(new LeadScrewThread(MetricTrapezoidal,
      10, 2, 4).efficiency() > thread.efficiency())) {
      throw "A steeper lead is more efficient";
    }

    var assembly = new MachineAssembly();
    assembly.addComponent("base", new RobotFlange(50));
    assembly.addComponent("slider", new RobotFlange(50));
    assembly.addComponent("motor", motor);
    assembly.addComponent("screw", new LeadScrew(thread, 100));
    assembly.addComponent("nut", new LeadScrewNut(thread));
    assembly.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", new AssemblyVector(0, 1, 0));
    assembly.addMateOnAxis("turn", "continuous", "base", "face", "screw", "input", new AssemblyVector(0, 1, 0));
    assembly.addTransmission("lead", "slide", "turn", Transmission.LeadScrew("screw", "nut"), Same);
    assembly.addComponent("driver",
      new MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16,
      new machinekit.power.DcVoltage(24)));
    assembly.addMotor("drive", "turn", "motor", "driver");
    function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
      var model = new AssemblyModel("mm");
      machine.addTo(model, "");
      return model.definition("motorised");
    }
    function actuatorsOf(targetDef:materia.assembly.AssemblyDefinition):Array<materia.assembly.AssemblyDefinition.AssemblyActuator> {
      var actuators = targetDef.actuators;
      if (actuators == null) throw "The assembly has no actuators";
      return actuators;
    }
    function efficiencyOf(targetDef:materia.assembly.AssemblyDefinition):Float {
      var couplings = targetDef.couplings;
      if (couplings == null || couplings.length != 1) throw "The assembly has no coupling";
      var efficiency = couplings[0].efficiency;
      if (efficiency == null) throw "The coupling has no efficiency";
      return efficiency;
    }
    var built = definition(assembly);
    var actuators = actuatorsOf(built);
    if (actuators.length != 1 || actuators[0].joint != "turn") throw "The motor drives its joint";
    var rotor = actuators[0].rotorInertia;
    near(actuators[0].maxEffort, 0.63, "the actuator gets the usable torque");
    near(actuators[0].maxRate, 2 * corner, "and the usable speed");
    near(rotor ?? 0, 3.0e-5, "and the rotor's inertia");
    var steps = actuators[0].fullStepsPerRevolution;
    near(steps ?? 0, 200, "and 200 full steps a turn from its 1.8 degree step");
    if (actuators[0].microsteps != 16
      || actuators[0].maxStepRate != 200000) {
      throw "The actuator must carry its driver setting and step-input ceiling";
    }
    function driverChanged(current:Float, voltage:Float, microsteps:Int):MachineAssembly {
      var baseDescription:MachineAssemblyDescription =
        JsonWire.decode<MachineAssemblyDescription>(JsonWire.encode(assembly.describe())).unwrap();
      var dm = baseDescription.machine;
      var updatedDescription:MachineAssemblyDescription = {schemaVersion: baseDescription.schemaVersion,
        mechanical: baseDescription.mechanical,
        subassemblies: baseDescription.subassemblies,
        machine: {members: [for (member in dm.members) member.occurrence
        != "driver" ? member : {occurrence: member.occurrence, source: switch member.source {
          case Typed(id, values):
            Typed(id, [for (entry in values) {name: entry.name, value: switch entry.name {
              case "current":
                SavedValue.Number(current);
              case "voltage":
                SavedValue.Number(voltage);
              case "microsteps":
                SavedValue.Integer(microsteps);
              default:
                entry.value;
            }
            }]);
          case other:
            other;
        }
      }],
        memberConnectors: dm.memberConnectors,
        connectorExposures: dm.connectorExposures,
        portConnections: dm.portConnections,
        portExposures: dm.portExposures,
        transmissions: dm.transmissions,
        beltPaths: dm.beltPaths,
        motors: dm.motors,
        encoders: dm.encoders,
        bomExtras: dm.bomExtras,
        cylinders: dm.cylinders,
        sensors: dm.sensors,
        switches: dm.switches,
        designRequirements: dm.designRequirements,
        counterbalances: dm.counterbalances,
        switchSources: dm.switchSources}};
      return MachineAssembly.fromDescription(updatedDescription);
    }
    var derated = actuatorsOf(definition(driverChanged(1.4, 24, 32)))[0];
    near(derated.maxEffort, 0.315, "half driver current halves usable holding torque");
    near(derated.maxRate, 4 * corner, "half driver current raises the reactance corner");
    if (derated.microsteps != 32
      || derated.maxStepRate != 200000) {
      throw "Editing a driver must rebuild its actuator settings";
    }
    var higherVoltage = actuatorsOf(definition(driverChanged(2.8, 48, 16)))[0];
    near(higherVoltage.maxRate, 4 * corner, "driver voltage rebuilds the torque-speed curve");
    near(higherVoltage.maxEffort, 0.63, "voltage does not change holding torque");
    var deratedTorqueSpeed = derated.torqueSpeed;
    if (deratedTorqueSpeed == null) throw "Missing torque-speed curve";
    var changedCurve = robotkit.model.TorqueSpeedCurve.unflatten(deratedTorqueSpeed);
    near(changedCurve.torqueAt(0), 0.63, "the derated curve scales its holding torque");
    near(changedCurve.torqueAt(4 * corner), 0.315, "the curve and planning limits agree after derating");
    var prefixed = new MachineAssembly();
    prefixed.include("unit", driverChanged(1.4, 24, 32));
    var prefixedMotor = actuatorsOf(definition(prefixed))[0];
    if (prefixedMotor.id != "unit/drive"
      || prefixedMotor.microsteps != 32) {
      throw "Included motor and driver references must retain their prefix";
    }
    near(prefixedMotor.maxEffort, derated.maxEffort, "inclusion resolves the same current-limited torque");
    var rejectedDriver = false;
    try assembly.addMotor("bad-driver", "turn", "motor", "base") catch (_:Exception) rejectedDriver = true;
    if (!rejectedDriver) throw "A non-driver member cannot supply an actuator";
    assembly.addComponent("wrong-family",
      new MotorDriver("GENERIC-SERVO-AMP",
      new machinekit.power.PhaseRmsCurrent(1),
      1,
      new machinekit.power.DcVoltage(24)));
    rejectedDriver = false;
    try assembly.addMotor("bad-family", "turn", "motor",
      "wrong-family") catch (error:Exception) rejectedDriver = '$error'.contains("different drive families");
    if (!rejectedDriver) throw "Motor and driver families must match";
    rejectedDriver = false;
    try driverChanged(3, 24, 16) catch (_:Exception) rejectedDriver = true;
    if (!rejectedDriver) throw "Driver current above the motor's rating must be rejected";
    if (actuatorsOf(definition(assembly)).length
      != 1) {
      throw "Rejected bindings must leave the original actuator intact";
    }
    near(efficiencyOf(built), thread.efficiency(), "the lead screw's coupling carries its efficiency");
    var stepper = actuators[0];
    if (stepper.drive != "stepper") throw "A NEMA motor's actuator is a stepper drive";
    var holding = stepper.holdingTorque, curve = stepper.torqueSpeed;
    if (holding == null || curve == null) throw "A stepper's actuator has no pull-out curve";
    near(holding, 1.26, "a stepper records its holding torque");
    var pullOut = robotkit.model.TorqueSpeedCurve.unflatten(curve);
    near(pullOut.torqueAt(corner / 2), 1.26, "its curve holds the holding torque below the corner speed");
    near(pullOut.torqueAt(2 * corner), 0.63, "and the usable torque at the usable speed");
    near(pullOut.torqueAt(4 * corner), 0.315, "and falls as 1 / speed beyond");
    near(pullOut.torqueAt(1.8 * corner),
      motor.pullOutTorque(1.8 * corner, 24),
      "within 1% of the motor's pull-out torque between points",
      0.01 * 1.26);
    near(pullOut.torqueAt(7 * corner), motor.pullOutTorque(7 * corner, 24), "including the tail", 0.01 * 1.26);
    // A servo part drives a joint the same way, through the MotorDrive hook: its peak torque and maximum speed
    // are what a planner relies on, and its rated torque bounds the average.
    var servoMachine = new MachineAssembly();
    servoMachine.addComponent("base", new RobotFlange(50));
    servoMachine.addComponent("servo", new TestServo());
    servoMachine.addMateOnAxis("turn", "continuous", "base", "face", "servo", "shaft", new AssemblyVector(0, 1, 0));
    servoMachine.addComponent("driver",
      new MotorDriver("GENERIC-LV-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(40)));
    servoMachine.addComponent("supply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(48),
      new machinekit.power.DcCurrent(40),
      1,
      120,
      60,
      30,
      1000));
    servoMachine.connectPorts("servo-power", "supply", "power1", "driver", "power");
    servoMachine.addMotor("servo-drive", "turn", "servo", "driver");
    var servoActuator = actuatorsOf(definition(servoMachine))[0];
    if (servoActuator.drive != "servo") throw "A servo part's actuator is a servo drive";
    near(servoActuator.maxEffort, 1.9, "a servo's usable effort is its peak torque");
    near(servoActuator.maxRate, 500, "and its usable rate its maximum speed");
    var ratedTorque = servoActuator.ratedTorque,
      encoder = servoActuator.encoderCounts,
      servoSteps = servoActuator.fullStepsPerRevolution;
    near(ratedTorque ?? 0, 0.64, "its rated torque is kept");
    if (encoder != null
      || servoActuator.encoder != "servo-drive.encoder") {
      throw "A servo's intrinsic encoder must be an actual sensor";
    }
    var intrinsic = definition(servoMachine).encoders;
    if (intrinsic == null || intrinsic.length != 1
      || intrinsic[0].counts != 4096) {
      throw "A servo's intrinsic sensor must retain its encoder counts";
    }
    if (servoSteps != null) throw "A servo has no full steps";
    // A shaft encoder on the servo's back shaft is its feedback: the actuator points at it and holds no count of its own,
    // and a linear scale on a rail's carriage joint is a separate, load-side encoder. Both come back from a saved description.
    servoMachine.addComponent("encoder", new machinekit.motion.ShaftEncoder(4096));
    servoMachine.addMate("encoder-mount", "fixed", "servo", "shaft", "encoder", "mount");
    servoMachine.addEncoder("servo-drive.encoder", "turn", "encoder", "servo-drive");
    var feedback = definition(servoMachine);
    var encoders = feedback.encoders;
    if (encoders == null || encoders.length != 1) throw "The assembly records its encoder";
    if (encoders[0].joint != "turn" || encoders[0].kind != "incremental" || encoders[0].counts != 4096
      || encoders[0].index != true) {
      throw "A shaft encoder records its kind, counts and index on its joint";
    }
    var feedbackActuator = actuatorsOf(feedback)[0];
    if (feedbackActuator.encoder != "servo-drive.encoder" || feedbackActuator.encoderCounts
      != null) {
      throw "The motor it reads points at the encoder and holds no count of its own";
    }
    // A wired encoder can use the intrinsic sensor's conventional id. Later feedback keeps it as a sensor.
    servoMachine.addComponent("second-encoder", new machinekit.motion.ShaftEncoder(8192));
    servoMachine.addMate("second-encoder-mount", "fixed", "servo", "shaft", "second-encoder", "mount");
    servoMachine.addEncoder("alternate-feedback", "turn", "second-encoder", "servo-drive");
    var rewired = definition(servoMachine);
    if (rewired.encoders == null || rewired.encoders.length != 2 || actuatorsOf(rewired)[0].encoder
      != "alternate-feedback") {
      throw "Rewiring must retain the previous explicitly wired sensor, even with the intrinsic id";
    }
    // A closed-loop stepper: the same encoder on a NEMA motor's joint, which comes back from a saved description.
    var closed = new MachineAssembly();
    closed.addComponent("base", new RobotFlange(50));
    closed.addComponent("motor", motor);
    closed.addComponent("encoder", new machinekit.motion.ShaftEncoder(1024, false, false));
    closed.addMateOnAxis("turn", "continuous", "base", "face", "motor", "shaftAxis", new AssemblyVector(0, 1, 0));
    closed.addMate("encoder-mount", "fixed", "motor", "mountFace", "encoder", "mount");
    closed.addComponent("driver",
      new MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16,
      new machinekit.power.DcVoltage(24)));
    closed.addMotor("closed-drive", "turn", "motor", "driver");
    closed.addEncoder("closed-encoder", "turn", "encoder", "closed-drive");
    MachineAssemblyDescriptionTests.roundTrip(closed, "closed-loop stepper", false);
    var closedDefinition = definition(closed);
    var closedEncoders = closedDefinition.encoders;
    if (closedEncoders == null || closedEncoders[0].counts != 1024
      || closedEncoders[0].index == true) {
      throw "A shaft encoder without an index records none";
    }
    if (actuatorsOf(closedDefinition)[0].encoder
      != "closed-encoder") {
      throw "A stepper's encoder is recorded on its actuator";
    }
    var bindingDocument = new Document();
    var bindingRoot = MachineAssemblyDocuments.defineAssembly(bindingDocument, closed);
    var bindingReopened = DocumentCodec.decode(DocumentCodec.encode(bindingDocument), false, false);
    var restoredBinding = MachineAssemblyDocuments.rebuildAssembly(bindingReopened.element(bindingRoot.id));
    var restoredDefinition = definition(restoredBinding);
    if (JsonWire.encode(restoredDefinition.actuators) != JsonWire.encode(closedDefinition.actuators)
      || JsonWire.encode(restoredDefinition.encoders) != JsonWire.encode(closedDefinition.encoders)) {
      throw "Document load must recompile the motor and retain its wired encoder binding";
    }
    bindingReopened.close();
    bindingDocument.close();
    var railed = new MachineAssembly();
    railed.addComponent("base", new RobotFlange(50));
    railed.addComponent("slider", new RobotFlange(50));
    railed.addComponent("scale", new machinekit.motion.LinearScale(300, 200, true, false));
    railed.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", new AssemblyVector(0, 1, 0));
    railed.addMate("scale-mount", "fixed", "base", "face", "scale", "mount");
    railed.addEncoder("scale-encoder", "slide", "scale");
    var scaleEncoders = definition(railed).encoders;
    if (scaleEncoders == null
      || scaleEncoders.length != 1 || scaleEncoders[0].kind != "absolute" || scaleEncoders[0].counts != 200
      || scaleEncoders[0].index == true) {
      throw "A linear scale records absolute counts per millimetre and no index";
    }
    MachineAssemblyDescriptionTests.roundTrip(railed, "rail with a linear scale", false);
    // A nested assembly's encoders keep their prefix and their motor's.
    var host = new MachineAssembly();
    host.addComponent("floor", new RobotFlange(50));
    host.include("cell", closed);
    var hosted = definition(host).encoders;
    if (hosted == null || hosted.length != 1 || hosted[0].id != "cell/closed-encoder"
      || hosted[0].joint != "cell/turn" || actuatorsOf(definition(host))[0].encoder
      != "cell/closed-encoder") {
      throw "An included assembly's encoder is prefixed with it";
    }
    var rejected = false;
    try railed.addEncoder("bad", "slide", "base") catch (_:Exception) rejected = true;
    if (!rejected) throw "A part that is not an encoder cannot read a joint";
    // Rebuilt with the NEMA 17 in the motor's place, the actuator follows the motor.
    var baseDescription:MachineAssemblyDescription =
      JsonWire.decode<MachineAssemblyDescription>(JsonWire.encode(assembly.describe())).unwrap();
    var dm = baseDescription.machine;
    var description:MachineAssemblyDescription = {schemaVersion: baseDescription.schemaVersion,
      mechanical: baseDescription.mechanical,
      subassemblies: baseDescription.subassemblies,
      machine: {members: [for (member in dm.members) switch member.occurrence {
        case "motor":
          {occurrence: member.occurrence, source: switch member.source {
            case Typed(id, values):
              Typed(id,
                [for (value in values) value.name != "model" ? value : {
                  name: "model",
                  value: SavedValue.Token("17HS19-1684S1")
                }]);
            case other:
              other;
          }
          };
        case "driver":
          {occurrence: member.occurrence, source: switch member.source {
            case Typed(id, values):
              Typed(id,
                [for (entry in values) entry.name != "current" ? entry : {
                  name: "current",
                  value: SavedValue.Number(1.68)
                }]);
            case other:
              other;
          }
          };
        case _:
          member;
      }],
        memberConnectors: dm.memberConnectors,
        connectorExposures: dm.connectorExposures,
        portConnections: dm.portConnections,
        portExposures: dm.portExposures,
        transmissions: dm.transmissions,
        beltPaths: dm.beltPaths,
        motors: dm.motors,
        encoders: dm.encoders,
        bomExtras: dm.bomExtras,
        cylinders: dm.cylinders,
        sensors: dm.sensors,
        switches: dm.switches,
        designRequirements: dm.designRequirements,
        counterbalances: dm.counterbalances,
        switchSources: dm.switchSources}};
    var rebuilt = definition(MachineAssembly.fromDescription(description));
    var rebuiltSteps = actuatorsOf(rebuilt)[0].fullStepsPerRevolution;
    near(rebuiltSteps ?? 0, 200, "a rebuilt motor keeps its steps");
    near(actuatorsOf(rebuilt)[0].maxEffort, 0.225, "a rebuilt motor's actuator follows the motor part");
    near(efficiencyOf(rebuilt), thread.efficiency(), "and the screw keeps its efficiency");
  }

  public static function electricalSizing():Void {
    var mains = new machinekit.power.AcMains(ThreePhase, new machinekit.power.AcRmsVoltage(400), 50);
    var rectifier = new machinekit.power.ThreePhaseRectifier(mains,
      new machinekit.power.DcCurrent(20),
      4,
      240,
      120,
      100,
      8000);
    var dc = rectifier.outputRating("power1");
    if (Math.abs(dc.voltage.volts() - 565.685424949238) > 1e-9
      || dc.current.amps() != 20) {
      throw "The 400 V three-phase rectifier lost its DC bus or current rating";
    }
    var rectifierType = rectifier.componentType();
    if (rectifierType == null) throw "The rectifier needs a saved component recipe";
    var restoredSource = rectifierType.create(rectifier.values()).electricalSource();
    if (restoredSource == null || Math.abs(restoredSource.outputRating("power4").voltage.volts() - dc.voltage.volts())
      > 1e-9) {
      throw "Rectifier reconstruction lost the explicit AC-to-DC conversion";
    }
    var wrongMains = false;
    try {
      new machinekit.power.ThreePhaseRectifier(new machinekit.power.AcMains(SinglePhase,
        new machinekit.power.AcRmsVoltage(230), 50),
        new machinekit.power.DcCurrent(20));
    } catch (_:Exception) {
      wrongMains = true;
    }
    if (!wrongMains) throw "A three-phase rectifier accepted single-phase mains";
    var highMotor = machinekit.motion.ServoMotor.model("GENERIC-HV-SERVO-750W");
    var highDriver = new MotorDriver("GENERIC-400V-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(20));
    var highLoad = new machinekit.motion.ServoElectricalLoad(highMotor.actuator("hv", "hv", dc.voltage.volts(), 0.5),
      highMotor.rating.electrical,
      highDriver);
    highLoad.check(highDriver, dc.voltage, "hv");
    MotorDriver.validateVoltage(highDriver.rating, dc.voltage);
    var wrongBus = false;
    try MotorDriver.validateVoltage(highDriver.rating, new machinekit.power.DcVoltage(310));
    catch (_:Exception) {
      wrongBus = true;
    }
    if (!wrongBus) throw "A 400 V class amplifier accepted a 200 V class DC bus";
    var lowVoltage = machinekit.motion.ServoMotor.model("GENERIC-LV-SERVO-200W");
    var lowDriver = new MotorDriver("GENERIC-LV-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(25));
    var lowLoad = new machinekit.motion.ServoElectricalLoad(lowVoltage.actuator("lv", "lv", 48, 0.5),
      lowVoltage.rating.electrical,
      lowDriver);
    lowLoad.check(lowDriver, new machinekit.power.DcVoltage(48), "lv");
    var lowType = lowVoltage.componentType();
    if (lowType == null) throw "The low-voltage winding needs a saved catalogue recipe";
    var restoredLow = lowType.create(lowVoltage.values()).motorDrive();
    if (restoredLow == null) throw "Rebuilding the low-voltage catalogue motor lost its drive";
    var restoredWinding:Null<machinekit.motion.ServoElectricalRating> = restoredLow.electricalRating();
    if (restoredWinding == null || restoredWinding.backEmfConstant != lowVoltage.rating.electrical.backEmfConstant)
      throw "Rebuilding the low-voltage catalogue motor changed its winding";
    var lowRejected = false;
    try {
      lowLoad.check(new MotorDriver("GENERIC-LV-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(5)),
        new machinekit.power.DcVoltage(48),
        "lv");
    } catch (_:Exception) {
      lowRejected = true;
    }
    if (!lowRejected || lowLoad.peakPower > 800 || lowLoad.regenerativePower
      > 600.000001) {
      throw "The 48 V reference winding lost its amplifier, loss or regenerative requirements";
    }
    function definition(assembly:MachineAssembly):materia.assembly.AssemblyDefinition {
      var model = new AssemblyModel("mm");
      assembly.addTo(model, "");
      return model.definition("electrical-bank");
    }
    function bank(current:Float, regeneration:Float):MachineAssembly {
      var assembly = new MachineAssembly();
      assembly.addComponent("base", new RobotFlange(50));
      assembly.addComponent("supply",
        new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(310),
        new machinekit.power.DcCurrent(current),
        2,
        120,
        60,
        30,
        regeneration));
      for (i in 0...2) {
        var id = 'motor$i', driver = 'driver$i';
        assembly.addComponent(id, machinekit.motion.ServoMotor.model("GENERIC-SERVO-400W"));
        assembly.addComponent(driver,
          new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(10)));
        assembly.connectPorts('power$i', "supply", 'power${i + 1}', driver, "power");
        assembly.addMateOnAxis('turn$i', "continuous", "base", "face", id, "shaftAxis", new AssemblyVector(0, 1, 0));
        assembly.addMotor(id, 'turn$i', id, driver);
      }
      return assembly;
    }
    for (bad in [{current: 6.0, regeneration: 3000.0}, {current: 12.0, regeneration: 0.0}]) {
      var rejected = false;
      try {
        definition(bank(bad.current, bad.regeneration));
      } catch (_:Exception) {
        rejected = true;
      }
      if (!rejected) throw "A shared supply accepted excessive servo power or regeneration";
    }
    var good = definition(bank(12, 3000));
    if (good.actuators == null || good.actuators.length != 2) throw "A correctly sized servo bank lost a drive";
    var motor = machinekit.motion.ServoMotor.model("GENERIC-SERVO-750W");
    var driver = new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(10));
    var load = new machinekit.motion.ServoElectricalLoad(motor.actuator("z", "z", 310, 0.5),
      motor.rating.electrical,
      driver);
    var undercurrent = false, undervoltage = false;
    try {
      load.check(driver, new machinekit.power.DcVoltage(310), "z");
    } catch (_:Exception) {
      undercurrent = true;
    }
    try {
      load.check(new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(20)),
        new machinekit.power.DcVoltage(48),
        "z");
    } catch (_:Exception) {
      undervoltage = true;
    }
    if (!undercurrent || !undervoltage) throw "Servo winding current and back-EMF constraints were not enforced";
    var noRoot = false;
    try {
      new LeadScrewThread(Ball, 16, 5);
    } catch (_:Exception) {
      noRoot = true;
    }
    if (!noRoot) throw "An unspecified ball race root was silently guessed";
    var small = new LeadScrewThread(Ball, 12, 4, 1, RightHand, 9.2);
    if (Math.abs(small.rootDiameter() - 9.2) > 1e-12) throw "Ball race ignored its stated root";
  }
}

/** A servo motor with no geometry, to drive a joint through the MotorDrive hook. */
private class TestServo extends machinekit.component.MachineComponent implements machinekit.motion.MotorDrive {
  public function new() {
    super("TEST-SERVO", "test servo motor", null, true);
    addConnector("shaft", machinekit.component.ConnectorRole.Axis, AssemblyFrames.axial(0, 0, 0));
  }

  override public function motorDrive():Null<machinekit.motion.MotorDrive> return this;
  public function electricalRating():Null<machinekit.motion.ServoElectricalRating> return machinekit.motion.ServoMotor
    .lowVoltageWinding(0.64,
    314,
    500);
  public function actuator(id:String, joint:String,
      volts:Float, margin:Float, ?current:Float):materia.assembly.AssemblyDefinition.AssemblyActuator return {
        id: id,
        joint: joint,
        maxEffort: 1.9,
        maxRate: 500,
        rotorInertia: 2e-5,
        drive: "servo",
        ratedTorque: 0.64,
        peakTorque: 1.9,
        ratedSpeed: 314,
        maxSpeed: 500,
        encoderCounts: 4096,
        torqueSpeed: [0, 1.9, 314, 1.9, 500, 0.64]
      };

}
