import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.pressbrake.planning.BendProgram;
import materia.machine.process.pressbrake.PressBendFollowTarget;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Inputs required to generate a robot mission for a planned bending program. */
typedef BendingMissionRequest = {
  cell:BendingCell,
  part:BendingPartPlan,
  program:BendProgram,
  robot:BendingRobotGeometry,
  factory:BendingRobotGripFactory,
  transfers:BendingTransfers,
  channel:String,
  ?clampPickup:materia.machine.pressbrake.planning.SheetGrip
}

/** Execute each accepted bend branch, retaining the released material state between operations. */
class BendingMission {
  public static inline final APPROACH_METRES:Float = 0.100;
  public static inline final REGISTRATION_GAP_METRES:Float = 0.006;
  public static inline final REGISTRATION_HEIGHT_METRES:Float = 0.010;
  public static inline final RETRACT_FORWARD_METRES:Float = 0.050;
  public static inline final RETRACT_LIFT_METRES:Float = 0.020;
  public static inline final CREEP_SPEED_METRES_PER_SECOND:Float = 0.001;
  public static inline final MAXIMUM_CREEP_METRES:Float = 0.025;
  public static inline final DEADLINE_SECONDS:Float = 90;

  public static function generate(request:BendingMissionRequest):SceneArtifactMission {
    final cell = request.cell;
    final part = request.part;
    final program = request.program;
    final robot = request.robot;
    final factory = request.factory;
    final transfers = request.transfers;
    final channel = request.channel;
    final clampPickup = request.clampPickup;
    final steps = program.steps();
    if (steps.length == 0) throw "Bending cell needs at least one planned bend";
    final firstGrip = clampPickup ?? steps[0].grip;
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition("bending-mission"));
    final blank = state.worldPose("blank");
    final source = transform(blank);
    final initialLocal = transformLocation(part.sheet.evaluate(part.sheet.flat()).wall(firstGrip.wall)
      .compose(firstGrip.localFrame(part.sheet))).compose(BendingVacuumTool.gripFromTcp());
    final pickup = cell.baseFromPress.compose(cell.cellFromPress.inverse()).compose(source).compose(initialLocal);
    final gaugeAxis = cell.baseFromPress.rotation().rotate(Vec3(0, 1, 0));
    final vertical = cell.baseFromPress.rotation().rotate(Vec3(0, 0, 1));
    final fixtures = BendingHandlingReach.fixtures(cell, cell.baseFromPress.compose(cell.cellFromPress.inverse()));
    final tool = cell.arm.tool;
    if (tool == null || tool.primaryFrame == null) throw "Bending mission lost its mounted tool";
    final primary = tool.workingFrameReference(tool.primaryFrame);
    final endpoint = {occurrence: "arm/tool/" + primary.instanceId, connector: primary.connectorName};
    final mission:Array<SceneArtifactMissionStep> = [{
      kind: "pick",
      tool: channel,
      at: {occurrence: "blank", connector: "grasp"},
      toolRotation: quaternion(pickup.rotation()),
      approachAxis: [0.0, 0.0, 1.0],
      approachDistance: APPROACH_METRES,
      timeoutSeconds: DEADLINE_SECONDS
    }];
    final timing = BendingCellTime(robot.arm, cell.arm.ready());
    timing.handling(pickup, true);
    final released = part.sheet.flat();
    var reference = cell.arm.ready();
    final supportPlacement = BendingSupportPlacement(cell, part.sheet);
    var previous:Null<materia.machine.pressbrake.planning.SheetGrip> = null;
    for (index in 0...steps.length) {
      final step = steps[index];
      final grip = step.grip;
      final checked = factory.strokeFor(step);
      final before = part.sheet.evaluate(released);
      final clampEntry = step.regrip && previous != null ? transfers.clampEntry(part.sheet, previous, step) : null;
      final entryGrip:materia.machine.pressbrake.planning.SheetGrip = if (index == 0 && clampPickup != null) clampPickup
        else if (clampEntry != null && previous != null) previous
        else grip;
      var entryJoints = clampEntry?.entry;
      if (entryJoints == null) {
        final witness = entryGrip == grip ? checked : factory.checkedGrip(part.sheet, step, entryGrip);
        if (witness == null) throw "Clamp entry grip has no checked robot branch";
        entryJoints = witness.samples()[0];
      }
      final local = transformLocation(before.wall(entryGrip.wall).compose(entryGrip.localFrame(part.sheet)))
        .compose(BendingVacuumTool.gripFromTcp());
      if (step.regrip && clampEntry == null) {
        if (previous == null) throw "An initial pickup cannot require a previous grip";
        final placement = supportPlacement.place({
          evaluation: before,
          held: previous,
          next: grip,
          options: cell.regripSupports(),
          name: 'regrip-$index',
          arm: robot.arm,
          reference: reference,
          fixtures: fixtures
        });
        final table = placement.above;
        timing.via([table]);
        timing.handling(placement.heldTool, false, placement.heldAxis);
        final nextLocal = transformLocation(before.wall(grip.wall).compose(grip.localFrame(part.sheet)))
          .compose(BendingVacuumTool.gripFromTcp());
        final heldLocal = transformLocation(before.wall(previous.wall).compose(previous.localFrame(part.sheet)))
          .compose(BendingVacuumTool.gripFromTcp());
        timing.via([cell.arm.ready(), placement.nextAbove]);
        timing.handling(placement.heldTool.compose(heldLocal.inverse()).compose(nextLocal), true, placement.nextAxis,
          vertical);
        mission.push({
          kind: "moveVia",
          at: endpoint,
          poses: [{joints: joints(table)}],
          timeoutSeconds: DEADLINE_SECONDS
        });
        mission.push({
          kind: "regrip",
          tool: channel,
          at: placement.seat,
          toolRotation: quaternion(placement.heldTool.rotation()),
          approachAxis: [placement.heldAxis.x, placement.heldAxis.y, placement.heldAxis.z],
          approachDistance: APPROACH_METRES,
          timeoutSeconds: DEADLINE_SECONDS,
          extensions: [SheetBendingArtifact.regripExtension({
            stock: "blank",
            toolFrame: cell.bendToolFrame,
            approach: [{joints: joints(cell.arm.ready())}, {joints: joints(placement.nextAbove)}],
            grip: {wall: grip.wall, xMm: grip.center.x, yMm: grip.center.y, faceA: grip.faceA, rotation: grip.rotation}
          })]
        });
        reference = timing.configuration().copy();
      }
      final first = PressBendFollowTarget.atPose(part.sheet, step.setup.stroke()[0], entryGrip, cell.baseFromPress,
        BendingVacuumTool.gripFromTcp());
      final contactGrip = PressBendFollowTarget.atPose(part.sheet, step.setup.stroke()[0], entryGrip,
        Transform3.identity(), Transform3.identity());
      final registrationEntry = contactGrip.translation().sub(Vec3(0, REGISTRATION_GAP_METRES, 0));
      final approach = Transform3.from(first.translation().sub(gaugeAxis.scale(REGISTRATION_GAP_METRES))
        .add(vertical.scale(REGISTRATION_HEIGHT_METRES)), first.rotation());
      var entry = BendingHandlingReach.solve(robot.arm, entryJoints, approach, cell.baseFromPress, fixtures, {
        sheet: part.sheet,
        blankFromTool: local,
        evaluation: before
      });
      var strokeSamples = checked.samples();
      if (index > 0 && entryGrip == grip) {
        final winding = BendingStrokeWinding.choose(robot.arm, BendingRobotGeometry.lifts(robot.arm), entry,
          checked.limitSamples(), reference);
        entry = winding.entry;
        strokeSamples = winding.samples.slice(0, strokeSamples.length);
      }
      timing.via(index == 0 ? [cell.arm.ready(), entry] : [entry]);
      mission.push({
        kind: "moveVia",
        at: endpoint,
        poses: index == 0 ? [{joints: joints(cell.arm.ready())}, {joints: joints(entry)}] : [{joints: joints(entry)}],
        timeoutSeconds: DEADLINE_SECONDS
      });
      mission.push({
        kind: "bend",
        tool: channel,
        at: cell.bendToolFrame,
        timeoutSeconds: DEADLINE_SECONDS,
        extensions: [SheetBendingArtifact.bendExtension({
          stock: "blank",
          bend: step.setup.bend,
          programStep: index,
          orientation: {
            faceAUp: step.setup.orientation.faceAUp,
            reverse: step.setup.orientation.reverse,
            bedCenterMm: step.setup.orientation.bedCenter
          },
          grip: {
            wall: entryGrip.wall,
            xMm: entryGrip.center.x,
            yMm: entryGrip.center.y,
            faceA: entryGrip.faceA,
            rotation: entryGrip.rotation
          },
          clampRegrip: entryGrip == grip ? null : {
            wall: grip.wall,
            xMm: grip.center.x,
            yMm: grip.center.y,
            faceA: grip.faceA,
            rotation: grip.rotation
          },
          clampApproach: clampEntry == null ? null : joints(clampEntry.approach),
          registrationAxis: [0.0, 1.0, 0.0],
          registrationEntry: [registrationEntry.x, registrationEntry.y, registrationEntry.z],
          withdrawalTranslation: [0.0, -RETRACT_FORWARD_METRES, RETRACT_LIFT_METRES],
          control: controlSettings()
        })]
      });
      if (entryGrip != grip) {
        final held = PressBendFollowTarget.atPose(part.sheet, step.setup.stroke()[0], entryGrip, cell.baseFromPress,
          BendingVacuumTool.gripFromTcp());
        final next = PressBendFollowTarget.atPose(part.sheet, step.setup.stroke()[0], grip, cell.baseFromPress,
          BendingVacuumTool.gripFromTcp());
        final normal = transformLocation(entryGrip.frame(part.sheet, step.setup.stroke()[0])).rotation()
          .rotate(Vec3(0, 0, 1));
        final nextNormal = grip.frame(part.sheet, step.setup.stroke()[0]).plane.normal;
        timing.clampRegrip(held, next, entryJoints, cell.baseFromPress.rotation().rotate(normal),
          clampEntry?.approach,
          cell.baseFromPress.rotation().rotate(Vec3(nextNormal.x, nextNormal.y, nextNormal.z)));
      }
      released.set(step.setup.bend, step.setup.process.targetAngle);
      previous = grip;
      final lastPose = step.setup.stroke()[step.setup.stroke().length - 1];
      final last = PressBendFollowTarget.atPose(part.sheet, lastPose, grip, cell.baseFromPress,
        BendingVacuumTool.gripFromTcp());
      final retract = Transform3.from(last.translation().sub(gaugeAxis.scale(RETRACT_FORWARD_METRES))
        .add(vertical.scale(RETRACT_LIFT_METRES)), last.rotation());
      final after = part.sheet.evaluate(released);
      final carried = transformLocation(after.wall(grip.wall).compose(grip.localFrame(part.sheet)))
        .compose(BendingVacuumTool.gripFromTcp());
      reference = BendingHandlingReach.solve(robot.arm, strokeSamples[strokeSamples.length - 1], retract,
        cell.baseFromPress, fixtures, {
          sheet: part.sheet,
          blankFromTool: carried,
          evaluation: after
        });
      timing.bend(step, reference);
    }
    final grip = steps[steps.length - 1].grip;
    final folded = part.sheet.evaluate(released);
    final local = transformLocation(folded.wall(grip.wall).compose(grip.localFrame(part.sheet)))
      .compose(BendingVacuumTool.gripFromTcp());
    var landingTool:Transform3;
    var outfeedSeat = cell.outfeedSeat;
    var landingAxis = vertical;
    if (steps.length == 1) {
      final seat = state.worldConnector(outfeedSeat.occurrence, outfeedSeat.connector);
      final landing = transform(seat).compose(Transform3.from(Vec3.zero(), Quat.fromAxisAngle(Vec3(1, 0, 0),
        Math.PI)));
      landingTool = cell.baseFromPress.compose(cell.cellFromPress.inverse()).compose(landing).compose(local);
    } else {
      final placement = supportPlacement.place({
        evaluation: folded,
        held: grip,
        next: grip,
        options: cell.outfeedSupports(),
        name: "outfeed",
        arm: robot.arm,
        reference: reference,
        fixtures: fixtures
      });
      landingTool = placement.heldTool;
      outfeedSeat = placement.seat;
      landingAxis = placement.heldAxis;
    }
    final above = Transform3.from(landingTool.translation().add(landingAxis.scale(APPROACH_METRES)),
      landingTool.rotation());
    final outfeed = BendingHandlingReach.solve(robot.arm, reference, above, cell.baseFromPress, fixtures, {
      sheet: part.sheet,
      blankFromTool: local,
      evaluation: folded
    });
    timing.via([outfeed]);
    timing.handling(landingTool, false, landingAxis);
    mission.push({
      kind: "moveVia",
      at: endpoint,
      poses: [{joints: joints(outfeed)}],
      timeoutSeconds: DEADLINE_SECONDS
    });
    mission.push({
      kind: "place",
      tool: channel,
      at: outfeedSeat,
      toolRotation: quaternion(landingTool.rotation()),
      approachAxis: [landingAxis.x, landingAxis.y, landingAxis.z],
      approachDistance: APPROACH_METRES,
      timeoutSeconds: DEADLINE_SECONDS
    });
    return {controllerId: "robotController", steps: mission, expectedDurationSeconds: timing.seconds};
  }

  /** The predictor and execution use the same authored registration and following bounds. */
  public static function controlSettings():materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactBendControl return {
    creepSpeedMetresPerSecond: CREEP_SPEED_METRES_PER_SECOND,
    maximumCreepMetres: MAXIMUM_CREEP_METRES,
    phaseTimeoutSeconds: DEADLINE_SECONDS,
    gain: 20.0,
    maximumLinearSpeed: 0.1,
    maximumAngularSpeed: 0.5,
    maximumFollowDeviationMetres: 0.001,
    registrationDistanceMetres: 0.00005,
    registrationAngleRadians: 0.0001
  };

  static function joints(values:Array<Float>):Array<SceneArtifactJointTarget>
    return [for (index in 0...values.length) {joint: 'arm/j${index + 1}', position: values[index]}];

  static function quaternion(value:Quat):Array<Float> return [value.x, value.y, value.z, value.w];

  static function transform(frame:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3
    return Transform3.from(Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001),
      Quat(frame.qx, frame.qy, frame.qz, frame.qw));

  static function transformLocation(location:Location):Transform3 {
    final plane = location.plane;
    final p = plane.origin;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    return Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}
