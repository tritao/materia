import TendingElectricAccessSupport.AccessBody;
import TendingElectricAccessSupport.AccessHit;
import TendingElectricAccessSupport.AccessResult;
import TendingElectricAccessSupport.AccessStation;
import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import collisionkit.native.NativeCollisionWorld;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.control.DigitalSensor;
import machinekit.robotics.CobotArm;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import spatialkit.Transform3;

/** Bounded, independent access study. Stored pneumatic layout supplies placement only, never collision answers. */
class TendingElectricAccess {
  public static final MARGIN = robotkit.collision.CollisionClearance.MARGIN * 1000;
  public static final CONTACT_MARGIN = robotkit.collision.CollisionClearance.CONTACT_MARGIN * 1000;
  public static final STEP = 10.0;
  public static final VISE_GATE_LIFT = 0.0;
  public static final VISE_APPROACH = 50.0;
  public static final APERTURE_RESERVE = 1.0;
  // Both members can have 0.15 mm mesh deviation; also cover the hull inflation tolerance.
  public static final EXACT_QUERY_RESERVE = 0.35;

  public static function topBlank():Part {
    var raw = Part.box(60, 20, 60);
    var out = raw.translated(new Vector(DhCustomFingers.CENTRE_X, 40, DhCustomFingers.CENTRE_Z - 30));
    raw.close();
    return out;
  }

  public static function main():Void {
    var args = std.process.Environment.arguments();
    var clearanceFirst = args.indexOf("--clearance-first") >= 0;
    var snapshotRoot = DhGripperPreview.directory() + "/../machine-tending/build/";
    if (clearanceFirst && args.indexOf("--plan-saved") < 0)
      throw "Clearance-first planning requires reviewed proposal samples";
    var viseOnly = args.indexOf("--vise-only") >= 0, exactVise = args.indexOf("--coarse-only") < 0;
    if (args.indexOf("--audit-process") >= 0 && args.indexOf("--plan-saved") < 0)
      throw "--audit-process requires --plan-saved and a saved proposal report";
    var setback = 0.0;
    for (arg in args) if (arg.startsWith("--tray-setback=")) setback =
      Float.parse(arg.substr("--tray-setback=".length).trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(setback) || setback < 0 || setback > 80) throw "Tray setback study range is 0 to 80 mm";
    var selectedCase:Null<String> = null;
    for (arg in args) if (arg.startsWith("--case=")) selectedCase = arg.substr("--case=".length);
    var sides = ["a", "b"];
    if (selectedCase != null) {
      var split = selectedCase.split("/");
      if (split.length != 2 || ["a", "b"].indexOf(split[1]) < 0 || split[0].indexOf("..") >= 0)
        throw "Case must be station/a or station/b";
      sides = [split[1]];
    }
    var directory = DhGripperPreview.directory() + "/../machine-tending/build/" + (viseOnly
      ? "electric-expert-vise" : "electric-expert-access") + (setback == 0 ? "" : "-setback-" + setback)
      + (args.indexOf("--trays-only") >= 0 ? "-trays" : "");
    var baseDirectory = directory;
    if (clearanceFirst) directory += "-clearance-first";
    if (selectedCase != null) directory += "-case-" + selectedCase.split("/").join("-");
    std.fs.Files.createDirectory(directory).unwrap();
    var proposalFile = (clearanceFirst ? baseDirectory : directory) + "/report.json";
    for (arg in args) if (arg.startsWith("--proposal-report=")) proposalFile = arg.substr("--proposal-report=".length);
    var priorRows:Array<Dynamic> = [];
    if (args.indexOf("--reuse-endpoints") >= 0) for (folder in [
      "electric-expert-vise",
      "electric-expert-access",
      std.fs.Path.of(baseDirectory).name()
    ]) {
      var path = DhGripperPreview.directory() + "/../machine-tending/build/" + folder + "/report.json";
      if (std.fs.Files.metadata(path).isOk()) {
        var prior:Dynamic = cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(path).unwrap());
        var rows:Array<Dynamic> = cast prior.results;
        for (row in rows) priorRows.push(row);
      }
    }
    if (args.indexOf("--reuse-endpoints") >= 0 && std.fs.Files.metadata(directory + "/progress.json").isOk()) {
      var progress:Dynamic =
        cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(directory + "/progress.json").unwrap());
      var rows:Array<Dynamic> = cast progress.results;
      for (row in rows) priorRows.unshift(row);
    }
    var geometryStarted = std.time.Clock.unixTime(), geometryCache = new TendingGeometryCache(true);
    TendingElectricAccessSupport.progress("Building current dual tool and live cell geometry");
    var cachedExpert = args.indexOf("--cached-expert") >= 0;
    var toolBytes = cachedExpert ? std.fs.Files.read(DhGripperPreview.directory()
      + "/build/expert/dual-expert-tool.mtrg").unwrap() : DhExpertToolPreview.preview();
    var reference = DhGripperPreview.referenceFrame;
    if (cachedExpert) {
      var saved:Dynamic = cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(DhGripperPreview.directory()
        + "/build/reference-frame.json").unwrap());
      function numbers(raw:Dynamic):Array<Float> {
        var values:Array<Dynamic> = cast raw;
        return [for (value in values) Float.parse('$value'.trim()).unwrapOr(Float.NaN)];
      }
      reference = {offset: numbers(saved.offset), flange: numbers(saved.flange), grasp: numbers(saved.grasp)};
    }
    if (reference == null) throw "DH frame was not generated";
    var layout = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
    if (setback != 0) {
      layout = {
        cls: layout.cls,
        riser: layout.riser,
        armPlacement: layout.armPlacement,
        armBaseFlange: layout.armBaseFlange,
        jointMargin: layout.jointMargin,
        wristSine: layout.wristSine,
        handlingApproachMm: layout.handlingApproachMm,
        parkPose: layout.parkPose,
        trayClearanceMm: layout.trayClearanceMm,
        grasp: layout.grasp,
        poses: layout.poses,
        transfers: layout.transfers,
        trays: [for (tray in layout.trays) {
          id: tray.id,
          frame: TendingElectricAccessSupport.shift(tray.frame, 0, -setback, 0),
          slots: [for (slot in tray.slots) {
            name: slot.name,
            row: slot.row,
            column: slot.column,
            frame: TendingElectricAccessSupport.shift(slot.frame, 0, -setback, 0)
          }],
          pitchX: tray.pitchX,
          pitchY: tray.pitchY,
          width: tray.width,
          depth: tray.depth
        }],
        tableFrame: TendingElectricAccessSupport.shift(layout.tableFrame, 0, -setback, 0),
        tableOffset: layout.tableOffset,
        tableWidth: layout.tableWidth,
        tableDepth: layout.tableDepth,
        tableTop: layout.tableTop
      };
    }
    var cell = new EnclosedBenchMill(false), fixtures = new MachineAssembly();
    fixtures.group("Cell fixtures");
    fixtures.include("mill", cell);
    fixtures.exposePort("mains", "mill/mill/powerSupply", "mains");
    var requiredVise = cell.mill.vise;
    if (requiredVise == null) throw "Enclosed bench mill requires a vise";
    var vise = requiredVise;
    var viseGripped = requiredVise.grippedPosition;
    var viseContacts = [for (member in requiredVise.stockContacts()) "cell/mill/mill/vise/" + member];
    var stations:Array<AccessStation> = [];
    var fillOutfeed = args.indexOf("--plan-saved") >= 0 || args.indexOf("--geometry-only") >= 0;
    for (tray in layout.trays) {
      var inventory = new MachineAssembly();
      inventory.group("Cell fixtures");
      fixtures.include(tray.id, new PartTray(2, 3, 60, 60, tray.pitchX, tray.pitchY), tray.frame);
      for (slot in tray.slots) {
        var name = slot.name.substr(5), local = AssemblyFrames.compose(AssemblyFrames.inverse(tray.frame), slot.frame);
        if (tray.id == "infeedTray" || fillOutfeed) inventory.addComponent("blank-" + name,
          new TendingBlank(60, 60, 20),
          local);
        fixtures.addComponent(tray.id + "-sensor-" + name,
          new DigitalSensor("presence"),
          TendingReach.presenceHeadFrame(slot.frame));
        stations.push({
          id: tray.id + "-" + name,
          pose: slot.frame,
          blank: tray.id == "infeedTray" ? "infeed/blank-" + name : fillOutfeed ? "outfeed/blank-" + name : null,
          vise: false
        });
      }
      if (tray.id == "infeedTray" || fillOutfeed) fixtures.include(tray.id == "infeedTray" ? "infeed" : "outfeed",
        inventory,
        tray.frame);
    }
    fixtures.include("cellTable",
      new TendingCellTable(layout.tableWidth, layout.tableDepth, layout.tableTop, layout.tableOffset),
      layout.tableFrame);
    fixtures.addComponent("armRiser",
      new TendingCellRiser(layout.riser),
      AssemblyFrames.translation(layout.armPlacement.x, layout.armPlacement.y, 0));
    var fixtureScene = clearanceFirst ? SceneArtifact.decode(std.fs.Files.read(snapshotRoot
      + "electric-simulation-inputs/fixtures.mtrg").unwrap())
      : geometryCache.scene("electric-access-fixtures-setback-" + setback + "-inventory-" + fillOutfeed,
      () -> AssemblyPreview.scene(fixtures, "electric-access-fixtures")).data;
    var fixtureDef = fixtureScene.assemblyDefinition;
    if (fixtureDef == null) throw "Missing fixture scene assembly definition";
    var fs = new AssemblyState(fixtureDef);
    for (i in 0...3) fs.setJoint("mill/mill/" + cell.mill.specs[i].id, cell.loadPosition[i]);
    fs.setJoint("mill/door", cell.doorStroke);
    fs.setJoint("mill/mill/vise/jaw", 0);
    stations.unshift({id: "vise-load",
      pose: fs.worldConnector("mill/mill/vise/body", "load"), blank: null, vise: true});
    stations.unshift({id: "vise-seat",
      pose: fs.worldConnector("mill/mill/vise/body", "seat"), blank: null, vise: true});
    if (viseOnly) stations = [for (station in stations) if (station.vise) station];
    if (args.indexOf("--trays-only") >= 0) stations = [for (station in stations) if (!station.vise) station];
    if (selectedCase != null) {
      stations = [for (station in stations) if (station.id == selectedCase.split("/")[0]) station];
      if (stations.length != 1) throw "Unknown selected station";
    }
    var arm = new CobotArm(Reach1300),
      armScene = clearanceFirst ? SceneArtifact.decode(std.fs.Files.read(snapshotRoot
        + "electric-simulation-inputs/arm.mtrg").unwrap()) : geometryCache.scene("electric-access-bare-arm",
        () -> AssemblyPreview.scene(arm, "electric-access-bare-arm")).data;
    if (clearanceFirst) {
      var reviewed:Dynamic =
        cadkit.parametric.DocumentCodec
        .parseJson(std.fs.Files.readText(snapshotRoot + "electric-cycle-review.json").unwrap());
      if (TendingElectricAccessSupport.digest(toolBytes) != reviewed.provenance.toolSha256
        || TendingElectricAccessSupport.digest(SceneArtifact.encode(armScene)) != reviewed.provenance.armSha256
        || TendingElectricAccessSupport.digest(SceneArtifact.encode(fixtureScene)) != reviewed.provenance.fixtureSha256)
        throw "Clearance-first planning needs the exact baseline review geometry";
    }
    var armDef = armScene.assemblyDefinition;
    if (armDef == null) throw "Missing arm scene assembly definition";
    var armState = new AssemblyState(armDef),
      physical = AssemblyPhysicalPartView.fromSceneArtifact(armScene);
    var converted = AssemblySimulationBridge.toRobotModel(armDef, physical);
    var carrier = converted.partLinks.get("toolFlange"), base = converted.partLinks.get("baseFlange");
    if (carrier == null || base == null) throw "Bare arm has no flange/base carrier";
    var flange = converted.model.addFrame(new Frame("electric-study-flange", converted.model.links[carrier.link]));
    flange.position = [carrier.offset.x, carrier.offset.y, carrier.offset.z];
    flange.rotation = [carrier.offset.qx, carrier.offset.qy, carrier.offset.qz, carrier.offset.qw];
    var manipulator = new Manipulator(converted.model, converted.model.links[base.link].id, flange.id);
    var geometrySeconds = std.time.Clock.unixTime() - geometryStarted;
    TendingElectricAccessSupport.progress('Scene construction: $geometrySeconds seconds');
    var results:Array<AccessResult> = [];
    var fixturePhysical = AssemblyPhysicalPartView.fromSceneArtifact(fixtureScene);
    var topStock = topBlank();
    DhCustomFingers.checkBlankOrientation(topStock.shape, 604);
    topStock.close();
    var hullCache:Map<String, Array<Array<Float>>> = [];
    var profiles = args.indexOf("--all-profiles") >= 0 ? [
      "reference-side-entry",
      "tending-top-entry"
    ] : ["tending-top-entry"];
    for (profile in profiles) {
      TendingElectricAccessSupport.progress('Screening $profile: ${stations.length} stations, ${sides.length} grippers, four headings');
      var tool = SceneArtifact.decode(toolBytes);
      if (profile == "tending-top-entry") TendingElectricAccessSupport.topEntry(tool, reference.offset);
      var toolDef = tool.assemblyDefinition;
      if (toolDef == null) throw "Missing tool scene assembly definition";
      var ts = new AssemblyState(toolDef, tool.assemblyState);
      var exact = exactVise ? new TendingExactCad(fixtures,
        fs,
        arm,
        armState,
        ts,
        layout.armPlacement,
        reference.offset,
        profile == "tending-top-entry",
        args.indexOf("--plan-saved") >= 0 ? directory + "/planner-native" : directory) : null;
      var world = new NativeCollisionWorld(),
        names:Map<Int, String> = [],
        env:Array<AccessBody> = [],
        armBodies:Array<AccessBody> = [];
      var toolBody = world.addBody(1), toolObjects:Map<String, Int> = [];
      function toolObject(id:String):Int {
        var value = toolObjects.get(id);
        if (value == null) throw 'Missing tool collision object $id';
        return value;
      }
      for (o in ts.definition.occurrences) {
        var rendered = TendingElectricAccessSupport.find(tool, o.definition);
        var geometry = o.id.endsWith("blank-60")
          ? collisionkit.CollisionGeometry.Convex(cadkit.ConvexHullVertices.fromMesh(rendered.vertices,
          rendered.vertexCount)) : TendingElectricAccessSupport.mesh(rendered);
        var object = world.add(toolBody, TendingElectricAccessSupport.cp(ts.worldPose(o.id)), geometry);
        names.set(object, "tool/" + o.id);
        toolObjects.set(o.id, object);
      }
      for (o in fs.definition.occurrences) {
        var p = [for (p in fixturePhysical.parts) if (p.id == o.definition) p][0];
        var d = [for (d in fs.definition.definitions) if (d.id == o.definition) d][0];
        var cached = hullCache.get("cell:" + o.definition), pieces:Array<Array<Float>> = [];
        if (cached != null) pieces = cached;
        else {
          var rendered = TendingElectricAccessSupport.find(fixtureScene, o.definition);
          pieces = d.collisionHulls == null ? [cadkit.ConvexHullVertices.enclosingFromMesh(rendered.vertices,
            rendered.vertexCount,
            0.001,
            0.001).vertices] : materia.assembly.AssemblyPhysical.collisionPieces(o.id, d, p);
          hullCache.set("cell:" + o.definition, pieces);
        }
        var objects:Array<Int> = [];
        if (pieces.length == 0) continue;
        var body = world.addBody(0);
        world.setBodyStatic(body, true);
        for (piece in pieces) {
          var object = world.add(body, Transform3.identity(), Convex(piece));
          objects.push(object);
          names.set(object, "cell/" + o.id);
        }
        env.push({id: o.id, body: body, objects: objects});
      }
      for (o in armState.definition.occurrences) if (TendingElectricAccessSupport.mechanical(o.id)) {
        var p = [for (p in physical.parts) if (p.id == o.definition) p][0],
          d = [for (d in armState.definition.definitions) if (d.id == o.definition) d][0];
        var cached = hullCache.get("arm:" + o.definition), pieces:Array<Array<Float>> = [];
        if (cached != null) pieces = cached;
        else {
          var rendered = TendingElectricAccessSupport.find(armScene, o.definition);
          pieces = d.collisionHulls == null ? [cadkit.ConvexHullVertices.enclosingFromMesh(rendered.vertices,
            rendered.vertexCount,
            0.001,
            0.001).vertices] : materia.assembly.AssemblyPhysical.collisionPieces(o.id, d, p);
          hullCache.set("arm:" + o.definition, pieces);
        }
        var objects:Array<Int> = [];
        if (pieces.length == 0) continue;
        var body = world.addBody(2);
        world.setBodyStatic(body, true);
        world.setBodyRule(toolBody, body, Allow, Allowed);
        for (piece in pieces) {
          var object = world.add(body, Transform3.identity(), Convex(piece));
          objects.push(object);
          names.set(object, "arm/" + o.id);
        }
        for (other in armBodies) world.setBodyRule(body, other.body, Allow, Allowed);
        armBodies.push({id: o.id, body: body, objects: objects});
      }
      for (body in armBodies) if (body.id == "toolFlange") for (object in body.objects)
        world.setObjectRule(toolObject("adapter"), object, Allow, DeclaredContact);
      for (fixture in env) if (fixture.id
        == "armRiser") for (body in armBodies) if (body.id == "baseFlange") world.setBodyRule(fixture.body,
        body.body,
        Allow,
        DeclaredContact);
      function fixturePoses(station:AccessStation):Void {
        fs.setJoint("mill/door", station.vise ? cell.doorStroke : 0);
        fs.setJoint("mill/mill/vise/jaw",
          args.indexOf("--plan-saved") >= 0 && station.id == "vise-seat" ? viseGripped : 0);
        for (body in env) {
          world.setBodyPose(body.body, TendingElectricAccessSupport.cp(fs.worldPose(body.id)));
          world.setBodyRule(toolBody, body.body, body.id == station.blank ? Allow : Check, Allowed);
        }
      }
      var activeSide = "a", lastJawState = "";
      function toolPose(wrist:AssemblyFrame, opening:Float):Void {
        var key = activeSide + ":" + opening;
        if (key != lastJawState) {
          ts.setJoint("a-jaw-opening", activeSide == "a" ? opening : 17);
          ts.setJoint("b-jaw-opening", activeSide == "b" ? opening : 17);
          for (side in ["a", "b"]) for (member in ["jaw-left", "jaw-right", "finger-left", "finger-right"]) {
            var id = side + "-" + member;
            world.attach(toolObject(id), toolBody, TendingElectricAccessSupport.cp(ts.worldPose(id)));
          }
          lastJawState = key;
        }
        world.setBodyPose(toolBody, TendingElectricAccessSupport.cp(wrist));
        var activeExact = exact;
        if (activeExact != null) activeExact.toolPose(wrist);
      }
      function hits(station:AccessStation, side:String, contact:Bool):Array<AccessHit> {
        var out:Array<AccessHit> = [];
        var meshReserve = exact != null && station.vise ? EXACT_QUERY_RESERVE : 0.0;
        for (distance in world.distances(MARGIN + meshReserve)) {
          var a = names.get(distance.a), b = names.get(distance.b);
          if (a == null || b == null) continue;
          var active = "tool/" + side + "-blank-60";
          var other = a == active ? b : b == active ? a : "";
          var intentional = contact && other != ""
            && (station.vise ? viseContacts.indexOf(other)
            >= 0 : other.startsWith("cell/" + station.id.substr(0,
            station.id.lastIndexOf("-", station.id.lastIndexOf("-") - 1)) + "/seat-"));
          if (intentional && distance.distance >= -0.02) continue;
          var member = a.startsWith("tool/" + side + "-") ? a.substr(("tool/" + side + "-").length)
            : b.startsWith("tool/" + side + "-") ? b.substr(("tool/" + side + "-").length) : "";
          var fixture = a.startsWith("cell/") ? a : b.startsWith("cell/") ? b : "";
          var selectedFixture = station.vise
            ? fixture.startsWith("cell/mill/mill/vise/") : fixture.startsWith("cell/" + station.id.split("-")[0] + "/");
          var closeMember = ["pgc-140-50",
            "jaw-left", "jaw-right", "finger-left", "finger-right", "blank-60"].indexOf(member) >= 0;
          if (contact && closeMember && selectedFixture && distance.distance >= CONTACT_MARGIN + meshReserve) continue;
          var activeExact = exact;
          if (activeExact != null && station.vise) {
            var precise = activeExact.query(a, b, distance.distance, station.id, side);
            var required = contact && closeMember && selectedFixture ? CONTACT_MARGIN : MARGIN;
            if (precise.overlapMm3 <= 0.1
              && (precise.distanceMm + 0.000001 >= required || (intentional && precise.distanceMm < 0.001))) continue;
            out.push({first: a, second: b, distanceMm: precise.distanceMm});
          } else out.push({first: a, second: b, distanceMm: distance.distance});
          if (out.length >= 12) break;
        }
        return out;
      }
      if (args.indexOf("--plan-saved") >= 0) {
        TendingElectricAccessPlanner.run(profile, directory, proposalFile, clearanceFirst, setback, geometrySeconds,
          sides, stations, cell, vise, layout, reference, toolBytes, fixtureScene, fs, armScene, armState, converted,
          carrier, manipulator, tool, ts, hullCache, exact, world, fixturePoses);
        return;
      }
      var stoppedEarly = TendingElectricAccessScreen.run(profile, directory, setback, sides, stations, priorRows,
        results, cell, arm, layout, reference, toolBytes, fixtureScene, fs, armScene, armState, manipulator, tool, ts,
        exact, world, toolBody, armBodies, fixturePoses, toolPose, side -> activeSide = side, hits);
      if (stoppedEarly) return;
    }
    var report = {
      status: "sampled access study; not a production reach certificate",
      conservativeScreen: true,
      exactViseNarrowPhase: exactVise,
      marginMm: MARGIN,
      workingContactMarginMm: CONTACT_MARGIN,
      maximumSampleStepMm: STEP,
      stockMm: [60, 60, 20],
      traySetbackMm: setback,
      inventoryPolicy: fillOutfeed ? "all non-target pockets occupied" : "input pockets occupied",
      millLoadPosition: cell.loadPosition,
      viseGateLiftMm: VISE_GATE_LIFT,
      viseApproachMm: VISE_APPROACH,
      apertureReserveMm: APERTURE_RESERVE,
      exactQueryReserveMm: EXACT_QUERY_RESERVE,
      armPlacement: layout.armPlacement,
      results: results,
      provenance: {
        toolSha256: TendingElectricAccessSupport.digest(toolBytes),
        fixtureSha256: TendingElectricAccessSupport.digest(SceneArtifact.encode(fixtureScene)),
        armSha256: TendingElectricAccessSupport.digest(SceneArtifact.encode(armScene)),
        placementSeedSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(TendingReachCertificate.JSON)).toHex()
      },
      limitations: [
        "Fixture convex hulls are conservative; tool meshes are surfaces with 0.15 mm tessellation tolerance",
        "10 mm Cartesian samples: 50 mm vise and 100 mm tray approaches, staged full-envelope doorway routes; no continuous-motion certificate",
        "IK bounded to saved placement and finite seeds; failures do not prove global unreachability",
        "Arm self-collision, electrical control, grip retention and dynamics remain unchecked",
        "Open-jaw state retains blank occupancy conservatively; no simulated grasp is claimed",
        "Hull flags need exact-CAD confirmation; mesh signed values are not physical penetration depths",
        "Cable assembly, connector compatibility, lead fixation and flexible motion remain unverified"
      ]
    };
    std.fs.Files.writeText(directory + "/report.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    TendingElectricAccessSupport.progress('Access study exported $directory/report.json');
  }
}
