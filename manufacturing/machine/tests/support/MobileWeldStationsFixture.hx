package materia.machine.testing;

import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cadbridge.CellCollisionSnapshot;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Vector;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.assembly.Diagnostics;
import materia.machine.process.welding.WeldContactSelection;
import materia.machine.welding.WeldMetal;
import materia.machine.welding.WeldProbeGeometry;
import materia.machine.welding.WeldSeam;
import materia.machine.welding.WeldingMission;
import materia.machine.welding.WeldingRecipe;
import materia.machine.welding.Weldment.WeldmentSeams;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.WeldingArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.process.ContactProbeRunner.ContactProbeRequest;
import materia.process.ProbeMotionPlanner;
import materia.process.ProbeWire;
import materia.process.WeldScenePlan;
import materia.process.WeldStationCandidates;
import materia.process.WeldStationPlanner;
import materia.process.WeldStationPlanner.WeldStationCandidate;
import materia.process.WeldStationPlanner.WeldStationPlan;
import materia.process.WeldStationPlanner.WeldStationPlanFailure;
import materia.process.WeldingPlanRunner;
import materia.process.WeldingPlanRunner.WeldPlanning;
import materia.process.perception.ContactMeasurement;
import materia.robot.collision.CollisionClearance;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.manipulation.JointRoute;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.FloorMap;
import materia.robot.navigation.FloorMap.FloorBox;
import materia.robot.spatial.SpatialOps;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** CAD integration of the ProcessKit station policy and the execution motion checks. */
class MobileWeldStationsFixture {
  public final scene:SceneArtifactData;
  public final arm:Manipulator;
  public final viewRolls:Array<Float>;
  public final ready:Array<Float>;
  final homeJoints:Array<Float>;
  public final seams:Array<WeldSeam>;
  final probeFaces:Array<materia.project.SceneContactRegistration.SceneContactFace>;
  final probeGeometry:WeldProbeGeometry;
  final probeLink:materia.robot.model.LinkId;
  final probeTip:Transform3;
  final probeWireDiameter:Float;
  final probeStickout:Float;
  public final work:Transform3;
  public final metal:String;
  final collision:CellCollisionSnapshot;
  final collisionScenes:Map<String, CollisionSceneBuilder> = Map();
  final boxes:Array<FloorBox> = [];
  final planning:Map<String, WeldPlanning> = Map();
  final clearances:Map<String, CollisionClearance> = Map();
  final registrationChecks:Map<String, Null<String>> = Map();
  public final verifiedSchedules:Map<String, MobileStationScheduleFixture> = Map();
  var registrationJoints:Array<Float> = [];
  public final candidates:Array<WeldStationCandidate>;
  final navigation:AStarPlanner;
  public final start:Pose2;

  public function new(final cell:MobileWelderCellFixture, design:SceneArtifactData) {
    final scene = materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(design));
    this.scene = scene;
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Mobile station planning needs its assembly definition";
    final state = AssemblyState(definition, scene.assemblyState);
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final converted = AssemblySimulationBridge.toRobotModel(definition,
      physical,
      scene.assemblyState,
      {mobileBase: scene.mobileBase});
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final tools = scene.robotTools;
    if (tools == null || tools.length != 1) throw "Mobile station planning needs one installed torch";
    final tool = tools[0];
    final contact = tool.contact;
    final mount = converted.partLinks.get(contact.occurrence);
    if (mount == null) throw "Mobile torch has no model carrier";
    final connectors:Array<AssemblyFrame> = [];
    for (occurrence in flat.occurrences) {
      if (occurrence.id == contact.occurrence) {
        for (part in flat.definitions) {
          if (part.id == occurrence.definition) {
            for (connector in part.connectors) {
              if (connector.name == contact.connector) {
                connectors.push(connector.frame);
              }
            }
          }
        }
      }
    }
    if (connectors.length != 1) throw "Mobile torch needs one CAD contact frame";
    final tcp = AssemblyFrames.compose(mount.offset, scaled(connectors[0], scene.metresPerUnit));
    final frame = converted.model.addFrame(Frame("welding-contact", converted.model.links[mount.link]));
    frame.position = [tcp.x, tcp.y, tcp.z];
    frame.rotation = [tcp.qx, tcp.qy, tcp.qz, tcp.qw];
    arm = Manipulator(converted.model, converted.model.links[0].id, frame.id, null, null, null, converted.profile);
    final lasers = scene.robotSensors == null
      ? [] : [for (sensor in scene.robotSensors) if (sensor.kind == "laser") sensor];
    var opticalRolls:Array<Float> = [0.0];
    if (cell.robot.tracking) {
      if (lasers.length != 1) throw "Tracked stations require one CAD laser mount";
      final sensor = lasers[0];
      final calibration:materia.project.SceneArtifact.SceneArtifactLaser = sensor.laser
        ?? throw Exception("Missing laser");
      final tcpCamera = transform(AssemblyFrames.compose(AssemblyFrames.inverse(state.worldConnector(contact.occurrence,
        contact.connector)), state.worldConnector(sensor.mount.occurrence, sensor.mount.connector)),
        scene.metresPerUnit);
      opticalRolls = materia.process.WeldLaserView.rolls(tcpCamera, Vec3.fromArray(calibration.sheetNormal),
        calibration.sheetOffsetMeters);
    }
    viewRolls = opticalRolls;
    final torch = WeldingArtifact.torch(tool);
    if (torch == null) throw "Mobile station planning needs the CAD torch wire profile";
    probeLink = converted.model.links[mount.link].id;
    probeTip = Transform3.from(Vec3(tcp.x, tcp.y, tcp.z), Quat(tcp.qx, tcp.qy, tcp.qz, tcp.qw));
    probeWireDiameter = torch.wireDiameterMm * 0.001;
    probeStickout = torch.stickoutMm * 0.001;
    homeJoints = [for (joint in arm.group.jointIds) state.joint(joint)];
    ready = [for (_ in arm.group.jointIds) 0.0];
    final weldment = cell.weldment();
    seams = weldment.findIn(cell, cell.solvedPoses(state)).require();
    probeFaces = WeldProbeGeometry.findIn(cell,
      weldment,
      cell.solvedPoses(state),
      ["table", "clamp"]).contactFaces(scene.metresPerUnit);
    probeGeometry = WeldProbeGeometry.fromContactFaces(probeFaces, 1.0);
    work = transform(state.worldPose(weldment.reference), scene.metresPerUnit);
    metal = WeldMetal.carrierOf(cell, weldment);
    collision = CellCollisionSnapshot.fromAssembly("mobile-welder",
      definition,
      physical,
      state,
      converted,
      [metal],
      tool.members);
    for (bound in collision.fixedBounds()) {
      final min = bound.minimum;
      final max = bound.maximum;
      boxes.push({
        id: bound.id,
        x: min[0] / 2 + max[0] / 2,
        y: min[1] / 2 + max[1] / 2,
        z: min[2] / 2 + max[2] / 2,
        halfX: (max[0] - min[0]) / 2,
        halfY: (max[1] - min[1]) / 2,
        halfZ: (max[2] - min[2]) / 2,
        yaw: 0
      });
    }
    final base = scene.mobileBase;
    if (base == null) throw "Mobile station planning needs its base";
    final origin = base.origin;
    if (origin == null) throw "Mobile station planning needs its floor origin";
    start = Pose2(origin.x, origin.y, origin.yaw);
    final chassis = SpatialOps.fromPose2(start);
    final firstJoint = [for (joint in flat.joints) if (joint.id == arm.group.jointIds[0]) joint][0];
    final armMount =
      chassis.inverse().compose(transform(state.worldConnector(firstJoint.parent, firstJoint.parentConnector),
      scene.metresPerUnit));
    final points = [for (seam in seams) Vec3(seam.start.x * scene.metresPerUnit,
      seam.start.y * scene.metresPerUnit,
      seam.start.z * scene.metresPerUnit)];
    for (seam in seams) {
      points.push(Vec3(seam.stop.x * scene.metresPerUnit,
        seam.stop.y * scene.metresPerUnit,
        seam.stop.z * scene.metresPerUnit));
    }
    candidates = WeldStationCandidates.aroundWithHeadings(points,
      SpatialOps.toPose2(work),
      armMount.translation(),
      0.45,
      0.85,
      {
        radialSteps: 5,
        positionSectors: 12,
        headingSamples: 4
      });
    final poses = [for (candidate in candidates) candidate.pose];
    poses.push(start);
    final length = base.footprintLength;
    final width = base.footprintWidth;
    if (length == null || width == null) throw "Mobile station planning needs its physical footprint";
    final radius = Math.sqrt(length * length + width * width) / 2;
    final map = Costmap2(FloorMap.rasterize(boxes,
      poses,
      FloorMap.DEFAULT_RESOLUTION,
      FloorMap.navigationMargin(radius, 0.3),
      FloorMap.DEFAULT_CLEARANCE,
      "map"),
      radius,
      true,
      0.3,
      1.5);
    navigation = AStarPlanner(map);
  }

  static function scaled(frame:AssemblyFrame, scale:Float):AssemblyFrame return AssemblyFrame(frame.x * scale,
    frame.y * scale, frame.z * scale, frame.qx, frame.qy, frame.qz, frame.qw);
  static function transform(frame:AssemblyFrame,
      scale:Float):Transform3 return Transform3.from(Vec3(frame.x * scale, frame.y * scale, frame.z * scale),
    Quat(frame.qx, frame.qy, frame.qz, frame.qw));

  function collisionAt(station:WeldStationCandidate):CollisionSceneBuilder {
    final cached = collisionScenes.get(station.id);
    if (cached != null) return cached;
    final scene = collision.at(SpatialOps.fromPose2(station.pose)).describe(arm, ready, CollisionClearance.MARGIN);
    final work:Array<String> = [];
    for (seam in seams) {
      for (face in [seam.a, seam.b]) {
        if (!work.contains(face.member)) work.push(face.member);
      }
    }
    for (face in probeFaces) {
      if (!work.contains(face.member)) work.push(face.member);
    }
    materia.process.WeldCollisionPolicy.apply(scene,
      scene.memberObjects(work),
      materia.process.WeldPathPlanner.AIR_MARGIN,
      CollisionClearance.CONTACT_MARGIN);
    collisionScenes.set(station.id, scene);
    return scene;
  }

  public function context(station:WeldStationCandidate):WeldPlanning {
    final cached = planning.get(station.id);
    if (cached != null) return cached;
    final clearance = collisionAt(station).clearance(() -> NativeCollisionWorld());
    clearances.set(station.id, clearance);
    final made = WeldingPlanRunner.planning(arm, 2.0, clearance);
    planning.set(station.id, made);
    return made;
  }

  public function route(from:Pose2, to:Pose2):Null<Float> {
    if (from.x == to.x && from.y == to.y) return 0;
    try return navigation.plan(from, to).length catch (error:Exception) {
      if (!'$error'.contains("AStarPlanner")) throw error;
      return null;
    }
  }

  public function screen(station:WeldStationCandidate, _name:String):Null<String> {
    final cell = navigation.costmap.grid.worldToCell(station.pose);
    return cell == null || !navigation.costmap.isTraversable(cell.x, cell.y) ? "parking footprint is blocked" : null;
  }

  public function contactWork():SceneContactWork {
    return {
      frame: cell.weldment().reference,
      nominal: AssemblyFrame(work.translation().x, work.translation().y, work.translation().z, work.rotation().x,
        work.rotation().y, work.rotation().z, work.rotation().w),
      translation: [0.02, 0.02, 0.0],
      rotation: [0.0, 0.0, 2 * Math.PI / 180],
      measurementError: 0.00001,
      calibratedError: 0.0,
      contactOffset: materia.process.tool.WeldArcModel.TOUCH_TOLERANCE,
      faces: probeFaces
    };
  }

  function registrationProblem(station:WeldStationCandidate):Null<String> {
    if (registrationChecks.exists(station.id)) return registrationChecks.get(station.id);
    var problem:Null<String> = null;
    println('Mobile station ${station.id} starts its registration preflight');
    try {
      final selected = context(station);
      final scene = collision.at(SpatialOps.fromPose2(station.pose)).describe(arm, ready, CollisionClearance.MARGIN);
      final workMembers:Array<String> = [];
      for (seam in seams) {
        for (face in [seam.a, seam.b]) {
          if (!workMembers.contains(face.member)) workMembers.push(face.member);
        }
      }
      for (face in probeFaces) {
        if (!workMembers.contains(face.member)) workMembers.push(face.member);
      }
      materia.process.WeldCollisionPolicy.apply(scene,
        scene.memberObjects(workMembers),
        materia.process.WeldPathPlanner.AIR_MARGIN,
        CollisionClearance.CONTACT_MARGIN);
      final wire = ProbeWire.describe(scene, arm, {
        link: probeLink,
        tip: probeTip,
        diameter: probeWireDiameter,
        stickout: probeStickout,
        toolObjects: scene.toolObjects(),
        workObjects: scene.memberObjects(workMembers)
      });
      final clearance = scene.clearance(() -> NativeCollisionWorld());
      final probes = ProbeMotionPlanner(arm, selected.compiler, clearance, wire);
      registrationJoints = ready.copy();
      final selection = WeldContactSelection(contactWork(), probes, () -> registrationJoints.copy());
      final rootWork = SpatialOps.fromPose2(station.pose).inverse().compose(work);
      final sequence = selection.sequence(rootWork);
      var request:Null<ContactProbeRequest> = sequence.start();
      var selectedStage = sequence.activeStage();
      if (selectedStage != null)
        println('Mobile station ${station.id} selected a ${selectedStage.probes.length}-contact registration stage');
      var contacts = 0;
      while (request != null) {
        contacts++;
        if (contacts > 6) throw "CAD registration plan exceeded its six contact points";
        final stage = sequence.activeStage();
        if (stage == null) throw "CAD registration plan lost its selected plane";
        println('Mobile station ${station.id} plans registration contact $contacts/6');
        final estimate = sequence.envelope.estimate();
        final rootNormal = estimate.rotation().rotate(stage.normal);
        final rootPlanePoint = estimate.transformPointVec(stage.normal.scale(stage.offset));
        final denominator = rootNormal.dot(request.direction);
        if (Math.abs(denominator) < 1e-8) throw "Nominal contact ray is tangent to its selected CAD plane";
        final travel = rootNormal.dot(rootPlanePoint.sub(request.approach.translation())) / denominator;
        if (!Math.isFinite(travel) || travel < 0
          || travel > request.distance + 1e-8) {
          throw "Nominal contact lies outside the checked sensing corridor";
        }
        final measured = request.approach.translation().add(request.direction.scale(travel));
        final workPoint = estimate.inverse().transformPointVec(measured);
        var patch = false;
        for (face in probeGeometry.faces) {
          if (face.target && Vec3(face.normal.x,
            face.normal.y, face.normal.z).sub(stage.normal).norm() < 1e-8
            && Math.abs(face.offset() - stage.offset) < 1e-8
            && face.contains(Vector(workPoint.x, workPoint.y, workPoint.z),
            0.000001)) {
            patch = true;
          }
        }
        if (!patch) throw "Nominal contact ray misses the selected target CAD patch";
        if (request.approachJoints == null) throw "CAD registration plan has no checked probe posture";
        registrationJoints = request.approachJoints.copy();
        final timestamp = Int64.ofInt(contacts);
        request = sequence.observeMeasurement(ContactMeasurement({
          sensorId: "registration-preflight",
          sensorFrame: "preflight/tool-tcp",
          sensorKind: materia.process.tool.WeldSensor.KIND,
          coordinateFrame: "robot/root",
          sequence: timestamp,
          sourceTimestampNs: timestamp,
          sourceClockId: "nominal-preflight",
          jointTimestampNs: timestamp,
          clockErrorNs: Int64.ofInt(0),
          point: measured,
          uncertaintyMeters: contactWork().measurementError
        }));
        if (request == null && sequence.stageTransitionPending) {
          request = sequence.selectNextStage();
          final nextStage = sequence.activeStage();
          if (nextStage == null) throw "CAD registration plan lost its next stage entry";
          final stageCheckpoint = nextStage.entryJoints;
          final checkpoint = stageCheckpoint ?? ready.copy();
          if (checkpoint.length != registrationJoints.length) {
            throw "CAD registration stage checkpoint has the wrong joint count";
          }
          var moved = false;
          for (joint in 0...checkpoint.length) {
            if (Math.abs(registrationJoints[joint] - checkpoint[joint]) > 1e-12) {
              moved = true;
            }
          }
          if (moved) {
            final restore = probes.approachJoints(checkpoint, registrationJoints);
            for (joint in 0...checkpoint.length) {
              if (Math.abs(restore.endJoints[joint] - checkpoint[joint]) > 0.005) {
                throw 'CAD registration plane transition misses checkpoint joint $joint';
              }
            }
          }
          registrationJoints = checkpoint.copy();
        }
        selectedStage = sequence.activeStage();
        if (request != null && selectedStage != null)
          println('Mobile station ${station.id} selected a ${selectedStage.probes.length}-contact registration stage');
      }
      final result = sequence.result;
      if (contacts != 6 || result == null || !result.accepted) {
        throw result == null ? "CAD registration plan did not fit a complete work frame"
          : 'CAD registration plan is not observable: ${result.reason}';
      }
      final restore = probes.approachJoints(ready, registrationJoints);
      for (joint in 0...ready.length) {
        if (Math.abs(restore.endJoints[joint] - ready[joint]) > 0.005) {
          throw 'CAD registration return misses ready joint $joint';
        }
      }
      println('Mobile station ${station.id} proves 3-2-1 contact registration and checked return');
    } catch (error:Exception) {
      var summary = '$error'.trim();
      final beforeSemi = summary.splitOnce(";");
      if (beforeSemi != null) summary = beforeSemi.before;
      if (summary.codePointCount() > 180) {
        var cut = summary.startIndex();
        for (_ in 0...177) cut = summary.indexAfter(cut);
        summary = summary.slice(summary.startIndex(), cut) + "...";
      }
      problem = summary;
      println('Mobile station ${station.id} rejects contact registration: $problem');
    }
    registrationChecks.set(station.id, problem);
    return problem;
  }

  public function verify(station:WeldStationCandidate, name:String):Null<String> {
    final matches = [for (seam in seams) if (seam.name() == name) seam];
    if (matches.length != 1) return 'Expected one CAD seam "$name", found ${matches.length}';
    final found = matches[0];
    final registration = registrationProblem(station);
    if (registration != null) return 'contact registration: $registration';
    final selected = context(station);
    final where = SpatialOps.fromPose2(station.pose).inverse().compose(work);
    final step = WeldingRecipe.passStep(found.legSize,
      {
        diameterMm: cell.robot.feeder.wireDiameterMm,
        depositionEfficiency: cell.robot.feeder.depositionEfficiency,
        maxSpeedMPerMin: cell.robot.feeder.maxSpeedMPerMin
      },
      [found],
      cell.weldment().reference,
      metal,
      scene.metresPerUnit);
    final weld = WeldingArtifact.weld(step);
    if (weld == null) throw "Generated welding pass has no process definition";
    try {
      var q = ready.copy();
      for (pass in weld.passes) {
        final selection = selected.checked(WeldScenePlan.pass(weld, pass, where), q,
          cell.robot.tracking ? materia.process.TrackedWeldingRunner.ORIENTATION_POLICY : null, viewRolls);
        final last = selection.curves[selection.curves.length - 1];
        q = last.q[last.q.length - 1];
      }
      println('Mobile station ${station.id} proves $name with shared path selection');
      return null;
    } catch (error:Exception) return '$error';
  }

  function generateSteps(station:WeldStationCandidate, group:Array<WeldSeam>):Array<SceneArtifactMissionStep> {
    final home = work.inverse().compose(SpatialOps.fromPose2(station.pose).compose(arm.forwardKinematics(ready)));
    final wire = home.rotation().rotate(Vec3(0, 0, 1));
    return WeldingMission.generate(cell.weldment(),
      WeldmentSeams(group, Diagnostics()),
      {
        diameterMm: cell.robot.feeder.wireDiameterMm,
        depositionEfficiency: cell.robot.feeder.depositionEfficiency,
        maxSpeedMPerMin: cell.robot.feeder.maxSpeedMPerMin
      },
      metal,
      scene.metresPerUnit,
      {
        position: Vector(home.translation().x / scene.metresPerUnit,
          home.translation().y / scene.metresPerUnit,
          home.translation().z / scene.metresPerUnit),
        wire: Vector(wire.x, wire.y, wire.z)
      }).require();
  }

  public function scheduleKey(station:WeldStationCandidate, names:Array<String>):String {
    var result = station.id;
    for (name in names) result += ':${name.byteLength()}:$name';
    return result;
  }

  public function verifySchedule(plan:WeldStationPlan):Null<WeldStationPlanFailure> {
    for (index in 0...plan.stations.length) {
      final station = plan.stations[index];
      final names = plan.seams[index];
      final key = scheduleKey(station, names);
      if (verifiedSchedules.exists(key)) continue;
      final group = [for (seam in seams) if (names.contains(seam.name())) seam];
      var steps:Array<SceneArtifactMissionStep>;
      try steps = generateSteps(station, group) catch (error:Exception) return WeldStationPlanFailure(station.id,
        names,
        'CAD mission generation failed for its ordered seam group: ${error}');

      final selected = context(station);
      final where = SpatialOps.fromPose2(station.pose).inverse().compose(work);
      var q = ready.copy();
      for (step in steps) {
        if (step.kind == "weld") {
          final weld = WeldingArtifact.weld(step);
          if (weld == null) throw "Generated weld run has no process definition";
          final runNames:Array<String> = [];
          for (segment in weld.path) {
            if (!runNames.contains(segment.seam)) runNames.push(segment.seam);
          }
          try {
            for (pass in weld.passes) {
              final requested = WeldScenePlan.pass(weld, pass, where);
              if (cell.robot.tracking) {
                final parts = selected.checkedRuns(requested, q,
                  materia.process.TrackedWeldingRunner.ORIENTATION_POLICY,
                  viewRolls, null, portion -> materia.process.WeldContactPath.interiorEnds(portion, probeWireDiameter));
                q = parts[parts.length - 1].endJoints.copy();
                if (parts.length > 1)
                  println('Mobile station ${station.id} partitions ${runNames.join(", ")} into ${parts.length} fully checked deposition runs');
              } else {
                final selection = selected.checked(requested, q, null, viewRolls);
                final last = selection.curves[selection.curves.length - 1];
                q = last.q[last.q.length - 1];
              }
            }
          } catch (error:Exception) {
            return WeldStationPlanFailure(station.id,
              runNames,
              'Ordered weld run ${runNames.join(", ")} is not reachable from the preceding run: ${error}');
          }
        }
      }

      final lower = [for (joint in 0...arm.group.count()) arm.group.limitsOf(joint).lower];
      final upper = [for (joint in 0...arm.group.count()) arm.group.limitsOf(joint).upper];
      try {
        final stow = JointRoute.plan(q, ready, lower, upper, (from, to) -> airMove(station, from, to));
        if (stow.length < 2) throw "no checked ready-posture stow";
      } catch (error:Exception) {
        return WeldStationPlanFailure(station.id,
          names,
          'Station cannot stow after its ordered seam group: ${error}');
      }
      verifiedSchedules.set(key, MobileStationScheduleFixture(steps));
    }
    return null;
  }

  function airMove(station:WeldStationCandidate, from:Array<Float>, to:Array<Float>):Bool {
    final clearance = clearances.get(station.id);
    if (clearance == null) throw 'Station ${station.id} has no collision context';
    if (clearance.violation(from) != null) return false;
    var moving = false;
    for (i in 0...from.length) {
      if (Math.abs(from[i] - to[i]) > 1e-12) moving = true;
    }
    if (!moving) return true;
    final selected = context(station);
    var program:Null<materia.motion.robot.CompiledProgram> = null;
    try {
      program = selected.compiler
        .compile(materia.motion
        .program.MotionProgram([materia.motion.program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(to),
        materia.motion.MotionOptions(),
        materia.motion.program.Blend.ExactStop)]),
        from,
        Int64.ofInt(1));
      for (block in program.blocks) {
        for (trajectory in block.plans) {
          final proof = materia.motion.robot.TrajectoryClearanceProof.run(clearance,
            trajectory,
            selected.compiler.maxVelocity,
            false);
          if (!proof.closed || proof.failure != null) {
            program.dispose();
            return false;
          }
        }
      }
      program.dispose();
      return true;
    } catch (_:Exception) {
      program?.dispose();
      return false;
    }
  }

  public function mission():Array<SceneArtifactMissionStep> {
    final chosen = WeldStationPlanner.verified([for (seam in seams) seam.name()],
      candidates,
      start,
      screen,
      verify,
      route,
      verifySchedule);
    final result:Array<SceneArtifactMissionStep> = [];
    for (index in 0...chosen.stations.length) {
      final station = chosen.stations[index];
      final group = [for (seam in seams) if (chosen.seams[index].contains(seam.name())) seam];
      final schedule = verifiedSchedules.get(scheduleKey(station, [for (seam in group) seam.name()]));
      if (schedule == null) throw 'Station ${station.id} has no verified ordered weld schedule';
      result.push({kind: "goTo", pose: {x: station.pose.x, y: station.pose.y, yaw: station.pose.yaw}});
      final tools = scene.robotTools;
      if (tools == null || tools.length != 1) throw "Mobile station planning needs one installed torch";
      result.push({kind: "findWork", at: tools[0].contact, contactWork: contactWork()});
      for (step in schedule.steps) result.push(step);
      result.push({kind: "stow", at: tools[0].contact});
    }
    println('Mobile weld mission: ${chosen.stations.length} stations, ${seams.length} CAD seams, ${chosen.travelCost} m route');
    return result;
  }
}

class MobileStationScheduleFixture {
  public final steps:Array<SceneArtifactMissionStep>;
  public function new(steps:Array<SceneArtifactMissionStep>) this.steps = steps.copy();
}
