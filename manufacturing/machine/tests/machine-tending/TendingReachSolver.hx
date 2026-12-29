import TendingReach.TendingReachPose;
import TendingReach.TendingReachResult;
import TendingReach.TendingReachTransfer;
import TendingReachCollision.ReachCachedSpace;
import TendingReachCollision.ReachPlannerStates;
import TendingReachGeometry.ReachProfileComplete;
import TendingReachGeometry.ReachReuseFailure;
import TendingReachPoseSelector.ReachSelectionState;
import TendingReachSceneSetup.TendingStudyContext;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cadbridge.CellCollisionSnapshot;
import materia.cadbridge.CellCollisionSnapshot.CellHullObservation;
import materia.machine.robotics.DualArmGripperTool;
import materia.motion.planner.RrtConnect;

typedef CandidatePlacement = {
  var armPlacement:AssemblyFrame;
  var baseFlange:AssemblyFrame;
  var inverse:materia.spatial.Transform3;
}

typedef CandidateEndpoints = {
  var valid:Bool;
  var failedAt:Null<String>;
  var failedReason:Null<String>;
  var solved:Array<Array<Float>>;
  var targets:Array<AssemblyFrame>;
  var yawsSolved:Array<Float>;
}

/** Solves placement candidates, endpoint IK, collision worlds and certified transfers for `TendingReach`. */
class TendingReachSolver {
  public static function solve(ctx:TendingStudyContext,
      reuse:Null<TendingReachResult>,
      fallback:Bool,
      progress:(String) -> Void):TendingReachResult {
    var failures:Array<String> = [];
    var reportedBaseX = Map<String, Bool>();
    var candidateIndex = 0;
    while (candidateIndex < ctx.searchCandidates.length) {
      final candidate = ctx.searchCandidates[candidateIndex++];
      progress("placement " + (ctx.candidates.indexOf(candidate) + 1) + "/" + ctx.candidates.length);
      final baseXOffset = candidate.baseXOffset;
      final baseYOffset = candidate.baseYOffset;
      final armPlacement = AssemblyFrames.compose(AssemblyFrames.translation(ctx.source.reference.d[3] + baseXOffset,
        ctx.classBaseY + baseYOffset, ctx.height),
        AssemblyFrames.fromRotationMatrix(0, 0, 0, [0.0, 1, 0, -1, 0, 0, 0, 0, 1]));
      final baseFlange = TendingReachGeometry.mountedBaseFlange(ctx.source, armPlacement);
      TendingReachGeometry.memory("candidate ready");
      if (reuse != null) {
        final layout:TendingReachResult = {
          cls: TendingReach.ARM_CLASS,
          riser: ctx.height,
          armPlacement: armPlacement,
          armBaseFlange: baseFlange,
          jointMargin: 0,
          wristSine: 0,
          parkPose: ctx.parkPose,
          trayClearanceMm: ctx.trayClearanceMm,
          grasp: ctx.graspLocal,
          poses: [],
          transfers: [],
          trays: ctx.trayLayouts,
          handlingApproachMm: ctx.approach,
          tableFrame: ctx.tableFrame,
          tableOffset: ctx.tableOffset,
          tableWidth: ctx.tableWidth,
          tableDepth: ctx.tableDepth,
          tableTop: ctx.tableTop
        };
        if (TendingReachReuse.layoutKey(reuse) != TendingReachReuse.layoutKey(layout)
          || reuse.poses.length != ctx.requests.length) {
          if (!fallback) {
            ctx.clearance.space.dispose();
            throw ReachReuseFailure("layout, fixtures or request coverage changed");
          }
          progress("saved layout changed; searching with the prepared geometry and collision world");
          reuse = null;
        }
        if (reuse != null) progress("revalidating saved poses and routes against current geometry");
      }
      if (std.process.Environment.arguments().contains("--profile-setup")) {
        ctx.clearance.space.dispose();
        throw ReachProfileComplete();
      }
      final inverse = TendingReachGeometry.transform(armPlacement).inverse();
      final endpoints = solveEndpoints(ctx, inverse, reuse);
      var valid = endpoints.valid;
      var failedAt = endpoints.failedAt;
      var failedReason = endpoints.failedReason;
      if (valid) {
        final evaluated = evaluateCandidate(ctx,
          {armPlacement: armPlacement, baseFlange: baseFlange, inverse: inverse},
          endpoints,
          reuse,
          progress);
        if (evaluated.result != null) return evaluated.result;
        valid = false;
        failedAt = evaluated.failedAt;
        failedReason = evaluated.failedReason;
      }
      if (!valid && failedAt != null) {
        progress('placement rejected at $failedAt: $failedReason');
        final failure = 'base X ${baseXOffset} mm / Y ${baseYOffset} mm at '
          + (failedAt == "ready" ? "ready pose" : failedAt) + ': $failedReason';
        // One failure per lateral base offset says why each column of candidates failed.
        if (!reportedBaseX.exists('$baseXOffset')) {
          reportedBaseX.set('$baseXOffset', true);
          failures.push(failure);
        }
      }
      if (reuse != null) {
        if (!fallback) break;
        progress("saved poses or routes could not be reused; searching from scratch with the prepared geometry");
        reuse = null;
        candidateIndex = 0;
        failures = [];
        reportedBaseX = Map<String, Bool>();
      }
    }
    ctx.clearance.space.dispose();
    if (reuse != null)
      throw ReachReuseFailure("saved poses or routes no longer clear the cell: " + failures.join("; "));
    throw 'No certified ${TendingReach.ARM_CLASS} layout on its ${ctx.height} mm riser after ${ctx.placementLimit}/${ctx.candidates.length} design placements '
      + '(tray pitch ${ctx.spacing.x} x ${ctx.spacing.y} mm)'
      + (failures.length == 0 ? "" : '; candidates: ${failures.join("; ")}');
  }

  static function solveEndpoints(ctx:TendingStudyContext,
      inverse:materia.spatial.Transform3,
      reuse:Null<TendingReachResult>):CandidateEndpoints {
    final arm = ctx.arm;
    final requests = ctx.requests;
    final solved:Array<Array<Float>> = [];
    final targets:Array<AssemblyFrame> = [];
    final yawsSolved:Array<Float> = [];
    var seed = ctx.source.ready();
    for (pointIndex in 0...requests.length) {
      final request = requests[pointIndex];
      final rolls = request.aim == null ? ctx.graspYaws : [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2];
      if (reuse != null) {
        final found = TendingReachReuse.findPose(reuse, request.pose, request.tool);
        final saved:TendingReachPose = found ?? throw Exception("Missing reach pose");
        var problem:Null<String> = found == null ? "missing or duplicate pose" : null;
        if (problem == null) {
          if (!TendingReachReuse.validPosition(saved.position, arm.dofCount())
            || !TendingReachGeometry.withinMargins(arm, saved.position) || !Math.isFinite(saved.toolYaw)
            || !rolls.contains(saved.toolYaw)) {
            problem = "joint, wrist or roll constraint changed";
          }
          else if (!ctx.viewFits(request, saved.toolYaw)) {
            problem = "camera view clips its marker labels";
          }
          else {
            final desired = TendingPoses.same(request.pose, Guide(OutsideStaging))
              ? saved.target : TendingReachGeometry.requestFrame(request, ctx.graspWorld, saved.toolYaw);
            final target =
              inverse.compose(TendingReachGeometry.transform(desired).compose(request.toolOffset.inverse()));
            final verified = arm.solve(target, saved.position, ctx.verificationOptions);
            if (!TendingReachReuse.sameFrame(saved.target, desired)) problem = "target frame changed";
            else if (!verified.converged || verified.iterations != 0)
              problem = 'forward kinematics changed: ${verified.positionError} m / ${verified.orientationError} rad';
            else if (TendingReachCollision.clearanceViolation(ctx.clearance, saved.position) != null)
              problem = "saved pose has self interference";
          }
        }
        if (problem != null) {
          return {
            valid: false,
            failedAt: TendingPoses.name(request.pose),
            failedReason: problem,
            solved: solved,
            targets: targets,
            yawsSolved: yawsSolved
          };
        }
        solved.push(saved.position.copy());
        targets.push(saved.target);
        yawsSolved.push(saved.toolYaw);
        continue;
      }
      var selected:Null<Array<Float>> = null;
      var selectedTarget:Null<AssemblyFrame> = null;
      var selectedYaw = 0.0;
      var selectionFailure = "no tool roll candidate";
      final yaws = [for (yaw in rolls) if (ctx.viewFits(request, yaw)) yaw];
      if (yaws.length == 0) selectionFailure = "camera view clips its marker labels";
      for (yaw in yaws) {
        final pose = TendingReachGeometry.requestFrame(request, ctx.graspWorld, yaw);
        final desiredTool = TendingReachGeometry.transform(pose);
        final target = inverse.compose(desiredTool.compose(request.toolOffset.inverse()));
        final solution = arm.solve(target, seed, ctx.options);
        TendingReachGeometry.preferNearbyTurns(arm, solution.q, seed);
        if (!solution.converged) {
          selectionFailure = 'IK residual ${solution.positionError}/${solution.orientationError}';
          continue;
        }
        if (!TendingReachGeometry.withinMargins(arm, solution.q)) {
          selectionFailure =
            'joint margin ${TendingReachGeometry.jointMargin(arm, solution.q)}, wrist ${Math.abs(Math.sin(solution.q[4]))}';
          continue;
        }
        final selfHit = TendingReachCollision.clearanceViolation(ctx.clearance, solution.q);
        if (selfHit != null) {
          selectionFailure = 'self ${selfHit.a}/${selfHit.b} ${selfHit.distance} < ${selfHit.required}';
          continue;
        }
        selected = solution.q;
        selectedTarget = pose;
        selectedYaw = yaw;
        break;
      }
      // Numeric IK can converge on a self-colliding branch even when another
      // shoulder/elbow/wrist branch reaches the same frame. Search those branches
      // before rejecting the machine layout.
      if (selected == null || selectedTarget == null) {
        for (yaw in yaws) {
          final pose = TendingReachGeometry.requestFrame(request, ctx.graspWorld, yaw);
          final desiredTool = TendingReachGeometry.transform(pose);
          final target = inverse.compose(desiredTool.compose(request.toolOffset.inverse()));
          for (pan in [-Math.PI / 2, 0.0, Math.PI / 2, Math.PI]) {
            if (selected != null) break;
            for (elbow in [-Math.PI / 2, Math.PI / 2]) {
              if (selected != null) break;
              for (wristSeed in [-Math.PI / 2, Math.PI / 2]) {
                final attempt = arm.solve(target, [pan, -Math.PI / 2, elbow, -elbow, wristSeed, 0.0], ctx.options);
                TendingReachGeometry.preferNearbyTurns(arm, attempt.q, seed);
                if (attempt.converged && TendingReachGeometry.withinMargins(arm, attempt.q)
                  && TendingReachCollision.clearanceViolation(ctx.clearance, attempt.q) == null) {
                  selected = attempt.q;
                  selectedTarget = pose;
                  selectedYaw = yaw;
                  break;
                }
              }
            }
          }
        }
      }
      if (selected == null || selectedTarget == null) {
        return {
          valid: false,
          failedAt: TendingPoses.name(request.pose) + "@" + request.tool,
          failedReason: selectionFailure,
          solved: solved,
          targets: targets,
          yawsSolved: yawsSolved
        };
      }
      solved.push(selected);
      targets.push(selectedTarget);
      yawsSolved.push(selectedYaw);
      seed = selected.copy();
    }
    return {
      valid: true,
      failedAt: null,
      failedReason: null,
      solved: solved,
      targets: targets,
      yawsSolved: yawsSolved
    };
  }

  static function evaluateCandidate(ctx:TendingStudyContext,
      placement:CandidatePlacement,
      endpoints:CandidateEndpoints,
      reuse:Null<TendingReachResult>,
      progress:(String) -> Void):{
        result:Null<TendingReachResult>,
        failedAt:Null<String>,
        failedReason:Null<String>
      } {
    final armPlacement = placement.armPlacement;
    final baseFlange = placement.baseFlange;
    final inverse = placement.inverse;
    final solved = endpoints.solved;
    final targets = endpoints.targets;
    final yawsSolved = endpoints.yawsSolved;
    final arm = ctx.arm, requests = ctx.requests, state = ctx.state;
    final bodies = TendingReachCollision.mechanismObservations(ctx.converted, ctx.toolMembers);
    for (body in TendingReachCollision.environmentBodies(ctx.environment, inverse, ctx.rootLink)) bodies.push(body);
    final sweptDoorBodies = TendingReachCollision.environmentBodies(ctx.doorSweeps, inverse, ctx.rootLink);
    final robotZoneBodies = TendingReachCollision.environmentBodies(ctx.robotZone, inverse, ctx.rootLink);
    // After loading, the new blank stays at the parallels while the
    // inactive tool carries the finish. A moving payload cannot stand in
    // for that independent seated obstacle during the retreat.
    final seatedBody = CellCollisionSnapshot.observation(TendingReachCollision.SEATED_STOCK,
      Loose,
      [for (value in ctx.stockHull) value * ctx.millPhysical.metresPerUnit],
      inverse.compose(TendingReachCollision.metricPose(ctx.blank, ctx.millPhysical.metresPerUnit)));
    final clampedBodies:Array<CellHullObservation> = [];
    final clampedParts = Map<String, Bool>();
    final openVise = Map<String, AssemblyFrame>();
    for (occurrence in ctx.flat.occurrences) openVise.set(occurrence.id, state.worldPose(occurrence.id));
    state.setJoint("mill/vise/jaw", ctx.vise.grippedPosition);
    for (occurrence in ctx.flat.occurrences) {
      final open = openVise.get(occurrence.id), closed = state.worldPose(occurrence.id);
      if (open == null) throw "Clamped vise lost its open geometry";
      if (Math.abs(open.x - closed.x) + Math.abs(open.y - closed.y) + Math.abs(open.z - closed.z) < 1e-6) continue;
      final physical = [for (part in ctx.millPhysical.parts) if (part.id == occurrence.definition) part][0];
      final hull = physical.collisionHull;
      if (hull == null) throw "Clamped vise lost its CAD hull";
      final vertices = [for (value in hull) value * ctx.millPhysical.metresPerUnit];
      clampedParts.set("machine:" + occurrence.id, true);
      clampedBodies.push(CellCollisionSnapshot.observation("machine:vise-clamped/" + occurrence.id,
        Fixture,
        vertices,
        inverse.compose(TendingReachCollision.metricPose(closed, ctx.millPhysical.metresPerUnit)),
        false,
        "machine:" + occurrence.id));
    }
    state.setJoint("mill/vise/jaw", 0);
    // Only the active tool-to-vise or selected-slot-blank pairs get the
    // reduced work-contact margin at their grasp pose. Every other cell
    // body, including the idle gripper and neighbouring blanks, keeps 5 mm.
    final viseMembers = [for (member in ctx.vise.components()) "machine:mill/vise/" + member.id];
    final viseContactBodies = [
      for (body in ctx.environment) if (viseMembers.contains("machine:" + body.id)) "machine:" + body.id
    ];
    final full = TendingReachCollision.reachClearances(arm,
      bodies,
      ctx.parkPose,
      ctx.converted.jointInterfaces,
      {seatMembers: ctx.seatMembers})[0];
    final readyHit = TendingReachCollision.clearanceViolation(full, ctx.parkPose);
    full.space.dispose();
    if (readyHit != null) {
      return {
        result: null,
        failedAt: "ready",
        failedReason: 'clearance ${readyHit.a}/${readyHit.b} (${readyHit.distance} m)'
      };
    }
    final transitSpaces = Map<String, ReachCachedSpace>();
    final closedTransitSpaces = Map<String, ReachCachedSpace>();
    final exchangeSpaces = Map<String, ReachCachedSpace>();
    final viseSpaces = Map<String, ReachPlannerStates>();
    var startupSpace:Null<ReachCachedSpace> = null;
    final exteriorAnchors = Map<String, Array<Float>>();
    final closedDoorParts = Map<String, Bool>();
    for (id in ctx.openDoorIds) closedDoorParts.set(id, true);
    for (tool in [DualArmGripperTool.TOOL_CHANNEL_A, DualArmGripperTool.TOOL_CHANNEL_B]) {
      final transitBodies:Array<CellHullObservation> = [];
      for (index in 0...bodies.length) {
        final body = bodies[index];
        if (body.id == ctx.firstBlank || ctx.closedDoorIds.contains(body.id)) continue;
        final vertices = index < ctx.loadedHulls.length ? ctx.loadedHulls[index].shape.convexVertices() : body.vertices;
        transitBodies.push(CellCollisionSnapshot.observation(body.id,
          body.owner,
          vertices,
          body.pose,
          body.tool,
          body.member));
      }
      for (payload in ctx.exchangePayloads) transitBodies.push(payload.body);
      transitBodies.push(seatedBody);
      for (body in clampedBodies) transitBodies.push(body);
      var graspIndex = -1;
      for (index in 0...requests.length) {
        if (requests[index].tool == tool && TendingPoses.same(requests[index].pose, ctx.firstContact))
          graspIndex = index;
      }
      if (graspIndex < 0) throw "Reach transit has no initial grasp posture";
      transitSpaces.set(tool,
        TendingReachCollision.transitSpace(arm, transitBodies, solved[graspIndex], ctx.exchangePayloads,
        ctx.seatMembers));
      final exchangeBodies = [
        for (body in transitBodies)
          if (body.id != seatedBody.id && !([for (part in clampedBodies) part.id]).contains(body.id)) body
      ];
      exchangeSpaces.set(tool,
        TendingReachCollision.transitSpace(arm, exchangeBodies, solved[graspIndex], ctx.exchangePayloads,
        ctx.seatMembers));
      final holder = TendingReachGeometry.toolRecord(ctx.tools, tool).contact.occurrence;
      final activePayloads = [for (payload in ctx.exchangePayloads) if (payload.holder == holder) payload];
      final inactivePayloads = [for (payload in ctx.exchangePayloads) if (payload.holder != holder) payload];
      final loadedBodies = [
        for (body in transitBodies) if (body.id != activePayloads[0].body.id && !clampedParts.exists(body.id)) body
      ];
      final loadBodies = [for (body in exchangeBodies) if (body.id != inactivePayloads[0].body.id) body];
      final unloadStates = [
        TendingReachCollision.transitSpace(arm, loadedBodies, solved[graspIndex], inactivePayloads, ctx.seatMembers)
      ];
      if (ctx.production.retreatsAfterUnload(tool)) {
        unloadStates.push(TendingReachCollision.transitSpace(arm,
          loadBodies,
          solved[graspIndex],
          activePayloads,
          ctx.seatMembers));
      }
      viseSpaces.set(TendingReachGeometry.viseSpaceKey(Vise, tool), ReachPlannerStates(unloadStates));
      viseSpaces.set(TendingReachGeometry.viseSpaceKey(ViseLoad, tool), ReachPlannerStates([
        TendingReachCollision.transitSpace(arm, loadBodies, solved[graspIndex], activePayloads, ctx.seatMembers),
        TendingReachCollision.transitSpace(arm, loadedBodies, solved[graspIndex], inactivePayloads, ctx.seatMembers)
      ]));
      final closedPayloads = [for (payload in ctx.exchangePayloads) if (payload.holder == holder) payload];
      final closedBodies = [for (body in transitBodies)
        if (!(switch body.owner {
          case Held(_, _): true;
          case _: false;
        }) && !closedDoorParts.exists(body.id)) body];
      for (payload in closedPayloads) closedBodies.push(payload.body);
      for (body in sweptDoorBodies) closedBodies.push(body);
      for (body in robotZoneBodies) closedBodies.push(body);
      closedTransitSpaces.set(tool,
        TendingReachCollision.transitSpace(arm, closedBodies, solved[graspIndex], closedPayloads, ctx.seatMembers));
      for (needed in ctx.transferRequests) {
        if (needed.role == Startup && needed.tool == tool) {
          final emptyBodies = [for (body in closedBodies) if (!(switch body.owner {
            case Held(_, _): true;
            case _: false;
          })) body];
          for (body in bodies) {
            if (body.id == ctx.firstBlank) emptyBodies.push(body);
          }
          startupSpace = TendingReachCollision.transitSpace(arm, emptyBodies, solved[graspIndex], [], ctx.seatMembers);
        }
      }
      for (index in 0...requests.length) {
        if (requests[index].tool == tool && TendingPoses.same(requests[index].pose, Guide(OutsideStaging)))
          exteriorAnchors.set(tool, solved[index].copy());
      }
    }
    final selectionState:ReachSelectionState = {
      armPlacement: armPlacement,
      inverse: inverse,
      solved: solved,
      targets: targets,
      yawsSolved: yawsSolved,
      bodies: bodies,
      sweptDoorBodies: sweptDoorBodies,
      robotZoneBodies: robotZoneBodies,
      seatedBody: seatedBody,
      clampedBodies: clampedBodies,
      viseContactBodies: viseContactBodies,
      transitSpaces: transitSpaces,
      closedTransitSpaces: closedTransitSpaces,
      exchangeSpaces: exchangeSpaces,
      viseSpaces: viseSpaces,
      exteriorAnchors: exteriorAnchors,
      certifiedEntries: Map<String, TendingReachTransfer>(),
      retainedPoses: Map<Int, Bool>(),
      resolvedPoses: Map<Int, Bool>(),
      reuse: reuse
    };
    final selection = TendingReachPoseSelector.selectAll(ctx, selectionState, progress);
    var valid = selection.valid, failedAt = selection.failedAt, failedReason = selection.failedReason;
    final transfers:Array<TendingReachTransfer> = [];
    if (valid) {
      for (needed in ctx.transferRequests) {
        final space:Null<materia.motion.planner.PlannerSpace> =
          if (needed.role == Startup || needed.role == Calibration || needed.role == Reorientation) startupSpace
          else if (needed.role == Exchange) exchangeSpaces.get(needed.tool) else if (needed.role == ViseEntry)
          viseSpaces.get(TendingReachGeometry.viseSpaceKey(TendingReachGeometry.requestSite(needed), needed.tool))
          else if (needed.door == Closed) closedTransitSpaces.get(needed.tool) else transitSpaces.get(needed.tool);
        if (space == null) throw "Production transfer lost its checked payload space";
        var from = -1, to = -1;
        for (index in 0...requests.length) {
          final pose = requests[index];
          if (pose.tool == needed.fromTool && TendingPoses.same(pose.pose, needed.from)) from = index;
          if (pose.tool == needed.tool && TendingPoses.same(pose.pose, needed.to)) to = index;
        }
        final fromReady = TendingPoses.same(needed.from, Ready);
        if ((from < 0 && !fromReady) || to < 0)
          throw 'Production transfer lost ${TendingPoses.name(needed.to)}';
        final fromPosition = fromReady ? ctx.parkPose : solved[from];
        final retained = selectionState.certifiedEntries.get(TendingReachGeometry.certificateKey(needed));
        var positions = retained?.positions;
        var failure = "";
        if (reuse != null) {
          final proposal = TendingReachReuse.findRoute(reuse, needed);
          final repaired = TendingReachReuse.route(space, proposal, fromPosition, solved[to], ctx.timing);
          positions = repaired.positions;
          failure = repaired.failure ?? "";
          progress((if (repaired.reused) "revalidated " else if (repaired.positions == null) "repair failed "
            else "repaired ")
            + TendingPoses.name(needed.to) + "@" + needed.tool);
        }
        if (positions == null && reuse == null) {
          final transfer = RrtConnect(space, 17).plan(fromPosition, solved[to]);
          positions = transfer.waypoints == null ? null : ctx.timing.refine(space, transfer.waypoints);
          failure = transfer.waypoints == null ? transfer.failure : "uncertified planner edge";
        } else if (positions != null
          && (!TendingReachGeometry.samePosition(positions[0], fromPosition)
          || !TendingReachGeometry.samePosition(positions[positions.length - 1], solved[to]))) {
          throw "Approach selection changed an endpoint of its certified entry";
        }
        if (positions == null) {
          valid = false;
          failedAt = '${needed.role} ${TendingPoses.name(needed.to)}@${needed.tool} from ${needed.fromTool}';
          failedReason = failure;
          break;
        }
        transfers.push({request: needed, positions: positions});
      }
    }
    for (space in transitSpaces) space.dispose();
    for (space in exchangeSpaces) space.dispose();
    for (space in viseSpaces) space.dispose();
    for (space in closedTransitSpaces) space.dispose();
    startupSpace?.dispose();
    if (!valid) return {result: null, failedAt: failedAt, failedReason: failedReason};
    progress("all poses and production paths certified");
    ctx.clearance.space.dispose();
    var margin = 1.0, wrist = 1.0;
    for (q in solved) {
      margin = Math.min(margin, TendingReachGeometry.jointMargin(arm, q));
      wrist = Math.min(wrist, Math.abs(Math.sin(q[4])));
    }
    final poseResults = [for (index in 0...requests.length) {
      final request = requests[index];
      {
        pose: request.pose,
        name: TendingPoses.name(request.pose),
        tool: request.tool,
        position: solved[index],
        target: targets[index],
        toolYaw: yawsSolved[index]
      };
    }];
    return {
      result: {
        cls: TendingReach.ARM_CLASS,
        riser: ctx.height,
        armPlacement: armPlacement,
        armBaseFlange: baseFlange,
        jointMargin: margin,
        wristSine: wrist,
        parkPose: ctx.parkPose.copy(),
        trayClearanceMm: ctx.trayClearanceMm,
        grasp: ctx.graspLocal,
        poses: poseResults,
        transfers: transfers,
        trays: ctx.trayLayouts,
        handlingApproachMm: ctx.approach,
        tableFrame: ctx.tableFrame,
        tableOffset: ctx.tableOffset,
        tableWidth: ctx.tableWidth,
        tableDepth: ctx.tableDepth,
        tableTop: ctx.tableTop
      },
      failedAt: null,
      failedReason: null
    };
  }
}
