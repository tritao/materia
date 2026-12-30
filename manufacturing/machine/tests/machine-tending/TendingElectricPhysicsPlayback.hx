import TendingElectricRecords;
import TendingSeatPolicy.TendingSeatOrientation;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.robot.simulation.SimulatedContactSurfaces;
import materia.robot.simulation.SimulationSpace;
import std.json.JsonValue;
import std.text.StringBuilder;

/** Headless electric playback in the same SimKit/RobotKit world used by Materia. */
class TendingElectricPhysicsPlayback {
  static function digest(bytes:std.bytes.Bytes):String {
    final hash = std.crypto.Sha256.digest(bytes);
    final out = StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }
  static function fileDigest(path:String):String {
    final result = std.process.Command("sha256sum").arg(path).output().unwrap();
    final output = result.stdoutText();
    if (!result.succeeded() || output.byteLength() < 64) throw "Cannot hash simulation input";
    final trimmed = output.trim();
    return trimmed.split(" ")[0];
  }
  public static function main():Void {
    println("Electric physics playback: locating inputs");
    var repo = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(repo + "/manufacturing/machine/tests/machine-tending").isOk()) {
      final parent =
        ({final _p = std.fs.Path.of(repo.endsWith("/") ? repo.removeSuffix("/") : repo).parent();
      _p?.toString() ?? "";
      });
      if (parent == repo || parent.isEmpty()) throw "Run playback within the Materia checkout";
      repo = parent;
    }
    std.fs.Files.setWorkingDirectory(repo).unwrap();
    final clearanceFirst = std.process.Environment.arguments().contains("--clearance-first");
    final root = "manufacturing/machine/tests/machine-tending/build/";
    final review =
      TendingElectricReports.cycleReview(TendingRecordReader.parse(std.fs.Files.readText(root + (clearanceFirst
      ? "electric-cycle-review-clearance-first.json" : "electric-cycle-review.json")).unwrap(),
      "Electric cycle review"));
    final profileRows = review.runtimeProfiles;
    if (!review.modelSimulationReady
      || profileRows.length != 28) {
      throw "Playback requires the passing full electric cycle review";
    }
    println("Review loaded; reading geometry");
    final armBytes = std.fs.Files.read(root + "electric-simulation-inputs/arm.mtrg").unwrap();
    final toolBytes = std.fs.Files.read(root + "electric-simulation-inputs/tool.mtrg").unwrap();
    println("Geometry loaded; checking hashes");
    if (fileDigest(root + "electric-simulation-inputs/arm.mtrg") != review.provenance.armSha256
      || fileDigest(root + "electric-simulation-inputs/tool.mtrg")
      != review.provenance.toolSha256) {
      throw "Playback geometry differs from reviewed routes";
    }
    final fixtureBytes = std.fs.Files.read(root + "electric-simulation-inputs/fixtures.mtrg").unwrap();
    if (fileDigest(root + "electric-simulation-inputs/fixtures.mtrg")
      != review.provenance.fixtureSha256) {
      throw "Playback fixtures differ from reviewed geometry";
    }
    final sources = review.sources;
    for (source in sources) {
      println("Checking review source: " + source.path);
      if (fileDigest(source.path) != source.sha256) throw "Reviewed process/route source changed";
    }
    // Read only placement metadata in Python; avoid materializing the multi-megabyte collision witnesses twice in the VM.
    final reader = std.process.Command("python3").args([
      "-c",
      "import json,sys; r=json.load(open(sys.argv[1])); p=json.load(open(r['sourceReport'])); print(json.dumps({'path':r['sourceReport'],'sha':r['sourceReportSha256'],'armPlacement':p['armPlacement'],'millLoadPosition':p['millLoadPosition']}))",
      sources[0].path
    ]).output().unwrap();
    if (!reader.succeeded()) throw "Cannot read reviewed placement metadata";
    final proposalText = reader.stdoutText();
    final proposal = TendingRecordReader.parse(proposalText, "Placement proposal");
    if (fileDigest(proposal.text("path")) != proposal.text("sha")) throw "Placement proposal changed";
    println("Input hashes verified; building the physical electric scene");
    _ = std.io.Stdio.stdout().flush();
    final scene = TendingElectricSimScene(SceneArtifact.decode(armBytes),
      SceneArtifact.decode(toolBytes),
      review.provenance.toolSha256);
    final backend = std.process.Environment.arguments().contains("--deterministic")
      ? SimulationSpace.DETERMINISTIC : SimulationSpace.MUJOCO;
    final placement = proposal.frame("armPlacement");
    final smoke = std.process.Environment.arguments().contains("--withdraw-smoke");
    final placementSmoke = std.process.Environment.arguments().contains("--placement-smoke");
    final yawClampCheck = std.process.Environment.arguments().contains("--seat-yaw-clamp-check");
    final settlingCheck = std.process.Environment.arguments().contains("--seat-settling-check") || yawClampCheck;
    final locatingOffsetCheck = std.process.Environment.arguments().contains("--locating-offset-check");
    var pickupSide:Null<String> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--vise-pickup-smoke=")) {
        pickupSide =
          arg.removePrefix("--vise-pickup-smoke=");
      }
    }
    if (pickupSide != null && (!clearanceFirst || (switch pickupSide {
      case "a" | "b": false;
      default: true;
    }))) {
      throw "Vise pickup check requires a clearance-first gripper side";
    }
    var traySide:Null<String> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--tray-placement-smoke=")) {
        traySide =
          arg.removePrefix("--tray-placement-smoke=");
      }
    }
    if (traySide != null && (!clearanceFirst || (switch traySide {
      case "a" | "b": false;
      default: true;
    }))) {
      throw "Tray placement check requires a clearance-first gripper side";
    }
    var locatingSide:Null<String> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--locating-smoke=")) {
        locatingSide =
          arg.removePrefix("--locating-smoke=");
      }
    }
    if (locatingOffsetCheck
      && locatingSide == null) {
      throw "The measured-grasp regression requires a locating gripper side";
    }
    if (locatingSide != null && (!clearanceFirst || (switch locatingSide {
      case "a" | "b": false;
      default: true;
    }))) {
      throw "Locating check requires a clearance-first gripper side";
    }
    var mode = if (smoke) "withdrawal-smoke" else if (placementSmoke) "placement-smoke" else if (settlingCheck)
      "seat-settling-check" else "four-part-cycle";
    var reportFile = if (smoke) "electric-physics-withdrawal-smoke.json" else if (placementSmoke)
      "electric-physics-placement-smoke.json" else if (settlingCheck) "electric-physics-seat-settling.json"
      else "electric-physics-playback.json";
    if (yawClampCheck) {
      mode = "seat-yaw-clamp-check";
      reportFile = "electric-physics-seat-yaw-clamp.json";
    }
    if (locatingSide != null) {
      mode = "seeded-locating-smoke/" + locatingSide;
      reportFile = "electric-physics-locating-smoke-" + locatingSide + ".json";
    }
    if (pickupSide != null) {
      mode = "seeded-vise-pickup-with-companion/" + pickupSide;
      reportFile = "electric-physics-vise-pickup-" + pickupSide + ".json";
    }
    if (traySide != null) {
      mode = "seeded-tray-placement/" + traySide;
      reportFile = "electric-physics-tray-placement-" + traySide + ".json";
    }
    if (locatingOffsetCheck) {
      mode = "seeded-locating-grasp-error/" + locatingSide;
      reportFile = "electric-physics-locating-offset-" + locatingSide + ".json";
    }
    if (clearanceFirst) reportFile = reportFile.replace(".json", "-clearance-first.json");
    var seed = review.park;
    if (smoke) {
      final selected = [for (profile in profileRows) if (profile.caseReference == "infeedTray-0-0/a") profile];
      if (selected.length != 1) throw "Withdrawal smoke needs its reviewed case";
      final edges = selected[0].incoming;
      seed = edges[edges.length - 1].to;
    }
    if (locatingSide != null) {
      final match = [for (profile in profileRows) if (profile.caseReference == "vise-load/" + locatingSide) profile];
      final locating = match.length == 1 ? match[0].locating : null;
      if (locating == null) throw "Locating check requires a reviewed search corridor";
      final samples = locating.samples;
      if (locatingOffsetCheck
        && samples.length != 14) {
        throw "Offset regression requires the reviewed 0.05 mm search samples";
      }
      seed = samples[locatingOffsetCheck ? 9 : 0];
    }
    if (traySide != null) {
      final reference = "outfeedTray-0-" + (traySide == "a" ? "0" : "1") + "/" + traySide;
      final match = [for (profile in profileRows) if (profile.caseReference == reference) profile];
      final placing = match.length == 1 ? match[0].placing : null;
      if (placing == null) throw "Tray check requires a reviewed support search";
      seed = placing.samples[0];
    }
    if (pickupSide != null) {
      final match = [for (profile in profileRows) if (profile.caseReference == "vise-seat/" + pickupSide) profile];
      if (match.length != 1 || match[0].registration == null) throw "Vise pickup needs reviewed grasp registration";
      seed = review.park;
    }
    final cell = TendingElectricSimCell(scene, {
      fixturesScene: SceneArtifact.decode(fixtureBytes),
      park: seed,
      placement: placement,
      load: proposal.numbers("millLoadPosition"),
      backend: backend,
      initialOpenSide: if (smoke) "a" else if (pickupSide != null)(if (pickupSide == "a") "b" else "a")
        else traySide ?? locatingSide,
      initialDoorOpen: locatingSide != null
    });
    if (smoke) cell.progressPath = root + "electric-physics-withdrawal-progress.json";
    if (placementSmoke) cell.progressPath = root + "electric-physics-placement-progress.json";
    final progressOverride = std.process.Environment.variable("MATERIA_TENDING_PROGRESS_PATH");
    if (clearanceFirst) cell.progressPath = cell.progressPath.replace(".json", "-clearance-first.json");
    if (progressOverride != null) cell.progressPath = progressOverride;
    final events:Array<JsonValue> = [];
    var passed = false;
    var failure:Null<String> = null;
    var cuts = 0;
    var delivered = 0;
    final profiles:Map<String, TendingRuntimeProfile> = [];
    for (profile in profileRows) profiles.set(profile.caseReference, profile);
    function reviewed(reference:String):TendingRuntimeProfile {
      final profile = profiles.get(reference);
      if (profile == null) throw "Missing runtime route";
      return profile;
    }
    final held:Map<String, Int> = [];
    var part:Null<Int> = null;
    var clampingPolicy:Null<TendingSeatingPolicy> = null;
    var activeOperation:Null<String> = null;
    var failureStack:Null<String> = null;
    function side(tool:String):String {
      if (tool == materia.machine.robotics.DualArmGripperTool.TOOL_CHANNEL_A) return "a";
      if (tool == materia.machine.robotics.DualArmGripperTool.TOOL_CHANNEL_B) return "b";
      throw "Unknown electric runtime tool channel";
    }
    function route(station:String, sideName:String, withdrawal:Bool, slot:Int):Void {
      cell.route(reviewed(station + "/" + sideName), withdrawal, slot);
    }
    try {
      // The imported absolute pose must settle under the active controller before mission admission.
      // This holds the original boot target; it never retries a failed route or changes its tolerance.
      var stable = 0;
      for (_ in 0...200) {
        cell.tick();
        if (cell.harness.simulation.robotContacts(cell.runtime).any(contact -> contact.active))
          throw "Contact during controller startup";
        if (TendingElectricRuntimeProfile.same(cell.driver.joints(), seed, 0.00001)) stable++;
        else stable = 0;
        if (stable >= 10) break;
      }
      if (stable < 10) throw "Arm controller cannot settle at the reviewed start within 0.00001 rad";
      if (settlingCheck) {
        println("Physics seat check: free stock settling on the actual vise parallels");
        _ = std.io.Stdio.stdout().flush();
        final selected = reviewed("vise-load/a");
        final perturbation:AssemblyFrame = yawClampCheck ? AssemblyFrame(0.1, 0.0,
          0.5, 0.0, 0.0, Math.sin(0.00125), Math.cos(0.00125))
          : AssemblyFrame(0.0, 0.0, 0.5, Math.sin(0.0005), 0.0, 0.0, Math.cos(0.0005));
        final target = materia.assembly.AssemblyFrames.compose(cell.seatingTarget("vise", 0, "supported-load"),
          perturbation);
        events.push(CanonicalJson.toJsonValue({
          operation: "seed tilted free stock above vise",
          pose: materia.assembly.AssemblyFrames.record(target)
        }));
        cell.harness.stop();
        final object:materia.sim.SimObject = cell.stock.get(0) ?? throw Exception("Missing stock 0");
        object.teleport(TendingElectricSimCell.pose(target));
        cell.checkPlaced("vise", 0, selected.seating);
        events.push(CanonicalJson.toJsonValue({
          operation: "free stock settling on vise supports",
          time: cell.harness.simulation.simulationTime()
        }));
        if (yawClampCheck) {
          final freePose = cell.harness.simulation.objectPose(object);
          final seat = cell.seatingTarget("vise",
            0,
            "supported-load");
          final freeAngle = TendingSeatPolicy.orientationError([freePose.qx, freePose.qy, freePose.qz, freePose.qw],
            [seat.qx, seat.qy, seat.qz, seat.qw],
            TendingSeatOrientation.FullPose);
          if (freeAngle <= 0.002) throw "Yaw regression did not exercise an unaligned, level blank";
          events.push(CanonicalJson.toJsonValue({
            operation: "supported stock still requires jaw alignment",
            orientationErrorRad: freeAngle
          }));
          part = 0;
          cell.door(true);
          cell.clamp(true);
          cell.checkPlaced("vise", 0, selected.clamping);
          events.push(CanonicalJson.toJsonValue({
            operation: "closed jaws establish the unchanged full-pose tolerance",
            time: cell.harness.simulation.simulationTime()
          }));
          events.push(CanonicalJson.toJsonValue({
            operation: "measured-stock return query positive/negative controls",
            checks: TendingReleasedStockReturnCheck.controls(scene, cell.harness.simulation, object)
          }));
        }
        passed = true;
      } else if (pickupSide != null) {
        final slot = pickupSide == "a" ? 0 : 1;
        final profile = reviewed("vise-seat/" + pickupSide);
        final setup = materia.assembly.AssemblyFrames.translated(cell.seatingTarget("vise", slot), 0.002, 0, 0.5);
        final object:materia.sim.SimObject = cell.stock.get(slot) ?? throw Exception('Missing stock $slot');
        cell.harness.stop();
        object.teleport(TendingElectricSimCell.pose(setup));
        events.push(CanonicalJson.toJsonValue({
          operation: "seed free stock offset from nominal, then physically settle and clamp; earlier transport excluded",
          side: pickupSide,
          pose: materia.assembly.AssemblyFrames.record(setup)
        }));
        cell.checkPlaced("vise", slot);
        part = slot;
        cell.door(true);
        cell.clamp(true);
        final load = reviewed("vise-load/" + pickupSide);
        cell.checkPlaced("vise", slot, load.clamping);
        cell.door(false);
        final companionSide = pickupSide == "a" ? "b" : "a";
        final companionSlot = pickupSide == "a" ? 1 : 2;
        final companionStation = "infeedTray-0-" + companionSlot;
        cell.checkPlaced("infeedTray", companionSlot);
        route(companionStation, companionSide, false, companionSlot);
        cell.grasp(companionSide, companionSlot);
        held.set(companionSide, companionSlot);
        route(companionStation, companionSide, true, companionSlot);
        events.push(CanonicalJson.toJsonValue({
          operation: "physically collected companion blank through its reviewed tray route",
          side: companionSide,
          slot: companionSlot
        }));
        cell.door(true);
        route("vise-seat", pickupSide, false, slot);
        events.push(CanonicalJson.toJsonValue({
          operation: "observed grasp collision positive/negative controls",
          checks: cell.registrationQueryControls()
        }));
        cell.grasp(pickupSide, slot, profile);
        held.set(pickupSide, slot);
        cell.clamp(false);
        part = null;
        cell.route(profile, true, slot);
        passed = true;
      } else if (traySide != null) {
        final slot = traySide == "a" ? 0 : 1;
        final reference = "outfeedTray-0-" + slot + "/" + traySide;
        final profile = reviewed(reference);
        final placing = profile.placing;
        final searchTravelMm = placing?.limits?.sampleTravelMm;
        if (searchTravelMm == null) throw "Tray check requires a reviewed support search";
        final target = cell.seatingTarget("outfeedTray",
          slot);
        final rx = -Math.sin(0.00183 / 2);
        final ry = 0.000009;
        final rz = Math.sin(0.00056 / 2);
        final setup = materia.assembly.AssemblyFrames.compose(target,
          AssemblyFrame(0.0, 0.0, searchTravelMm - 0.82, rx, ry, rz,
          Math.sqrt(1 - rx * rx - ry * ry - rz * rz)));
        final object:materia.sim.SimObject = cell.stock.get(slot) ?? throw Exception('Missing stock $slot');
        cell.harness.stop();
        object.teleport(TendingElectricSimCell.pose(setup));
        final under = materia.assembly.AssemblyFrames.compose(setup,
          AssemblyFrame(0.0, 0.0, -0.5, 0.0, 0.0, 0.0, 1.0));
        final pedestal = cell.harness.space.session.createObject(materia.sim.MotionType.Static,
          materia.sim.SimShape.box(0.025, 0.025, 0.0005),
          TendingElectricSimCell.pose(under),
          0,
          null,
          SimulatedContactSurfaces.environmentPart());
        events.push(CanonicalJson.toJsonValue({
          operation: "seeded low, tilted physical grasp at reviewed tray search entry; pickup/transport excluded",
          side: traySide,
          pose: materia.assembly.AssemblyFrames.record(setup)
        }));
        cell.grasp(traySide, slot);
        held.set(traySide, slot);
        final captured = cell.harness.simulation.objectPose(object);
        final height = target.z + searchTravelMm - captured.z * 1000;
        final angle = TendingSeatPolicy.orientationError([captured.qx, captured.qy, captured.qz, captured.qw],
          [target.qx, target.qy, target.qz, target.qw],
          TendingSeatOrientation.FullPose);
        if (height < 0.5 || angle < 0.001) throw "Tray regression lost its nonideal grasp";
        events.push(CanonicalJson.toJsonValue({
          operation: "confirmed nonideal tray grasp",
          heightErrorMm: height,
          orientationErrorRad: angle
        }));
        cell.harness.removeObject(pedestal);
        cell.harness.step();
        cell.driver.checkRetention();
        for (_ in 0...20) cell.tick();
        cell.placeAtEntry(profile, slot);
        cell.release(traySide, slot);
        held.remove(traySide);
        cell.checkPlaced("outfeedTray", slot, profile.seating);
        delivered = 1;
        cell.route(profile, true, slot);
        passed = true;
      } else if (locatingSide != null) {
        final slot = locatingSide == "a" ? 0 : 1;
        final profile = reviewed("vise-load/" + locatingSide);
        final load = cell.fixtureState.worldConnector("mill/mill/vise/body", "load");
        final axis = materia.assembly.AssemblyFrames
          .transformVector(cell.fixtureState.worldConnector("mill/mill/vise/body", "seat"),
          1,
          0,
          0);
        final locating = profile.locating;
        final reviewedClearance = locating?.limits?.clearanceMm;
        if (reviewedClearance == null) throw "Locating check requires a reviewed search corridor";
        var clearance = reviewedClearance;
        if (locatingOffsetCheck) clearance -= 0.45; // Seed at reviewed search sample 9 to isolate contact response.
        var setup:AssemblyFrame = AssemblyFrame(load.x + axis.x * clearance,
          load.y + axis.y * clearance, load.z + axis.z * clearance, load.qx, load.qy, load.qz, load.qw);
        if (locatingOffsetCheck) {
          // Envelope of the failed transported grasp: about 0.82 mm low,
          // 0.00183 rad roll and 0.00056 rad yaw, not an ideal centred grasp.
          final rx = -Math.sin(0.00183 / 2);
          final ry = 0.000009;
          final rz = Math.sin(0.00056 / 2);
          setup = materia.assembly.AssemblyFrames.compose(setup,
            AssemblyFrame(0.0, 0.0, -0.82, rx, ry, rz, Math.sqrt(1 - rx * rx - ry * ry - rz * rz)));
          if (locatingSide == "a") {
            setup = materia.assembly.AssemblyFrames.compose(AssemblyFrame(load.x + axis.x
              * clearance, load.y + axis.y * clearance, load.z + axis.z * clearance, load.qx, load.qy, load.qz,
              load.qw),
              AssemblyFrame(-0.004, -0.0217, -0.8837, 0.00010727455, 0.00072687094, 0.00003848764, 0.99999972933));
          }
        }
        final object:materia.sim.SimObject = cell.stock.get(slot) ?? throw Exception('Missing stock $slot');
        cell.harness.stop();
        object.teleport(TendingElectricSimCell.pose(setup));
        final under = materia.assembly.AssemblyFrames.compose(setup,
          AssemblyFrame(0.0, 0.0, -0.5, 0.0, 0.0, 0.0, 1.0));
        final pedestal = cell.harness.space.session.createObject(materia.sim.MotionType.Static,
          materia.sim.SimShape.box(0.025, 0.025, 0.0005),
          TendingElectricSimCell.pose(under),
          0,
          null,
          SimulatedContactSurfaces.environmentPart());
        events.push(CanonicalJson.toJsonValue({
          operation: "seeded test setup on temporary support; pickup and transport are outside this test",
          side: locatingSide,
          pose: materia.assembly.AssemblyFrames.record(setup)
        }));
        cell.grasp(locatingSide, slot);
        held.set(locatingSide, slot);
        if (locatingOffsetCheck) {
          final captured = cell.harness.simulation.objectPose(object);
          final angle = TendingSeatPolicy.orientationError([captured.qx, captured.qy, captured.qz, captured.qw],
            [load.qx, load.qy, load.qz, load.qw],
            TendingSeatOrientation.FullPose);
          final height = load.z - captured.z * 1000;
          if (height < 0.5 || angle < 0.001) throw "Grasp-offset regression lost its height/tilt perturbation";
          events.push(CanonicalJson.toJsonValue({
            operation: "confirmed nonideal physical grasp",
            heightErrorMm: height,
            orientationErrorRad: angle
          }));
        }
        cell.harness.removeObject(pedestal);
        // Editing setup topology clears the hosted snapshot. Bootstrap a fresh
        // physical frame before the feedback driver reads any joint samples.
        cell.harness.step();
        cell.driver.checkRetention();
        for (_ in 0...20) cell.tick();
        if (locatingOffsetCheck)
          events.push(CanonicalJson.toJsonValue({operation: "contact regression starts at reviewed search sample 9; earlier transport/free search excluded"}));
        cell.locate(profile, slot, locatingOffsetCheck ? 9 : 0);
        cell.release(locatingSide, slot);
        held.remove(locatingSide);
        cell.checkPlaced("vise", slot, profile.seating);
        part = slot;
        cell.route(profile, true, slot);
        cell.clamp(true);
        cell.checkPlaced("vise", slot, profile.clamping);
        events.push(CanonicalJson.toJsonValue({
          operation: "physical locating, release, support confirmation, withdrawal and clamp",
          time: cell.harness.simulation.simulationTime()
        }));
        passed = true;
      } else if (smoke) {
        println("Physics withdrawal smoke: actual grasp, then certified withdrawal to park");
        _ = std.io.Stdio.stdout().flush();
        cell.grasp("a", 0);
        held.set("a", 0);
        route("infeedTray-0-0", "a", true, 0);
        events.push(CanonicalJson.toJsonValue({
          operation: "physical grasp and withdrawal",
          time: cell.harness.simulation.simulationTime()
        }));
        passed = true;
      } else {
        final plan = TendingCyclePlan.electricBearingBlocks();
        var placementComplete = false;
        for (operation in plan.operations()) {
          activeOperation = '$operation';
          println("Physics operation: " + '$operation');
          _ = std.io.Stdio.stdout().flush();
          switch (operation) {
            case Collect(slot, tool, _, _):
              final selected = side(tool);
              final station = 'infeedTray-${plan.rowOf(slot)}-${plan.columnOf(slot)}';
              cell.checkPlaced("infeedTray", slot);
              route(station, selected, false, slot);
              cell.grasp(selected, slot);
              held.set(selected, slot);
              route(station, selected, true, slot);
            case OpenDoor:
              cell.door(true);
            case Unclamp:
              cell.clamp(false);
            case Load(tool, _):
              final selected = side(tool);
              final slot:Int = held.get(selected) ?? throw Exception('No stock held by $selected');
              route("vise-load", selected, false, slot);
              final loadedProfile = reviewed("vise-load/" + selected);
              if (clearanceFirst
                && loadedProfile.locating == null) {
                throw "Clearance-first load needs a locating corridor";
              }
              if (loadedProfile.locating != null) cell.locate(loadedProfile, slot);
              cell.release(selected, slot);
              held.remove(selected);
              cell.checkPlaced("vise", slot, loadedProfile.seating);
              part = slot;
              clampingPolicy = loadedProfile.clamping;
            case LeaveVise(tool):
              route("vise-load", side(tool), true, part ?? throw Exception("No stock in the vise"));
            case Clamp:
              cell.clamp(true);
              if (part == null || clampingPolicy == null) throw "Missing vise datum confirmation after clamp";
              cell.checkPlaced("vise", part, clampingPolicy);
              placementComplete = true;
            case RequestDoorClose:
              cell.door(false);
            case DoorClosed:
              if (cell.fixtureState.joint("mill/door") != 0) throw "Door closure not observed";
            case StartCycle:
              cell.startCycle();
              cuts++;
            case CycleReady:
              cell.cycleReady();
            case Unload(slot, tool):
              final selected = side(tool);
              route("vise-seat", selected, false, slot);
              final graspProfile = reviewed("vise-seat/" + selected);
              cell.grasp(selected, slot, graspProfile.registration == null ? null : graspProfile);
              cell.clamp(false);
              held.set(selected, slot);
              part = null;
            case Retreat(tool):
              final selected = side(tool);
              route("vise-seat", selected, true,
                held.get(selected) ?? throw Exception('No stock held by $selected'));
            case Deliver(slot, tool, _, _):
              final selected = side(tool);
              final station = 'outfeedTray-${plan.rowOf(slot)}-${plan.columnOf(slot)}';
              route(station, selected, false, slot);
              cell.release(selected, slot);
              held.remove(selected);
              final deliveredProfile = reviewed(station + "/" + selected);
              cell.checkPlaced("outfeedTray", slot, deliveredProfile.seating);
              delivered++;
              route(station, selected, true, slot);
            case Calibrate(_) | Reorient(_, _):
              throw 'Unexpected pneumatic camera/reorientation operation in electric tending playback: $operation';
          }
          events.push(CanonicalJson.toJsonValue({
            operation: '$operation',
            time: cell.harness.simulation.simulationTime(),
            heldA: held.get("a"),
            heldB: held.get("b"),
            visePart: part
          }));
          if (placementSmoke && placementComplete) {
            passed = true;
            break;
          }
        }
        if (!placementSmoke) passed = delivered == 4 && cuts == 4;
      }
    } catch (error:Exception) {
      failure = '$error';
      failureStack = std.StackTrace.toString(std.StackTrace.exceptionStack());
      println(failureStack);
      cell.driver.stopAndHold();
    }
    final identity = scene.blueprint.identity ?? throw "The tending blueprint has no runtime identity";
    final faultContacts = [for (contact in cell.harness.simulation.robotContacts(cell.runtime)) {
      link: identity.linkId(contact.linkIndex),
      otherKind: contact.otherKind, otherLink: contact.otherLink, otherName: cell.names.get(contact.otherObject),
      active: contact.active, distanceMm: contact.distance * 1000, forceN: contact.force.norm()
    }];
    final faultWorldContacts = cell.harness.space.session.contacts();
    final faultJoints = cell.driver.joints();
    // Preserve the failure instant: the controlled stop below advances physics.
    final faultFrame = cell.harness.space.session.capture();
    final faultStockStates = [for (slot in cell.stock.keys()) {
      final state = faultFrame.bodyState(cell.harness.simulation.objectBody(cell.stock.get(slot)));
      {
        slot: slot, pose: state.pose,
        linearVelocity: [state.linearVelocityX, state.linearVelocityY, state.linearVelocityZ], angularVelocity: [
          state.angularVelocityX,
          state.angularVelocityY,
          state.angularVelocityZ
        ]
      };
    }];
    faultFrame.dispose();
    final stopObservation = passed ? null : cell.stopAndObserve();
    final measured = cell.driver.joints();
    final report =
      {
        mode: mode,
        passed: passed,
        failure: failure,
        failureStack: failureStack,
        physicsPlayback: backend == SimulationSpace.MUJOCO,
        backend: backend == SimulationSpace.MUJOCO ? "MuJoCo" : "deterministic test backend",
        programReady: false,
        hardwareReady: false,
        cuts: cuts,
        delivered: delivered,
        events: events,
        graspObservations: cell.graspObservations,
        seatObservations: cell.seatObservations,
        locatingObservations: cell.locatingObservations,
        placingObservations: cell.placingObservations,
        registrationObservations: cell.registrationObservations,
        extractionObservations: cell.extractionObservations,
        releasedStockReturnChecks: cell.releasedStockReturnChecks,
        seatingTrace: cell.seatingTrace,
        faultWorldContacts: faultWorldContacts,
        faultJoints: faultJoints,
        measuredJoints: measured,
        wristFrame: cell.wristFrame(),
        reviewedPark: review.park,
        jointTrackingToleranceRad: 0.00001,
        gravityFeedforward: true,
        gravityDerivativeChecks: 6,
        jawFrameChecks: scene.jawFrameChecks,
        stopObservation: stopObservation,
        stopped: cell.driver.stopped,
        heldA: held.get("a"),
        heldB: held.get("b"),
        visePart: part,
        activeOperation: activeOperation,
        routeObservation: cell.routeObservation,
        retentionFault: cell.driver.retentionFault,
        faultStockStates: faultStockStates,
        collisionPieces: scene.blueprint.linkCollisionShapes.length,
        collisionApproximation: scene.blueprint.collisionApproximation,
        provenance: review.provenance,
        executionHost: "headless SimKit/RobotKit harness; not MissionPlayer UI integration",
        fullCycleQualified: false,
        cncHandshakeBound: true,
        plcAlarm: cell.plcAlarm,
        fixtureTargets: {viseClosedPositionMm: cell.viseClosedPositionMm},
        supportContact: {
          timeConstantSeconds: SimulatedContactSurfaces.HARD_FIXTURE_TIME_CONSTANT,
          dampingRatio: 1.0,
          frictionDimensions: 0
        },
        worldBodies: [for (id in cell.bodyNames.keys()) {
          id: id, name: cell.bodyNames.get(id)
        }],
        solver: cell.solverOptions,
        contactTimeConstantSeconds: SimulatedContactSurfaces.HARD_FIXTURE_TIME_CONSTANT,
        assumedFingerFrictionCoefficient: 0.5,
        maximumJointCommandRateRadPerSecond: 0.5,
        simulationGripperSettings: {
          perJawEffortCapN: 70,
          jawSpeedMmPerSecond: 5,
          minimumContactForceN: 0.1,
          maximumContactPenetrationMm: 0.1,
          qualified: false
        },
        stockMassProperties: [for (slot in cell.stockMassProperties.keys()) {
          slot: slot, properties: cell.stockMassProperties.get(slot)
        }],
        stockPoses: [for (slot in cell.stock.keys()) {
          slot: slot, pose: cell.harness.simulation.objectPose(cell.stock.get(slot))
        }],
        contacts: faultContacts,
        limitations: [
          "Simulation mass and drive assumptions are unqualified",
          "CNC cutting is a process delay, not material removal",
          "Fixture motion is prescribed; vise clamping force is not modeled",
          "Hardware force/speed limits remain unqualified"
        ]
      };
    std.fs.Files.writeText(root + reportFile,
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    cell.dispose();
    println(CanonicalJson.write(report));
    if (!passed) std.process.Environment.exit(1);
  }
}
