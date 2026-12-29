import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.component.ComponentValues;
import materia.machine.gantry.Gantry;
import materia.machine.gantry.GantrySpec;
import materia.machine.gantry.GantrySpec.GantryDrive;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.motion.NemaStepper;
import materia.machine.testing.GantryClearanceChecks;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.motion.transmission.TimingBeltProfile;
import materia.machine.motion.transmission.TimingPulley;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.material.ValueBasis;

/** Physical FK, transmission and coupled-drive checks for each supported gantry drive. */
class GantryChecks {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "Gantry: " + message;
  }
  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-8):Void {
    if (!Math.isFinite(actual)
      || Math.abs(actual - expected) > tolerance) {
      throw 'Gantry $message: expected $expected, got $actual';
    }
  }
  public static function run():Void {
    checkGearBore();
    runBallScrew();
    final thread = LeadScrewThread(MetricTrapezoidal, 12, 3);
    final drives:Array<GantryDrive> = [Screw(thread), Belt(TimingBeltProfile.GT2, 20, 9), Rack(1, 20, 8)];
    final failures:Array<String> = [];
    for (drive in drives) {
      try runDrive(drive) catch (error:Exception) failures.push('$drive'
        + ": " + '$error');
    }
    if (failures.length > 0) throw failures.join("\n");
    final table = Gantry(GantrySpec(200,
      150,
      100,
      {
        driveX: drives[1],
        driveY: drives[1],
        driveZ: drives[0],
        dualY: false,
        motorFrame: 17,
        tableMounted: true
      }));
    for (member in table.components()) {
      check(!member.id.startsWith("post"),
        "table-mounted variant omits posts");
    }
    check(table.check().hasErrors() == false, "single-Y table variant is mechanically and electrically valid");
  }
  public static function runBallScrew():Void runDrive(Screw(LeadScrewThread(Ball, 16, 10, 1, RightHand, 13)));

  static function checkGearBore():Void {
    final legacy = ComponentValues().setNumber("moduleSize",
      1).setInteger("teeth", 20).setNumber("faceWidth", 8).setNumber("pressureAngle",
      SpurGear.STANDARD_PRESSURE_ANGLE).setNumber("profileShift",
      0).setNumber("backlash",
      0);
    final blank = cast(SpurGear.recipeType().create(legacy), SpurGear);
    check(blank.boreDiameter == 0 && blank.designation == "SPUR-M1-20T",
      "old gear recipe retains its solid blank and designation");
    final bored = SpurGear(1, 20, 8, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0, 6.35);
    final rebuilt = cast(SpurGear.recipeType().create(bored.values()), SpurGear);
    near(rebuilt.boreDiameter, 6.35, "shaft bore survives recipe reconstruction");
    check(bored.designation != blank.designation, "bored and blank gears do not share geometry or BOM identity");
    final before = blank.geometry();
    final after = bored.geometry();
    {
      defer {
        before.close();
        after.close();
      }
      near(before.volume() - after.volume(), Math.PI * 6.35 * 6.35 / 4 * 8, "OCCT removes the shaft bore volume", 1e-3);
    }
    var rejected = false;
    try {
      SpurGear(1, 20, 8, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 0, 20);
    } catch (_:Exception) rejected = true;
    check(rejected, "a shaft bore cannot remove the tooth roots");
  }

  static function checkShaftTips(gantry:Gantry, definition:AssemblyDefinition, state:AssemblyState):Void {
    for (joint in definition.joints) {
      if (joint.type
        == materia.assembly.AssemblyDefinition.AssemblyJointType.Continuous) {
        final parent = gantry.component(joint.parent);
        if (!(parent is NemaStepper)) continue;
        final child = gantry.component(joint.child);
        var width:Float;
        if ((child is TimingPulley)) {
          final pulley = cast(child, TimingPulley);
          width = pulley.thickness;
        } else if ((child is SpurGear)) {
          final gear = cast(child, SpurGear);
          width = gear.faceWidth;
        } else {
          continue;
        }
        final tip = state.worldConnector(joint.parent, "shaftTip");
        final farFace = AssemblyFrames.transformPoint(state.worldPose(joint.child), 0, 0, width);
        near(tip.x, farFace.x, "shaft engages the pulley/pinion width X");
        near(tip.y, farFace.y, "shaft engages the pulley/pinion width Y");
        near(tip.z, farFace.z, "shaft engages the pulley/pinion width Z");
      }
    }
  }

  static function runDrive(drive:GantryDrive):Void {
    final gantry = Gantry(GantrySpec(200, 150, 100, {driveX: drive, driveY: drive, driveZ: drive}));
    check(!gantry.check().hasErrors(), "the assembly validates");
    check(gantry.spec.racking == 0.5 && gantry.spec.rackingBasis == ValueBasis.Assumed,
      "the default racking tolerance has assumption provenance");
    final exported = gantry.connector("toolFlange");
    check(exported.instanceId == "flange" && exported.connectorName == "face", "the standard tool flange is exposed");
    final scene =
      materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(AssemblyPreview.scene(gantry,
      "gantry-check")));
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Gantry scene has no assembly definition";
    var state = AssemblyState(definition);
    final clearance = GantryClearanceChecks(gantry, definition);
    final expectedFace = AssemblyFrames.compose(gantry.flangeZero, gantry.component("flange").connector("face").frame);
    final expectedRotation = AssemblyFrames.toRotationMatrix(expectedFace);
    {
      defer clearance.close();
      for (includeOvertravel in [false, true]) {
        if (includeOvertravel) {
          // CAD state enforces soft bounds; consume only the declared guide allowance
          // in this private geometry fixture. The exported machine is unchanged.
          final extended = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(definition));
          for (i in 0...extended.joints.length) {
            final joint = extended.joints[i];
            final ot = joint.limits.overtravel;
            if (ot != null) {
              final l = joint.limits;
              extended.joints[i] = {
                id: joint.id,
                type: joint.type,
                role: joint.role,
                parent: joint.parent,
                parentConnector: joint.parentConnector,
                child: joint.child,
                childConnector: joint.childConnector,
                axis: joint.axis,
                limits: {
                  lower: l.lower != null ? l.lower - ot : null,
                  upper: l.upper != null ? l.upper + ot : null,
                  velocity: l.velocity,
                  effort: l.effort,
                  // The allowance is now inside the bounds; do not certify a second allowance
                  // when AssemblyState validates the physical compliance laws.
                  overtravel: 0.0,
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
          state = AssemblyState(extended);
        }
        final roomX = includeOvertravel ? gantry.axisOvertravel("x") : 0.0;
        final roomY = includeOvertravel ? gantry.axisOvertravel("y") : 0.0;
        final roomZ = includeOvertravel ? gantry.axisOvertravel("z") : 0.0;
        for (x in [-roomX, gantry.spec.travelX + roomX]) {
          for (y in [-roomY, gantry.spec.travelY + roomY]) {
            for (z in [
              -roomZ,
              gantry.spec.travelZ + roomZ
            ]) {
              state.setJoint("x", x);
              state.setJoint("y", y);
              state.setJoint("z", z);
              state.forwardKinematics();
              final flange = state.worldConnector("flange", "face");
              near(flange.x, gantry.flangeZero.x + x, "corner flange X");
              near(flange.y, gantry.flangeZero.y + y, "corner flange Y");
              near(flange.z, gantry.flangeZero.z - z, "corner flange Z");
              final rotation = AssemblyFrames.toRotationMatrix(flange);
              for (entry in 0...9) near(rotation[entry], expectedRotation[entry], "corner flange orientation");
              final outward = AssemblyFrames.transformVector(flange, 0, 1, 0);
              near(outward.x, 0, "flange normal X");
              near(outward.y, 0, "flange normal Y");
              near(outward.z, -1, "flange points down toward the work");
              near(state.worldPose("blockYRight").y, y, "right guide follows the single Y leader");
              clearance.check(state);
              checkShaftTips(gantry, definition, state);
            }
          }
        }
      }
    }
    for (axis in gantry.axes) {
      check(gantry.axisOvertravel(axis.id) > 0,
        "each guide leaves room beyond both travel ends");
    }
    final couplings = definition.couplings;
    if (couplings == null) throw "Gantry has no physical drive couplings";
    if (switch drive {
      case Screw(thread):
        thread.family == Ball;
      case _:
        false;
    }) {
      for (id in ["screwX", "screwYLeft", "screwYRight", "screwZ"]) {
        final screw = cast(gantry.component(id), materia.machine.motion.LeadScrew);
        final support = cast(gantry.component(id + "Fixed"), materia.machine.motion.ScrewSupportUnit);
        final nut = cast(gantry.component(id + "Nut"), materia.machine.motion.LeadScrewNut);
        check(support.designation == materia.machine.motion.ScrewSupportUnit.forScrew(screw.thread.screwDiameter,
          true).designation,
          "fixed bearing is the catalogue BK unit for the screw size");
        check(support.fixed && nut.axialStiffness() != null, "ball screw has a bearing and a ball nut");
        final supportType = support.componentType();
        if (supportType == null) throw "bearing has no component type";
        final rebuilt = cast(supportType.create(support.values()), materia.machine.motion.ScrewSupportUnit);
        near(rebuilt.boreDiameter, support.boreDiameter, "bearing bore survives the component recipe");
      }
      for (coupling in couplings) {
        check(coupling.stiffnessLaw != null,
          "every ball-screw coupling carries its physical position-dependent stiffness");
      }
    }
    final expectedMagnitude:Float = switch drive {
      case Screw(thread):
        2 * Math.PI / thread.lead;
      case Belt(profile, teeth, _):
        2 * Math.PI / (TimingPulley.profileDimensions(profile).pitch * teeth);
      case Rack(moduleSize, teeth, _):
        2 / (moduleSize * teeth);
      case HelicalRack(moduleSize, teeth, _, helix):
        2 * Math.cos(helix) / (moduleSize * teeth);
    };
    for (coupling in couplings) near(Math.abs(coupling.ratio), expectedMagnitude, "part-derived transmission ratio");
    final actuators = definition.actuators;
    if (actuators == null) throw "Gantry has no compiled motors";
    check(actuators.length == 4, "dual Y has two motors alongside X and Z");
    var yMotors = 0;
    for (actuator in actuators) {
      for (coupling in couplings) {
        if (coupling.target == actuator.joint && coupling.source == "y") yMotors++;
      }
    }
    check(yMotors == 2, "both Y motors follow the same leader joint");
    var yJoints = 0;
    for (joint in definition.joints) {
      if (joint.id == "y") yJoints++;
    }
    check(yJoints == 1, "the rigid gantry has exactly one Y leader");
    final converted = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    check(converted.validate().length == 0, "the physical robot model validates");
    var flangeFrames = 0;
    for (frame in converted.frames) {
      if (frame.id == "flange robot flange") flangeFrames++;
    }
    check(flangeFrames == 1, "preview export preserves the physical flange ownership frame");
    final summaries:Array<String> = [];
    for (axis in gantry.axes) {
      final limits = converted.coupledLimits(axis.id);
      check(limits.requireVelocity() > 0 && limits.requireAcceleration() > 0,
        "coupled limits are derived from actual motors and moving mass");
      summaries.push(axis.id
        + " " + limits.requireVelocity() * 1000 + " mm/s, " + limits.requireAcceleration() + " m/s²");
    }
    check(gantry.billOfMaterials().quantity(gantry.component("flange").bom.partNumber) == 1,
      "BOM includes the ISO-style tool flange");
    check(gantry.billOfMaterials().quantity(gantry.component("motorYLeft").bom.partNumber) == 4,
      "BOM includes all four motor occurrences");
    println('gantry $drive: ${definition.definitions.length} definitions, ${definition.occurrences.length} occurrences; '
      + summaries.join("; "));
  }
}
