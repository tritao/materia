import std.json.Json;

/** Headless driver-contract check; reads the electric review's bound profiles. */
class TendingElectricRuntimeChecksMain {
  public static function main():Void run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    var file = args[0],
      text = std.fs.Files.readText(file).unwrap(),
      report:Dynamic = cadkit.parametric.DocumentCodec.parseJson(text);
    var sources:Array<Dynamic> = cast report.sources;
    for (source in sources)
      if (std.crypto.Sha256
        .digest(std.bytes.Bytes.ofString(std.fs.Files.readText((cast source.path:std.fs.Path)).unwrap())).toHex()
        != source.sha256) throw "Runtime review source changed";
    var profiles:Array<Dynamic> = cast report.runtimeProfiles;
    if (profiles == null || profiles.length != 28) throw "All 28 electric profiles are required";
    var supportProfiles = 0;
    for (profile in profiles) {
      var outgoing:Array<Dynamic> = cast profile.outgoing;
      var incoming:Array<Dynamic> = cast profile.incoming;
      if (incoming[incoming.length - 1].stockOwner == "tool") {
        var seating:Dynamic = profile.seating;
        if (seating == null) throw "Placement needs explicit support confirmation after release";
        var supports:Array<String> = cast seating.supportContacts;
        if (supports == null || supports.length == 0) throw "Placement needs named support contacts after release";
      }
      if ('${profile.caseReference}'.startsWith("vise-load/")) {
        if (profile.seating.datum != "supported-load" || profile.seating.requireSupportLoad != true || profile.clamping
          == null || profile.clamping.datum != "seat") throw "Vise loading and clamped datums must remain distinct";
        if (report.placementStrategy == "clearance-first and guarded locating") {
          if (profile.seating.orientationConstraint != "support-normal" || profile.clamping.orientationConstraint
            != "full-pose") throw "Vise support level and final jaw orientation must remain separate checks";
          if (profile.locating == null || profile.locating.limits.commandCorridorClear != true
            || profile.locating.limits.returnCorridorClear != true || profile.locating.limits.restGapLimitMm
            != 0.01) throw "Vise locating needs checked insertion and return corridors";
          var samples:Array<Array<Float>> = cast profile.locating.samples;
          if (samples.length < 2 || !TendingElectricRuntimeProfile.same(samples[0],
            (cast incoming[incoming.length - 1].to:Array<Float>)))
            throw "Vise locating must start at the insertion endpoint";
        }
      }
      if (report.placementStrategy == "clearance-first and guarded locating"
        && '${profile.caseReference}'.startsWith("outfeedTray-")) {
        if (profile.placing == null || profile.seating.orientationConstraint
          != "full-pose") throw "Tray placement needs guarded support search and full final orientation";
        var samples:Array<Array<Float>> = cast profile.placing.samples,
          entry:Array<Dynamic> = cast profile.placing.incoming,
          exit:Array<Dynamic> = cast profile.placing.outgoing;
        var original:Dynamic = incoming[incoming.length - 1],
          a:Array<Float> = cast original.from,
          b:Array<Float> = cast original.to,
          t:Float = profile.placing.limits.entryFraction;
        var subset = [for (j in 0...6) a[j] + t * (b[j] - a[j])];
        if (samples.length != 2 || !TendingElectricRuntimeProfile.same(samples[0],
          subset) || !TendingElectricRuntimeProfile.same(samples[1],
          b) || !TendingElectricRuntimeProfile.same((cast entry[entry.length - 1].to:Array<Float>),
          samples[0]) || !TendingElectricRuntimeProfile.same((cast exit[0].from:Array<Float>),
          samples[0]) || !TendingElectricRuntimeProfile.same((cast exit[0].to:Array<Float>),
          (cast outgoing[0].to:Array<Float>))) throw "Support search/return left its reviewed segment subsets";
        supportProfiles++;
      }
      if (report.placementStrategy == "clearance-first and guarded locating"
        && '${profile.caseReference}'.startsWith("vise-seat/")) {
        if (profile.registration == null
          || profile.registration.maximumPointMotionMm != 0.12 || profile.registration.hardwareQualified != false
          || profile.registration.extraction == null || profile.registration.extraction.numericalPenetrationLimitMm
          != 0.001) throw "Vise regrasp needs bounded observed registration, with hardware qualification withheld";
        var rejected = false;
        try TendingElectricRuntimeProfile.ordinaryWaypoints(profile) catch (_:Exception) rejected = true;
        if (!rejected) throw "Registered grasp was flattened into ordinary waypoint playback";
      }
      if (outgoing[0].stockOwner == "tool" && (outgoing[0].kind != "guardedJointEdge"
        || outgoing[0].separating != true)) throw "Pickup must separate from its support under contact supervision";
    }
    var base = TendingElectricRuntimeChecks.run(profiles);
    var checks = {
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
    std.fs.Files.writeText(({var _p = std.fs.Path.of(file).parent();
    _p == null ? "" : _p.toString();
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
