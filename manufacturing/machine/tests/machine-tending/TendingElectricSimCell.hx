import RobotKitRuntime;
import TendingElectricEdgeExecutor.TendingContactPolicy;
import TendingElectricEdgeExecutor.TendingElectricEdge;
import TendingElectricRecords;
import TendingGraspRegistration.TendingGraspAlignment;
import TendingGraspRegistration.TendingGraspQueryControls;
import TendingGraspRegistration.TendingObservedPathProof;
import TendingReleasedStockReturnCheck.TendingReturnProof;
import TendingSeatPolicy.TendingSeatOrientation;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.robot.core.JointTarget;
import materia.robot.runtime.RobotContact;
import materia.robot.runtime.RobotContactOtherKind;
import materia.robot.runtime.RobotRuntime;
import materia.robot.simulation.SimulatedContactSurfaces;
import materia.robot.simulation.SimulatedElectricGripper;
import materia.robot.simulation.SimulationHarness;
import nativekit.sim.MotionType;
import nativekit.sim.SimContact;
import nativekit.sim.SimInertialProperties;
import nativekit.sim.SimObject;
import nativekit.sim.SimShape;
import nativekit.sim.SimWorldOptions;
import std.Int64;
import std.json.JsonValue;

typedef TendingGraspObservation = {
  var side:String;
  var slot:Int;
  var time:Float;
  var commandComplete:Bool;
  var openingMm:Float;
  var wristFrame:TendingFrameRecord;
  var pose:materia.spatial.Transform3;
}

/** Released or clamped stock measured against its fixture datum. */
typedef TendingSeatObservation = {
  var station:String;
  var slot:Int;
  @:optional var datum:String;
  var orientationConstraint:TendingSeatOrientation;
  @:optional var supportLoadRequired:Bool;
  var time:Float;
  var supportContacts:Array<String>;
  var positionErrorMm:Float;
  var orientationErrorRad:Float;
  var speedMmPerSecond:Float;
  var angularSpeedRadPerSecond:Float;
  var stableSamples:Int;
  var pose:materia.spatial.Transform3;
}

typedef TendingExtractionObservation = {
  var caseReference:String;
  var deltaMm:Array<Float>;
  var slowSteps:Int;
  var policy:TendingExtractionPolicy;
  var guardedProof:TendingObservedPathProof;
  var freeProof:TendingObservedPathProof;
  var rejoinedOriginalOutgoingIndex:Int;
  var peakGuardedPointSpeedMmPerSecond:Float;
  var simulationOnly:Bool;
}

/** Progress of the active route, or of the contact search that ends it. */
typedef TendingRouteObservation = {
  var caseReference:String;
  @:optional var withdrawal:Bool;
  @:optional var edgeIndex:Int;
  @:optional var edgeCount:Int;
  @:optional var phase:String;
  @:optional var sampleIndex:Int;
  @:optional var holding:Bool;
}

typedef TendingStopObservation = {
  var latched:Bool;
  var armAtRest:Bool;
  var stopFailure:Null<String>;
  var grippedObjects:Array<Int>;
  var automaticRetry:Bool;
  var virtualMachiningStopped:Bool;
}

/** Fixture scene, initial placement and physics backend options for `TendingElectricSimCell`. */
typedef TendingElectricSimCellConfig = {
  var fixturesScene:SceneArtifactData;
  var park:Array<Float>;
  var placement:AssemblyFrame;
  var load:Array<Float>;
  var backend:Int;
  @:optional var initialOpenSide:Null<String>;
  @:optional var initialDoorOpen:Bool;
}

/** Shared arm, electric jaws, fixtures and free stock in Materia's physics world. */
class TendingElectricSimCell implements std.Disposable {
  public final harness:SimulationHarness;
  public final solverOptions:SimWorldOptions;
  public final runtime:RobotRuntime;
  public final names:Map<Int, String> = [];
  public final bodyNames:Map<Int, String> = [];
  public final stock:Map<Int, SimObject> = [];
  public final stockMassProperties:Map<Int, materia.robot.tool.MassProperties> = [];
  public final grips:Map<String, SimulatedElectricGripper> = [];
  public final fixtureState:AssemblyState;
  public final fixtures:Map<String, SimObject> = [];
  public final driver:TendingElectricSimDriver;
  final doorStroke:Float;
  public final viseClosedPositionMm:Float;
  final plc = materia.cnc.controller.RobotInterface();
  final zone:TendingElectricZone;
  final doorClosedFrame:AssemblyFrame;
  final doorOpenFrame:AssemblyFrame;
  final viseOpenFrame:AssemblyFrame;
  final viseClosedFrame:AssemblyFrame;
  final stockField:materia.spatial.Transform3;
  public var progressPath = "manufacturing/machine/tests/machine-tending/build/electric-physics-progress.json";
  public final graspObservations:Array<TendingGraspObservation> = [];
  public final seatObservations:Array<TendingSeatObservation> = [];
  public final seatingTrace:Array<TendingSeatObservation> = [];
  // A search records different fields when it completes, stops or exceeds its force limit.
  public final locatingObservations:Array<JsonValue> = [];
  public final placingObservations:Array<JsonValue> = [];
  public final registrationObservations:Array<{
    caseReference:String,
    phase:String,
    alignment:TendingGraspAlignment
  }> = [];
  public final extractionObservations:Array<TendingExtractionObservation> = [];
  var lastExecutionPointSpeed = 0.0;
  final registeredStarts:Map<String, Bool> = [];
  public final releasedStockReturnChecks:Array<TendingReturnProof> = [];
  final stoppedSearches:Map<String, TendingLocatingCorridor> = [];
  public private(set) var routeObservation:Null<TendingRouteObservation> = null;
  public private(set) var running = false;
  public private(set) var plcAlarm = 0;
  var request = 0;
  var completePulse = false;
  var lastOutput:Null<materia.cnc.controller.RobotInterfaceOutputs> = null;
  var tickCount = 0;
  var releasing:Null<String> = null;
  public function new(public final scene:TendingElectricSimScene,
      config:TendingElectricSimCellConfig) {
    final fixturesScene = config.fixturesScene;
    final park = config.park;
    final placement = config.placement;
    final load = config.load;
    final backend = config.backend;
    final initialOpenSide = config.initialOpenSide;
    final initialDoorOpen = config.initialDoorOpen ?? false;
    scene.gravity.mount(materia.spatial.Transform3(placement.x * 0.001, placement.y * 0.001, placement.z * 0.001,
      placement.qx, placement.qy, placement.qz,
      placement.qw));
    solverOptions = {
      integrator: 2,
      frictionCone: 2,
      frictionImpedanceRatio: 10,
      noslipIterations: 10,
      solverTolerance: 1e-12,
      arenaMemoryBytes: 128 * 1024 * 1024
    };
    harness = SimulationHarness(0.01, 10, backend, solverOptions);
    final fixtureDef = fixturesScene.assemblyDefinition;
    if (fixtureDef == null) throw "Missing fixtures scene assembly definition";
    fixtureState = AssemblyState(fixtureDef);
    // The authored default is the preset blank-contact position, not cylinder end travel.
    viseClosedPositionMm = fixtureState.joint("mill/mill/vise/jaw");
    if (!Math.isFinite(viseClosedPositionMm) || viseClosedPositionMm <= 0) throw "Missing authored vise grip position";
    for (i in 0...3) fixtureState.setJoint("mill/mill/" + ["x", "y", "z"][i], load[i]);
    fixtureState.setJoint("mill/door", 0);
    fixtureState.setJoint("mill/mill/vise/jaw", 0);
    final definition:materia.assembly.AssemblyDefinition = fixturesScene.assemblyDefinition
      ?? throw Exception("Missing fixture assembly definition");
    doorStroke = 0;
    for (j in definition.joints) {
      if (j.id == "mill/door") {
        doorStroke = j.limits.upper
          ?? throw Exception("Missing door travel limit");
      }
    }
    doorClosedFrame = fixtureState.worldPose("mill/doorSlider");
    viseOpenFrame = fixtureState.worldPose("mill/mill/vise/movingJaw");
    fixtureState.setJoint("mill/door", doorStroke);
    doorOpenFrame = fixtureState.worldPose("mill/doorSlider");
    fixtureState.setJoint("mill/door", 0);
    fixtureState.setJoint("mill/mill/vise/jaw", viseClosedPositionMm);
    viseClosedFrame = fixtureState.worldPose("mill/mill/vise/movingJaw");
    fixtureState.setJoint("mill/mill/vise/jaw", 0);
    final sensorDefinitions:Array<materia.assembly.AssemblyDefinition.AssemblySensor> = definition.sensors
      ?? throw Exception("Missing fixture sensors");
    final sensor = [for (s in sensorDefinitions) if (s.id == "mill/stock-present") s][0];
    final occurrence = sensor.occurrence;
    final connector = sensor.connector;
    if (occurrence == null || connector == null) throw "Stock-present sensor requires occurrence and connector";
    final stockMount = fixtureState.worldConnector(occurrence, connector);
    final centre = AssemblyFrames.transformPoint(stockMount, 0, 0, 12.5);
    stockField = materia.spatial.Transform3(centre.x * 0.001,
      centre.y * 0.001,
      centre.z * 0.001,
      stockMount.qx,
      stockMount.qy,
      stockMount.qz,
      stockMount.qw);
    runtime = harness.simulation.addRobotAtPose(scene.blueprint,
      [placement.x * 0.001, placement.y * 0.001, placement.z * 0.001],
      [placement.qx, placement.qy, placement.qz, placement.qw]);
    harness.space.session.beginTopologyUpdate();
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(fixturesScene);
    final moving:Map<String, Bool> = [];
    final initial:Map<String, AssemblyFrame> = [];
    for (o in fixtureState.definition.occurrences) initial.set(o.id, fixtureState.worldPose(o.id));
    for (joint in ["mill/door", "mill/mill/vise/jaw"]) {
      fixtureState.setJoint(joint, joint == "mill/door" ? doorStroke : viseClosedPositionMm);
      for (o in fixtureState.definition.occurrences) {
        final a:AssemblyFrame = initial.get(o.id) ?? throw Exception('Missing initial pose ${o.id}');
        final b = fixtureState.worldPose(o.id);
        if (Math.abs(a.x - b.x) + Math.abs(a.y - b.y) + Math.abs(a.z - b.z) > 0.000001) moving.set(o.id, true);
      }
      fixtureState.setJoint(joint, 0);
    }
    if (initialDoorOpen) fixtureState.setJoint("mill/door", doorStroke);
    for (o in fixtureState.definition.occurrences) {
      if (o.id.startsWith("outfeed/blank-")) continue;
      final d = [for (d in definition.definitions) if (d.id == o.definition) d][0];
      final part = [for (p in physical.parts) if (p.id == o.definition) p][0];
      var pieces = materia.assembly.AssemblyPhysical.collisionPieces(o.id, d, part);
      if (d.collisionHulls == null) {
        final rendered = [for (p in fixturesScene.parts) if (p.id == o.definition) p][0];
        pieces = [materia.spatial.ConvexHullVertices.enclosingFromMesh(rendered.vertices,
          rendered.vertexCount, 0.001, 0).vertices];
      }
      if (pieces.length == 0) continue;
      final shape = SimShape.compoundConvex([for (piece in pieces) [for (v in piece) v * 0.001]]);
      final blank = o.id.startsWith("infeed/blank-");
      final pose = pose(fixtureState.worldPose(o.id));
      final surface = SimulatedContactSurfaces.environmentPart();
      final properties = blank ? AssemblyPhysicalPartView.massProperties(part, physical.metresPerUnit) : null;
      var inertial:Null<SimInertialProperties> = null;
      if (properties != null) {
        if (properties.massKg <= 0
          || properties.inertia == null) {
          throw "Free stock needs positive CAD mass and inertia";
        }
        final c = properties.centerOfMass;
        final t:materia.robot.spatial.Inertia3 = properties.inertia;
        inertial = SimInertialProperties([c.x, c.y, c.z], [t.xx, t.xy, t.xz, t.xy, t.yy, t.yz, t.xz, t.yz, t.zz]);
      }
      final object = harness.space.session.createObject(if (blank) MotionType.Dynamic else if (moving.exists(o.id))
        MotionType.Kinematic else MotionType.Static,
        shape,
        pose,
        properties?.massKg ?? 0,
        null,
        surface,
        inertial);
      names.set(object.handle.rawValue, o.id);
      bodyNames.set(harness.simulation.objectBody(object).rawValue, o.id);
      if (blank) {
        final slot = o.id.substr("infeed/blank-".length).split("-");
        final index = Int.parse(slot[0].trim()).unwrap() * 3 + Int.parse(slot[1].trim()).unwrap();
        stock.set(index, object);
        if (properties != null) stockMassProperties.set(index, properties);
      } else {
        fixtures.set(o.id, object);
      }
    }
    final riser:SimObject = fixtures.get("armRiser") ?? throw Exception("Missing arm riser");
    harness.simulation.excludeContactPair(0, 0, riser);
    harness.space.session.endTopologyUpdate();
    final q = [for (_ in 0...scene.blueprint.jointCount) 0.0];
    for (i in 0...6) q[scene.armJoints[i]] = park[i];
    for (side in ["a", "b"]) {
      final leader:Int = scene.jawJoints.get(side) ?? throw Exception('Missing jaw joint $side');
      q[leader] = scene.jawTarget(side, side == initialOpenSide ? 25 : 17);
      for (c in scene.blueprint.couplings) {
        if (c.leader == leader) q[c.follower] = c.ratio * q[leader] + c.offset;
      }
      grips.set(side,
        SimulatedElectricGripper(harness.simulation,
        0,
        leader,
        scene.jawLinks.get(side) ?? throw Exception('Missing jaw link $side'),
        {
          openPosition: scene.jawTarget(side, 25),
          graspPosition: scene.jawTarget(side, 0),
          effort: 70,
          maxSpeed: 0.005,
          initialPosition: scene.jawTarget(side, side == initialOpenSide ? 25 : 17)
        }));
    }
    harness.simulation.setJointPositions(0, q);
    scene.gravity.check(q, scene.armJoints);
    final gravity = scene.gravity.torques(q);
    runtime.submitTargets([for (i in 0...6) {
      final j = scene.armJoints[i], drive = scene.blueprint.joints[j];
      if (drive.servoStiffness <= 0) throw "Electric arm requires an explicit servo loop";
      JointTarget.servo(j, park[i], 0, drive.servoStiffness, drive.servoDamping, gravity[j]);
    }], 1);
    for (side in ["a", "b"]) {
      final grip:SimulatedElectricGripper = grips.get(side) ?? throw Exception('Missing grip $side');
      grip.position(scene.jawTarget(side, side == initialOpenSide ? 25 : 17));
    }
    driver = TendingElectricSimDriver(harness, runtime, scene, names, [for (g in grips) g]);
    driver.bodyNames = bodyNames;
    zone = TendingElectricZone(scene, harness.simulation, fixtureState, stock);
    tick();
  }
  public static function pose(f:AssemblyFrame):materia.spatial.Transform3 return materia.spatial.Transform3(f.x * 0.001,
    f.y * 0.001,
    f.z * 0.001,
    f.qx,
    f.qy,
    f.qz,
    f.qw);
  public function wristFrame():AssemblyFrame {
    final p = harness.simulation.linkPose(0, scene.flangeLink);
    return AssemblyFrame(p.position[0], p.position[1], p.position[2], p.rotation[0], p.rotation[1], p.rotation[2],
      p.rotation[3]);
  }
  public function tick():Void {
    driver.advance(0.01);
    harness.step(Int64.fromFloat(tickCount++ * 10000000.0));
    driver.checkRetention(releasing);
    updatePlc();
    if (runtime.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT) {
      driver.stopAndHold();
      throw "Physics runtime safety fault";
    }
  }
  public function door(open:Bool):Void {
    request = open ? 1 : 2;
    tick();
    fixtureMotion("mill/door", open ? doorStroke : 0, 2);
    request = 0;
    tick();
  }
  function fixtureMotion(joint:String, target:Float, stepMm:Float):Void {
    final from = fixtureState.joint(joint);
    var steps = Math.ceil(Math.abs(target - from) / stepMm);
    if (steps < 1) steps = 1;
    for (i in 1...steps + 1) {
      fixtureState.setJoint(joint, from + (target - from) * i / steps);
      for (id => value in fixtures) {
        final object:SimObject = value;
        if (object.motion == MotionType.Kinematic) object.drive(pose(fixtureState.worldPose(id)));
      }
      tick();
      final contacts = harness.simulation.robotContacts(runtime);
      for (contact in contacts) {
        if (contact.active) {
          var intended = false;
          for (grip in grips) {
            if (contact.otherKind == RobotContactOtherKind.Object && grip.jawContact(contact.linkIndex)
              && grip.grippedObjects(contacts).contains(contact.otherObject)) {
              intended = true;
            }
          }
          if (!intended) {
            driver.stopAndHold();
            throw "Fixture motion contacted the parked robot/tool";
          }
        }
      }
    }
  }
  public function clamp(closed:Bool):Void {
    request = closed ? 3 : 4;
    tick();
    fixtureMotion("mill/mill/vise/jaw", closed ? viseClosedPositionMm : 0, 0.05);
    request = 0;
    tick();
  }
  function sideOf(profile:TendingRuntimeProfile):String {
    final pieces = profile.caseReference.split("/");
    return pieces[pieces.length - 1];
  }
  function prepare(selected:String):Void {
    for (side in ["a", "b"]) {
      if (!driver.carrying(side)) {
        final grip:SimulatedElectricGripper = grips.get(side) ?? throw Exception('Missing grip $side');
        grip.position(scene.jawTarget(side, side == selected ? 25 : 17));
      }
    }
    for (_ in 0...500) {
      tick();
      var ready = true;
      for (side in ["a", "b"]) {
        if (!driver.carrying(side)) {
          final grip:SimulatedElectricGripper = grips.get(side) ?? throw Exception('Missing grip $side');
          if (Math.abs(scene.jawOpeningMm(side, grip.opening()) - (side == selected ? 25 : 17)) > 0.01) ready = false;
        }
      }
      final contacts = harness.simulation.robotContacts(runtime);
      for (contact in contacts) {
        if (contact.active) {
          var intended = false;
          for (grip in grips) {
            if (contact.otherKind == RobotContactOtherKind.Object && grip.jawContact(contact.linkIndex)
              && grip.grippedObjects(contacts).contains(contact.otherObject)) {
              intended = true;
            }
          }
          if (!intended) {
            driver.stopAndHold();
            throw "Contact while preparing the electric grippers at park";
          }
        }
      }
      if (ready) return;
    }
    driver.stopAndHold();
    throw "Electric jaw preparation timeout";
  }
  public function route(profile:TendingRuntimeProfile, withdrawal:Bool, slot:Int):Void {
    if (!withdrawal) prepare(sideOf(profile));
    driver.activeStock = stock.get(slot);
    if (withdrawal && profile.registration != null) {
      if (!registeredStarts.exists(profile.caseReference))
        throw "Vise extraction requires its registered grasp";
      registeredStarts.remove(profile.caseReference);
      extractRegistered(profile, slot);
      return;
    }
    final placement = profile.placing;
    final placing = !withdrawal && placement != null;
    var edges = TendingElectricRuntimeProfile.executable(if (placement == null)(if (withdrawal) profile.outgoing
      else profile.incoming) else if (withdrawal) placement.outgoing else placement.incoming);
    final search = withdrawal ? stoppedSearches.get(profile.caseReference) : null;
    if (search != null) {
      final samples = search.samples;
      final current = driver.joints();
      // A contact can stop anywhere on the certified search corridor. Reject a
      // measured posture outside its existing joint tracking allowance.
      var segment = -1;
      var bestError = Math.POSITIVE_INFINITY;
      for (i in 1...samples.length) {
        var d = 0.0;
        var t = 0.0;
        for (j in 0...6) {
          final v = samples[i][j] - samples[i - 1][j];
          d += v * v;
          t += (current[j] - samples[i - 1][j]) * v;
        }
        t = d == 0 ? 0 : Math.max(0, Math.min(1, t / d));
        var fits = true;
        var error = 0.0;
        for (j in 0...6) {
          final delta = current[j] - (samples[i - 1][j] + t * (samples[i][j] - samples[i - 1][j]));
          if (Math.abs(delta) > 0.00001) fits = false;
          error += delta * delta;
        }
        if (fits && error < bestError) {
          segment = i;
          bestError = error;
        }
      }
      if (segment < 0 || !search.limits.returnCorridorClear || search.limits.returnPolicy
        != "reverse executed search samples") {
        throw "Measured locating stop is outside its certified reverse corridor";
      }
      final returning:Array<TendingElectricEdge> = [];
      var from = current;
      for (reverse in 0...segment) {
        final to = samples[segment - 1 - reverse];
        returning.push({
          kind: "jointEdge",
          from: from,
          to: to,
          contactPolicy: null,
          separating: true
        });
        from = to;
      }
      edges = returning.concat(edges);
      stoppedSearches.remove(profile.caseReference);
    }
    if (search != null) {
      releasedStockReturnChecks.push(TendingReleasedStockReturnCheck.run(scene,
        harness.simulation,
        stock.get(slot) ?? throw Exception('Missing stock $slot'),
        driver.carriedObjects(),
        edges));
    }
    executeEdges(profile, withdrawal, edges);
    if (placing) placeAtEntry(profile, slot);
  }
  function executeEdges(profile:TendingRuntimeProfile,
      withdrawal:Bool, edges:Array<TendingElectricEdge>, ?pointSpeedLimitMmPerSecond:Float):Void {
    final pointLimit = pointSpeedLimitMmPerSecond ?? 0.0;
    if (!Math.isFinite(pointLimit) || pointLimit < 0) throw "Invalid carried point-speed limit";
    lastExecutionPointSpeed = 0;
    final executor = TendingElectricEdgeExecutor(edges, driver, 0.00001, driver.configure);
    // Tick first admits the edge, then the shared world advances before the next feedback observation.
    for (iteration in 0...900000) {
      routeObservation = {
        caseReference: profile.caseReference,
        withdrawal: withdrawal,
        edgeIndex: executor.edgeIndex(),
        edgeCount: edges.length
      };
      executor.tick(0.01);
      if (pointLimit > 0) {
        final frame = harness.space.session.capture();
        var maximum = 0.0;
        for (object in driver.carriedObjects()) {
          final body = frame.bodyState(harness.simulation.objectBody(object));
          final linear = Math.sqrt(body.linearVelocityX * body.linearVelocityX
            + body.linearVelocityY * body.linearVelocityY + body.linearVelocityZ * body.linearVelocityZ);
          final angular = Math.sqrt(body.angularVelocityX * body.angularVelocityX
            + body.angularVelocityY * body.angularVelocityY + body.angularVelocityZ * body.angularVelocityZ);
          maximum = Math.max(maximum, (linear + object.shape.boundingRadius() * angular) * 1000);
        }
        frame.dispose();
        lastExecutionPointSpeed = Math.max(lastExecutionPointSpeed, maximum);
        if (maximum > pointLimit) {
          driver.stopAndHold();
          throw "Guarded separation carried point-speed exceeded: " + maximum;
        }
      }
      if (iteration % 100 == 0) {
        std.fs.Files.writeText(progressPath,
          CanonicalJson.write({
            caseReference: profile.caseReference,
            withdrawal: withdrawal,
            edgeIndex: executor.edgeIndex(),
            edgeCount: edges.length,
            simulationSeconds: harness.simulation.simulationTime(),
            joints: driver.joints(),
            stopped: executor.stopped,
            failure: executor.failure
          })).unwrap();
      }
      if (executor.stopped) throw executor.failure ?? "Electric route executor stopped";
      if (executor.complete) return;
      tick();
    }
    throw "Electric route runner exhausted its tick budget";
  }
  function observedObjectFrame(object:SimObject):AssemblyFrame {
    final p = harness.simulation.objectPose(object);
    return AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw);
  }
  function extractRegistered(profile:TendingRuntimeProfile, slot:Int):Void {
    final registration = profile.registration;
    final policy = registration?.extraction;
    final object:SimObject = stock.get(slot) ?? throw Exception('Missing stock $slot');
    if (policy == null || !driver.carryingObject(object)
      || fixtureState.joint("mill/mill/vise/jaw") != 0 || fixtureState.joint("mill/door")
      != doorStroke) {
      throw "Registered extraction needs an open vise, open door and confirmed grasp";
    }
    final seat = fixtureState.worldConnector("mill/mill/vise/body", "seat");
    final load = fixtureState.worldConnector("mill/mill/vise/body",
      "load");
    final x = AssemblyFrames.transformVector(seat, 1, 0, 0);
    final up = AssemblyFrames.transformVector(seat, 0, 0, 1);
    final clearance = policy.clearanceXmm;
    final delta:Array<Float> = [
      load.x - seat.x + x.x * clearance,
      load.y - seat.y + x.y * clearance,
      load.z - seat.z + x.z * clearance
    ];
    var length = 0.0;
    for (v in delta) length += v * v;
    length = Math.sqrt(length);
    final samples = TendingGraspRegistration.escape(scene,
      harness.simulation, delta, policy.maximumStepMm);
    final step = length / (samples.length - 1);
    var slowCount = Math.ceil(policy.slowSeparationDistanceMm / step);
    slowCount = Math.max(1, Math.min(samples.length - 1, slowCount)).toInt();
    final nominal = profile.outgoing;
    final departure = nominal[0].contactPolicy;
    if (departure == null) throw "Registered extraction needs its reviewed contact policy";
    final contacts = departure.expectedContacts;
    final slow = samples.slice(0, slowCount + 1);
    final workingProof = TendingGraspRegistration.checkPath(scene,
      harness.simulation,
      observedFixedObjects(),
      driver.carriedGrasps(),
      slow,
      object.handle.rawValue,
      contacts);
    final guard:TendingContactPolicy = {
      expectedContacts: contacts,
      approach: {maxTravelMm: slowCount * step + 0.12, requireContactAtArrival: false},
      withdrawal: {maxTravelMm: slowCount * step + 0.12},
      timeoutSeconds: policy.timeoutSeconds,
      forceLimitN: policy.forceLimitN,
      speedLimitMmPerSecond: policy.speedLimitMmPerSecond
    };
    var edges:Array<TendingElectricEdge> = [];
    for (i in 1...slow.length) {
      edges.push({
        kind: "guardedJointEdge",
        from: slow[i - 1],
        to: slow[i],
        contactPolicy: guard,
        separating: true
      });
    }
    driver.minimumMotionSeconds = 1.875 * step / policy.commandSpeedMmPerSecond;
    executeEdges(profile, true, edges, policy.totalPointSpeedLimitMmPerSecond);
    driver.minimumMotionSeconds = 0;
    final peak = lastExecutionPointSpeed;
    final relative = AssemblyFrames.compose(AssemblyFrames.inverse(wristFrame()),
      observedObjectFrame(object));
    var top = Math.NEGATIVE_INFINITY;
    for (id => value in fixtures) {
      if (id.startsWith("mill/mill/vise/")) {
        final fixture:SimObject = value ?? throw Exception('Missing fixture $id');
        final frame = observedObjectFrame(fixture);
        final vertices = fixture.shape.convexVertices();
        for (i in 0...(vertices.length / 3).toInt()) {
          final p = AssemblyFrames.transformPoint(frame, vertices[i * 3], vertices[i * 3 + 1], vertices[i * 3 + 2]);
          top = Math.max(top, p.x * up.x + p.y * up.y + p.z * up.z);
        }
      }
    }
    if (top < -1e90) throw "Missing physical vise height for extraction";
    var rejoin = -1;
    final vertices = object.shape.convexVertices();
    for (i in 0...nominal.length) {
      if (rejoin < 0) {
        final frame = AssemblyFrames.compose(TendingGraspRegistration.wristAt(scene, harness.simulation,
          nominal[i].to),
          relative);
        var bottom = Math.POSITIVE_INFINITY;
        for (j in 0...(vertices.length / 3).toInt()) {
          final p = AssemblyFrames.transformPoint(frame, vertices[j * 3], vertices[j * 3 + 1], vertices[j * 3 + 2]);
          bottom = Math.min(bottom, p.x * up.x + p.y * up.y + p.z * up.z);
        }
        if (bottom >= top + policy.airRejoinClearanceMm * 0.001) rejoin = i;
      }
    }
    if (rejoin < 0) throw "No reviewed withdrawal waypoint clears the observed vise";
    final path = [driver.joints()];
    for (i in slowCount + 1...samples.length) path.push(samples[i]);
    path.push(nominal[rejoin].to);
    for (i in rejoin + 1...nominal.length) path.push(nominal[i].to);
    final freeProof = TendingGraspRegistration.checkPath(scene,
      harness.simulation,
      observedFixedObjects(),
      driver.carriedGrasps(),
      path,
      -1,
      []);
    extractionObservations.push({
      caseReference: profile.caseReference,
      deltaMm: delta,
      slowSteps: slowCount,
      policy: policy,
      guardedProof: workingProof,
      freeProof: freeProof,
      rejoinedOriginalOutgoingIndex: rejoin,
      peakGuardedPointSpeedMmPerSecond: peak,
      simulationOnly: true
    });
    edges = [];
    for (i in 1...path.length) {
      edges.push({
        kind: "jointEdge",
        from: path[i - 1],
        to: path[i],
        contactPolicy: null,
        separating: true
      });
    }
    executeEdges(profile, true, edges);
  }
  public function locate(profile:TendingRuntimeProfile, slot:Int, startIndex:Int = 0):Void {
    final locating = profile.locating;
    if (locating == null) throw "Contact locating requires its reviewed search corridor";
    final samples = locating.samples;
    if (startIndex < 0 || startIndex >= samples.length - 1) throw "Invalid seeded search entry";
    final seat = fixtureState.worldConnector("mill/mill/vise/body", "seat");
    final axis = AssemblyFrames.transformVector(seat,
      1,
      0,
      0);
    contactSearch(profile,
      slot,
      locating.limits,
      samples.slice(startIndex),
      axis,
      locatingObservations,
      samples);
  }
  /** Seeded tests and production share exactly the same final support-search action. */
  public function placeAtEntry(profile:TendingRuntimeProfile, slot:Int):Void {
    final placing = profile.placing;
    if (placing == null) throw "Support placement requires its reviewed final approach";
    final object:SimObject = stock.get(slot) ?? throw Exception('Missing stock $slot');
    final target = seatingTarget("outfeedTray", slot);
    final axis = AssemblyFrames.transformVector(target,
      0,
      0,
      1);
    final at = harness.simulation.objectPose(object);
    final vertices = object.shape.convexVertices();
    var clearance = Math.POSITIVE_INFINITY;
    final observed:AssemblyFrame = AssemblyFrame(at.x, at.y, at.z, at.qx, at.qy, at.qz, at.qw);
    for (i in 0...(vertices.length / 3).toInt()) {
      final world = AssemblyFrames.transformPoint(observed, vertices[i * 3], vertices[i * 3 + 1], vertices[i * 3 + 2]);
      clearance = Math.min(clearance,
        ((world.x - target.x
        * 0.001) * axis.x + (world.y - target.y * 0.001) * axis.y + (world.z - target.z * 0.001) * axis.z) * 1000);
    }
    final required = placing.limits.minimumPresearchClearanceMm;
    if (required == null || vertices.length < 12
      || clearance < required) {
      throw "Measured stock lacks its required clearance before support search: "
        + clearance;
    }
    contactSearch(profile,
      slot,
      placing.limits,
      placing.samples,
      axis,
      placingObservations,
      placing.samples);
  }
  function contactSearch(profile:TendingRuntimeProfile,
      slot:Int,
      policy:TendingContactSearchPolicy,
      samples:Array<Array<Float>>,
      axis:{x:Float, y:Float, z:Float},
      observations:Array<JsonValue>,
      returnSamples:Array<Array<Float>>):Void {
    final action = TendingContactSearchAction(policy),
      object:SimObject = stock.get(slot) ?? throw Exception('Missing stock $slot');
    final expected = TendingContactSearchAction.contactNames(policy);
    function isExpected(name:Null<String>):Bool return name != null && expected.contains(name);
    if (!driver.carryingObject(object) || !TendingElectricRuntimeProfile.same(driver.joints(),
      samples[0], 0.00001)) {
      throw "Contact search requires the confirmed grasp at its clearance endpoint";
    }
    var start = wristFrame(), index = 1, held = false, edgeStarted = false;
    var peakApproachClosing = 0.0, peakHeldPoint = 0.0, peakTotalPoint = 0.0;
    driver.configure({kind: "guardedJointEdge", separating: false});
    // Quintic peak speed is 1.875 times average. Command rate and the
    // measured all-point bound are distinct: contact compliance can recoil.
    final commandSpeed = policy.commandSpeedMmPerSecond;
    if (!Math.isFinite(commandSpeed) || commandSpeed <= 0
      || commandSpeed > policy.speedLimitMmPerSecond * 0.25) {
      throw "Contact search command lacks measured-speed margin";
    }
    final sampleTravel = policy.sampleTravelMm, stepTravel = sampleTravel ?? 0.05;
    if (!Math.isFinite(stepTravel) || stepTravel <= 0) throw "Contact search requires a bounded sample distance";
    driver.minimumMotionSeconds = 1.875 * stepTravel / commandSpeed;
    final selectedHandle = harness.simulation.objectBody(object), selectedBody = selectedHandle.rawValue;
    var stockStart = harness.simulation.objectPose(object), radius = 0.0, vertices = object.shape.convexVertices();
    for (i in 0...(vertices.length / 3).toInt()) {
      radius = Math.max(radius,
        Math.sqrt(vertices[i
        * 3] * vertices[i * 3] + vertices[i * 3 + 1] * vertices[i * 3 + 1]
        + vertices[i * 3 + 2] * vertices[i * 3 + 2]));
    }
    if (!(radius > 0)) throw "Contact search needs the physical stock hull's motion bound";
    for (iteration in 0...40000) {
      routeObservation = {
        caseReference: profile.caseReference,
        phase: "contact-search",
        sampleIndex: index,
        holding: held
      };
      final observed = driver.feedback(), at = wristFrame();
      final dx = (at.x - start.x) * 1000, dy = (at.y - start.y) * 1000, dz = (at.z - start.z) * 1000;
      final travel = -(dx * axis.x + dy * axis.y + dz * axis.z),
        transverse = Math.sqrt(Math.max(0,
          dx * dx + dy * dy + dz * dz - travel * travel));
      if (travel < -0.001 || transverse > 0.12) {
        driver.stopAndHold();
        throw "Contact search left its approved Cartesian corridor";
      }
      for (contact in harness.simulation.robotContacts(runtime)) {
        if (contact.active && contact.otherKind
          == RobotContactOtherKind.Object && isExpected(names.get(contact.otherObject))) {
          driver.stopAndHold();
          throw "Robot/tool contacted a search fixture";
        }
      }
      final selectedContacts:Array<SimContact> = [];
      for (contact in harness.space.session.contacts()) {
        if (contact.active
          && (contact.bodyA == selectedBody || contact.bodyB == selectedBody)
          && isExpected(bodyNames.get(contact.bodyA == selectedBody ? contact.bodyB : contact.bodyA))) {
          if (!contact.wrenchValid) {
            driver.stopAndHold();
            throw "Contact search has no measured wrench";
          }
          selectedContacts.push(contact);
        }
      }
      final load = TendingContactSearchAction.contactLoad(selectedContacts, selectedBody, [axis.x, axis.y, axis.z]);
      final force = load.axialN,
        totalForce = load.resultantN,
        maximumContactForce = load.maximumContactN,
        sumContactMagnitudes = load.summedMagnitudesN;
      final selectedStopContact = selectedContacts.length > 0;
      if (Math.max(totalForce, maximumContactForce) > policy.forceLimitN) {
        observations.push(CanonicalJson.toJsonValue({
          caseReference: profile.caseReference,
          side: sideOf(profile),
          slot: slot,
          time: harness.simulation.simulationTime(),
          forceN: force,
          totalForceN: totalForce,
          maximumContactForceN: maximumContactForce,
          summedContactMagnitudesN: sumContactMagnitudes,
          policy: policy,
          failure: "contact search resultant or individual force exceeded",
          simulationOnly: true
        }));
        driver.stopAndHold();
        throw "Contact search resultant or individual force exceeded";
      }
      var reportedExpected = false;
      for (name in observed.contacts) {
        if (expected.contains(name)) reportedExpected = true;
      }
      if (reportedExpected && !selectedStopContact) {
        driver.stopAndHold();
        throw "Search contact belongs to another payload or the tool";
      }
      var rest = true;
      for (j in scene.armJoints) {
        if (Math.abs(harness.simulation.jointSample(0,
          j).get_velocity()) > 0.00005) {
          rest = false;
        }
      }
      final observedSpeed = observed.speedMmPerSecond ?? throw "Contact search requires measured speed feedback";
      final frame = harness.space.session.capture(), body = frame.bodyState(selectedHandle);
      frame.dispose();
      final linear = Math.sqrt(body.linearVelocityX * body.linearVelocityX
        + body.linearVelocityY * body.linearVelocityY + body.linearVelocityZ * body.linearVelocityZ);
      final angular = Math.sqrt(body.angularVelocityX * body.angularVelocityX
        + body.angularVelocityY * body.angularVelocityY + body.angularVelocityZ * body.angularVelocityZ);
      // Bound every stock point, including rotation about a stationary flange.
      final pointSpeed = (linear + radius * angular) * 1000;
      final closingSpeed = TendingContactSearchAction.closingPointSpeed(body.linearVelocityX * axis.x
        + body.linearVelocityY * axis.y + body.linearVelocityZ * axis.z,
        angular,
        radius) * 1000;
      final speed = Math.max(closingSpeed, observedSpeed);
      peakTotalPoint = Math.max(peakTotalPoint, pointSpeed);
      if (held) peakHeldPoint = Math.max(peakHeldPoint, pointSpeed);
      else peakApproachClosing = Math.max(peakApproachClosing, speed);
      final stockTravel = -((body.pose.x - stockStart.x)
        * axis.x + (body.pose.y - stockStart.y) * axis.y + (body.pose.z - stockStart.z) * axis.z) * 1000;
      if (Math.max(pointSpeed, observedSpeed) > 0.001) rest = false;
      var gap:Null<Float> = null;
      if (policy.restGapLimitMm != null && (held || force >= policy.contactThresholdN)) {
        if (expected.length != 1
          || !fixtures.exists(expected[0])) {
          throw "Touch-and-rest locating needs its physical stop";
        }
        gap = TendingGraspRegistration.observedGapMm(harness.simulation, object, fixtures.get(expected[0]));
      }
      action.observe({
        dt: 0.01,
        travelMm: Math.max(0, Math.max(travel, stockTravel)),
        contacts: observed.contacts,
        forceN: force,
        penetrationMm: observed.penetrationMm,
        speedMmPerSecond: speed,
        atRest: rest,
        totalPointSpeedMmPerSecond: pointSpeed,
        observedGapMm: gap
      });
      if (action.stopped) {
        observations.push(CanonicalJson.toJsonValue({
          caseReference: profile.caseReference,
          side: sideOf(profile),
          slot: slot,
          time: harness.simulation.simulationTime(),
          travelMm: travel,
          forceN: force,
          totalForceN: totalForce,
          maximumContactForceN: maximumContactForce,
          summedContactMagnitudesN: sumContactMagnitudes,
          penetrationMm: observed.penetrationMm,
          stockPointSpeedBoundMmPerSecond: pointSpeed,
          closingPointSpeedBoundMmPerSecond: closingSpeed,
          flangeSpeedMmPerSecond: observed.speedMmPerSecond,
          measuredClosingSpeedLimitMmPerSecond: policy.speedLimitMmPerSecond,
          totalPointSpeedLimitMmPerSecond: policy.totalPointSpeedLimitMmPerSecond,
          commandSpeedMmPerSecond: commandSpeed,
          observedStopGapMm: gap,
          failure: action.failure,
          simulationOnly: true
        }));
        driver.stopAndHold();
        throw action.failure ?? "Contact search failed";
      }
      if (action.holding && !held) {
        driver.holdAtContact();
        held = true;
      }
      if (action.complete) {
        final execution = runtime.snapshot();
        if (execution.trajectoryActive
          || execution.trajectoryQueueDepth != 0 || execution.safety != RobotKitRuntimeConstants.RK_SAFETY_READY) {
          driver.stopAndHold();
          throw "Contact search stop did not discard its unexecuted trajectory";
        }
        driver.minimumMotionSeconds = 0;
        stoppedSearches.set(profile.caseReference, {samples: returnSamples, limits: policy});
        observations.push(CanonicalJson.toJsonValue({
          caseReference: profile.caseReference,
          side: sideOf(profile),
          slot: slot,
          time: harness.simulation.simulationTime(),
          travelMm: travel,
          forceN: force,
          totalForceN: totalForce,
          maximumContactForceN: maximumContactForce,
          summedContactMagnitudesN: sumContactMagnitudes,
          penetrationMm: observed.penetrationMm,
          stockPointSpeedBoundMmPerSecond: pointSpeed,
          observedStopGapMm: gap,
          stableSamples: policy.stableSamples,
          policy: policy,
          peakApproachClosingSpeedMmPerSecond: peakApproachClosing,
          peakHeldPointSpeedMmPerSecond: peakHeldPoint,
          peakTotalPointSpeedMmPerSecond: peakTotalPoint,
          joints: driver.joints(),
          pose: harness.simulation.objectPose(object),
          simulationOnly: true
        }));
        return;
      }
      if (!held) {
        if (edgeStarted && observed.arrived) {
          index++;
          edgeStarted = false;
        }
        if (index >= samples.length) {
          action.finishSearch();
          driver.stopAndHold();
          throw action.failure ?? "Contact search exhausted samples";
        }
        if (!edgeStarted) {
          driver.start(samples[index]);
          edgeStarted = true;
        }
      }
      if (iteration % 100 == 0) {
        std.fs.Files.writeText(progressPath,
          CanonicalJson.write({
            phase: "contact-search",
            caseReference: profile.caseReference,
            side: sideOf(profile),
            slot: slot,
            simulationSeconds: harness.simulation.simulationTime(),
            travelMm: travel,
            forceN: force,
            holding: held
          })).unwrap();
      }
      tick();
    }
    driver.stopAndHold();
    throw "Contact search exhausted its bounded tick budget";
  }
  function observedFixedObjects():Array<{name:String, object:SimObject}> {
    final result:Array<{name:String, object:SimObject}> = [];
    for (id => value in fixtures) result.push({name: id, object: value});
    for (object in stock) {
      if (!driver.carryingObject(object)) {
        result.push({
          name: names.get(object.handle.rawValue) ?? throw Exception("Missing stock name"),
          object: object
        });
      }
    }
    return result;
  }
  public function registrationQueryControls():TendingGraspQueryControls return TendingGraspRegistration.controls(scene,
    harness.simulation,
    observedFixedObjects(),
    driver.carriedGrasps());
  function registerGrasp(profile:TendingRuntimeProfile, slot:Int):Void {
    final side = sideOf(profile);
    final policy = profile.registration;
    final object:SimObject = stock.get(slot) ?? throw Exception('Missing stock $slot');
    final grip:SimulatedElectricGripper = grips.get(side) ?? throw Exception('Missing grip $side');
    if (policy == null || driver.carryingObject(object)
      || Math.abs(fixtureState.joint("mill/mill/vise/jaw") - viseClosedPositionMm) > 1e-9
      || Math.abs(fixtureState.joint("mill/door") - doorStroke) > 1e-9 || scene.jawOpeningMm(side,
      grip.opening()) < 24.9) {
      throw "Observed vise grasp registration needs a clamped part, open door and open jaws";
    }
    final observed = harness.simulation.objectPose(object);
    final target = seatingTarget("vise", slot);
    final dx = observed.x * 1000 - target.x;
    final dy = observed.y * 1000 - target.y;
    final dz = observed.z * 1000 - target.z;
    final angle = TendingSeatPolicy.orientationError([observed.qx, observed.qy, observed.qz, observed.qw],
      [target.qx, target.qy, target.qz, target.qw],
      TendingSeatOrientation.FullPose);
    if (Math.sqrt(dx * dx + dy * dy + dz * dz) > policy.positionToleranceMm || angle
      > policy.orientationToleranceRad) {
      throw "Observed vise stock differs from its registered full-pose admission";
    }
    final alignment = TendingGraspRegistration.plan(scene,
      harness.simulation,
      object,
      side,
      observedFixedObjects(),
      driver.carriedGrasps(),
      policy.maximumPointMotionMm);
    executeEdges(profile,
      false,
      [{
        kind: "jointEdge",
        from: alignment.from,
        to: alignment.to,
        contactPolicy: null,
        separating: false
      }]);
    registrationObservations.push({
      caseReference: profile.caseReference,
      phase: "open-jaw grasp registration",
      alignment: alignment
    });
    registeredStarts.set(profile.caseReference, true);
  }
  public function grasp(side:String, slot:Int, ?registrationProfile:TendingRuntimeProfile):Void {
    if (registrationProfile != null) registerGrasp(registrationProfile, slot);
    final grip:SimulatedElectricGripper = grips.get(side) ?? throw Exception('Missing grip $side');
    final object:SimObject = stock.get(slot) ?? throw Exception('Missing stock $slot');
    grip.command(true);
    var stable = 0;
    for (_ in 0...1000) {
      tick();
      final contacts = harness.simulation.robotContacts(runtime);
      checkJawMotion(contacts, grip, object);
      if (_ % 100 == 0) {
        std.fs.Files.writeText(progressPath,
          CanonicalJson.write({
            phase: "grasp",
            side: side,
            slot: slot,
            simulationSeconds: harness.simulation.simulationTime(),
            commandComplete: grip.commandComplete(),
            openingMm: scene.jawOpeningMm(side, grip.opening()),
            objectPose: harness.simulation.objectPose(object)
          })).unwrap();
      }
      // Transient first contact is not a completed clamp: finish the bounded force ramp first.
      if (grip.commandComplete()
        && grip.grippedObjects(contacts).contains(object.handle.rawValue) && Math.abs(scene.jawOpeningMm(side,
        grip.opening()) - 17) <= 0.2) {
        stable++;
      }
      else {
        stable = 0;
      }
      if (stable >= 10) {
        graspObservations.push({
          side: side,
          slot: slot,
          time: harness.simulation.simulationTime(),
          commandComplete: grip.commandComplete(),
          openingMm: scene.jawOpeningMm(side, grip.opening()),
          wristFrame: AssemblyFrames.record(wristFrame()),
          pose: harness.simulation.objectPose(object)
        });
        driver.expectPayload(side, object, grip,
          stockMassProperties.get(slot) ?? throw Exception('Missing mass properties for stock $slot'));
        return;
      }
    }
    driver.stopAndHold();
    throw "Bilateral grasp confirmation timeout";
  }
  public function release(side:String, slot:Int):Void {
    final grip:SimulatedElectricGripper = grips.get(side) ?? throw Exception('Missing grip $side');
    final object:SimObject = stock.get(slot) ?? throw Exception('Missing stock $slot');
    releasing = side;
    grip.command(false);
    for (_ in 0...1000) {
      tick();
      final contacts = harness.simulation.robotContacts(runtime);
      checkJawMotion(contacts, grip, object);
      if (grip.released(contacts, object.handle.rawValue)) {
        driver.releasedPayload(side);
        releasing = null;
        return;
      }
    }
    driver.stopAndHold();
    throw "Release confirmation timeout";
  }
  function at(id:String, target:AssemblyFrame):Bool {
    final measured = harness.simulation.objectPose(fixtures.get(id) ?? throw Exception('Missing fixture $id'));
    return Math.abs(measured.x
      * 1000 - target.x) + Math.abs(measured.y * 1000 - target.y) + Math.abs(measured.z * 1000 - target.z) < 0.5;
  }
  function updatePlc():Void {
    final contacts = harness.simulation.robotContacts(runtime);
    final held:Array<Int> = [];
    for (grip in grips) {
      for (id in grip.grippedObjects(contacts)) held.push(id);
    }
    var present = false;
    for (object in stock) {
      if (object.overlapsVolume(stockField, [0.025, 0.025, 0.0125])) present = true;
    }
    final output = plc.update(materia.cnc.controller.RobotInterfaceInput({
      requestDoorOpen: request == 1,
      requestDoorClose: request == 2,
      requestClamp: request == 3,
      requestUnclamp: request == 4,
      cycleStart: request == 5,
      clear: zone.clear(held),
      faultReset: false,
      doorOpen: at("mill/doorSlider", doorOpenFrame),
      doorClosed: at("mill/doorSlider", doorClosedFrame),
      clamped: at("mill/mill/vise/movingJaw", viseClosedFrame),
      unclamped: at("mill/mill/vise/movingJaw", viseOpenFrame),
      partPresent: present,
      spindleStopped: !running,
      axesAtLoad: !running,
      cycleComplete: completePulse,
      toolChangeRequired: false
    }),
      0.01);
    plcAlarm = output.alarm;
    lastOutput = output;
    if (plcAlarm != 0) {
      driver.stopAndHold();
      throw 'Physical CNC PLC interlock alarm $plcAlarm';
    }
  }
  public function startCycle():Void {
    request = 5;
    tick();
    final output:materia.cnc.controller.RobotInterfaceOutputs = lastOutput ?? throw Exception("Missing last output");
    if (!output.startCycle) throw "Physical PLC refused cycle start";
    running = true;
    request = 0;
    tick();
  }
  public function cycleReady():Void {
    for (_ in 0...100) tick();
    running = false;
    completePulse = true;
    tick();
    completePulse = false;
    tick();
    final output:materia.cnc.controller.RobotInterfaceOutputs = lastOutput ?? throw Exception("Missing last output");
    if (!output.cycleComplete) throw "Physical PLC did not acknowledge cycle completion";
  }
  public function seatingTarget(station:String, slot:Int, datum:String = "seat"):AssemblyFrame {
    final occurrence = station
      == "vise" ? "mill/mill/vise/body" : station + "/seat-r" + (slot / 3).toInt() + "-c" + (slot % 3) + "-x-1-y-1";
    var target = fixtureState.worldConnector(occurrence, "seat");
    if (station == "vise" && datum == "supported-load") {
      final loading = fixtureState.worldConnector(occurrence, "load");
      final up = AssemblyFrames.transformVector(target,
        0,
        0,
        1);
      final height = (loading.x - target.x) * up.x + (loading.y - target.y) * up.y + (loading.z - target.z) * up.z;
      target = AssemblyFrame(loading.x - height * up.x, loading.y - height * up.y, loading.z - height * up.z,
        target.qx, target.qy, target.qz, target.qw);
    }
    return target;
  }
  public function checkPlaced(station:String, slot:Int, ?policy:TendingSeatingPolicy):Void {
    final object:SimObject = stock.get(slot) ?? throw Exception('Missing stock $slot');
    final datum = policy?.datum ?? "seat";
    final target = seatingTarget(station, slot, datum);
    var orientation = TendingSeatOrientation.FullPose;
    final constraint = policy?.orientationConstraint;
    if (constraint != null) orientation = TendingSeatPolicy.parseOrientation(constraint);
    final requireSupport = policy == null || policy.requireSupportLoad != false;
    if (driver.carryingObject(object)) throw "Support confirmation requires a confirmed release";
    var expected:Array<String> = [];
    if (station == "vise") expected = ["mill/mill/vise/parallel0", "mill/mill/vise/parallel1"];
    else for (x in [-1, 1]) {
      for (y in [-1,
        1]) {
        expected.push(station + "/seat-r" + (slot / 3).toInt() + "-c" + (slot % 3) + "-x" + x + "-y" + y);
      }
    }
    if (policy != null) expected = policy.supportContacts;
    final positionTolerance = policy?.positionToleranceMm ?? 1.0;
    final orientationTolerance = policy?.orientationToleranceRad ?? 0.001;
    final stableRequired = policy?.stableSamples ?? 10;
    final ticks = policy == null ? 200 : (policy.timeoutSeconds / 0.01).toInt();
    final minimumForce = policy?.minimumSupportForceN ?? 0.01;
    if (expected.length == 0 || stableRequired < 1 || ticks < stableRequired || !Math.isFinite(positionTolerance)
      || positionTolerance <= 0 || !Math.isFinite(orientationTolerance) || orientationTolerance <= 0
      || !Math.isFinite(minimumForce) || minimumForce <= 0) {
      throw "Invalid post-release support policy";
    }
    final allowed = expected.copy();
    if (station == "vise") {
      for (member in ["fixedJaw",
        "movingJaw", "endStop"]) {
        allowed.push("mill/mill/vise/" + member);
      }
    }
    final normal = AssemblyFrames.transformPoint(target, 0, 0, 1);
    final n = [normal.x - target.x, normal.y - target.y, normal.z - target.z];
    final bodyHandle = harness.simulation.objectBody(object);
    final body = bodyHandle.rawValue;
    var stable = 0;
    for (_ in 0...ticks) {
      tick();
      final frame = harness.space.session.capture();
      final state = frame.bodyState(bodyHandle);
      frame.dispose();
      final measured = state.pose;
      for (contact in harness.simulation.robotContacts(runtime)) {
        if (contact.active
          && contact.otherKind == RobotContactOtherKind.Object && contact.otherObject == object.handle.rawValue) {
          driver.stopAndHold();
          throw "Seating confirmation found a workpiece still touching the robot/tool";
        }
      }
      final dx = measured.x * 1000 - target.x;
      final dy = measured.y * 1000 - target.y;
      final dz = measured.z * 1000 - target.z;
      final error = Math.sqrt(dx * dx + dy * dy + dz * dz);
      final angle = TendingSeatPolicy.orientationError([measured.qx, measured.qy, measured.qz, measured.qw],
        [target.qx, target.qy, target.qz, target.qw],
        orientation);
      if (error > positionTolerance) {
        driver.stopAndHold();
        throw 'Released/present stock is outside its fixture datum: $error mm';
      }
      final bearing:Array<String> = [];
      for (contact in harness.space.session.contacts()) {
        if (contact.active
          && (contact.bodyA == body || contact.bodyB == body)) {
          final name = bodyNames.get(contact.bodyA == body ? contact.bodyB : contact.bodyA);
          if (name == null) continue;
          if (!allowed.contains(name)) {
            driver.stopAndHold();
            throw "Unexpected workpiece/fixture seating contact: " + name;
          }
          var load = 0.0;
          for (i in 0...3) load += contact.force[i] * n[i];
          if (contact.wrenchValid && Math.abs(load) > minimumForce
            && expected.contains(name) && !bearing.contains(name)) {
            bearing.push(name);
          }
        }
      }
      final speed = Math.sqrt(state.linearVelocityX * state.linearVelocityX
        + state.linearVelocityY * state.linearVelocityY + state.linearVelocityZ * state.linearVelocityZ);
      final angularSpeed = Math.sqrt(state.angularVelocityX * state.angularVelocityX
        + state.angularVelocityY * state.angularVelocityY + state.angularVelocityZ * state.angularVelocityZ);
      final atRest = speed <= 0.0001 && angularSpeed <= 0.001;
      if (_ % 10 == 0) {
        seatingTrace.push({
          station: station,
          slot: slot,
          orientationConstraint: orientation,
          time: harness.simulation.simulationTime(),
          supportContacts: bearing,
          positionErrorMm: error,
          orientationErrorRad: angle,
          speedMmPerSecond: speed * 1000,
          angularSpeedRadPerSecond: angularSpeed,
          stableSamples: stable,
          pose: measured
        });
      }
      if ((!requireSupport || bearing.length == expected.length) && angle <= orientationTolerance && atRest) stable++;
      else stable = 0;
      if (stable >= stableRequired) {
        seatObservations.push({
          station: station,
          slot: slot,
          datum: datum,
          orientationConstraint: orientation,
          supportLoadRequired: requireSupport,
          time: harness.simulation.simulationTime(),
          supportContacts: bearing,
          positionErrorMm: error,
          orientationErrorRad: angle,
          speedMmPerSecond: speed * 1000,
          angularSpeedRadPerSecond: angularSpeed,
          stableSamples: stable,
          pose: measured
        });
        return;
      }
    }
    driver.stopAndHold();
    throw "Released stock did not satisfy its support, pose or rest constraints";
  }
  function checkJawMotion(contacts:Array<RobotContact>, active:SimulatedElectricGripper, object:SimObject):Void {
    for (contact in contacts) {
      if (contact.active) {
        var intended = contact.otherKind == RobotContactOtherKind.Object
          && contact.otherObject == object.handle.rawValue && active.jawContact(contact.linkIndex);
        for (grip in grips) {
          if (contact.otherKind == RobotContactOtherKind.Object && grip.jawContact(contact.linkIndex)
            && grip.grippedObjects(contacts).contains(contact.otherObject)) {
            intended = true;
          }
        }
        if (!intended) {
          driver.stopAndHold();
          throw "Unexpected contact during electric jaw motion";
        }
      }
    }
  }
  /** Consume the latched controlled hold and measure the stop; never retry the failed action. */
  public function stopAndObserve():TendingStopObservation {
    driver.stopAndHold();
    running = false;
    var stable = 0;
    var failure:Null<String> = null;
    try {
      for (_ in 0...300) {
        harness.step();
        var rest = true;
        for (j in scene.armJoints) {
          if (Math.abs(harness.simulation.jointSample(0,
            j).get_velocity()) > 0.0001) {
            rest = false;
          }
        }
        if (rest) stable++;
        else stable = 0;
        if (stable >= 10) break;
      }
    } catch (error:Exception) failure = '$error';
    final contacts = harness.simulation.robotContacts(runtime);
    final held:Array<Int> = [];
    for (grip in grips) {
      for (object in grip.grippedObjects(contacts)) held.push(object);
    }
    return {
      latched: true,
      armAtRest: stable >= 10,
      stopFailure: failure,
      grippedObjects: held,
      automaticRetry: false,
      virtualMachiningStopped: true
    };
  }
  public function dispose():Void {
    for (grip in grips) grip.dispose();
    zone.dispose();
    harness.dispose();
    driver.dispose();
  }
}
