import TendingCyclePlan.TendingTransferRequest;
import TendingPoses.TendingPose;
import TendingPoses.TendingSite;
import TendingPoses.TendingStance;
import TendingReach.TendingReachPose;
import TendingReach.TendingReachTransfer;
import TendingReachCollision.ReachCachedSpace;
import TendingReachCollision.ReachClearanceCheck;
import TendingReachCollision.ReachHoldingPath;
import TendingReachCollision.ReachPayload;
import TendingReachCollision.ReachPlannerStates;
import TendingReachSceneSetup.TendingStudyContext;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cadbridge.CellCollisionSnapshot;
import materia.cadbridge.CellCollisionSnapshot.CellHullObservation;
import materia.motion.planner.RrtConnect;
import materia.robot.collision.CollisionClearance;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

typedef ReachCandidate = {
  var approach:TendingReachPose;
  var contact:Null<TendingReachPose>;
  var staging:Null<TendingReachPose>;
  var clearance:Null<TendingReachPose>;
  var descent:Null<Array<Array<Float>>>;
  /** The entry actually certified and timed during station selection. */
  var entry:Null<Array<Array<Float>>>;
  var exchanges:Array<TendingReachTransfer>;
  var seconds:Float;
}

typedef ReachSelectionState = {
  var armPlacement:AssemblyFrame;
  var inverse:Transform3;
  var solved:Array<Array<Float>>;
  var targets:Array<AssemblyFrame>;
  var yawsSolved:Array<Float>;
  var bodies:Array<CellHullObservation>;
  var sweptDoorBodies:Array<CellHullObservation>;
  var robotZoneBodies:Array<CellHullObservation>;
  var seatedBody:CellHullObservation;
  var clampedBodies:Array<CellHullObservation>;
  var viseContactBodies:Array<String>;
  var transitSpaces:Map<String, ReachCachedSpace>;
  var closedTransitSpaces:Map<String, ReachCachedSpace>;
  var exchangeSpaces:Map<String, ReachCachedSpace>;
  var viseSpaces:Map<String, ReachPlannerStates>;
  var exteriorAnchors:Map<String, Array<Float>>;
  var certifiedEntries:Map<String, TendingReachTransfer>;
  var retainedPoses:Map<Int, Bool>;
  var resolvedPoses:Map<Int, Bool>;
  var reuse:Null<TendingReach.TendingReachResult>;
}

typedef ReachEntryRankingInput = {
  var request:TendingReach.TendingReachRequest;
  var q:Array<Float>;
  var yaw:Float;
  var incoming:Null<TendingTransferRequest>;
  var clearanceIndex:Int;
  var stagingIndex:Int;
  var prepareStaging:Bool;
  var rankApproach:Bool;
  var turnReference:Array<Float>;
  var candidateFrom:Array<Float>;
  var candidateStaging:Null<TendingReachPose>;
  var selected:Null<ReachCandidate>;
  var pointBodies:Array<CellHullObservation>;
  var stagingChecks:Array<ReachClearanceCheck>;
  var exchangeRequests:Array<TendingTransferRequest>;
  var reportedPairFailure:Bool;
  var pairFailures:Array<String>;
}

/** Selects and ranks collision-safe IK branches, windings, entries and holding postures for each reach request. */
class TendingReachPoseSelector {
  public static function selectAll(ctx:TendingStudyContext,
      state:ReachSelectionState,
      progress:(String) -> Void):{
        valid:Bool,
        failedAt:Null<String>,
        failedReason:Null<String>
      } {
    final arm = ctx.arm, requests = ctx.requests, selectionOrder = ctx.selectionOrder;
    final solved = state.solved, targets = state.targets, yawsSolved = state.yawsSolved;
    for (i in selectionOrder) {
      if (state.retainedPoses.exists(i)) continue;
      final request = requests[i];
      progress('pose ${selectionOrder.indexOf(i) + 1}/${selectionOrder.length}: ${TendingPoses.name(request.pose)}@${request.tool}');
      final incoming = ctx.trayEntry(request.pose, request.tool);
      var clearanceIndex = -1;
      if (incoming != null) {
        for (index in 0...requests.length) {
          if (requests[index].tool == request.tool && TendingPoses.same(requests[index].pose, incoming.to))
            clearanceIndex = index;
        }
      }
      if (incoming != null && clearanceIndex < 0) throw "Tray task lost its clearance endpoint";
      // Door routes share one bounded turn convention. Ranking against
      // successive intermediate poses can accumulate a full wrist turn
      // that remains after those poses are pruned from the mission.
      var turnReference = solved[i];
      if (TendingReachGeometry.transitWaypoint(request.pose) || TendingPoses.viseContact(request.pose)) {
        for (index in 0...requests.length) {
          if (requests[index].tool == request.tool
            && TendingPoses.same(requests[index].pose, Guide(OutsideStaging))) {
            turnReference = solved[index];
          }
        }
      }
      if (incoming != null) {
        var from = -1;
        for (index in 0...requests.length) {
          if (requests[index].tool == incoming.fromTool
            && TendingPoses.same(requests[index].pose, incoming.from)) {
            from = index;
          }
        }
        if (from < 0) throw "Tray selection lost its production entry posture";
        turnReference = solved[from];
      }
      if (state.reuse == null) TendingReachGeometry.preferNearbyTurns(arm, solved[i], turnReference);
      final activeTool = TendingReachGeometry.toolRecord(ctx.tools, request.tool);
      final activeGripper = activeTool.gripper;
      if (activeGripper == null) throw "Reach station needs typed gripper collision members";
      // Keep the idle gripper in the scene collision check. Only the selected
      // fingers and jaw are allowed the reduced margin at the workpiece.
      final traySite = TendingPoses.traySite(request.pose);
      final exterior = traySite != null || TendingPoses.same(request.pose, Guide(OutsideStaging));
      final pointBodies:Array<CellHullObservation> = [];
      for (index in 0...state.bodies.length) {
        final body = state.bodies[index];
        if (!exterior && ctx.closedDoorIds.contains(body.id)) continue;
        final active = activeGripper.envelopeMembers.contains(body.member);
        final vertices = (index < ctx.loadedHulls.length
          && active) ? ctx.loadedHulls[index].shape.convexVertices() : body.vertices;
        pointBodies.push(CellCollisionSnapshot.observation(body.id,
          body.owner,
          vertices,
          body.pose,
          body.tool,
          body.member));
      }
      final selectedStock = TendingReachGeometry.trayStock(request.pose);
      final contactBodies = state.viseContactBodies.copy();
      if (selectedStock != null) contactBodies.push("machine:" + selectedStock);
      final contact = TendingPoses.viseContact(request.pose) || selectedStock != null;
      // At the exchange both TCPs carry stock. Certify the inactive part as
      // well as the selected gripper at insertion, retreat and the doorway.
      final pointPayloads:Array<ReachPayload> = [];
      if (traySite == null) {
        for (payload in ctx.exchangePayloads) {
          final active = payload.holder == activeTool.contact.occurrence;
          final carried:ReachPayload = {
            body: payload.body,
            holder: payload.holder,
            contacts: payload.contacts,
            active: active
          };
          pointBodies.push(carried.body);
          pointPayloads.push(carried);
        }
        // At contact the selected payload represents the stock being
        // transferred; at transport poses check the seated instance too.
        if (!TendingPoses.viseContact(request.pose)) {
          pointBodies.push(state.seatedBody);
          for (body in state.clampedBodies) pointBodies.push(body);
        }
      }
      // The robot asks the door to close from here, so it must clear the door's sweep and the mill's
      // robot zone, which the mill reads clear before it closes.
      if (TendingPoses.same(request.pose, Guide(OutsideStaging))) {
        for (body in state.sweptDoorBodies) pointBodies.push(body);
        for (body in state.robotZoneBodies) pointBodies.push(body);
      }
      final pointClearance = TendingReachCollision.reachClearances(arm,
        pointBodies,
        ctx.parkPose,
        ctx.converted.jointInterfaces,
        {
          contactNames: contactBodies,
          contact: contact,
          payloads: pointPayloads,
          pressureTargets: selectedStock == null ? [] : ["machine:" + selectedStock],
          contactTools: activeGripper.envelopeMembers,
          contactPads: activeGripper.padMembers,
          seatMembers: ctx.seatMembers
        });
      var paired = -1;
      final pairedPose = TendingPoses.contactOf(request.pose);
      if (pairedPose != null) {
        for (index in 0...requests.length) {
          if (TendingPoses.same(requests[index].pose, pairedPose) && requests[index].tool == request.tool)
            paired = index;
        }
      }
      var pairedClearance:Array<ReachClearanceCheck> = [];
      if (paired >= 0) {
        final pairedStock = TendingReachGeometry.trayStock(requests[paired].pose);
        final pairedBodies = state.viseContactBodies.copy();
        if (pairedStock != null) pairedBodies.push("machine:" + pairedStock);
        final contactGeometry = [
          for (body in pointBodies)
            if (body.id != state.seatedBody.id && !([for (part in state.clampedBodies) part.id]).contains(body.id)) body
        ];
        pairedClearance = TendingReachCollision.reachClearances(arm,
          contactGeometry,
          ctx.parkPose,
          ctx.converted.jointInterfaces,
          {
            contactNames: pairedBodies,
            contact: TendingPoses.viseContact(requests[paired].pose) || pairedStock != null,
            payloads: pointPayloads,
            pressureTargets: pairedStock == null ? [] : ["machine:" + pairedStock],
            contactTools: activeGripper.envelopeMembers,
            contactPads: activeGripper.padMembers,
            seatMembers: ctx.seatMembers
          });
      }
      final hit = TendingReachCollision.firstViolation(pointClearance, solved[i]);
      var selected:Null<ReachCandidate> = null;
      final pairFailures:Array<String> = [], poseFailures:Array<String> = [], poseFailureKeys:Array<String> = [];
      // Numeric IK has several shoulder, elbow and wrist branches. A colliding
      // first solution does not mean the pose is unreachable. Roll about the
      // approach axis to keep the physical valve and hose clear as well.
      final rolls = request.aim == null ? ctx.graspYaws : [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2];
      var yaws = [for (yaw in rolls) if (ctx.viewFits(request, yaw)) yaw];
      if (i > 0 && requests[i - 1].tool == request.tool) {
        final precedingYaw = yawsSolved[i - 1];
        if (yaws.contains(precedingYaw))
          yaws = [precedingYaw].concat([for (yaw in yaws) if (yaw != precedingYaw) yaw]);
      }
      if (incoming != null) {
        // A contact gripper cannot change roll relative to its held part.
        // The vise fixes the machined part heading, so its grasp owns the
        // roll for the corresponding inventory task as well.
        final visePose = switch traySite {
          case Infeed(_, _): At(ViseLoad, Approach);
          case _: At(Vise, Approach);
        };
        var viseIndex = -1;
        for (index in 0...requests.length) {
          if (requests[index].tool == request.tool && TendingPoses.same(requests[index].pose, visePose))
            viseIndex = index;
        }
        if (viseIndex < 0 || !state.resolvedPoses.exists(viseIndex))
          throw "Inventory grasp lost its resolved vise heading";
        yaws = [yawsSolved[viseIndex]];
      }
      final rankApproach = TendingPoses.viseApproach(request.pose);
      final rankEntry = rankApproach || incoming != null;
      // Rank an exchange when its other endpoint is already final. The
      // selected path is retained, so export cannot choose a different detour.
      final exchangeRequests:Array<TendingTransferRequest> = [];
      for (needed in ctx.transferRequests) {
        if (needed.role == Exchange
          && ((needed.tool == request.tool && TendingPoses.same(needed.to, request.pose))
          || (needed.fromTool == request.tool && TendingPoses.same(needed.from, request.pose)))) {
          final otherTool = needed.tool == request.tool ? needed.fromTool : needed.tool;
          final otherPose = needed.tool == request.tool ? needed.from : needed.to;
          for (index in 0...requests.length) {
            if (requests[index].tool == otherTool && TendingPoses.same(requests[index].pose, otherPose)
              && state.resolvedPoses.exists(index)) {
              exchangeRequests.push(needed);
            }
          }
        }
      }
      final exchangeSeeds:Array<Array<Float>> = [];
      final exchangeYaws:Array<Float> = [];
      for (needed in exchangeRequests) {
        final otherTool = needed.tool == request.tool ? needed.fromTool : needed.tool;
        final otherPose = needed.tool == request.tool ? needed.from : needed.to;
        for (index in 0...requests.length) {
          if (requests[index].tool == otherTool && TendingPoses.same(requests[index].pose, otherPose)) {
            exchangeSeeds.push(solved[index]);
            exchangeYaws.push(yawsSolved[index]);
          }
        }
      }
      if (exchangeYaws.length > 0)
        yaws = exchangeYaws.concat([for (yaw in yaws) if (!exchangeYaws.contains(yaw)) yaw]);
      var prepareStaging = TendingPoses.same(request.pose, At(ViseLoad, Approach)), stagingIndex = -1;
      for (index in 0...requests.length) {
        if (requests[index].tool == request.tool
          && TendingPoses.same(requests[index].pose, Guide(OutsideStaging))) {
          stagingIndex = index;
        }
      }
      var stagingChecks:Array<ReachClearanceCheck> = [];
      if (prepareStaging) {
        if (stagingIndex < 0) throw "Approach ranking lost its cell-derived staging pose";
        final stagingBodies = pointBodies.copy();
        for (body in state.bodies) {
          if (ctx.closedDoorIds.contains(body.id)) stagingBodies.push(body);
        }
        for (body in state.sweptDoorBodies) stagingBodies.push(body);
        stagingChecks = TendingReachCollision.reachClearances(arm,
          stagingBodies,
          ctx.parkPose,
          ctx.converted.jointInterfaces,
          {payloads: pointPayloads, seatMembers: ctx.seatMembers});
      }
      if (state.reuse != null) {
        var problem:Null<String> = hit == null ? null : "saved pose collides with the current cell";
        if (problem == null && paired >= 0) {
          if (yawsSolved[i] != yawsSolved[paired]) problem = "approach and contact have different rolls";
          else if (TendingReachCollision.firstViolation(pairedClearance, solved[paired]) != null)
            problem = "saved contact collides";
          else if (rankEntry) problem = TendingReachGeometry.insertionFailure(arm, solved[i], solved[paired]);
        }
        if (problem == null && incoming != null && !yaws.contains(yawsSolved[i]))
          problem = "inventory grasp roll changed";
        if (problem == null && i > 0 && requests[i - 1].tool == request.tool
          && TendingReachGeometry.transitWaypoint(request.pose)) {
          final transitSpace = state.transitSpaces.get(request.tool);
          if (transitSpace == null) throw "Saved pose lost its transit space";
          problem = transitSpace.invalid(solved[i]);
        }
        if (problem == null && TendingPoses.same(request.pose, Guide(OutsideStaging))
          && !TendingReachCollision.outsideFront(arm, solved[i], pointBodies,
          TendingReachGeometry.transform(state.armPlacement),
          ctx.cell.opening.y - CollisionClearance.MARGIN * 1000)) {
          problem = "saved holding posture extends into the enclosure";
        }
        if (problem == null && prepareStaging
          && TendingReachCollision.firstViolation(stagingChecks, solved[stagingIndex]) != null) {
          problem = "saved staging posture no longer clears its physical states";
        }
        TendingReachCollision.disposeClearances(pointClearance);
        TendingReachCollision.disposeClearances(pairedClearance);
        TendingReachCollision.disposeClearances(stagingChecks);
        if (problem != null) return {valid: false, failedAt: TendingPoses.name(request.pose), failedReason: problem};
        state.resolvedPoses.set(i, true);
        continue;
      }
      final evaluated:Array<Array<Float>> = [];
      // Preserve the preceding route branch before trying other IK branches.
      final routeSeeds:Array<Array<Float>> = exchangeSeeds.copy();
      if (incoming != null) routeSeeds.push(turnReference);
      if (i > 0 && requests[i - 1].tool == request.tool) routeSeeds.push(solved[i - 1]);
      routeSeeds.push(solved[i]);
      for (pan in [-Math.PI / 2, 0.0, Math.PI / 2, Math.PI]) {
        for (elbow in [-Math.PI / 2, Math.PI / 2]) {
          for (wristSeed in [-Math.PI / 2, Math.PI / 2])
            routeSeeds.push([pan, -Math.PI / 2, elbow, -elbow, wristSeed, 0.0]);
        }
      }
      for (yaw in yaws) {
        if (selected != null && !rankEntry) break;
        var reportedPairFailure = false;
        final pose = TendingReachGeometry.requestFrame(request, ctx.graspWorld, yaw);
        final desiredTool = TendingReachGeometry.transform(pose);
        final target = state.inverse.compose(desiredTool.compose(request.toolOffset.inverse()));
        for (routeSeed in routeSeeds) {
          if (selected != null && !rankEntry) break;
          final attempt = arm.solve(target, routeSeed, ctx.options);
          if (request.aim != null && routeSeed == routeSeeds[0] && attempt.converged) {
            final issue = TendingReachCollision.firstViolation(pointClearance, attempt.q);
            progress('camera roll $yaw: '
              + (issue == null ? "cell clear" : '${issue.a}/${issue.b}: ${issue.distance} m'));
          }
          TendingReachGeometry.preferNearbyTurns(arm,
            attempt.q,
            exchangeSeeds.length > 0 ? exchangeSeeds[0] : turnReference);
          // Equal tool frames can require different bounded joint windings to clear wrist hardware.
          for (winding in rankEntry ? TendingReachGeometry.equivalentTurns(arm, attempt.q) : [attempt.q.copy()]) {
            for (joint in 0...winding.length) attempt.q[joint] = winding[joint];
            if (attempt.converged && TendingReachGeometry.withinMargins(arm, attempt.q)
              && TendingReachCollision.clearanceViolation(ctx.clearance, attempt.q) == null
              && TendingReachCollision.firstViolation(pointClearance, attempt.q) == null) {
              var candidateSeconds = 0.0, candidateFrom = turnReference;
              var candidateContact:Null<TendingReachPose> = null;
              var candidateStaging:Null<TendingReachPose> = null;
              var candidateEntry:Null<Array<Array<Float>>> = null;
              var candidateClearance:Null<TendingReachPose> = null;
              var candidateDescent:Null<Array<Array<Float>>> = null;
              var candidateExchanges:Array<TendingReachTransfer> = [];
              if (rankEntry) {
                var duplicate = false;
                for (previous in evaluated) {
                  var separation = 0.0;
                  for (joint in 0...attempt.q.length) separation += Math.abs(previous[joint] - attempt.q[joint]);
                  if (separation < 1e-6) duplicate = true;
                }
                if (duplicate) continue;
                evaluated.push(attempt.q.copy());
                if (prepareStaging) {
                  final staging = requests[stagingIndex];
                  final stagingPose = TendingReachGeometry.graspFrame(staging.point, ctx.graspWorld, yaw);
                  final stagingTool = Transform3.from(Vec3(stagingPose.x / 1000,
                    stagingPose.y / 1000,
                    stagingPose.z / 1000),
                    Quat(stagingPose.qx, stagingPose.qy, stagingPose.qz, stagingPose.qw));
                  final staged = arm.solve(state.inverse.compose(stagingTool.compose(staging.toolOffset.inverse())),
                    attempt.q,
                    ctx.options);
                  TendingReachGeometry.preferNearbyTurns(arm, staged.q, attempt.q);
                  if (staged.converged && TendingReachGeometry.withinMargins(arm, staged.q)
                    && TendingReachCollision.firstViolation(stagingChecks, staged.q) == null) {
                    candidateStaging = {
                      pose: staging.pose,
                      name: TendingPoses.name(staging.pose),
                      tool: staging.tool,
                      position: staged.q,
                      target: stagingPose,
                      toolYaw: yaw
                    };
                    candidateFrom = staged.q;
                  }
                }
              }
              if (i > 0 && requests[i - 1].tool == request.tool
                && TendingReachGeometry.transitWaypoint(request.pose)) {
                final space = state.transitSpaces.get(request.tool);
                if (space == null) throw "Reach transit collision space is missing";
                final problem = space.invalid(attempt.q);
                if (problem != null) {
                  if (!reportedPairFailure) {
                    pairFailures.push('roll=$yaw transit: ' + problem);
                    reportedPairFailure = true;
                  }
                  continue;
                }
              }
              if (paired >= 0) {
                final destination = requests[paired];
                final seated = TendingReachGeometry.graspFrame(destination.point, ctx.graspWorld, yaw);
                final desired = Transform3.from(Vec3(seated.x / 1000, seated.y / 1000, seated.z / 1000),
                  Quat(seated.qx, seated.qy, seated.qz, seated.qw));
                final insertion = arm.solve(state.inverse.compose(desired.compose(destination.toolOffset.inverse())),
                  attempt.q,
                  ctx.options);
                TendingReachGeometry.preferNearbyTurns(arm, insertion.q, attempt.q);
                final pairSelf = insertion.converged
                  ? TendingReachCollision.clearanceViolation(ctx.clearance, insertion.q) : null;
                final pairHit = insertion.converged
                  ? TendingReachCollision.firstViolation(pairedClearance, insertion.q) : null;
                if (!insertion.converged || !TendingReachGeometry.withinMargins(arm, insertion.q) || pairSelf != null
                  || pairHit != null) {
                  if (!reportedPairFailure) {
                    pairFailures.push('roll=$yaw: '
                      + (if (!insertion.converged) 'IK ${insertion.positionError}/${insertion.orientationError}'
                      else if (!TendingReachGeometry.withinMargins(arm, insertion.q))
                      'joint=${TendingReachGeometry.jointMargin(arm, insertion.q)} wrist=${Math.abs(Math.sin(insertion.q[4]))}'
                      else if (pairSelf != null) 'self ${pairSelf.a}/${pairSelf.b} ${pairSelf.distance}'
                      else if (pairHit != null) 'cell ${pairHit.a}/${pairHit.b} ${pairHit.distance}' else "unknown"));
                    reportedPairFailure = true;
                  }
                  continue;
                }
                candidateContact = {
                  pose: destination.pose,
                  name: TendingPoses.name(destination.pose),
                  tool: destination.tool,
                  position: insertion.q,
                  target: seated,
                  toolYaw: yaw
                };
                if (rankEntry) {
                  final insertionProblem = TendingReachGeometry.insertionFailure(arm, attempt.q, insertion.q);
                  if (insertionProblem != null) {
                    if (!reportedPairFailure) {
                      pairFailures.push('roll=$yaw insertion: ' + insertionProblem);
                      reportedPairFailure = true;
                    }
                    continue;
                  }
                }
              }
              if (rankEntry) {
                final ranked = rankEntryCandidate(ctx,
                  state,
                  {
                    request: request,
                    q: attempt.q,
                    yaw: yaw,
                    incoming: incoming,
                    clearanceIndex: clearanceIndex,
                    stagingIndex: stagingIndex,
                    prepareStaging: prepareStaging,
                    rankApproach: rankApproach,
                    turnReference: turnReference,
                    candidateFrom: candidateFrom,
                    candidateStaging: candidateStaging,
                    selected: selected,
                    pointBodies: pointBodies,
                    stagingChecks: stagingChecks,
                    exchangeRequests: exchangeRequests,
                    reportedPairFailure: reportedPairFailure,
                    pairFailures: pairFailures
                  },
                  progress);
                if (!ranked.ok) {
                  reportedPairFailure = ranked.reportedPairFailure;
                  continue;
                }
                candidateSeconds = ranked.seconds;
                candidateStaging = ranked.staging;
                candidateClearance = ranked.clearance;
                candidateDescent = ranked.descent;
                candidateEntry = ranked.entry;
                candidateExchanges = ranked.exchanges;
              }
              selected = {
                approach: {
                  pose: request.pose,
                  name: TendingPoses.name(request.pose),
                  tool: request.tool,
                  position: attempt.q.copy(),
                  target: pose,
                  toolYaw: yaw
                },
                contact: candidateContact,
                staging: candidateStaging,
                clearance: candidateClearance,
                descent: candidateDescent,
                entry: candidateEntry,
                exchanges: candidateExchanges,
                seconds: candidateSeconds
              };
              if (!rankEntry) break;
            } else {
              final own = attempt.converged ? TendingReachCollision.clearanceViolation(ctx.clearance, attempt.q) : null;
              final obstacle = attempt.converged && own == null
                ? TendingReachCollision.firstViolation(pointClearance, attempt.q) : null;
              final key = if (!attempt.converged) "IK" else if (!TendingReachGeometry.withinMargins(arm, attempt.q))
                "margin" else if (own != null) 'self ${own.a}/${own.b}' else if (obstacle != null)
                'cell ${obstacle.a}/${obstacle.b}' else "unknown";
              if (poseFailures.length < 8 && !poseFailureKeys.contains(key)) {
                poseFailureKeys.push(key);
                poseFailures.push('roll=$yaw $key: '
                  + (if (!attempt.converged) '${attempt.positionError}/${attempt.orientationError}'
                  else if (!TendingReachGeometry.withinMargins(arm, attempt.q))
                  '${TendingReachGeometry.jointMargin(arm, attempt.q)}, wrist ${Math.abs(Math.sin(attempt.q[4]))}'
                  else if (own != null) '${own.distance} m' else if (obstacle != null) '${obstacle.distance} m'
                  else "unclassified"));
              }
            }
          }
        }
      }
      TendingReachCollision.disposeClearances(pointClearance);
      TendingReachCollision.disposeClearances(pairedClearance);
      TendingReachCollision.disposeClearances(stagingChecks);
      if (selected != null) {
        state.resolvedPoses.set(i, true);
        for (exchange in selected.exchanges)
          state.certifiedEntries.set(TendingReachGeometry.certificateKey(exchange.request), exchange);
        solved[i] = selected.approach.position;
        targets[i] = selected.approach.target;
        yawsSolved[i] = selected.approach.toolYaw;
        if (TendingPoses.same(request.pose, Guide(OutsideStaging)))
          state.exteriorAnchors.set(request.tool, solved[i].copy());
        final contactPose = selected.contact, stagingPose = selected.staging;
        if (paired >= 0 && contactPose != null) {
          solved[paired] = contactPose.position;
          targets[paired] = contactPose.target;
          yawsSolved[paired] = contactPose.toolYaw;
          state.retainedPoses.set(paired, true);
        }
        if (stagingPose != null) {
          solved[stagingIndex] = stagingPose.position;
          targets[stagingIndex] = stagingPose.target;
          yawsSolved[stagingIndex] = stagingPose.toolYaw;
        }
        if (rankEntry) {
          final entry = selected.entry;
          if (entry == null) throw "A selected production station must own its certified entry";
          var owned:Null<TendingTransferRequest> = incoming;
          if (owned == null) {
            for (needed in ctx.transferRequests) {
              if (needed.role == ViseEntry && needed.tool == request.tool
                && TendingPoses.same(needed.to, request.pose)) {
                owned = needed;
              }
            }
          }
          if (owned != null)
            state.certifiedEntries.set(TendingReachGeometry.certificateKey(owned), {request: owned, positions: entry});
          if (incoming != null) {
            final lifted = selected.clearance, descent = selected.descent;
            if (lifted == null || descent == null) throw "Selected tray task lost its lift certificate";
            solved[clearanceIndex] = lifted.position;
            targets[clearanceIndex] = lifted.target;
            yawsSolved[clearanceIndex] = lifted.toolYaw;
            state.retainedPoses.set(clearanceIndex, true);
            for (needed in ctx.transferRequests) {
              if (needed.role == TrayApproach && needed.tool == request.tool
                && TendingPoses.same(needed.to, request.pose)) {
                state.certifiedEntries.set(TendingReachGeometry.certificateKey(needed),
                  {request: needed, positions: descent});
              }
            }
          }
        }
      } else {
        final failedAt = TendingPoses.name(request.pose) + "@" + request.tool;
        final failedReason = if (paired >= 0) "no clearance-safe approach/contact pair with a common tool roll: "
          + (if (pairFailures.length > 0) pairFailures else poseFailures).join("; ") else if (pairFailures.length > 0)
          pairFailures.join("; ") else if (hit == null) "no clearance-safe pose"
          else 'clearance ${hit.a}/${hit.b} (${hit.distance} m)';
        return {valid: false, failedAt: failedAt, failedReason: failedReason};
      }
    }
    return {valid: true, failedAt: null, failedReason: null};
  }

  static function rankEntryCandidate(ctx:TendingStudyContext,
      state:ReachSelectionState,
      input:ReachEntryRankingInput,
      progress:(String) -> Void):{
        ok:Bool,
        reportedPairFailure:Bool,
        seconds:Float,
        staging:Null<TendingReachPose>,
        clearance:Null<TendingReachPose>,
        descent:Null<Array<Array<Float>>>,
        entry:Null<Array<Array<Float>>>,
        exchanges:Array<TendingReachTransfer>
      } {
    final request = input.request;
    final q = input.q;
    final yaw = input.yaw;
    final incoming = input.incoming;
    final clearanceIndex = input.clearanceIndex;
    final stagingIndex = input.stagingIndex;
    final prepareStaging = input.prepareStaging;
    final rankApproach = input.rankApproach;
    final turnReference = input.turnReference;
    var candidateFrom = input.candidateFrom;
    var candidateStaging = input.candidateStaging;
    final selected = input.selected;
    final pointBodies = input.pointBodies;
    final stagingChecks = input.stagingChecks;
    final exchangeRequests = input.exchangeRequests;
    var reportedPairFailure = input.reportedPairFailure;
    final pairFailures = input.pairFailures;
    final arm = ctx.arm, requests = ctx.requests, timing = ctx.timing, solved = state.solved;
    var candidateClearance:Null<TendingReachPose> = null;
    var candidateDescent:Null<Array<Array<Float>>> = null;
    var candidateEntry:Null<Array<Array<Float>>> = null;
    final candidateExchanges:Array<TendingReachTransfer> = [];
    function fail():{
      ok:Bool,
      reportedPairFailure:Bool,
      seconds:Float,
      staging:Null<TendingReachPose>,
      clearance:Null<TendingReachPose>,
      descent:Null<Array<Array<Float>>>,
      entry:Null<Array<Array<Float>>>,
      exchanges:Array<TendingReachTransfer>
    } return {
      ok: false,
      reportedPairFailure: reportedPairFailure,
      seconds: 0.0,
      staging: null,
      clearance: null,
      descent: null,
      entry: null,
      exchanges: []
    };
    // Independent rest-to-rest joint minima remain admissible for
    // curved paths; synchronized straight-edge timing does not.
    var lowerSeconds = 2 * timing.lowerBound(candidateFrom, q);
    if (candidateStaging != null)
      lowerSeconds = Math.min(lowerSeconds, 2 * timing.lowerBound(turnReference, q));
    // Holding-posture search can move the start endpoint, so its
    // original endpoint minimum cannot prune that search.
    if (!prepareStaging && selected != null && lowerSeconds >= selected.seconds) return fail();
    final stagingCandidate = candidateStaging;
    if (stagingCandidate != null) {
      var anchor = state.exteriorAnchors.get(request.tool), connected = true;
      if (anchor == null) throw "Staging lost its exterior transport anchor";
      for (closedSpace in state.closedTransitSpaces) {
        final outsidePlanner = RrtConnect(closedSpace, 17);
        if (selected != null) outsidePlanner.maxIterations = TendingReach.APPROACH_SEARCH_ITERATIONS;
        // This is a connectivity witness, not an executed route.
        // Its certified edges need no shortening before disposal.
        outsidePlanner.shortcutRounds = 0;
        if (!outsidePlanner.plan(anchor, stagingCandidate.position).found()) {
          connected = false;
          break;
        }
      }
      if (!connected) {
        candidateStaging = null;
        candidateFrom = turnReference;
      }
    }
    final rawSpace:Null<materia.motion.planner.PlannerSpace> = if (incoming != null)
      state.closedTransitSpaces.get(request.tool) else if (rankApproach)
      state.viseSpaces.get(TendingReachGeometry.viseSpaceKey(TendingReachGeometry.viseSite(request.pose),
      request.tool)) else state.transitSpaces.get(request.tool);
    if (rawSpace == null) throw "Station ranking lost its payload collision space";
    final space = rawSpace;
    final entryPlanner = RrtConnect(space, 17);
    if (rankApproach) {
      entryPlanner.hints = [for (index in 0...requests.length)
        if (requests[index].tool == request.tool && switch requests[index].pose {
          case Guide(_): true;
          case _: false;
        }) solved[index]];
    }
    if (rankApproach) {
      // Forward guides may lie on another wrist/elbow branch. Also propose guides
      // solved backward from this goal; the planner checks every point and edge.
      var guideSeed = q.copy();
      final guides = [for (index in 0...requests.length)
        if (requests[index].tool == request.tool && switch requests[index].pose {
          case Guide(_): true;
          case _: false;
        }) index];
      guides.reverse();
      for (index in guides) {
        final guideTool = TendingReachGeometry.transform(TendingReachGeometry.requestFrame(requests[index],
          ctx.graspWorld,
          yaw));
        final guide = arm.solve(state.inverse.compose(guideTool.compose(requests[index].toolOffset.inverse())),
          guideSeed,
          ctx.options);
        TendingReachGeometry.preferNearbyTurns(arm, guide.q, guideSeed);
        if (guide.converged && TendingReachGeometry.withinMargins(arm, guide.q)) {
          entryPlanner.hints.push(guide.q.copy());
          guideSeed = guide.q.copy();
        }
      }
      entryPlanner.hints.push(ctx.parkPose.copy());
    }
    // Establish a certified incumbent with the full feasibility
    // budget. Only attempts to improve it use the smaller budget.
    if (selected != null) entryPlanner.maxIterations = TendingReach.APPROACH_SEARCH_ITERATIONS;
    var entryGoal = q;
    if (incoming != null) {
      final lifted = requests[clearanceIndex];
      final liftedPose = TendingReachGeometry.graspFrame(lifted.point, ctx.graspWorld, yaw);
      final liftedTool = TendingReachGeometry.transform(liftedPose);
      final lift = arm.solve(state.inverse.compose(liftedTool.compose(request.toolOffset.inverse())), q, ctx.options);
      TendingReachGeometry.preferNearbyTurns(arm, lift.q, q);
      if (!lift.converged || !TendingReachGeometry.withinMargins(arm, lift.q) || space.invalid(lift.q) != null)
        return fail();
      candidateClearance = {
        pose: lifted.pose,
        name: TendingPoses.name(lifted.pose),
        tool: lifted.tool,
        position: lift.q,
        target: liftedPose,
        toolYaw: yaw
      };
      entryGoal = lift.q;
      final descent = entryPlanner.plan(lift.q, q);
      if (descent.waypoints == null) {
        if (!reportedPairFailure) {
          pairFailures.push('roll=$yaw tray approach: ' + descent.failure);
          reportedPairFailure = true;
        }
        return fail();
      }
      candidateDescent = timing.refine(space, descent.waypoints);
      if (candidateDescent == null) {
        if (!reportedPairFailure) {
          pairFailures.push('roll=$yaw tray approach: uncertified planner edge');
          reportedPairFailure = true;
        }
        return fail();
      }
    }
    if (!reportedPairFailure && selected == null && entryPlanner.hints.length > 0)
      progress('entry endpoints: ' + candidateFrom.join(",") + ' -> ' + entryGoal.join(","));
    if (!reportedPairFailure && selected == null && entryPlanner.hints.length > 0) {
      progress('entry hints for ${TendingPoses.name(request.pose)}: '
        + [for (hint in entryPlanner.hints) {
          final problem = space.invalid(hint);
          problem ?? "clear";
        }].join("; "));
    }
    if (selected == null && rankApproach) progress('trying entry winding: ' + entryGoal.join(","));
    var entry = entryPlanner.plan(candidateFrom, entryGoal);
    if (entry.waypoints == null && candidateStaging != null) {
      // A prepared posture is an alternative, not a replacement
      // for the already checked exterior staging posture.
      candidateStaging = null;
      entry = entryPlanner.plan(turnReference, q);
    }
    if (entry.waypoints == null) {
      if (!reportedPairFailure) {
        pairFailures.push('roll=$yaw entry: ' + entry.failure);
        reportedPairFailure = true;
      }
      return fail();
    }
    if (selected == null && rankApproach) progress('entry found; checking timing and holding posture');
    final refinedEntry = timing.refine(space, entry.waypoints);
    if (refinedEntry == null) {
      if (!reportedPairFailure) {
        pairFailures.push('roll=$yaw entry: uncertified planner edge');
        reportedPairFailure = true;
      }
      return fail();
    }
    var entryPath:Array<Array<Float>> = refinedEntry;
    candidateEntry = entryPath;
    if (prepareStaging) {
      final anchorRaw = state.exteriorAnchors.get(request.tool);
      if (anchorRaw == null) throw "Holding posture lost its exterior transport anchor";
      final anchor:Array<Float> = anchorRaw;
      TendingReachCollision.visitHoldingPaths(arm,
        entryPath,
        pointBodies,
        TendingReachGeometry.transform(state.armPlacement),
        ctx.cell.opening.y - CollisionClearance.MARGIN * 1000,
        stagingChecks,
        function(holding:ReachHoldingPath):Bool {
          if (timing.duration(holding.entry) >= timing.duration(entryPath)) return false;
          var connected = true;
          for (closedSpace in state.closedTransitSpaces) {
            // Reuse the remainder of the known retreat as a connectivity
            // witness, after checking it with the closed door and payload.
            final witness = holding.exterior.copy();
            if (!TendingReachGeometry.samePosition(witness[witness.length - 1], anchor)) witness.push(anchor);
            var edges:Array<Float> = [], validWitness = true;
            for (point in witness) {
              if (closedSpace.invalid(point) != null) {
                validWitness = false;
                break;
              }
            }
            if (validWitness) {
              for (index in 1...witness.length) {
                for (value in witness[index - 1]) edges.push(value);
                for (value in witness[index]) edges.push(value);
              }
              if (witness.length > 1) {
                for (clear in closedSpace.edgesClear(edges, witness.length - 1)) {
                  if (!clear) validWitness = false;
                }
              }
            }
            if (validWitness) continue;
            final outsidePlanner = RrtConnect(closedSpace, 17);
            if (selected != null) outsidePlanner.maxIterations = TendingReach.APPROACH_SEARCH_ITERATIONS;
            outsidePlanner.shortcutRounds = 0;
            if (!outsidePlanner.plan(anchor, holding.position).found()) {
              connected = false;
              break;
            }
          }
          if (!connected) return false;
          final world =
            TendingReachGeometry.transform(state.armPlacement).compose(arm.forwardKinematics(holding.position)
            .compose(request.toolOffset));
          final holdingEntry = timing.refine(space, holding.entry);
          if (holdingEntry == null) return false;
          candidateStaging = {
            pose: requests[stagingIndex].pose,
            name: TendingPoses.name(requests[stagingIndex].pose),
            tool: request.tool,
            position: holding.position,
            target: AssemblyFrame(world.translation().x * 1000, world.translation().y * 1000, world.translation().z
              * 1000, world.rotation().x, world.rotation().y, world.rotation().z, world.rotation().w),
            toolYaw: yaw
          };
          candidateEntry = holdingEntry;
          entryPath = holdingEntry;
          return true;
        });
    }
    // Static collision rules and rest-to-rest limits are reversible.
    var candidateSeconds = 2 * timing.duration(entryPath);
    if (candidateDescent != null) candidateSeconds += 2 * timing.duration(candidateDescent);
    var exchangesValid = true;
    for (needed in exchangeRequests) {
      var other = -1;
      final destination = needed.tool == request.tool;
      for (index in 0...requests.length) {
        if (requests[index].tool == (destination ? needed.fromTool : needed.tool)
          && TendingPoses.same(requests[index].pose, destination ? needed.from : needed.to)) {
          other = index;
        }
      }
      if (other < 0) throw "Exchange ranking lost its other endpoint";
      final exchangeSpace = state.exchangeSpaces.get(needed.tool);
      if (exchangeSpace == null) throw "Exchange ranking lost its two-payload collision space";
      final exchangePlanner = RrtConnect(exchangeSpace, 17);
      if (selected != null) exchangePlanner.maxIterations = TendingReach.APPROACH_SEARCH_ITERATIONS;
      final exchange = exchangePlanner.plan(destination ? solved[other] : q, destination ? q : solved[other]);
      if (exchange.waypoints == null) {
        exchangesValid = false;
        break;
      }
      final exchangePath = timing.refine(exchangeSpace, exchange.waypoints);
      if (exchangePath == null) {
        exchangesValid = false;
        break;
      }
      candidateExchanges.push({request: needed, positions: exchangePath});
      candidateSeconds += ctx.production.exchangeCount(needed.fromTool, needed.tool) * timing.duration(exchangePath);
    }
    if (!exchangesValid || (selected != null && candidateSeconds >= selected.seconds)) return fail();
    return {
      ok: true,
      reportedPairFailure: reportedPairFailure,
      seconds: candidateSeconds,
      staging: candidateStaging,
      clearance: candidateClearance,
      descent: candidateDescent,
      entry: candidateEntry,
      exchanges: candidateExchanges
    };
  }
}
