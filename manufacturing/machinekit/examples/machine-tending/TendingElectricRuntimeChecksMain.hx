import std.json.Json;

/** Headless driver-contract check; reads the electric review's bound profiles. */
class TendingElectricRuntimeChecksMain {
  public static function main():Void run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    final file = args[0];
    final text = std.fs.Files.readText(file).unwrap();
    final report = TendingElectricReports.cycleReview(TendingRecordReader.parse(text, "Electric cycle review"));
    for (source in report.sources) {
      if (std.crypto.Sha256
        .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(source.path).unwrap())).toHex()
        != source.sha256) {
        throw "Runtime review source changed";
      }
    }
    final profiles = report.runtimeProfiles;
    if (profiles.length != 28) throw "All 28 electric profiles are required";
    var supportProfiles = 0;
    for (profile in profiles) {
      final outgoing = profile.outgoing;
      final incoming = profile.incoming;
      final seating = profile.seating;
      if (incoming[incoming.length - 1].stockOwner == "tool") {
        if (seating == null) throw "Placement needs explicit support confirmation after release";
        if (seating.supportContacts.length == 0) throw "Placement needs named support contacts after release";
      }
      if (profile.caseReference.startsWith("vise-load/")) {
        final clamping = profile.clamping;
        final locating = profile.locating;
        if (seating == null || seating.datum != "supported-load" || seating.requireSupportLoad != true
          || clamping == null || clamping.datum != "seat") {
          throw "Vise loading and clamped datums must remain distinct";
        }
        if (report.placementStrategy == "clearance-first and guarded locating") {
          if (seating.orientationConstraint != "support-normal" || clamping.orientationConstraint
            != "full-pose") {
            throw "Vise support level and final jaw orientation must remain separate checks";
          }
          if (locating == null || locating.limits.commandCorridorClear != true
            || !locating.limits.returnCorridorClear || locating.limits.restGapLimitMm
            != 0.01) {
            throw "Vise locating needs checked insertion and return corridors";
          }
          final samples = locating.samples;
          if (samples.length < 2 || !TendingElectricRuntimeProfile.same(samples[0],
            incoming[incoming.length - 1].to)) {
            throw "Vise locating must start at the insertion endpoint";
          }
        }
      }
      if (report.placementStrategy == "clearance-first and guarded locating"
        && profile.caseReference.startsWith("outfeedTray-")) {
        final placing = profile.placing;
        if (placing == null || seating == null || seating.orientationConstraint
          != "full-pose") {
          throw "Tray placement needs guarded support search and full final orientation";
        }
        final samples = placing.samples;
        final entry = placing.incoming;
        final exit = placing.outgoing;
        final original = incoming[incoming.length - 1];
        final a = original.from;
        final b = original.to;
        final t = placing.limits.entryFraction;
        if (t == null) throw "Support search needs its entry fraction";
        final subset = [for (j in 0...6) a[j] + t * (b[j] - a[j])];
        if (samples.length != 2 || !TendingElectricRuntimeProfile.same(samples[0],
          subset) || !TendingElectricRuntimeProfile.same(samples[1],
          b) || !TendingElectricRuntimeProfile.same(entry[entry.length - 1].to,
          samples[0]) || !TendingElectricRuntimeProfile.same(exit[0].from,
          samples[0]) || !TendingElectricRuntimeProfile.same(exit[0].to,
          outgoing[0].to)) {
          throw "Support search/return left its reviewed segment subsets";
        }
        supportProfiles++;
      }
      if (report.placementStrategy == "clearance-first and guarded locating"
        && profile.caseReference.startsWith("vise-seat/")) {
        final registration = profile.registration;
        final extraction = registration?.extraction;
        if (registration == null || registration.maximumPointMotionMm != 0.12 || registration.hardwareQualified
          || extraction == null || extraction.numericalPenetrationLimitMm
          != 0.001) {
          throw "Vise regrasp needs bounded observed registration, with hardware qualification withheld";
        }
        var rejected = false;
        try TendingElectricRuntimeProfile.ordinaryWaypoints(profile) catch (_:Exception) rejected = true;
        if (!rejected) throw "Registered grasp was flattened into ordinary waypoint playback";
      }
      if (outgoing[0].stockOwner == "tool" && (outgoing[0].kind != "guardedJointEdge"
        || !outgoing[0].separating)) {
        throw "Pickup must separate from its support under contact supervision";
      }
    }
    final base = TendingElectricRuntimeChecks.run(profiles);
    final checks = {
      passed: base.passed,
      roundTrips: base.roundTrips,
      edgesChecked: base.edgesChecked,
      preReleaseSupportLoadOptional: base.preReleaseSupportLoadOptional,
      latchedFaultChecks: base.latchedFaultChecks,
      scope: base.scope,
      supportSearchProfiles: supportProfiles,
      locatingChecks: TendingContactSearchAction.checks(),
      stockDatumChecks: TendingStockDatum.checks(),
      seatingConstraintChecks: TendingSeatPolicy.checks()
    };
    std.fs.Files.writeText(({final _p = std.fs.Path.of(file).parent();
    _p?.toString() ?? "";
    }) + "/electric-runtime-checks.json",
      Json.print(materia.project.CanonicalJson.toJsonValue({
        checks: checks,
        reviewSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text)).toHex(),
        hardwareReady: false,
        physicsPlayback: false
      }),
      "  ")).unwrap();
    println(Json.print(materia.project.CanonicalJson.toJsonValue(checks)));
  }
}
