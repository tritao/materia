import TendingElectricEdgeExecutor.TendingElectricEdge;
import TendingElectricRecords;

/** Electric route binding. Guarded edges remain explicit and cannot enter ordinary moveVia playback. */
class TendingElectricRuntimeProfile {
  public static function same(a:Array<Float>, b:Array<Float>, tolerance:Float = 1e-8):Bool {
    if (a.length != 6 || b.length != 6) return false;
    for (j in 0...6) {
      if (!Math.isFinite(a[j])
        || !Math.isFinite(b[j]) || Math.abs(a[j] - b[j]) > tolerance) {
        return false;
      }
    }
    return true;
  }
  /** `raw` is the access row whose approach `plan` validated. */
  public static function bind(plan:TendingPlannedRoute,
      jawStrokeClear:Bool,
      limits:TendingGuardLimits,
      raw:TendingAccessRow):TendingRuntimeProfile {
    final withdrawal = plan.withdrawal;
    if (!plan.transfer.found || !plan.approachStateTransferClear || withdrawal == null || !withdrawal.freeEdgesClear
      || !jawStrokeClear) {
      throw "Electric runtime requires validated access, withdrawal and jaw stroke";
    }
    if (!plan.constrainedApproachClear && !plan.requiresGuardedContact) throw "Approach is blocked";
    final source = raw.routeQ;
    final offsets = plan.jointTurnOffsetsRad;
    if (source == null || source.length < 2 || offsets.length != 6) throw "Missing electric joint path";
    final approach:Array<Array<Float>> = [];
    for (q in source) {
      if (q.length != 6) throw "Electric waypoint needs six joints";
      final adjusted = [for (j in 0...6) q[j] + offsets[j]];
      if (!same(adjusted, adjusted)) throw "Nonfinite electric joint target";
      approach.push(adjusted);
    }
    final transfer = plan.transfer.waypoints;
    if (transfer == null) throw "Missing transfer waypoints";
    for (q in transfer) {
      if (!same(q, q)) throw "Invalid transfer waypoint";
    }
    if (transfer.length < 2 || !same(transfer[transfer.length - 1],
      approach[0])) {
      throw "Transfer/approach discontinuity";
    }
    final incoming:Array<TendingRouteEdge> = [];
    final outgoing:Array<TendingRouteEdge> = [];
    final exitOwner = withdrawal.stockOwner;
    final exitOpeningMm = withdrawal.jawOpeningMm;
    function edge(a:Array<Float>, b:Array<Float>, guarded:Bool, separating:Bool):TendingRouteEdge return {
      kind: guarded ? "guardedJointEdge" : "jointEdge",
      from: a.copy(),
      to: b.copy(),
      contactPolicy: guarded ? limits : null,
      separating: separating,
      stockOwner: separating ? exitOwner : plan.activeStockOwner,
      jawOpeningMm: separating ? exitOpeningMm : plan.jawOpeningMm
    };
    for (i in 1...transfer.length) incoming.push(edge(transfer[i - 1], transfer[i], false, false));
    for (i in 1...approach.length) {
      incoming.push(edge(approach[i - 1],
        approach[i],
        plan.requiresGuardedContact && i - 1 >= plan.failedApproachEdge,
        false));
    }
    final guarded = withdrawal.guardedEdges;
    for (i in 1...approach.length) {
      final end = approach.length - i;
      outgoing.push(edge(approach[end], approach[end - 1], guarded.contains(end), true));
    }
    for (i in 1...transfer.length) {
      final end = transfer.length - i;
      outgoing.push(edge(transfer[end], transfer[end - 1], false, true));
    }
    for (edges in [incoming, outgoing]) {
      for (i in 1...edges.length) {
        if (!same(edges[i - 1].to,
          edges[i].from)) {
          throw "Electric edge discontinuity";
        }
      }
    }
    final last = incoming[incoming.length - 1];
    final first = outgoing[0];
    if (!same(last.to, first.from) || !same(outgoing[outgoing.length - 1].to,
      transfer[0])) {
      throw "Electric round trip does not close";
    }
    var locating:Null<TendingLocatingCorridor> = null;
    final search = plan.locating;
    if (search != null) {
      if (plan.station != "vise-load" || search.commandCorridorClear != true || !search.returnCorridorClear
        || search.returnPolicy
        != "reverse executed search samples") {
        throw "Locating needs certified command and open-jaw return corridors";
      }
      final samples = raw.locatingQ;
      if (samples == null || samples.length < 2) throw "Missing locating command samples";
      for (q in samples) {
        if (!same(q, q)) throw "Locating sample needs six finite arm coordinates";
      }
      final bound = [for (q in samples) [for (j in 0...6) q[j] + offsets[j]]];
      if (!same(bound[0], last.to)) throw "Locating/insertion discontinuity";
      locating = {samples: bound, limits: search};
    }
    var placing:Null<TendingPlacingCorridor> = null;
    final support = limits.beforeRelease;
    if (support != null) {
      final t = support.entryFraction;
      if (!plan.station.startsWith("outfeedTray-") || t == null || !Math.isFinite(t) || t < 0 || t >= 1
        || !support.returnCorridorClear) {
        throw "Support placement requires a reviewed final-segment subset and return";
      }
      final a = last.from;
      final b = last.to;
      final entry = [for (j in 0...6) a[j] + t * (b[j] - a[j])];
      final prefix = incoming.slice(0, incoming.length - 1);
      if (t > 0) prefix.push(edge(a, entry, false, false));
      final returning = outgoing.copy();
      if (!same(first.from, b) || !same(first.to, a)) throw "Support approach/return segment differs";
      returning[0] = edge(entry, a, first.kind == "guardedJointEdge", true);
      placing = {limits: support, samples: [entry, b], incoming: prefix, outgoing: returning};
    }
    return {
      caseReference: plan.station + "/" + plan.side,
      incoming: incoming,
      outgoing: outgoing,
      jaw: {
        openPerJawMm: 25,
        graspPerJawMm: 17,
        requiresGraspConfirmationBeforeUnclamp: true,
        requiresSupportConfirmationAfterRelease: plan.activeStockOwner == "tool"
      },
      seating: plan.activeStockOwner == "tool" ? limits.afterRelease : null,
      locating: locating,
      placing: placing,
      registration: limits.beforePickup,
      clamping: plan.station == "vise-load" ? limits.afterClamp : null,
      doorPolicy: plan.station.startsWith("vise-") ? "confirmed open" : "confirmed closed",
      park: transfer[0].copy(),
      simulationOnly: true,
      ordinaryMissionCompatible: false,
      stopPolicy: "latched stop; retain payload and jaw state; inhibit subsequent operations; no automatic retry"
    };
  }
  /** `edges` as the executor takes them, without the review's bookkeeping. */
  public static function executable(edges:Array<TendingRouteEdge>):Array<TendingElectricEdge> return [for (edge in edges)
    {
      final limits = edge.contactPolicy;
      {
        kind: edge.kind,
        from: edge.from,
        to: edge.to,
        contactPolicy: limits == null ? null : {
          expectedContacts: limits.expectedContacts,
          approach: {
            maxTravelMm: limits.approach.maxTravelMm,
            requireContactAtArrival: limits.approach.requireContactAtArrival
          },
          withdrawal: {maxTravelMm: limits.withdrawal.maxTravelMm},
          timeoutSeconds: limits.timeoutSeconds,
          forceLimitN: limits.forceLimitN,
          speedLimitMmPerSecond: limits.speedLimitMmPerSecond
        },
        separating: edge.separating
      };
    }];
  public static function ordinaryWaypoints(profile:TendingRuntimeProfile):Array<Array<Float>> {
    if (profile.registration != null) throw "Observed grasp registration cannot enter ordinary waypoint playback";
    if (profile.seating != null) throw "Electric placement needs post-release support feedback";
    for (edge in profile.incoming) {
      if (edge.kind
        == "guardedJointEdge") {
        throw "Guarded electric route needs a contact-feedback executor";
      }
    }
    return [for (edge in profile.incoming) edge.to];
  }
}
