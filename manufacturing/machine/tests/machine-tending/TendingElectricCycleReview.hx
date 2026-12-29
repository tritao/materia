import TendingCyclePlan.TendingOperation;
import TendingElectricCycleSimulation.TendingCycleSimulationResult;
import TendingElectricRecords;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.robotics.DualArmGripperTool;

/** Ordered production review. It never emits an executable robot program. */
class TendingElectricCycleReview {
  static function side(tool:String):String {
    if (tool == DualArmGripperTool.TOOL_CHANNEL_A) return "a";
    if (tool == DualArmGripperTool.TOOL_CHANNEL_B) return "b";
    throw "Unknown production tool";
  }
  static function distance(a:AssemblyFrame, b:AssemblyFrame):Float {
    final x = a.x - b.x;
    final y = a.y - b.y;
    final z = a.z - b.z;
    return Math.sqrt(x * x + y * y + z * z);
  }
  static function guardLimits(plan:TendingPlannedRoute,
      raw:TendingAccessRow,
      clearanceFirst:Bool = false):TendingGuardLimits {
    final path = raw.path;
    var approach = 0.0;
    var withdrawal = 0.0;
    final exit = plan.withdrawal;
    if (exit == null) throw "Cycle review requires checked withdrawals";
    if (plan.requiresGuardedContact) {
      for (i in plan.failedApproachEdge + 1...path.length) {
        approach +=
          distance(path[i - 1],
          path[i]);
      }
    }
    for (i in exit.guardedEdges) withdrawal += distance(path[i - 1], path[i]);
    final expected:Array<String> = [];
    if (plan.station.startsWith("vise-")) {
      for (member in [
        "fixedJaw",
        "movingJaw",
        "parallel0",
        "parallel1",
        "endStop"
      ]) {
        expected.push("mill/mill/vise/" + member);
      }
    }
    else {
      final pieces = plan.station.split("-");
      for (x in [-1, 1]) {
        for (y in [-1,
          1]) {
          expected.push(pieces[0] + "/seat-r" + pieces[1] + "-c" + pieces[2] + "-x" + x + "-y" + y);
        }
      }
    }
    final supports = plan.station.startsWith("vise-") ? [
      "mill/mill/vise/parallel0",
      "mill/mill/vise/parallel1"
    ] : expected.copy();
    var supportSearch:Null<TendingContactSearchPolicy> = null;
    if (clearanceFirst && plan.station.startsWith("outfeedTray-") && plan.activeStockOwner == "tool") {
      if (path.length < 2) throw "Support placement requires a final approach segment";
      final finalTravel = distance(path[path.length - 2], path[path.length - 1]);
      if (!Math.isFinite(finalTravel) || finalTravel <= 0) throw "Invalid final support approach distance";
      final searchTravel = Math.min(3.0, finalTravel);
      supportSearch = {
        expectedContacts: supports.copy(),
        entryFraction: 1 - searchTravel / finalTravel,
        minimumPresearchClearanceMm: 1.0,
        sampleTravelMm: searchTravel,
        commandTravelMm: searchTravel + 0.12,
        forceLimitN: 5.0,
        contactThresholdN: 0.05,
        commandSpeedMmPerSecond: 0.05,
        speedLimitMmPerSecond: 0.5,
        totalPointSpeedLimitMmPerSecond: 1.0,
        timeoutSeconds: 150.0,
        numericalPenetrationLimitMm: 0.001,
        stableSamples: 10,
        returnCorridorClear: exit.freeEdgesClear,
        returnPolicy: "reverse executed search samples",
        simulationOnly: true,
        hardwareQualified: false
      };
    }
    return {
      expectedContacts: expected,
      beforePickup: clearanceFirst && plan.station == "vise-seat" ? {
        maximumPointMotionMm: 0.12, positionToleranceMm: 1.0, orientationToleranceRad: 0.001, extraction: {
          clearanceXmm: 0.5,
          maximumStepMm: 0.05,
          slowSeparationDistanceMm: 0.75,
          commandSpeedMmPerSecond: 0.05,
          forceLimitN: 70.0,
          speedLimitMmPerSecond: 0.5,
          totalPointSpeedLimitMmPerSecond: 1.0,
          timeoutSeconds: 90.0,
          airRejoinClearanceMm: 5.0,
          numericalPenetrationLimitMm: 0.001,
          simulationOnly: true,
          hardwareQualified: false
        }, simulationOnly: true, hardwareQualified: false
      }
        : null,
      beforeRelease: supportSearch,
      afterRelease: {
        supportContacts: supports,
        positionToleranceMm: 1.0,
        datum: plan.station == "vise-load" ? "supported-load" : "seat",
        requireSupportLoad: true,
        orientationConstraint: plan.station == "vise-load" ? "support-normal" : "full-pose",
        orientationToleranceRad: 0.001,
        stableSamples: 10,
        timeoutSeconds: 2.0,
        minimumSupportForceN: 0.01,
        simulationOnly: true
      },
      afterClamp: {
        supportContacts: supports,
        positionToleranceMm: 1.0,
        datum: "seat",
        requireSupportLoad: false,
        orientationConstraint: "full-pose",
        orientationToleranceRad: 0.001,
        stableSamples: 10,
        timeoutSeconds: 2.0,
        minimumSupportForceN: 0.01,
        simulationOnly: true
      },
      approach: {
        maxTravelMm: approach + 0.12,
        requireContactAtArrival: plan.activeStockOwner != "tool",
        supportConfirmationAfterRelease: plan.activeStockOwner == "tool"
      },
      withdrawal: {maxTravelMm: withdrawal + 0.12},
      pathToleranceReserveMm: 0.12,
      numericalPenetrationLimitMm: 0.001,
      timeoutSeconds: 90,
      forceLimitN: null,
      speedLimitMmPerSecond: null,
      hardwareQualified: false,
      failureResponse: "latched robot stop; hold payload and gripper state; inhibit next operation; no automatic retry or retreat"
    };
  }
  public static function main():Void {
    TendingCyclePlan.TendingCyclePlanChecks.run();
    final root = DhGripperPreview.directory() + "/../machine-tending/build/";
    final clearanceFirst = std.process.Environment.arguments().contains("--clearance-first");
    final files = [
      root + "electric-expert-vise-setback-50" + (clearanceFirst ? "-clearance-first" : "") + "/planner-report.json",
      root + "electric-expert-access-setback-50-trays/planner-report.json"
    ];
    final cases:Map<String, TendingReviewedCase> = [];
    final sources:Array<TendingReportSource> = [];
    var geometry:Null<String> = null;
    var park:Array<Float> = [];
    for (file in files) {
      final text = std.fs.Files.readText(file).unwrap();
      final report = TendingRecordReader.parse(text, "Planner report");
      final key = materia.project.CanonicalJson.write(TendingElectricReports.provenance(report));
      if (geometry != null && geometry != key) throw "Cycle review requires one current collision geometry";
      geometry = key;
      if (report.number("traySetbackMm") != 50) throw "Cycle review requires the common 50 mm layout";
      final proposal = std.fs.Files.readText(report.text("sourceReport")).unwrap();
      final proposalSha256 = report.text("sourceReportSha256");
      if (std.crypto.Sha256.digest(std.bytes.Bytes.ofString(proposal)).toHex()
        != proposalSha256) {
        throw "Proposal report changed after validation";
      }
      sources.push({path: file, sha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text)).toHex()});
      final rawRows = TendingElectricReports.accessRows(TendingRecordReader.parse(proposal, "Access proposals"));
      final processFile = ({final _p = std.fs.Path.of(file).parent();
      _p?.toString() ?? "";
      }) + "/process-report.json";
      final processText = std.fs.Files.readText(processFile).unwrap();
      final process = TendingRecordReader.parse(processText, "Process report");
      if (materia.project.CanonicalJson.write(TendingElectricReports.provenance(process)) != geometry
        || process.text("sourceReportSha256") != proposalSha256) {
        throw "Process checks and route checks do not share geometry/proposals";
      }
      sources.push({path: processFile,
        sha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(processText)).toHex()});
      final jawStrokes:Map<String, Bool> = [];
      for (value in process.records("results")) {
        jawStrokes.set(value.text("station") + "/" + value.text("side"),
          value.record("jawStroke").flag("clear"));
      }
      final doorSweep = process.record("doorSweep");
      if (!doorSweep.flag("clear")) throw "Door stroke collides with parked robot/tool";
      for (plan in TendingElectricReports.plannedRoutes(report)) {
        final reference = plan.station + "/" + plan.side;
        if (jawStrokes.get(reference) != true) throw "Full jaw stroke is blocked: " + reference;
        var input:Null<TendingAccessRow> = null;
        for (value in rawRows) {
          if (input == null && value.station == plan.station
            && value.side == plan.side && value.ikStatus == "sampled route solved and clear") {
            input = value;
          }
        }
        if (input == null) throw "Missing guarded path source";
        // Pickup starts with real stock resting on its named support faces. A clear
        // geometric edge still needs bounded contact separation at its first step.
        final withdrawal = plan.withdrawal;
        if (withdrawal != null && withdrawal.stockOwner == "tool") {
          final guards = withdrawal.guardedEdges;
          final terminal = input.path.length - 1;
          if (terminal < 1) throw "Pickup needs a departure edge";
          if (!guards.contains(terminal)) guards.unshift(terminal);
        }
        final locating = plan.locating;
        if (clearanceFirst && plan.station == "vise-load" && locating != null) locating.restGapLimitMm = 0.01;
        final limits = guardLimits(plan, input, clearanceFirst);
        final runtimeProfile = TendingElectricRuntimeProfile.bind(plan, true, limits, input);
        if (clearanceFirst && plan.station == "vise-load"
          && runtimeProfile.locating == null) {
          throw "Clearance-first review requires both locating corridors";
        }
        cases.set(reference, {
          plan: plan,
          jawStrokeClear: true,
          guardLimits: limits,
          runtimeProfile: runtimeProfile
        });
        final path = plan.transfer.waypoints;
        if (plan.transfer.found) {
          if (path == null || path.length < 2) throw "Transfer needs entry and park";
          if (park.length == 0) park = path[0].copy();
          final doorPark = doorSweep.numbers("park");
          if (path[0].length != 6 || doorPark.length != 6) throw "Park needs six finite coordinates";
          for (j in 0...6) {
            if (!Math.isFinite(path[0][j])
              || Math.abs(path[0][j] - park[j]) > 1e-9) {
              throw "Production transfers do not share the same park";
            }
            if (!Math.isFinite(doorPark[j])
              || Math.abs(doorPark[j] - park[j]) > 1e-9) {
              throw "Door stroke was checked at a different park";
            }
          }
        }
      }
    }
    final stations = ["vise-seat", "vise-load"];
    for (tray in ["infeedTray",
      "outfeedTray"]) {
      for (r in 0...2) {
        for (c in 0...3) stations.push(tray + "-" + r + "-" + c);
      }
    }
    for (station in stations) {
      for (side in ["a",
        "b"]) {
        if (!cases.exists(station + "/" + side)) throw "Full 28-case coverage is required";
      }
    }
    final production = TendingCyclePlan.electricBearingBlocks();
    final steps:Array<{
      index:Int,
      operation:String,
      caseReference:Null<String>,
      phase:String,
      guardedContact:Bool,
      guardedWithdrawal:Null<Array<Int>>
    }> = [];
    final blocked:Array<String> = [];
    var cuts = 0;
    for (operation in production.operations()) {
      var station:Null<String> = null;
      var tool:Null<String> = null;
      var withdrawal = false;
      switch (operation) {
        case Collect(slot, selected, _, _):
          station = "infeedTray-" + (slot / production.columns).toInt() + "-" + (slot % production.columns);
          tool = selected;
        case Deliver(slot, selected, _, _):
          station = "outfeedTray-" + (slot / production.columns).toInt() + "-" + (slot % production.columns);
          tool = selected;
        case Load(selected, _):
          station = "vise-load";
          tool = selected;
        case Unload(_, selected):
          station = "vise-seat";
          tool = selected;
        case LeaveVise(selected):
          station = "vise-load";
          tool = selected;
          withdrawal = true;
        case Retreat(selected):
          station = "vise-seat";
          tool = selected;
          withdrawal = true;
        case StartCycle:
          cuts++;
        case _:
          {}
      }
      var reference:Null<String> = null;
      var plan:Null<TendingPlannedRoute> = null;
      if (station != null) {
        if (tool == null) throw "Missing gripper side for " + station;
        reference = station + "/" + side(tool);
        final row = cases.get(reference);
        if (row == null) {
          blocked.push("Missing case " + reference);
        }
        else {
          plan = row.plan;
          final exit = plan.withdrawal;
          if (withdrawal) {
            if (exit == null || !exit.freeEdgesClear) blocked.push("Withdrawal blocked: " + reference);
          } else {
            if (!plan.transfer.found || !plan.approachStateTransferClear || (!plan.constrainedApproachClear
              && !plan.requiresGuardedContact)) {
              blocked.push("Access blocked: " + reference);
            }
            switch (operation) {
              case Collect(_, _, _, _) | Deliver(_, _, _, _):
                if (exit == null || !exit.freeEdgesClear) blocked.push("Tray withdrawal blocked: " + reference);
              case _:
                {}
            }
          }
        }
      }
      final checkedExit = plan?.withdrawal;
      steps.push({
        index: steps.length,
        operation: '$operation',
        caseReference: reference,
        phase: if (withdrawal) "withdrawal" else if (station == null) "machine handshake" else "access",
        guardedContact: plan != null && plan.requiresGuardedContact,
        guardedWithdrawal: checkedExit?.guardedEdges
      });
    }
    if (cuts != 4) throw "Production review lost a machining cycle";
    final fingerEnvelopeChecks = TendingJawStrokeAudit.checkConstruction();
    final simulation:TendingCycleSimulationResult = blocked.length == 0 ? TendingElectricCycleSimulation(cases,
      true).run() : {passed: false};
    final guardedFaultChecks = TendingGuardedAction.checks();
    final faultSimulation:TendingCycleSimulationResult = blocked.length == 0 ? TendingElectricCycleSimulation(cases,
      true).run(true) : {passed: false};
    final graspFaultSimulation:TendingCycleSimulationResult = blocked.length == 0
      ? TendingElectricCycleSimulation(cases, true).run(false,
      true) : {passed: false};
    final policies:Array<{caseReference:String, limits:TendingGuardLimits}> = [for (key => row in cases) {
      caseReference: key, limits: row.guardLimits
    }];
    final runtimeProfiles = [for (row in cases) row.runtimeProfile];
    final runtimeChecks = TendingElectricRuntimeChecks.run(runtimeProfiles);
    var guardedRejections = 0;
    for (profile in runtimeProfiles) {
      var guarded = false;
      for (edge in profile.incoming) {
        if (edge.kind == "guardedJointEdge") guarded = true;
      }
      if (guarded || profile.seating != null) {
        var rejected = false;
        try TendingElectricRuntimeProfile.ordinaryWaypoints(profile) catch (_:Exception) rejected = true;
        if (!rejected) throw "Guarded path escaped into ordinary playback";
        guardedRejections++;
      }
    }
    final report = {
      programReady: false,
      placementStrategy: clearanceFirst ? "clearance-first and guarded locating" : "legacy zero-clearance loading",
      runtimeProfiles: runtimeProfiles,
      runtimeChecks: runtimeChecks,
      guardedPlaybackRejections: guardedRejections,
      modelSimulationReady: blocked.length == 0 && simulation.passed,
      simulation: simulation,
      fingerEnvelopeChecks: fingerEnvelopeChecks,
      guardedFaultChecks: guardedFaultChecks,
      payloadHoldFaultSimulation: faultSimulation,
      graspConfirmationFaultSimulation: graspFaultSimulation,
      guardedPolicies: policies,
      accessAndFreeWithdrawalReady: blocked.length == 0,
      machiningCycles: cuts,
      sources: sources,
      provenance: geometry == null ? null : materia.cad.parametric.DocumentCodec.parseJsonValue(geometry),
      park: park,
      connectionPolicy: "Reverse the validated transfer after withdrawal to its entry; connect subsequent transfers through the common park, retaining each door-state policy",
      accessBlockers: blocked,
      steps: steps,
      requiredProcessChecks: [
        "Hardware-qualified force and speed limits plus contact/gripper feedback bindings are required",
        "Released stock must settle on every named support before withdrawal or clamp",
        "The guarded supervisor is tested in the model; physical contact sensing/compliance must be commissioned",
        "Flexible cable motion, grasp retention, dynamics and supplier robot/connector dimensions remain unqualified"
      ],
      scope: "Discrete four-part electric sequence, full jaw/door sweeps, stock ownership and real CNC PLC interlocks; no physics playback or hardware I/O"
    };
    std.fs.Files.writeText(root
      + (clearanceFirst ? "electric-cycle-review-clearance-first.json" : "electric-cycle-review.json"),
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println('Reviewed ${steps.length} production operations, $cuts cuts, ${blocked.length} access/withdrawal blockers; model simulation passed=${simulation.passed}; programReady=false');
  }
}
