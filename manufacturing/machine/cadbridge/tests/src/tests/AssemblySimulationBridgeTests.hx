package tests;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.assembly.MachineAssembly;
import materia.machine.testing.MobileBasePreviewFixture;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;
import materia.robot.mobile.Twist2;
import materia.robot.model.Frame;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.DifferentialDrivePlant;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import std.Int64;
import std.bytes.Bytes;
import tests.CadBridgeFixtures.BridgeCollisionBlock;
import tests.CadBridgeTestSupport.approx;
import tests.CadBridgeTestSupport.check;

/** Machine assemblies converted to simulated robots: joints, limits, inertia, subtrees, external axes and the mobile base. */
class AssemblySimulationBridgeTests {
  public static function run():Void {
    testAssemblySimulationBridge();
    testJointPlacementsAndLimitOnceReferenced();
    testFreePartInertia();
    testAssemblySimulationSubtree();
    testDerivedExternalAxes();
    testMobileBaseBridge();
  }

  static function testAssemblySimulationBridge():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final sourceAssembly = MachineAssembly();
    sourceAssembly.addComponent("base", materia.machine.robotics.RobotFlange(63));
    sourceAssembly.addComponent("arm", materia.machine.robotics.RobotFlange(31.5));
    sourceAssembly.addMate("hinge", "revolute", "base", "face", "arm", "face");
    sourceAssembly.setJointJerkLimit("hinge", 12.0, "Bridge fixture stated rotary drive jerk");
    final included = MachineAssembly();
    included.include("fixture", sourceAssembly);
    final rebuilt = MachineAssembly.decode(included.encode()).definition();
    final savedJerk = rebuilt.joints[0].limits.jerk;
    check(savedJerk != null && savedJerk.maximum == 12.0
      && savedJerk.source == "Bridge fixture stated rotary drive jerk",
      "authored jerk survives machine include/copy and saved transport");
    final assembly = AssemblyModel();
    assembly.add("base");
    assembly.add("slider");
    assembly.connector("base", "mount", AssemblyFrames.identity());
    assembly.connector("slider", "mount", AssemblyFrames.identity());
    assembly.mateOnAxis("slide",
      "prismatic",
      {occurrence: "base", connector: "mount"},
      {occurrence: "slider", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {
        lower: 0,
        upper: 100,
        velocity: 20,
        effort: 50,
        jerk: {maximum: 1250, source: "Bridge fixture explicit drive jerk in mm/s^3"}
      });
    assembly.actuateDrive({
      id: "drive",
      joint: "slide",
      maxEffort: 10,
      maxRate: 5,
      fullStepsPerRevolution: 200,
      microsteps: 16,
      maxStepRate: 200000
    });
    final vertices = Bytes.alloc(4 * 24);
    final points = [0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 10.0];
    for (index in 0...points.length) vertices.setDouble(index * 8, points[index]);
    final parts = AssemblyPhysicalPartView.fromSceneArtifact({
      metresPerUnit: 0.001,
      parts: [for (id in ["base", "slider"]) {
        id: id, name: id, red: 0.5,
        green: 0.5, blue: 0.5, materialId: "machined-steel", materialDensity: 7850.0, volume: 1000000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          10000000000.0,
          0,
          0,
          0,
          10000000000.0,
          0,
          0,
          0,
          10000000000.0
        ], vertexCount: 4, indexCount: 0, vertices: vertices, normals: Bytes.alloc(0), indices: Bytes.alloc(0),
        faceRanges: []
      }]
    });
    final translated = AssemblySimulationBridge.toRobotModel(assembly.definition("bridge-test"), parts);
    // The world-fixed base joins the root link; the slider is one link carried by its one joint.
    check(translated.model.links.length == 2 && translated.model.joints.length == 1,
      "assembly bodies translate to robot links and moving joints");
    final slide = translated.model.joints[0];
    check(Math.abs(slide.limits.upper - 0.1) < 1e-9
      && slide.axis[1] == 1 && Math.abs(translated.model.links[1].mass - 7.85) < 1e-9,
      "assembly limits and material mass convert to SI units");
    check(Math.abs(slide.limits.requireJerk() - 1.25) < 1e-12
      && slide.limits.jerkSource == "Bridge fixture explicit drive jerk in mm/s^3",
      "authored prismatic jerk converts to SI and retains its source");
    check(RobotRuntimeCompiler.validate(translated.model, materia.robot.profile.RobotProfile()).length == 0,
      "translated assembly is a valid RobotKit runtime model");
    check(translated.model.actuators.length == 1 && translated.model.actuators[0].fullStepsPerRevolution == 200,
      "a stepper's full steps reach the robot actuator");
    final declaredPhysical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: 0.001,
      parts: [for (id in [
        "base",
        "slider"
      ]) {
        id: id, materialId: "machined-steel", volume: 1000000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          10000000000.0,
          0,
          0,
          0,
          10000000000.0,
          0,
          0,
          0,
          10000000000.0
        ], density: 7850.0, physicalMassKg: id == "slider" ? 12.0 : null,
        physicalMassDeclared: id == "slider", physicalInertiaKgM2: id == "slider" ? [
          0.25,
          0,
          0,
          0,
          0.5,
          0,
          0,
          0,
          0.75
        ] : null
      }]
    };
    final physicalBridge = AssemblySimulationBridge.toRobotModel(assembly.definition("bridge-test"), declaredPhysical);
    check(Math.abs(physicalBridge.model.links[1].mass - 12.0) < 1e-9
      && Math.abs(physicalBridge.model.links[1].inertiaTensor[0] - 0.25) < 1e-9
      && Math.abs(physicalBridge.model.links[1].inertiaTensor[4] - 0.5) < 1e-9
      && Math.abs(physicalBridge.model.links[1].inertiaTensor[8] - 0.75) < 1e-9,
      "declared physical mass and SI inertia survive the scene-to-robot bridge");
    // A drive kind with its torque-speed curve reaches the actuator, a servo's too, and a bare stepper stays a bare stepper.
    final driven = AssemblyModel();
    driven.add("base");
    driven.add("slider");
    driven.connector("base", "mount", AssemblyFrames.identity());
    driven.connector("slider", "mount", AssemblyFrames.identity());
    driven.mateOnAxis("slide",
      "prismatic",
      {occurrence: "base", connector: "mount"},
      {occurrence: "slider", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {lower: 0, upper: 100, velocity: 20, effort: 50});
    driven.actuateDrive({
      id: "stepper",
      joint: "slide",
      maxEffort: 0.6,
      maxRate: 100,
      rotorInertia: 3e-5,
      fullStepsPerRevolution: 200,
      microsteps: 16,
      maxStepRate: 200000,
      drive: "stepper",
      holdingTorque: 1.2,
      torqueSpeed: [0, 1.2, 100, 1.2, 400, 0.3]
    });
    driven.actuateDrive({
      id: "servo",
      joint: "slide",
      maxEffort: 1.8,
      maxRate: 500,
      drive: "servo",
      ratedTorque: 0.6,
      peakTorque: 1.8,
      ratedSpeed: 300,
      maxSpeed: 500,
      encoderCounts: 4096,
      servoStiffness: 12
    });
    final drives = AssemblySimulationBridge.toRobotModel(driven.definition("drive-test"), parts).model.actuators;
    final stepperDrive = drives[0].drive;
    final servoDrive = drives[1].drive;
    check(stepperDrive != null && stepperDrive.kind() == "stepper" && stepperDrive.curve.torqueAt(250) == 0.75
      && drives[0].fullStepsPerRevolution == 200 && stepperDrive.rotorInertia == 3e-5,
      "a stepper's drive and pull-out curve reach the robot actuator");
    check(servoDrive != null && servoDrive.kind() == "servo" && drives[1].requireEffort() == 1.8
      && drives[1].requireRate() == 500 && drives[1].servoStiffness == 12 && servoDrive.curve.torqueAt(400) < 1.8,
      "a servo's drive, peak torque and maximum speed reach the robot actuator");
    // A gearbox between a servo and a turning joint: the actuator turns `gearRatio` times for one turn of the joint, the joint
    // is limited to the servo's speed over the ratio and its torque through the ratio at the efficiency, and the rotor's
    // inertia at the joint is the ratio squared times its own.
    final geared = AssemblyModel();
    geared.add("base");
    geared.add("slider");
    geared.connector("base", "mount", AssemblyFrames.identity());
    geared.connector("slider", "mount", AssemblyFrames.identity());
    geared.mateOnAxis("turn",
      "revolute",
      {occurrence: "base", connector: "mount"},
      {occurrence: "slider", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {lower: -3, upper: 3, velocity: 100, effort: 1000});
    geared.actuateDrive({
      id: "servo",
      joint: "turn",
      maxEffort: 2.0,
      maxRate: 500,
      rotorInertia: 2e-5,
      drive: "servo",
      ratedTorque: 0.6,
      peakTorque: 2.0,
      ratedSpeed: 300,
      maxSpeed: 500,
      gearRatio: 100,
      gearEfficiency: 0.8,
      gearStiffness: 31000
    });
    final gearedModel = AssemblySimulationBridge.toRobotModel(geared.definition("gear-test"), parts).model;
    final gearedMotor = gearedModel.actuators[0];
    final gearing = switch gearedMotor.transmission {
      case SimpleTransmission(_, ratio, _):
        ratio;
    };
    check(gearedMotor.transmissionStiffness == 31000, "Declared output reducer stiffness reaches the runtime model");
    check(gearing == 100.0 && gearedMotor.efficiency == 0.8,
      "a gearbox's ratio and efficiency reach the robot actuator");
    check(Math.abs(gearedModel.joints[0].armature - 2e-5 * 100.0 * 100.0) < 1e-12,
      "the rotor's inertia is seen through the ratio squared");
    check(gearedModel.joints[0].limits.velocity == 5.0 && gearedModel.joints[0].limits.effort == 160.0,
      "the compiled model carries effective limits before runtime lowering");
    final gearedJoint = RobotRuntimeCompiler.compile(gearedModel, materia.robot.profile.RobotProfile()).joints[0];
    check(Math.abs(gearedJoint.requireRate() - 5.0) < 1e-12 && Math.abs(gearedJoint.requireEffort() - 160.0) < 1e-9,
      'the joint is limited to its drive: ${gearedJoint.maxRate} rad/s and ${gearedJoint.maxEffort} N m');
    // Encoders are sensors on joints: counts per millimetre on a sliding joint become per metre, per revolution on a
    // turning one per radian, and a servo that names its encoder holds no count of its own.
    final sensed = AssemblyModel();
    sensed.add("base");
    sensed.add("slider");
    sensed.connector("base", "mount", AssemblyFrames.identity());
    sensed.connector("slider", "mount", AssemblyFrames.identity());
    sensed.mateOnAxis("slide",
      "prismatic",
      {occurrence: "base", connector: "mount"},
      {occurrence: "slider", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {lower: 0, upper: 100, velocity: 20, effort: 50});
    sensed.actuateDrive({
      id: "servo",
      joint: "slide",
      maxEffort: 1.8,
      maxRate: 500,
      drive: "servo",
      ratedTorque: 0.6,
      peakTorque: 1.8,
      ratedSpeed: 300,
      maxSpeed: 500,
      encoder: "scale"
    });
    sensed.addEncoder({id: "scale", joint: "slide", kind: "absolute", counts: 200, index: true});
    final sensedModel = AssemblySimulationBridge.toRobotModel(sensed.definition("encoder-test"), parts).model;
    check(sensedModel.encoders.length == 1 && sensedModel.encoders[0].countsPerUnit == 200000.0
      && sensedModel.encoders[0].kind == materia.robot.model.EncoderKind.Absolute
      && sensedModel.encoders[0].index && sensedModel.encoders[0].joint == sensedModel.joints[0].id,
      "an encoder's counts per millimetre reach the robot in counts per metre");
    check(sensedModel.actuators[0].encoder == "scale"
      && sensedModel.encoderFor(sensedModel.actuators[0]) == sensedModel.encoders[0]
      && RobotRuntimeCompiler.validate(sensedModel,
      materia.robot.profile.RobotProfile()).length == 0,
      "the servo's encoder is the sensor it names");
    // A coupling's stiffness, backlash and drag reach the robot coupling in SI units: a 100 N/mm drive on a
    // millimetre axis is 100000 N/m, 0.05 mm of backlash 5e-5 m, and a turning follower's drag is as given.
    final screwed = AssemblyModel();
    for (member in ["base", "slider", "screw"]) {
      screwed.add(member);
      screwed.connector(member, "mount", AssemblyFrames.identity());
    }
    screwed.mateOnAxis("slide",
      "prismatic",
      {occurrence: "base", connector: "mount"},
      {occurrence: "slider", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {lower: 0, upper: 100, velocity: 20, effort: 50});
    screwed.mateOnAxis("turn",
      "continuous",
      {occurrence: "base", connector: "mount"},
      {occurrence: "screw", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {lower: null, upper: null, velocity: 70, effort: 0});
    screwed.couple("lead", "slide", "turn", Math.PI, 0, {
      efficiency: 0.4,
      stiffness: 100.0,
      backlash: 0.05,
      drag: 0.02
    });
    final screwParts = AssemblyPhysicalPartView.fromSceneArtifact({
      metresPerUnit: 0.001,
      parts: [for (id in [
        "base",
        "slider",
        "screw"
      ]) {
        id: id, name: id, red: 0.5,
        green: 0.5, blue: 0.5, materialId: "machined-steel", materialDensity: 7850.0, volume: 1000000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          10000000000.0,
          0,
          0,
          0,
          10000000000.0,
          0,
          0,
          0,
          10000000000.0
        ], vertexCount: 4, indexCount: 0, vertices: vertices, normals: Bytes.alloc(0), indices: Bytes.alloc(0),
        faceRanges: []
      }]
    });
    final lead = AssemblySimulationBridge.toRobotModel(screwed.definition("lead-test"), screwParts).model.couplings[0];
    final rawSharedSupport = screwed.definition("shared-support");
    final sharedSupport:materia.assembly.AssemblyDefinition = {
      schemaVersion: rawSharedSupport.schemaVersion,
      id: rawSharedSupport.id,
      lengthUnit: rawSharedSupport.lengthUnit,
      definitions: rawSharedSupport.definitions,
      occurrences: rawSharedSupport.occurrences,
      joints: rawSharedSupport.joints,
      couplings: [],
      assemblies: rawSharedSupport.assemblies,
      exposedConnectors: rawSharedSupport.exposedConnectors,
      mates: rawSharedSupport.mates,
      actuators: rawSharedSupport.actuators,
      encoders: rawSharedSupport.encoders,
      elasticNetworks: rawSharedSupport.elasticNetworks,
      sensors: rawSharedSupport.sensors,
      switches: rawSharedSupport.switches
    };
    for (joint in ["slide", "turn"]) {
      final domain = AssemblySimulationBridge.toRobotModel(sharedSupport, screwParts, null, {ownedJoints: [joint]});
      check(domain.model.joints.length == 1 && domain.model.joints[0].id == joint,
        "shared support retains each controller's own joint and its root anchor");
      check(!domain.partLinks.exists("base")
        && [for (hull in AssemblySimulationBridge.shapes(domain.model)) if (hull.shape.name
        == "base") hull].length == 0 && domain.model.links[0].mass < 0.01,
        "shared fixed support belongs to the environment without duplicate mass or collision geometry");
    }
    check(Math.abs(lead.stiffness - 1.0e5) < 1e-6
      && Math.abs(lead.backlash - 5e-5) < 1e-15 && lead.drag == 0.02 && Math.abs(lead.efficiency - 0.4) < 1e-15,
      "a coupling's stiffness, backlash and drag reach the robot in SI units");
    check(AssemblySimulationBridge.shapes(translated.model).length == 2
      && AssemblySimulationBridge.shapes(translated.model)[0].link == 0
      && AssemblySimulationBridge.shapes(translated.model)[1].link == 1
      && AssemblySimulationBridge.shapes(translated.model)[1].shape.convexVertices().length <= 64 * 3,
      "physical-part view supplies each part's bounded hull on its link");
    final authored = assembly.definition("authored-collision");
    var authoredIndex = -1;
    for (i in 0...authored.definitions.length) {
      if (authored.definitions[i].id == "slider") authoredIndex = i;
    }
    final authoredSlider = authored.definitions[authoredIndex];
    authored.definitions[authoredIndex] = {
      id: authoredSlider.id,
      connectors: authoredSlider.connectors,
      robotFlangeConnector: authoredSlider.robotFlangeConnector,
      collisionHulls: materia.machine.component.CollisionHullFacet.fromBoxes([
        [-20, -20, 0, -10, 20, 5],
        [10, -20, 0, 20, 20, 5]
      ]).hulls
    };
    final pieces = AssemblySimulationBridge.shapes(AssemblySimulationBridge.toRobotModel(authored, parts).model);
    check(pieces.length == 3 && pieces[1].link == 1 && pieces[2].link == 1
      && pieces[1].shape.convexVertices().length == 24 && pieces[2].shape.convexVertices().length == 24,
      "authored convex pieces replace the envelope hull without filling the gap");
    final baseLink = translated.partLinks.get("base");
    final sliderLink = translated.partLinks.get("slider");
    check(baseLink != null && sliderLink != null && baseLink.link == 0 && sliderLink.link == 1,
      "each part knows its link");
    // A tip bolted to the slider 100 mm along X rides the slider's link: one body, combined mass.
    final tipped = AssemblyModel();
    tipped.add("base");
    tipped.add("slider");
    tipped.add("tip");
    tipped.connector("base", "mount", AssemblyFrames.identity());
    tipped.connector("slider", "mount", AssemblyFrames.identity());
    tipped.connector("slider", "tipSeat", AssemblyFrames.translation(100, 0, 0));
    tipped.connector("tip", "mount", AssemblyFrames.identity());
    tipped.mateOnAxis("slide",
      "prismatic",
      {occurrence: "base", connector: "mount"},
      {occurrence: "slider", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {lower: 0, upper: 100, velocity: 20, effort: 50});
    tipped.mate("tip-mount", "fixed", "slider", "tipSeat", "tip", "mount");
    final withTip = AssemblyPhysicalPartView.fromSceneArtifact({
      metresPerUnit: 0.001,
      parts: [for (id in [
        "base",
        "slider",
        "tip"
      ]) {
        id: id, name: id, red: 0.5,
        green: 0.5, blue: 0.5, materialId: "machined-steel", materialDensity: 7850.0, volume: 1000000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          10000000000.0,
          0,
          0,
          0,
          10000000000.0,
          0,
          0,
          0,
          10000000000.0
        ], vertexCount: 4, indexCount: 0, vertices: vertices, normals: Bytes.alloc(0), indices: Bytes.alloc(0),
        faceRanges: []
      }]
    });
    final body = AssemblySimulationBridge.toRobotModel(tipped.definition("bridge-tip"), withTip);
    final link = body.model.links[1];
    check(body.model.links.length == 2 && body.model.joints.length == 1,
      "a part fixed to the slider adds no link and no joint");
    check(Math.abs(link.mass - 15.7) < 1e-9 && Math.abs(link.centerOfMass[0] - 0.05) < 1e-12,
      'the slider body sums its parts\' masses about their joint centre (${link.mass}, ${link.centerOfMass})');
    // Each part: 1e10 mm^5 x 7850 kg/m^3 = 0.0785 kg m^2 per axis, plus 7.85 kg at 50 mm off-axis.
    final own = 1e10 * 7850 * 1e-15;
    check(Math.abs(link.inertiaTensor[0] - 2 * own) < 1e-9
      && Math.abs(link.inertiaTensor[4] - (2 * own + 2 * 7.85 * 0.05 * 0.05)) < 1e-9,
      'the slider body inertia follows the parallel-axis theorem (${link.inertiaTensor})');
    final tip = body.partLinks.get("tip");
    if (tip == null) throw "the tip has no link";
    check(Math.abs(tip.offset.x - 0.1) < 1e-12 && tip.link == 1, "the tip rides the slider's link 100 mm out");
    final tipHull = [for (hull in AssemblySimulationBridge.shapes(body.model)) if (hull.shape.name
      == "tip") hull][0];
    final xs = [for (index in 0...(tipHull.shape.convexVertices().length
      / 3).toInt()) tipHull.shape.convexVertices()[index * 3]];
    var lowX = xs[0];
    var highX = xs[0];
    for (x in xs) {
      lowX = Math.min(lowX, x);
      highX = Math.max(highX, x);
    }
    check(tipHull.link == 1 && Math.abs(lowX - 0.1) < 1e-12 && Math.abs(highX - 0.11) < 1e-12,
      'the tip\'s hull sits 100 mm out in the slider link\'s frame ($lowX..$highX)');
    final rawNested = assembly.definition("bridge-nested");
    final nestedOccurrences = rawNested.occurrences.copy();
    final occ = nestedOccurrences[1];
    nestedOccurrences[1] = {
      id: occ.id,
      definition: "slider-sub",
      initialPose: occ.initialPose,
      assembly: "slider-sub",
      grounded: occ.grounded,
      includePath: occ.includePath,
      visible: occ.visible,
      groupPath: occ.groupPath,
      selectionKinds: occ.selectionKinds,
      includeFolder: occ.includeFolder
    };
    final nestedDefinition:materia.assembly.AssemblyDefinition = {
      schemaVersion: rawNested.schemaVersion,
      id: rawNested.id,
      lengthUnit: rawNested.lengthUnit,
      definitions: rawNested.definitions,
      occurrences: nestedOccurrences,
      joints: rawNested.joints,
      couplings: rawNested.couplings,
      assemblies: [{
        id: "slider-sub",
        definitions: [{id: "slider-part", connectors: rawNested.definitions[1].connectors}],
        occurrences: [{id: "body", definition: "slider-part", initialPose: AssemblyFrames.identity()}],
        joints: [],
        exposedConnectors: [{name: "mount", occurrence: "body", connector: "mount"}]
      }],
      exposedConnectors: rawNested.exposedConnectors,
      mates: rawNested.mates,
      actuators: rawNested.actuators,
      encoders: rawNested.encoders,
      elasticNetworks: rawNested.elasticNetworks,
      sensors: rawNested.sensors,
      switches: rawNested.switches
    };
    final part1 = parts.parts[1];
    parts.parts[1] = {
      id: "slider/slider-part",
      materialId: part1.materialId,
      volume: part1.volume,
      centerOfMass: part1.centerOfMass,
      inertia: part1.inertia,
      density: part1.density,
      physicalMassKg: part1.physicalMassKg,
      physicalInertiaKgM2: part1.physicalInertiaKgM2,
      physicalMassDeclared: part1.physicalMassDeclared,
      collisionHull: part1.collisionHull,
      collisionWarning: part1.collisionWarning,
      collisionErrorRatio: part1.collisionErrorRatio
    };
    final nestedModel = AssemblySimulationBridge.toRobotModel(nestedDefinition, parts);
    check(nestedModel.model.links.length == translated.model.links.length && nestedModel.model.joints.length
      == translated.model.joints.length && nestedModel.model.links[1].name == "slider/body",
      "nested assembly flattens before RobotKit translation");
  }

  static function testJointPlacementsAndLimitOnceReferenced():Void {
    final frame = AssemblyFrames.identity();
    final definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
      id: "placement-bridge-test",
      lengthUnit: "mm",
      definitions: [{id: "body", connectors: [{name: "a", frame: frame}, {name: "b", frame: frame}]}],
      occurrences: [
        {id: "base", definition: "body", initialPose: frame},
        {id: "slide", definition: "body", initialPose: frame},
        {id: "arm", definition: "body", initialPose: frame}
      ],
      joints: [
        {
          id: "x",
          type: Prismatic,
          role: Tree,
          parent: "base",
          child: "slide",
          parentConnector: "a",
          childConnector: "a",
          axis: AssemblyVector(1, 0, 0),
          limits: {lower: -50, upper: 250, velocity: 100, effort: 50},
          defaultValue: 75.0
        },
        {
          id: "theta",
          type: Revolute,
          role: Tree,
          parent: "slide",
          child: "arm",
          parentConnector: "b",
          childConnector: "a",
          axis: AssemblyVector(0, 0, 1),
          limits: {lower: -1.5, upper: 1.5, velocity: 2.0, effort: 10},
          defaultValue: 0.4
        }
      ],
      switches: [{
        id: "x-home",
        joint: "x",
        part: "base",
        connector: "b",
        trigger: "slide",
        triggerConnector: "b",
        role: "home",
        side: -1,
        trip: -45.0,
        hysteresis: 0.5,
        repeatability: 0.05,
        seed: 11,
        limitOnceReferenced: true
      }]
    };
    final vertices = Bytes.alloc(4 * 24);
    final points = [0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 10.0];
    for (index in 0...points.length) vertices.setDouble(index * 8, points[index]);
    final parts = AssemblyPhysicalPartView.fromSceneArtifact({
      metresPerUnit: 0.001,
      lengthUnit: "mm",
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        materialId: "machined-steel",
        materialDensity: 7850.0,
        volume: 1000000.0,
        centerOfMass: [0.0, 0.0, 0.0],
        inertia: [10000000000.0, 0, 0, 0, 10000000000.0, 0, 0, 0, 10000000000.0],
        vertexCount: 4,
        indexCount: 0,
        vertices: vertices,
        normals: Bytes.alloc(4 * 24),
        indices: Bytes.alloc(0),
        faceRanges: []
      }]
    });
    final converted = AssemblySimulationBridge.toRobotModel(definition, parts);
    final xPlacement = converted.jointPlacements.get("x");
    final thetaPlacement = converted.jointPlacements.get("theta");
    check(xPlacement != null && Math.abs(xPlacement - 0.075) < 1e-12,
      "prismatic jointPlacement is placed defaultValue scaled to metres");
    check(thetaPlacement != null && Math.abs(thetaPlacement - 0.4) < 1e-12,
      "revolute jointPlacement preserves radians without length scaling");
    check(converted.model.switches.length == 1 && converted.model.switches[0].limitOnceReferenced == true,
      "AssemblySwitch.limitOnceReferenced propagates to RobotModel JointSwitch");
  }

  static function testFreePartInertia():Void {
    final part:materia.assembly.AssemblyPhysical.AssemblyPhysicalPart = {
      id: "inertia",
      materialId: "steel",
      volume: 1000,
      centerOfMass: [11.0, 18.0, 3.0],
      inertia: [1000.0, 0, 0, 0, 2000.0, 0, 0, 0, 2500.0],
      density: 1000,
      physicalMassKg: 2,
      physicalInertiaKgM2: [0.002, 0, 0, 0, 0.003, 0, 0, 0, 0.004]
    };
    final resolved = materia.cadbridge.AssemblyPartInertia.resolve(part, 0.001, 4, [10.0, 20.0, 0.0]);
    check(approx(resolved.center[0], 0.001, 1e-12) && approx(resolved.center[1], -0.002, 1e-12)
      && approx(resolved.center[2], 0.003, 1e-12),
      "Free body COM shifts from CAD to body origin in metres");
    check(approx(resolved.tensor[0], 0.004, 1e-12) && approx(resolved.tensor[8], 0.008, 1e-12),
      "Declared centroidal inertia scales with edited body mass without a second length conversion");
    resolved.tensor[0] = 999;
    final physInertia = part.physicalInertiaKgM2;
    check(physInertia != null && physInertia[0] == 0.002,
      "Resolved free-body tensors must not alias source CAD metadata");
    final unitDensityPart:materia.assembly.AssemblyPhysical.AssemblyPhysicalPart = {
      id: part.id,
      materialId: part.materialId,
      volume: part.volume,
      centerOfMass: part.centerOfMass,
      inertia: part.inertia,
      density: part.density
    };
    final legacy = materia.cadbridge.AssemblyPartInertia.resolve(unitDensityPart, 0.001, 4, [10.0, 20.0, 0.0]);
    check(approx(legacy.tensor[0], 4e-6, 1e-15) && approx(legacy.tensor[8], 1e-5, 1e-15),
      "Unit-density CAD inertia converts with mass per volume and squared length units");
    var rejected = false;
    try materia.cadbridge.AssemblyPartInertia.resolve(unitDensityPart, 0.001, 0,
      [0.0, 0.0, 0.0]) catch (_:Exception) rejected = true;
    check(rejected, "Invalid free-body mass must fail before native creation");
  }

  /** A tool root is detached from its robot attachment while its internal CAD joints remain articulated. */
  static function testAssemblySimulationSubtree():Void {
    final assembly = AssemblyModel();
    assembly.add("arm", AssemblyFrames.translation(500, 0, 0));
    assembly.add("toolBase");
    assembly.add("jaw");
    assembly.connector("arm", "flange", AssemblyFrames.identity());
    assembly.connector("toolBase", "mount", AssemblyFrames.identity());
    assembly.connector("toolBase", "hinge", AssemblyFrames.translation(0, 0, 10));
    assembly.connector("jaw", "hinge", AssemblyFrames.identity());
    assembly.mate("robot-tool-mount", "fixed", "arm", "flange", "toolBase", "mount");
    assembly.mateOnAxis("jaw-axis",
      "revolute",
      {occurrence: "toolBase", connector: "hinge"},
      {occurrence: "jaw", connector: "hinge"},
      AssemblyVector(0, 0, 1),
      0,
      {lower: -1, upper: 1, velocity: 2, effort: 5});
    final definition = assembly.definition("detachable-tool-test");
    final saved = materia.cad.modeling.AssemblyState(definition);
    saved.setJoint("jaw-axis", 0.35);
    final subtree = AssemblySimulationBridge.subtree(definition, "toolBase", saved.record());
    final subtreeState = subtree.state;
    check(subtree.occurrences.length == 2 && !subtree.occurrences.contains("arm")
      && subtree.occurrences.contains("toolBase") && subtree.occurrences.contains("jaw"),
      "detached tool subtree excludes its robot flange and keeps articulated CAD members");
    check(subtree.joints.length == 1 && subtree.joints[0] == "jaw-axis" && subtreeState != null
      && subtreeState.jointCoordinates.length == 1 && Math.abs(subtreeState.jointCoordinates[0].value - 0.35) < 1e-12,
      "detached tool subtree retains its internal joint and saved coordinate");
    final root = subtree.definition.occurrences[0];
    check(Math.abs(root.initialPose.x) < 1e-12 && Math.abs(root.initialPose.y) < 1e-12
      && Math.abs(root.initialPose.z) < 1e-12 && Math.abs(subtree.rootPose.x - 500) < 1e-9,
      "detached tool geometry is rebased while its CAD world pose remains available");
    check(subtree.definition.joints.length == 1
      && subtree.definition.joints[0].parent == "toolBase" && subtree.definition.joints[0].child == "jaw",
      "detached tool CAD definition removes only the external attachment edge");
    final physical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: 0.001,
      parts: [for (id in [
        "arm",
        "toolBase",
        "jaw"
      ]) {
        id: id, materialId: "machined-steel", volume: 1000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          1.0e6,
          0,
          0,
          0,
          1.0e6,
          0,
          0,
          0,
          1.0e6
        ], density: 7850.0
      }]
    };
    final floating = AssemblySimulationBridge.toFloatingRobotModel(definition, physical, "toolBase", saved.record());
    check(floating.converted.model.floatingBase && floating.converted.model.links.length == 2
      && floating.converted.model.joints.length == 1 && floating.converted.partLinks.exists("toolBase")
      && floating.converted.partLinks.exists("jaw") && !floating.converted.partLinks.exists("arm"),
      "detached tool compiles as a floating articulated runtime with only its CAD mass and parts");
    var mass = 0.0;
    for (link in floating.converted.model.links) mass += link.mass;
    check(Math.abs(mass - 2 * 0.00785) < 1e-12,
      "a floating tool has exactly its CAD mass, without a synthetic world-root ballast");
    check(Math.abs(floating.converted.model.links[0].inertiaTensor[0] - 7.85e-6) < 1e-12,
      "a floating tool root has its CAD inertia without synthetic anchor inertia");

    assembly.add("spareTool", AssemblyFrames.translation(-400, 20, 0));
    final family = assembly.definition("tool-family");
    final familyState = materia.cad.modeling.AssemblyState(family);
    familyState.setJoint("jaw-axis", 0.35);
    final original = materia.assembly.AssemblyDefinitionCodec.encode(family);
    final partition = materia.cadbridge.AssemblyToolPartition.split(family, ["toolBase", "spareTool"],
      familyState.record());
    check(partition.armDefinition.occurrences.length == 1 && partition.armDefinition.occurrences[0].id == "arm"
      && partition.armDefinition.joints.length == 0,
      "tool partition removes both tools and their joints from the arm's physical assembly");
    final firstToolState = partition.tools[0].state;
    check(partition.tools.length == 2 && partition.tools[0].joints.length == 1 && partition.tools[1].joints.length == 0
      && firstToolState != null && firstToolState.jointCoordinates[0].value == 0.35,
      "tool partition preserves articulated and rigid tools with independent saved coordinates");
    check(Math.abs(partition.tools[1].rootPose.x + 400) < 1e-12 && Math.abs(partition.tools[1].rootPose.y - 20) < 1e-12,
      "a separate docked tool retains its own CAD world pose");
    check(materia.assembly.AssemblyDefinitionCodec.encode(family) == original,
      "partitioning does not mutate the authored cell assembly");
    var rejected = false;
    try materia.cadbridge.AssemblyToolPartition.split(family, ["toolBase", "jaw"], familyState.record())
    catch (_:Exception) rejected = true;
    check(rejected, "overlapping removable tools cannot duplicate a body's mass or ownership");
    rejected = false;
    try materia.cadbridge.AssemblyToolPartition.split(family, ["jaw"], familyState.record())
    catch (_:Exception) rejected = true;
    check(rejected, "a moving internal tool joint cannot be mistaken for a removable fixed mount");

    final familyPhysical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: physical.metresPerUnit,
      parts: physical.parts.concat([{
        id: "spareTool",
        materialId: "machined-steel",
        volume: 1000.0,
        centerOfMass: [0.0, 0.0, 0.0],
        inertia: [1.0e6, 0, 0, 0, 1.0e6, 0, 0, 0, 1.0e6],
        density: 7850.0
      }])
    };
    final whole = AssemblySimulationBridge.toRobotModel(family, familyPhysical, familyState.record());
    final armOnly = AssemblySimulationBridge.toRobotModel(partition.armDefinition, familyPhysical, partition.armState);
    var wholeMass = 0.0;
    var splitMass = 0.0;
    for (link in whole.model.links) wholeMass += link.mass;
    for (link in armOnly.model.links) splitMass += link.mass;
    for (tool in partition.tools) {
      final converted = AssemblySimulationBridge.toRobotModel(tool.definition,
        familyPhysical,
        tool.state,
        {floatingBase: true});
      for (link in converted.model.links) splitMass += link.mass;
    }
    check(Math.abs(wholeMass - splitMass) < 1e-12,
      "splitting an arm and two tools preserves total physical mass without duplicating tool ballast");
  }

  static function testDerivedExternalAxes():Void {
    final arm = MachineAssembly();
    for (index in 0...7) arm.addComponent('link$index', BridgeCollisionBlock(10, 10, 10, 10));
    for (index in 0...6) {
      arm.addMateOnAxis('axis$index',
        "revolute",
        'link$index',
        "end",
        'link${index + 1}',
        "mount",
        {
          axis: AssemblyVector(0.0, 0.0, 1.0),
          value: 0.0,
          limits: {lower: -2.0, upper: 2.0, velocity: 1.0, effort: 100.0}
        });
    }
    arm.addComponent("baseFlange", materia.machine.robotics.RobotFlange(63));
    arm.addMate("baseFace", "fixed", "link0", "mount", "baseFlange", "face");
    arm.addComponent("toolFlange", materia.machine.robotics.RobotFlange(31.5));
    arm.addMate("toolFace", "fixed", "link6", "end", "toolFlange", "face");
    final cell = MachineAssembly();
    cell.addComponent("floor", BridgeCollisionBlock(10, 10, 10, 10));
    cell.addComponent("carriage", BridgeCollisionBlock(10, 10, 10, 10));
    cell.addComponent("trackFlange", materia.machine.robotics.RobotFlange(63));
    cell.addMate("trackFace", "fixed", "floor", "mount", "trackFlange", "face");
    cell.addMateOnAxis("track",
      "prismatic",
      "floor",
      "end",
      "carriage",
      "mount",
      {
        axis: AssemblyVector(1.0, 0.0, 0.0),
        value: 0.0,
        limits: {lower: 0.0, upper: 1000.0, velocity: 100.0, effort: 1000.0}
      });
    cell.include("arm", arm);
    cell.addMate("armMount", "fixed", "carriage", "end", "arm/link0", "mount");
    final outer = MachineAssembly();
    outer.addComponent("rootFlange", materia.machine.robotics.RobotFlange(50));
    outer.include("cell", cell);
    final definition = outer.definition();
    final physical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: 0.001,
      parts: [for (part in outer.components()) {
        id: part.id, materialId: "steel", volume: 1000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          100000.0,
          0.0,
          0.0,
          0.0,
          100000.0,
          0.0,
          0.0,
          0.0,
          100000.0
        ], density: 7850.0
      }]
    };
    final translated = AssemblySimulationBridge.toRobotModel(definition, physical);
    final model = translated.model;
    var physicalFlange:Null<Frame> = null;
    for (frame in model.frames) {
      if (frame.name == "cell/arm/toolFlange robot flange") physicalFlange = frame;
    }
    check(physicalFlange != null && physicalFlange.flangeIncludePath == "cell/arm",
      "a real flange capability survives nested assembly freezing and the bridge");
    final flange:Frame = physicalFlange ?? throw Exception("Missing flange");
    final tcp = model.addFrame(Frame("tcp", flange.link));
    tcp.position = flange.position.copy();
    tcp.rotation = flange.rotation.copy();
    final manipulator = Manipulator(model, model.links[0].id, tcp.id);
    check(manipulator.group.count() == 7 && manipulator.external[0],
      "the nearest tool flange, rather than the root and track flanges, determines the external track");
    for (index in 1...7) check(!manipulator.external[index], "the arm's six joints stay inside its include");
    check(manipulator.swivel == null, "an assembly six-axis arm on a track has no swivel");
    final solver = materia.motion.robot.ManipulatorKinematics(manipulator);
    check(solver.redundancy() == null, "the derived track is a ladder coordinate, not a swivel parameterization");
    final seed = [0.1, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    final result = manipulator.solve(manipulator.tcpPose(seed),
      seed,
      materia.robot.manipulation.IkOptions().preferring(seed));
    check(result.converged && result.q.length == 7, "posture includes the derived external coordinate");
    // One tracking step exposes the external cost: reaching the same target
    // takes a smaller track step than a group treating every joint as an arm joint.
    final destination = seed.copy();
    destination[0] = 0.2;
    final target = manipulator.tcpPose(destination);
    final tracking = materia.robot.manipulation.IkOptions(1e-6, 1e-6, 1);
    final damped = manipulator.solve(target, seed, tracking);
    final undamped = materia.robot.manipulation.KinematicGroup(model, model.links[0].id, tcp.id, null, null,
      {externalAxes: []});
    final control = undamped.solve(target, seed, tracking);
    check(damped.q[0] > seed[0] && damped.q[0] < control.q[0] - 1e-4,
      "an assembly-derived external track receives damping during a tracking solve");
    final copy = materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(model));
    var rootOwner = false;
    for (frame in copy.frames) {
      if (frame.name == "rootFlange robot flange"
        && frame.flangeIncludePath == "") {
        rootOwner = true;
      }
    }
    check(rootOwner, "the model codec preserves an empty root include rather than dropping flange ownership");
    final copied = Manipulator(copy, copy.links[0].id, tcp.id);
    check(copied.external[0] && copied.swivel == null, "model round trips retain flange and joint include ownership");
    final flat = materia.assembly.AssemblyDefinitionFlattener.flatten(definition);
    final bad:materia.assembly.AssemblyDefinition =
      std.wire.JsonWire.decode<materia.assembly.AssemblyDefinition>(std.wire.JsonWire.encode(flat)).unwrap();
    bad.definitions[0] = {
      id: bad.definitions[0].id,
      connectors: bad.definitions[0].connectors,
      robotFlangeConnector: "absent",
      collisionHulls: bad.definitions[0].collisionHulls
    };
    var rejected = false;
    try materia.assembly.AssemblyDefinitionCodec.validate(bad) catch (_:Exception) rejected = true;
    check(rejected, "a physical flange cannot name a missing face connector");
  }

  /**
   * The mobile base example drives as a wheeled robot: the bridge makes its chassis the root link that
   * the drive rolls over the floor, each wheel turns about its own outward shaft, and the chassis
   * follows the commanded twist.
   */
  static function testMobileBaseBridge():Void {
    final scene = SceneArtifact.decode(MobileBasePreviewFixture.base());
    final drive = scene.mobileBase;
    final definition = scene.assemblyDefinition;
    if (drive == null || definition == null) throw "Mobile base example should declare its drive";
    final converted = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState,
      {mobileBase: drive});
    final model = converted.model;
    check(model.links.length == 3 && [for (joint in model.joints) joint.id].join(",") == "wheel_l,wheel_r",
      "the mobile base is its chassis and two wheel links on the wheel joints");
    check(converted.profile.mobileBase != null, "the bridge configures the mobile base");
    final blueprint = RobotRuntimeCompiler.compile(model, converted.profile);
    final configuration = blueprint.configuration;
    if (configuration == null) throw "Compiled mobile base blueprint should carry configuration";
    final mobile = configuration.mobileBase;
    if (mobile == null) throw "Compiled mobile base blueprint should carry mobile configuration";
    check(switch mobile.drive {
      case materia.robot.runtime.RobotRuntimeDriveConfiguration.Differential(_, _, _, _, radius, track, left, right):
        left == 1 && right == -1 && approx(radius, 0.075, 1e-12) && approx(track, 0.38, 1e-12);
      case _:
        false;
    }, "each wheel's direction comes from its shaft: the right one rolls back on a positive rate");

    final harness = SimulationHarness(0.02);
    final runtime = harness.simulation.addRobotAtPose(blueprint, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]);
    final robot = SimulatedRobot("mobile-base",
      runtime,
      model.name,
      [for (link in model.links) link.id],
      [for (joint in model.joints) joint.id]);
    final base = materia.robot.autonomy.mobile.MobileBase.fromBlueprint(robot, blueprint);
    final plant = DifferentialDrivePlant(harness, 0, base);
    final odometry = base.driveModel.createOdometry();
    if (odometry == null) throw "Differential mobile base should provide wheel odometry";
    var tick = 1;
    var snapshot = plant.step(Int64.ofInt(tick++));
    odometry.update(snapshot);
    // 0.5 m/s for ten 0.02 s ticks: 0.1 m straight ahead, each wheel turning 0.1 / 0.075 rad its own way.
    base.command(Twist2(0.5, 0.0));
    for (_ in 0...10) odometry.update(snapshot = plant.step(Int64.ofInt(tick++)));
    check(approx(plant.pose.x, 0.1, 1e-9) && approx(plant.pose.y, 0.0, 1e-9) && approx(plant.pose.yaw, 0.0, 1e-9),
      "the chassis rolls straight ahead at the commanded speed");
    final chassis = harness.simulation.linkPose(0, 0);
    check(approx(chassis.position[0], 0.1, 1e-6) && approx(chassis.position[2], 0.0, 1e-6),
      "the chassis link, which carries the base's parts, moves with the drive");
    check(approx(snapshot.velocities.get(0), 0.5 / 0.075, 1e-6)
      && approx(snapshot.velocities.get(1), -0.5 / 0.075, 1e-6),
      "the wheel joints spin at v / r, the right one negative");
    // A positive yaw rate turns the base counter-clockwise in place.
    base.command(Twist2(0.0, 1.0));
    for (_ in 0...10) odometry.update(snapshot = plant.step(Int64.ofInt(tick++)));
    check(approx(plant.pose.yaw, 0.2, 1e-9) && approx(plant.pose.x, 0.1, 1e-9),
      "the base turns in place counter-clockwise at the commanded rate");
    final estimate = odometry.current();
    check(approx(estimate.x, plant.pose.x, 2e-3) && approx(estimate.yaw, plant.pose.yaw, 2e-2),
      'wheel odometry follows the chassis (${estimate.x}, ${estimate.yaw} vs ${plant.pose.x}, ${plant.pose.yaw})');
    harness.dispose();
  }
}
