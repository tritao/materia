import TendingElectricAccessSupport.AccessStation;
import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.collision.native.NativeCollisionWorld;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.Manipulator;
import std.bytes.Bytes;
import std.json.JsonField;
import std.json.JsonValue;

/** Inputs for saved-proposal planning, transfer search and process audits. */
typedef TendingElectricAccessPlanRequest = {
  var profile:String;
  var directory:String;
  var proposalFile:String;
  var clearanceFirst:Bool;
  var setback:Float;
  var geometrySeconds:Float;
  var sides:Array<String>;
  var stations:Array<AccessStation>;
  var cell:EnclosedBenchMill;
  var vise:materia.machine.milling.PneumaticVise;
  var layout:TendingReach.TendingReachResult;
  var reference:{offset:Array<Float>, flange:Array<Float>, grasp:Array<Float>};
  var toolBytes:Bytes;
  var fixtureScene:SceneArtifactData;
  var fs:AssemblyState;
  var armScene:SceneArtifactData;
  var armState:AssemblyState;
  var converted:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel;
  var carrier:materia.cadbridge.AssemblySimulationBridge.AssemblyPartLink;
  var manipulator:Manipulator;
  var tool:SceneArtifactData;
  var ts:AssemblyState;
  var hullCache:Map<String, Array<Array<Float>>>;
  var exact:Null<TendingExactCad>;
  var world:NativeCollisionWorld;
  var fixturePoses:(AccessStation) -> Void;
}

/** Saved-proposal continuous approach, transfer, withdrawal and process-audit planner for `TendingElectricAccess`. */
class TendingElectricAccessPlanner {
  public static function run(req:TendingElectricAccessPlanRequest):Void {
    final profile = req.profile;
    final directory = req.directory;
    var proposalFile = req.proposalFile;
    final clearanceFirst = req.clearanceFirst;
    final setback = req.setback;
    final geometrySeconds = req.geometrySeconds;
    final sides = req.sides;
    final stations = req.stations;
    final cell = req.cell;
    final vise = req.vise;
    final layout = req.layout;
    final reference = req.reference;
    final toolBytes = req.toolBytes;
    final fixtureScene = req.fixtureScene;
    final fs = req.fs;
    final armScene = req.armScene;
    final armState = req.armState;
    final converted = req.converted;
    final carrier = req.carrier;
    final manipulator = req.manipulator;
    final tool = req.tool;
    final ts = req.ts;
    final hullCache = req.hullCache;
    final exact = req.exact;
    final world = req.world;
    final fixturePoses = req.fixturePoses;
    var sourceBytes = std.fs.Files.read(proposalFile).unwrap();
    final savedJson = materia.cad.parametric.DocumentCodec.parseJsonObject(sourceBytes.toString());
    final saved = TendingRecordReader(savedJson, "Saved access report");
    final savedProvenance = TendingElectricReports.provenance(saved);
    final currentProvenance = {
      toolSha256: TendingElectricAccessSupport.digest(toolBytes),
      fixtureSha256: TendingElectricAccessSupport.digest(SceneArtifact.encode(fixtureScene)),
      armSha256: TendingElectricAccessSupport.digest(SceneArtifact.encode(armScene)),
      placementSeedSha256: std.crypto.Sha256.digest(Bytes.ofString(TendingReachCertificate.JSON)).toHex()
    };
    if (savedProvenance.toolSha256 != currentProvenance.toolSha256)
      throw 'Saved access geometry is stale (toolSha256): regenerate before planning';
    if (savedProvenance.placementSeedSha256 != currentProvenance.placementSeedSha256)
      throw 'Saved access geometry is stale (placementSeedSha256): regenerate before planning';
    final planned:Array<TendingPlannedCase> = [];
    final jawStrokes:Array<{station:String, side:String, jawStroke:TendingJawStroke}> = [];
    final rows = TendingElectricReports.accessRows(saved);
    // The report's rows as written, where a clearance-first plan replaces the samples it moved.
    final savedRows = savedJson.array("results");
    final proposals = savedRows?.copy() ?? [];
    final transportWorlds:Map<String, TendingElectricPlanner> = [];
    final transportRoutes:Map<String, Array<Array<Array<Float>>>> = [];
    for (rowIndex in 0...rows.length) {
      final raw = rows[rowIndex];
      if (raw.profile != profile
        || raw.ikStatus != "sampled route solved and clear" || !sides.contains(raw.side)) {
        continue;
      }
      final rawQ = raw.routeQ;
      if (rawQ == null) throw "Saved approach has no joint samples";
      var row = {
        station: raw.station,
        side: raw.side,
        routeQ: [for (q in rawQ) q.copy()],
        path: raw.path.copy(),
        wrist: raw.wrist
      };
      if (row.routeQ.length < 2
        || row.routeQ.length != row.path.length) {
        throw "Saved approach has inconsistent samples";
      }
      for (q in row.routeQ) {
        if (q.length != 6) throw "Saved approach needs six arm coordinates";
      }
      final matching = [for (value in stations) if (value.id == row.station) value];
      if (matching.length == 0) continue;
      var station = matching[0];
      final locatingQ:Array<Array<Float>> = [];
      var clearanceOffset:Null<AssemblyFrame> = null;
      final stopWrist = row.wrist;
      if (clearanceFirst && row.station == "vise-load") {
        final axis = AssemblyFrames.transformVector(fs.worldConnector("mill/mill/vise/body", "seat"), 1, 0, 0);
        clearanceOffset = AssemblyFrame(axis.x, axis.y, axis.z, 0, 0, 0, 1);
        station = {
          id: station.id,
          pose: TendingElectricAccessSupport.shift(station.pose, axis.x * 0.5, axis.y * 0.5, axis.z * 0.5),
          blank: station.blank,
          vise: station.vise
        };
        for (i in 0...row.path.length) {
          row.path[i] = TendingElectricAccessSupport.shift(row.path[i], axis.x * 0.5, axis.y * 0.5, axis.z * 0.5);
          final answer = manipulator.solve(TendingElectricAccessSupport.metric(layout.armPlacement)
            .inverse()
            .compose(TendingElectricAccessSupport.metric(row.path[i])),
            row.routeQ[i],
            IkOptions(0.000000001, 0.00000001, 200).reaching());
          if (!answer.converged) throw "Clearance insertion IK failed";
          row.routeQ[i] = answer.q;
        }
        row = {
          station: row.station,
          side: row.side,
          routeQ: row.routeQ,
          path: row.path,
          wrist: TendingElectricAccessSupport.shift(row.wrist, axis.x * 0.5, axis.y * 0.5, axis.z * 0.5)
        };
        var seed = row.routeQ[row.routeQ.length - 1];
        locatingQ.push(seed.copy());
        for (i in 1...14) {
          final at = TendingElectricAccessSupport.shift(row.wrist,
            -axis.x * 0.05 * i,
            -axis.y * 0.05 * i,
            -axis.z * 0.05 * i);
          final answer = manipulator.solve(TendingElectricAccessSupport.metric(layout.armPlacement)
            .inverse()
            .compose(TendingElectricAccessSupport.metric(at)),
            seed,
            IkOptions(0.000000001, 0.00000001, 200).reaching());
          if (!answer.converged) throw "Locating envelope IK failed";
          seed = answer.q;
          locatingQ.push(seed.copy());
        }
        // Publish these as new proposals; the original zero-clearance review is retained.
        final written = proposals[rowIndex].asObject();
        if (written == null) throw "Saved access report has an invalid row";
        proposals[rowIndex] = Object(TendingElectricReports.withFields(written, [
          JsonField("routeQ", CanonicalJson.toJsonValue(row.routeQ)),
          JsonField("path", CanonicalJson.toJsonValue(row.path)),
          JsonField("wrist", CanonicalJson.toJsonValue(row.wrist)),
          JsonField("locatingQ", CanonicalJson.toJsonValue(locatingQ)),
          JsonField("q", CanonicalJson.toJsonValue(row.routeQ[row.routeQ.length - 1]))
        ]));
      }
      // A bounded revolute arm can represent the same posture with an
      // unnecessary extra turn. Shift the WHOLE route, not only its goal,
      // to the nearest equivalent parking branch while retaining all limits.
      final turnOffsets = [for (_ in 0...6) 0.0];
      for (j in [0, 5]) {
        final limits = manipulator.group.limitsOf(j);
        var best = 0.0;
        var cost = Math.abs(row.routeQ[0][j] - layout.parkPose[j]);
        for (offset in [-2 * Math.PI, 2 * Math.PI]) {
          var valid = true;
          for (q in row.routeQ) {
            if (q[j] + offset < limits.lower || q[j] + offset > limits.upper) valid = false;
          }
          final distance = Math.abs(row.routeQ[0][j] + offset - layout.parkPose[j]);
          if (valid && distance < cost - 0.000000001) {
            cost = distance;
            best = offset;
          }
        }
        turnOffsets[j] = best;
        for (q in row.routeQ) q[j] += best;
        for (q in locatingQ) q[j] += best;
      }
      // Saved joint samples are proposals. Validate limits, current CAD FK,
      // compiled-model FK and the live target before fresh collision checks.
      final localBlank = TendingStockDatum.local(reference, profile);
      final desiredWrist = AssemblyFrames.compose(AssemblyFrames.compose(station.pose,
        TendingElectricAccessSupport.yaw(raw.yawDegrees * Math.PI / 180)),
        AssemblyFrames.inverse(AssemblyFrames.compose(ts.worldPose(row.side + "-blank-60"), localBlank)));
      TendingElectricAccessSupport.requirePose(row.wrist, desiredWrist, row.station + " target changed");
      for (i in 0...row.routeQ.length) {
        final q = row.routeQ[i];
        for (j in 0...6) {
          final limits = manipulator.group.limitsOf(j);
          if (q[j] < limits.lower || q[j] > limits.upper) throw "Saved approach violates current joint limits";
          armState.setJoint("j" + (j + 1), q[j]);
        }
        final actual = AssemblyFrames.compose(layout.armPlacement, armState.worldPose("toolFlange"));
        TendingElectricAccessSupport.requirePose(actual, row.path[i], row.station + " sample " + i);
        final computed = TendingElectricAccessSupport.metric(layout.armPlacement)
          .compose(manipulator.forwardKinematics(q));
        TendingElectricAccessSupport.requirePose(actual,
          AssemblyFrame(computed.translation().x * 1000, computed.translation().y * 1000, computed.translation().z
          * 1000, computed.rotation().x, computed.rotation().y, computed.rotation().z, computed.rotation().w),
          "planner/assembly FK");
      }
      fixturePoses(station);
      final states:Array<TendingElectricPlanner> = [];
      final workingStates:Array<TendingElectricPlanner> = [];
      final prefix = station.vise ? "mill/mill/vise/" : station.id.split("-")[0] + "/";
      final contacts = station.vise ? [for (member in vise.stockContacts()) "mill/mill/vise/" + member]
        : [for (o in fs.definition.occurrences) if (o.id.startsWith(prefix + "seat-")) o.id];
      final work = TendingElectricApproach(station.id,
        row.side,
        row.wrist,
        converted.model.links[carrier.link].id);
      if (std.process.Environment.arguments().contains("--audit-process")) {
        for (j in 0...6) armState.setJoint("j" + (j + 1), row.routeQ[row.routeQ.length - 1][j]);
        final jaw = TendingJawStrokeAudit.run({
          tool: tool,
          ts: ts,
          wrist: row.wrist,
          arm: armState,
          placement: layout.armPlacement,
          fixtures: fs,
          hulls: hullCache,
          hidden: station.blank,
          side: row.side,
          prefix: prefix,
          offset: reference.offset
        });
        jawStrokes.push({station: row.station, side: row.side, jawStroke: jaw});
        TendingElectricAccessSupport.progress('Jaw stroke ${row.station}/${row.side}: ${jaw.clear}; ${jaw.failure}');
        continue;
      }
      if (work.stockFixed() && exact != null) {
        exact.toolPose(row.wrist);
        for (member in contacts) {
          final fit = exact.query("tool/" + row.side + "-blank-60", "cell/" + member, 0, station.id, row.side);
          if (fit.overlapMm3 > 0.1) throw 'Stock target overlaps fixture: $member (${fit.overlapMm3} mm3)';
        }
      }
      for (opening in [work.jawOpeningMm]) {
        ts.setJoint("a-jaw-opening", row.side == "a" ? opening : 17);
        ts.setJoint("b-jaw-opening", row.side == "b" ? opening : 17);
        states.push(TendingElectricPlanner({
          arm: manipulator,
          converted: converted,
          placement: layout.armPlacement,
          armState: armState,
          fixtures: fs,
          tool: tool,
          ts: ts,
          hulls: hullCache,
          hidden: station.blank,
          side: row.side,
          working: false,
          stockContacts: contacts,
          workingPrefix: prefix,
          work: work
        }));
        workingStates.push(TendingElectricPlanner({
          arm: manipulator,
          converted: converted,
          placement: layout.armPlacement,
          armState: armState,
          fixtures: fs,
          tool: tool,
          ts: ts,
          hulls: hullCache,
          hidden: station.blank,
          side: row.side,
          working: true,
          stockContacts: contacts,
          workingPrefix: prefix,
          work: work
        }));
      }
      TendingElectricAccessSupport.progress('Automatic transfer and continuous approach: ${row.station}/${row.side}');
      final insertionStart = row.path.length
        - Math.ceil((station.vise ? TendingElectricAccess.VISE_APPROACH : 100.0) / TendingElectricAccess.STEP) - 1;
      var failedEdge = -1;
      var failedOpening = work.jawOpeningMm;
      var reason:Null<String> = null;
      final started = std.time.Clock.unixTime();
      for (i in 1...row.routeQ.length) {
        // The authored final straight approach is a process phase. Do not
        // switch to an air policy halfway through a segment entering that phase.
        final local = i > insertionStart;
        for (state in (local ? workingStates : states)) {
          if (!state.edge(row.routeQ[i - 1], row.routeQ[i])) {
            failedEdge = i - 1;
            failedOpening = work.jawOpeningMm;
            reason = state.lastEdgeReason;
            if (reason == null) reason = state.invalid(row.routeQ[i]);
            if (reason == null) reason = "continuous edge could not be proven clear";
            break;
          }
        }
        if (failedEdge >= 0) break;
      }
      final approachSeconds = std.time.Clock.unixTime() - started;
      // A blocked mandatory approach makes free-space search unnecessary.
      final guarded = reason != null && reason.startsWith("intended stock/fixture contact");
      final key = station.vise ? "door-open" : "door-closed";
      var transport = transportWorlds.get(key);
      if (transport == null) {
        final envelopeState = AssemblyState(ts.definition, ts.record());
        envelopeState.setJoint("a-jaw-opening", 17);
        envelopeState.setJoint("b-jaw-opening", 17);
        transport = TendingElectricPlanner({
          arm: manipulator,
          converted: converted,
          placement: layout.armPlacement,
          armState: armState,
          fixtures: fs,
          tool: tool,
          ts: envelopeState,
          hulls: hullCache,
          hidden: null,
          side: "a",
          working: false,
          stockContacts: [],
          workingPrefix: "",
          work: TendingElectricApproach.transport(converted.model.links[carrier.link].id)
        });
        transportWorlds.set(key, transport);
        transportRoutes.set(key, []);
      }
      final transferProposals:Array<Array<Array<Float>>> = [];
      var savedRoutes = transportRoutes.get(key);
      if (savedRoutes == null) {
        savedRoutes = [];
        transportRoutes.set(key, savedRoutes);
      }
      for (route in savedRoutes) transferProposals.push(route.concat([row.routeQ[0].copy()]));
      for (pose in layout.poses) {
        if (pose.name == "outside staging" || pose.name.endsWith("-clearance")) {
          final q = pose.position.copy();
          for (j in [0, 5]) {
            for (offset in [-2 * Math.PI, 2 * Math.PI]) {
              final limits = manipulator.group.limitsOf(j);
              final value = q[j] + offset;
              if (value >= limits.lower && value <= limits.upper
                && Math.abs(value - layout.parkPose[j]) < Math.abs(q[j] - layout.parkPose[j])) {
                q[j] = value;
              }
            }
          }
          transferProposals.push([layout.parkPose.copy(), q, row.routeQ[0].copy()]);
        }
      }
      final transfer:TendingTransferPlan = ((failedEdge < 0
        || guarded)
        && !std.process.Environment.arguments().contains("--approaches-only")) ? transport.plan(layout.parkPose,
        row.routeQ[0],
        transport,
        transferProposals) : {
          found: false,
          failure: failedEdge < 0 || guarded ? "transfer search deferred by --approaches-only"
            : "transfer search skipped: mandatory approach is blocked",
          waypoints: null,
          iterations: 0,
          nodes: 0,
          edgeChecks: 0,
          checkSeconds: 0.0,
          totalSeconds: 0.0,
          buildSeconds: transport.buildSeconds
        };
      var otherStateClear = false;
      final waypoints = transfer.waypoints;
      if (transfer.found && waypoints != null) {
        savedRoutes.push(waypoints);
        otherStateClear = true;
        for (i in 1...waypoints.length) {
          if (!states[states.length - 1].edge(waypoints[i - 1],
            waypoints[i])) {
            otherStateClear = false;
          }
        }
      }
      var smoke:Null<TendingTransferPlan> = null;
      if (planned.length == 0 && std.process.Environment.arguments().contains("--planner-smoke")) {
        final nearby = layout.parkPose.copy();
        nearby[0] += 0.02;
        smoke = states[0].plan(layout.parkPose, nearby, states[states.length - 1]);
        if (!smoke.found) throw 'Parking-motion planner control failed: ${smoke.failure}';
        TendingElectricAccessSupport.progress("Parking-motion positive control passed in the declared approach state");
      }
      var withdrawal:Null<TendingWithdrawalPlan> = null;
      var locatingReview:Null<TendingContactSearchPolicy> = null;
      if (std.process.Environment.arguments().contains("--check-withdrawal")) {
        var releasedWrist = row.wrist;
        if (clearanceOffset != null) {
          final seat = fs.worldConnector("mill/mill/vise/body", "seat");
          final load = fs.worldConnector("mill/mill/vise/body", "load");
          final up = AssemblyFrames.transformVector(seat, 0, 0, 1);
          final lift = (load.x - seat.x) * up.x + (load.y - seat.y) * up.y + (load.z - seat.z) * up.z;
          releasedWrist = TendingElectricAccessSupport.shift(stopWrist, -up.x * lift, -up.y * lift, -up.z * lift);
        }
        final exitWork = TendingElectricApproach.withdrawal(station.id,
          row.side,
          releasedWrist,
          converted.model.links[carrier.link].id);
        final exitTool = AssemblyState(ts.definition, ts.record());
        final exitFixture = AssemblyState(fs.definition, fs.record());
        exitTool.setJoint(row.side + "-jaw-opening", exitWork.jawOpeningMm);
        // Pickup unclamps before leaving. Placement releases and withdraws
        // before clamping, so the vise cannot drag stock inside closed fingers.
        exitFixture.setJoint("mill/mill/vise/jaw", 0);
        final air = TendingElectricPlanner({
          arm: manipulator,
          converted: converted,
          placement: layout.armPlacement,
          armState: armState,
          fixtures: exitFixture,
          tool: tool,
          ts: exitTool,
          hulls: hullCache,
          hidden: station.blank,
          side: row.side,
          working: false,
          stockContacts: contacts,
          workingPrefix: prefix,
          work: exitWork
        });
        final local = TendingElectricPlanner({
          arm: manipulator,
          converted: converted,
          placement: layout.armPlacement,
          armState: armState,
          fixtures: exitFixture,
          tool: tool,
          ts: exitTool,
          hulls: hullCache,
          hidden: station.blank,
          side: row.side,
          working: true,
          stockContacts: contacts,
          workingPrefix: prefix,
          work: exitWork
        });
        if (locatingQ.length > 0) {
          final searchTool = AssemblyState(ts.definition, ts.record());
          searchTool.setJoint(row.side + "-jaw-opening", 17);
          final search = TendingElectricPlanner({
            arm: manipulator,
            converted: converted,
            placement: layout.armPlacement,
            armState: armState,
            fixtures: fs,
            tool: tool,
            ts: searchTool,
            hulls: hullCache,
            hidden: station.blank,
            side: row.side,
            working: true,
            stockContacts: contacts,
            workingPrefix: prefix,
            work: work,
            commandContactPair: "mill/mill/vise/endStop"
          });
          for (i in 1...locatingQ.length) {
            if (!search.edge(locatingQ[i - 1],
              locatingQ[i])) {
              throw "Locating command corridor has a non-stop collision: "
                + search.invalid(locatingQ[i]);
            }
          }
          for (i in 1...locatingQ.length) {
            if (!local.edge(locatingQ[i],
              locatingQ[i - 1])) {
              throw "Locating return corridor is blocked: " + local.invalid(locatingQ[i]);
            }
          }
          search.close();
          locatingReview = {
            commandCorridorClear: true,
            returnCorridorClear: true,
            returnPolicy: "reverse executed search samples",
            clearanceMm: 0.5,
            commandTravelMm: 0.65,
            contact: "mill/mill/vise/endStop",
            forceLimitN: 5.0,
            contactThresholdN: 0.05,
            restGapLimitMm: 0.01,
            commandSpeedMmPerSecond: 0.02,
            speedLimitMmPerSecond: 0.1,
            totalPointSpeedLimitMmPerSecond: 0.5,
            timeoutSeconds: 90.0,
            numericalPenetrationLimitMm: 0.001,
            stableSamples: 10,
            simulationOnly: true,
            hardwareQualified: false
          };
        }
        final guardedEdges:Array<Int> = [];
        var exitFailure:Null<String> = null;
        var exitFailed = -1;
        for (reverse in 0...row.routeQ.length - 1) {
          final i = row.routeQ.length - 1 - reverse;
          final space = i > insertionStart ? local : air;
          if (!space.edge(row.routeQ[i], row.routeQ[i - 1])) {
            var failure = space.lastEdgeReason;
            if (failure == null) failure = space.invalid(row.routeQ[i - 1]);
            if (failure != null && failure.startsWith("intended stock/fixture contact")) {
              guardedEdges.push(i);
            }
            else {
              exitFailure = failure ?? "continuous withdrawal edge could not be proven clear";
              exitFailed = i;
              break;
            }
          }
        }
        withdrawal = {
          stockOwner: exitWork.stockFixed() ? "fixture" : "tool",
          jawOpeningMm: exitWork.jawOpeningMm,
          viseJawMm: 0,
          ordering: work.stockFixed() ? "grasp, unclamp, withdraw" : "release, withdraw, then clamp",
          freeEdgesClear: exitFailed < 0,
          guardedEdges: guardedEdges,
          failedEdge: exitFailed,
          failure: exitFailure,
          complete: exitFailed < 0 && guardedEdges.length == 0,
          graspReleaseCertified: false
        };
        air.close();
        local.close();
      }
      planned.push({
        station: row.station,
        side: row.side,
        operation: work.stockFixed() ? "pickup" : "place",
        activeStockOwner: work.stockFixed() ? "fixture" : "tool",
        jawOpeningMm: work.jawOpeningMm,
        jointTurnOffsetsRad: turnOffsets,
        transfer: transfer,
        approachStateTransferClear: otherStateClear,
        constrainedApproachClear: failedEdge < 0,
        contactPhaseStartSample: insertionStart,
        failedApproachEdge: failedEdge,
        approachFailure: reason,
        failedJawOpeningMm: failedOpening,
        requiresGuardedContact: guarded,
        withdrawal: withdrawal,
        locating: locatingReview,
        rigidQualifications: states[0].rigidQualifications,
        transportRigidQualifications: transport.rigidQualifications,
        approachCheckSeconds: approachSeconds,
        plannerPositiveControl: smoke,
        routeQ: row.routeQ,
        complete: transfer.found && otherStateClear && failedEdge < 0
      });
      if (failedEdge >= 0) {
        ts.setJoint("a-jaw-opening", row.side == "a" ? failedOpening : 17);
        ts.setJoint("b-jaw-opening", row.side == "b" ? failedOpening : 17);
        final blocked = row.routeQ[failedEdge + 1];
        for (j in 0...6) armState.setJoint("j" + (j + 1), blocked[j]);
        final wrist = AssemblyFrames.compose(layout.armPlacement, armState.worldPose("toolFlange"));
        TendingElectricAccessSupport.snapshot({
          path: directory + "/planner-approach-" + row.station + "-" + row.side + ".mtrg",
          fixtures: fixtureScene,
          fs: fs,
          arm: armScene,
          armState: armState,
          placement: layout.armPlacement,
          tool: tool,
          ts: ts,
          wrist: wrist,
          hits: [],
          includeArm: true,
          hidden: station.blank,
          work: work
        });
      }
      for (state in states.concat(workingStates)) state.close();
      TendingElectricAccessSupport.progress('Transfer: ${transfer.failure}; constrained approach failed edge: $failedEdge; $reason');
    }
    if (clearanceFirst) {
      proposalFile = directory + "/clearance-proposal.json";
      sourceBytes = Bytes.ofString(std.json.Json.print(Object(TendingElectricReports.withFields(savedJson, [
        JsonField("results", List(proposals)),
        JsonField("placementStrategy", Text("clearance-first with bounded end-stop locating"))
      ])),
        "  "));
      std.fs.Files.write(proposalFile, sourceBytes).unwrap();
    }
    if (std.process.Environment.arguments().contains("--audit-process")) {
      final door = TendingDoorSweepAudit.run({
        fixtures: fs,
        arm: armState,
        placement: layout.armPlacement,
        tool: tool,
        ts: ts,
        hulls: hullCache,
        park: layout.parkPose,
        stroke: cell.doorStroke
      });
      std.fs.Files.writeText(directory + "/process-report.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          provenance: currentProvenance,
          sourceReport: proposalFile,
          sourceReportSha256: TendingElectricAccessSupport.digest(sourceBytes),
          traySetbackMm: setback,
          results: jawStrokes,
          doorSweep: door
        }),
        "  ")).unwrap();
      TendingElectricAccessSupport.progress('Door full sweep at park: ${door.clear}; ${door.failure}');
      exact?.close();
      world.dispose();
      return;
    }
    for (space in transportWorlds) space.close();
    if (planned.length == 0) throw "No current solved routes available for automatic planning";
    std.fs.Files.writeText(directory
      + (std.process.Environment.arguments().contains("--approaches-only")
      ? "/approach-report.json" : "/planner-report.json"),
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        planner: "RRT-Connect",
        seed: 17,
        vampDeferred: true,
        sourceReport: proposalFile,
        sourceReportSha256: TendingElectricAccessSupport.digest(sourceBytes),
        geometrySeconds: geometrySeconds,
        traySetbackMm: setback,
        inventoryPolicy: "all non-target pockets occupied; transport also includes both held stock and both jaw endpoints",
        marginMm: TendingElectricAccess.MARGIN,
        workingContactMarginMm: TendingElectricAccess.CONTACT_MARGIN,
        armProxyPolicy: "authored construction pieces, 0.03 mm mesh / 0.05 mm support offset",
        provenance: currentProvenance,
        proposalProvenance: savedProvenance,
        results: planned,
        limitations: [
          "Conservative continuous edges in the modeled geometry; supplier meshes remain surfaces",
          "Pickup: active stock fixed and jaws 25 mm; placement: active stock held and jaws 17 mm; companion stock held conservatively",
          "Grasp closure, release, contact separation and withdrawal are separate transitions, not certified by an approach",
          "Flexible cable motion, real connector dimensions, grip retention, dynamics and execution remain unqualified"
        ]
      }),
      "  ")).unwrap();
    if (exact != null) {
      std.fs.Files.writeText(directory + "/planner-stock-targets.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          purpose: "Exact static stock/fixture fit before pickup",
          nativeCadDirectory: "planner-native",
          sources: exact.sources,
          checks: exact.checks
        }),
        "  ")).unwrap();
      exact.close();
    }
    world.dispose();
  }
}
