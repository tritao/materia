import TendingElectricAccessSupport.AccessBody;
import TendingElectricAccessSupport.AccessHit;
import TendingElectricAccessSupport.AccessResult;
import TendingElectricAccessSupport.AccessStation;
import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.DigitalSensor;
import materia.machine.robotics.CobotArm;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.spatial.Transform3;

/** Bounded, independent access study. Stored pneumatic layout supplies placement only, never collision answers. */
class TendingElectricAccess {
  public static final MARGIN = materia.robot.collision.CollisionClearance.MARGIN * 1000;
  public static final CONTACT_MARGIN = materia.robot.collision.CollisionClearance.CONTACT_MARGIN * 1000;
  public static final STEP = 10.0;
  public static final VISE_GATE_LIFT = 0.0;
  public static final VISE_APPROACH = 50.0;
  public static final APERTURE_RESERVE = 1.0;
  // Both members can have 0.15 mm mesh deviation; also cover the hull inflation tolerance.
  public static final EXACT_QUERY_RESERVE = 0.35;

  public static function topBlank():Part {
    return materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(DhCustomFingers.CENTRE_X - 30,
      DhCustomFingers.CENTRE_X + 30, 30, 50, DhCustomFingers.CENTRE_Z - 30, DhCustomFingers.CENTRE_Z + 30));
  }

  public static function main():Void {
    final args = std.process.Environment.arguments();
    final clearanceFirst = args.contains("--clearance-first");
    final snapshotRoot = DhGripperPreview.directory() + "/../machine-tending/build/";
    if (clearanceFirst && !args.contains("--plan-saved"))
      throw "Clearance-first planning requires reviewed proposal samples";
    final viseOnly = args.contains("--vise-only");
    final exactVise = !args.contains("--coarse-only");
    if (args.contains("--audit-process") && !args.contains("--plan-saved"))
      throw "--audit-process requires --plan-saved and a saved proposal report";
    var setback = 0.0;
    for (arg in args) {
      if (arg.startsWith("--tray-setback=")) {
        setback =
          Float.parse(arg.removePrefix("--tray-setback=").trim()).unwrapOr(Float.NaN);
      }
    }
    if (!Math.isFinite(setback) || setback < 0 || setback > 80) throw "Tray setback study range is 0 to 80 mm";
    var selectedCase:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--case=")) selectedCase = arg.removePrefix("--case=");
    }
    var sides = ["a", "b"];
    if (selectedCase != null) {
      final split = selectedCase.split("/");
      if (split.length != 2 || (switch split[1] {
        case "a" | "b": false;
        default: true;
      }) || split[0].contains("..")) {
        throw "Case must be station/a or station/b";
      }
      sides = [split[1]];
    }
    var directory = DhGripperPreview.directory() + "/../machine-tending/build/" + (viseOnly
      ? "electric-expert-vise" : "electric-expert-access") + (setback == 0 ? "" : "-setback-" + setback)
      + (args.contains("--trays-only") ? "-trays" : "");
    final baseDirectory = directory;
    if (clearanceFirst) directory += "-clearance-first";
    if (selectedCase != null) directory += "-case-" + selectedCase.split("/").join("-");
    std.fs.Files.createDirectory(directory).unwrap();
    var proposalFile = (clearanceFirst ? baseDirectory : directory) + "/report.json";
    for (arg in args) {
      if (arg.startsWith("--proposal-report=")) proposalFile = arg.removePrefix("--proposal-report=");
    }
    final priorRows:Array<TendingAccessRow> = [];
    if (args.contains("--reuse-endpoints")) {
      for (folder in [
        "electric-expert-vise",
        "electric-expert-access",
        std.fs.Path.of(baseDirectory).name()
      ]) {
        final path = DhGripperPreview.directory() + "/../machine-tending/build/" + folder + "/report.json";
        if (std.fs.Files.metadata(path).isOk()) {
          final prior = TendingRecordReader.parse(std.fs.Files.readText(path).unwrap(), "Access report " + folder);
          for (row in TendingElectricReports.accessRows(prior)) priorRows.push(row);
        }
      }
    }
    if (args.contains("--reuse-endpoints") && std.fs.Files.metadata(directory + "/progress.json").isOk()) {
      final progress = TendingRecordReader.parse(std.fs.Files.readText(directory + "/progress.json").unwrap(),
        "Access progress");
      for (row in TendingElectricReports.accessRows(progress)) priorRows.unshift(row);
    }
    final geometryStarted = std.time.Clock.unixTime();
    final geometryCache = TendingGeometryCache(true);
    TendingElectricAccessSupport.progress("Building current dual tool and live cell geometry");
    final cachedExpert = args.contains("--cached-expert");
    final toolBytes = cachedExpert ? std.fs.Files.read(DhGripperPreview.directory()
      + "/build/expert/dual-expert-tool.mtrg").unwrap() : DhExpertToolPreview.preview();
    var reference = DhGripperPreview.referenceFrame;
    if (cachedExpert) {
      reference =
        TendingElectricReports.referenceFrame(std.fs.Files.readText(DhGripperPreview.directory()
        + "/build/reference-frame.json").unwrap());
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
    final cell = EnclosedBenchMill(false);
    final fixtures = MachineAssembly();
    fixtures.group("Cell fixtures");
    fixtures.include("mill", cell);
    fixtures.exposePort("mains", "mill/mill/powerSupply", "mains");
    final requiredVise = cell.mill.vise;
    if (requiredVise == null) throw "Enclosed bench mill requires a vise";
    final vise = requiredVise;
    final viseGripped = requiredVise.grippedPosition;
    final viseContacts = [for (member in requiredVise.stockContacts()) "cell/mill/mill/vise/" + member];
    var stations:Array<AccessStation> = [];
    final fillOutfeed = args.contains("--plan-saved") || args.contains("--geometry-only");
    for (tray in layout.trays) {
      final inventory = MachineAssembly();
      inventory.group("Cell fixtures");
      fixtures.include(tray.id, PartTray(2, 3, 60, 60, tray.pitchX, tray.pitchY), tray.frame);
      for (slot in tray.slots) {
        final name = slot.name.startsWith("slot-") ? slot.name.removePrefix("slot-") : slot.name;
        final local = AssemblyFrames.compose(AssemblyFrames.inverse(tray.frame), slot.frame);
        if (tray.id == "infeedTray" || fillOutfeed) {
          inventory.addComponent("blank-" + name,
            TendingBlank(60, 60, 20),
            local);
        }
        fixtures.addComponent(tray.id + "-sensor-" + name,
          DigitalSensor("presence"),
          TendingReach.presenceHeadFrame(slot.frame));
        stations.push({
          id: tray.id + "-" + name,
          pose: slot.frame,
          blank: if (tray.id == "infeedTray") "infeed/blank-" + name else if (fillOutfeed) "outfeed/blank-"
            + name else null,
          vise: false
        });
      }
      if (tray.id == "infeedTray" || fillOutfeed) {
        fixtures.include(tray.id == "infeedTray" ? "infeed" : "outfeed",
          inventory,
          tray.frame);
      }
    }
    fixtures.include("cellTable",
      TendingCellTable(layout.tableWidth, layout.tableDepth, layout.tableTop, layout.tableOffset),
      layout.tableFrame);
    fixtures.addComponent("armRiser",
      TendingCellRiser(layout.riser),
      AssemblyFrames.translation(layout.armPlacement.x, layout.armPlacement.y, 0));
    final fixtureScene = clearanceFirst ? SceneArtifact.decode(std.fs.Files.read(snapshotRoot
      + "electric-simulation-inputs/fixtures.mtrg").unwrap())
      : geometryCache.scene("electric-access-fixtures-setback-" + setback + "-inventory-" + fillOutfeed,
      () -> AssemblyPreview.scene(fixtures, "electric-access-fixtures")).data;
    final fixtureDef = fixtureScene.assemblyDefinition;
    if (fixtureDef == null) throw "Missing fixture scene assembly definition";
    final fs = AssemblyState(fixtureDef);
    for (i in 0...3) fs.setJoint("mill/mill/" + cell.mill.specs[i].id, cell.loadPosition[i]);
    fs.setJoint("mill/door", cell.doorStroke);
    fs.setJoint("mill/mill/vise/jaw", 0);
    stations.unshift({id: "vise-load",
      pose: fs.worldConnector("mill/mill/vise/body", "load"), blank: null, vise: true});
    stations.unshift({id: "vise-seat",
      pose: fs.worldConnector("mill/mill/vise/body", "seat"), blank: null, vise: true});
    if (viseOnly) stations = [for (station in stations) if (station.vise) station];
    if (args.contains("--trays-only")) stations = [for (station in stations) if (!station.vise) station];
    if (selectedCase != null) {
      stations = [for (station in stations) if (station.id == selectedCase.split("/")[0]) station];
      if (stations.length != 1) throw "Unknown selected station";
    }
    final arm = CobotArm(Reach1300);
    final armScene = clearanceFirst ? SceneArtifact.decode(std.fs.Files.read(snapshotRoot
      + "electric-simulation-inputs/arm.mtrg").unwrap()) : geometryCache.scene("electric-access-bare-arm",
      () -> AssemblyPreview.scene(arm, "electric-access-bare-arm")).data;
    if (clearanceFirst) {
      final reviewed =
        TendingElectricReports.provenance(TendingRecordReader.parse(std.fs.Files.readText(snapshotRoot
        + "electric-cycle-review.json").unwrap(),
        "Electric cycle review"));
      if (TendingElectricAccessSupport.digest(toolBytes) != reviewed.toolSha256
        || TendingElectricAccessSupport.digest(SceneArtifact.encode(armScene)) != reviewed.armSha256
        || TendingElectricAccessSupport.digest(SceneArtifact.encode(fixtureScene)) != reviewed.fixtureSha256) {
        throw "Clearance-first planning needs the exact baseline review geometry";
      }
    }
    final armDef = armScene.assemblyDefinition;
    if (armDef == null) throw "Missing arm scene assembly definition";
    final armState = AssemblyState(armDef);
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(armScene);
    final converted = AssemblySimulationBridge.toRobotModel(armDef, physical);
    final carrier = converted.partLinks.get("toolFlange");
    final base = converted.partLinks.get("baseFlange");
    if (carrier == null || base == null) throw "Bare arm has no flange/base carrier";
    final flange = converted.model.addFrame(Frame("electric-study-flange", converted.model.links[carrier.link]));
    flange.position = [carrier.offset.x, carrier.offset.y, carrier.offset.z];
    flange.rotation = [carrier.offset.qx, carrier.offset.qy, carrier.offset.qz, carrier.offset.qw];
    final manipulator = Manipulator(converted.model, converted.model.links[base.link].id, flange.id);
    final geometrySeconds = std.time.Clock.unixTime() - geometryStarted;
    TendingElectricAccessSupport.progress('Scene construction: $geometrySeconds seconds');
    final results:Array<AccessResult> = [];
    final fixturePhysical = AssemblyPhysicalPartView.fromSceneArtifact(fixtureScene);
    final topStock = topBlank();
    DhCustomFingers.checkBlankOrientation(topStock.shape, 604);
    topStock.close();
    final hullCache:Map<String, Array<Array<Float>>> = [];
    final profiles = args.contains("--all-profiles") ? [
      "reference-side-entry",
      "tending-top-entry"
    ] : ["tending-top-entry"];
    for (profile in profiles) {
      TendingElectricAccessSupport.progress('Screening $profile: ${stations.length} stations, ${sides.length} grippers, four headings');
      final tool = SceneArtifact.decode(toolBytes);
      if (profile == "tending-top-entry") TendingElectricAccessSupport.topEntry(tool, reference.offset);
      final toolDef = tool.assemblyDefinition;
      if (toolDef == null) throw "Missing tool scene assembly definition";
      final ts = AssemblyState(toolDef, tool.assemblyState);
      final exact = exactVise ? TendingExactCad({
        fixtures: fixtures,
        fs: fs,
        arm: arm,
        armState: armState,
        ts: ts,
        placement: layout.armPlacement,
        offset: reference.offset,
        topEntry: profile == "tending-top-entry",
        directory: args.contains("--plan-saved") ? directory + "/planner-native" : directory
      }) : null;
      final world = NativeCollisionWorld();
      final names:Map<Int, String> = [];
      final env:Array<AccessBody> = [];
      final armBodies:Array<AccessBody> = [];
      final toolBody = world.addBody(1);
      final toolObjects:Map<String, Int> = [];
      function toolObject(id:String):Int {
        final value = toolObjects.get(id);
        if (value == null) throw 'Missing tool collision object $id';
        return value;
      }
      for (o in ts.definition.occurrences) {
        final rendered = TendingElectricAccessSupport.find(tool, o.definition);
        final geometry = o.id.endsWith("blank-60")
          ? materia.collision.CollisionGeometry.Convex(materia.spatial.ConvexHullVertices.fromMesh(rendered.vertices,
          rendered.vertexCount)) : TendingElectricAccessSupport.mesh(rendered);
        final object = world.add(toolBody, TendingElectricAccessSupport.cp(ts.worldPose(o.id)), geometry);
        names.set(object, "tool/" + o.id);
        toolObjects.set(o.id, object);
      }
      for (o in fs.definition.occurrences) {
        final p = [for (p in fixturePhysical.parts) if (p.id == o.definition) p][0];
        final d = [for (d in fs.definition.definitions) if (d.id == o.definition) d][0];
        final cached = hullCache.get("cell:" + o.definition);
        var pieces:Array<Array<Float>> = [];
        if (cached != null) {
          pieces = cached;
        }
        else {
          final rendered = TendingElectricAccessSupport.find(fixtureScene, o.definition);
          pieces = d.collisionHulls == null ? [materia.spatial.ConvexHullVertices.enclosingFromMesh(rendered.vertices,
            rendered.vertexCount,
            0.001,
            0.001).vertices] : materia.assembly.AssemblyPhysical.collisionPieces(o.id, d, p);
          hullCache.set("cell:" + o.definition, pieces);
        }
        final objects:Array<Int> = [];
        if (pieces.length == 0) continue;
        final body = world.addBody(0);
        world.setBodyStatic(body, true);
        for (piece in pieces) {
          final object = world.add(body, Transform3.identity(), Convex(piece));
          objects.push(object);
          names.set(object, "cell/" + o.id);
        }
        env.push({id: o.id, body: body, objects: objects});
      }
      for (o in armState.definition.occurrences) {
        if (TendingElectricAccessSupport.mechanical(o.id)) {
          final p = [for (p in physical.parts) if (p.id == o.definition) p][0];
          final d = [for (d in armState.definition.definitions) if (d.id == o.definition) d][0];
          final cached = hullCache.get("arm:" + o.definition);
          var pieces:Array<Array<Float>> = [];
          if (cached != null) {
            pieces = cached;
          }
          else {
            final rendered = TendingElectricAccessSupport.find(armScene, o.definition);
            pieces = d.collisionHulls == null ? [materia.spatial.ConvexHullVertices.enclosingFromMesh(rendered.vertices,
              rendered.vertexCount,
              0.001,
              0.001).vertices] : materia.assembly.AssemblyPhysical.collisionPieces(o.id, d, p);
            hullCache.set("arm:" + o.definition, pieces);
          }
          final objects:Array<Int> = [];
          if (pieces.length == 0) continue;
          final body = world.addBody(2);
          world.setBodyStatic(body, true);
          world.setBodyRule(toolBody, body, Allow, Allowed);
          for (piece in pieces) {
            final object = world.add(body, Transform3.identity(), Convex(piece));
            objects.push(object);
            names.set(object, "arm/" + o.id);
          }
          for (other in armBodies) world.setBodyRule(body, other.body, Allow, Allowed);
          armBodies.push({id: o.id, body: body, objects: objects});
        }
      }
      for (body in armBodies) {
        if (body.id == "toolFlange") {
          for (object in body.objects)
            world.setObjectRule(toolObject("adapter"), object, Allow, DeclaredContact);
        }
      }
      for (fixture in env) {
        if (fixture.id
          == "armRiser") {
          for (body in armBodies) {
            if (body.id == "baseFlange") {
              world.setBodyRule(fixture.body,
                body.body,
                Allow,
                DeclaredContact);
            }
          }
        }
      }
      function fixturePoses(station:AccessStation):Void {
        fs.setJoint("mill/door", station.vise ? cell.doorStroke : 0);
        fs.setJoint("mill/mill/vise/jaw",
          args.contains("--plan-saved") && station.id == "vise-seat" ? viseGripped : 0);
        for (body in env) {
          world.setBodyPose(body.body, TendingElectricAccessSupport.cp(fs.worldPose(body.id)));
          world.setBodyRule(toolBody, body.body, body.id == station.blank ? Allow : Check, Allowed);
        }
      }
      var activeSide = "a";
      var lastJawState = "";
      function toolPose(wrist:AssemblyFrame, opening:Float):Void {
        final key = activeSide + ":" + opening;
        if (key != lastJawState) {
          ts.setJoint("a-jaw-opening", activeSide == "a" ? opening : 17);
          ts.setJoint("b-jaw-opening", activeSide == "b" ? opening : 17);
          for (side in ["a", "b"]) {
            for (member in ["jaw-left", "jaw-right", "finger-left", "finger-right"]) {
              final id = side + "-" + member;
              world.attach(toolObject(id), toolBody, TendingElectricAccessSupport.cp(ts.worldPose(id)));
            }
          }
          lastJawState = key;
        }
        world.setBodyPose(toolBody, TendingElectricAccessSupport.cp(wrist));
        final activeExact = exact;
        activeExact?.toolPose(wrist);
      }
      function hits(station:AccessStation, side:String, contact:Bool):Array<AccessHit> {
        final out:Array<AccessHit> = [];
        final meshReserve = exact != null && station.vise ? EXACT_QUERY_RESERVE : 0.0;
        for (distance in world.distances(MARGIN + meshReserve)) {
          final a = names.get(distance.a);
          final b = names.get(distance.b);
          if (a == null || b == null) continue;
          final active = "tool/" + side + "-blank-60";
          final other = if (a == active) b else if (b == active) a else "";
          final intentional = contact && other != ""
            && (station.vise
            ? viseContacts.contains(other) : other.startsWith("cell/" + ({final parts = station.id.split("-");
          parts.length > 2 ? parts.slice(0, parts.length - 2).join("-") : station.id;
          }) + "/seat-"));
          if (intentional && distance.distance >= -0.02) continue;
          final member = if (a.startsWith("tool/" + side + "-")) a.removePrefix("tool/" + side + "-")
            else if (b.startsWith("tool/" + side + "-")) b.removePrefix("tool/" + side + "-") else "";
          final fixture = if (a.startsWith("cell/")) a else if (b.startsWith("cell/")) b else "";
          final selectedFixture = station.vise
            ? fixture.startsWith("cell/mill/mill/vise/") : fixture.startsWith("cell/" + station.id.split("-")[0] + "/");
          final closeMember = (switch member {
            case "pgc-140-50" | "jaw-left" | "jaw-right" | "finger-left" | "finger-right" | "blank-60": true;
            default: false;
          });
          if (contact && closeMember && selectedFixture && distance.distance >= CONTACT_MARGIN + meshReserve) continue;
          final activeExact = exact;
          if (activeExact != null && station.vise) {
            final precise = activeExact.query(a, b, distance.distance, station.id, side);
            final required = contact && closeMember && selectedFixture ? CONTACT_MARGIN : MARGIN;
            if (precise.overlapMm3 <= 0.1
              && (precise.distanceMm + 0.000001 >= required || (intentional && precise.distanceMm < 0.001))) {
              continue;
            }
            out.push({first: a, second: b, distanceMm: precise.distanceMm});
          } else {
            out.push({first: a, second: b, distanceMm: distance.distance});
          }
          if (out.length >= 12) break;
        }
        return out;
      }
      if (args.contains("--plan-saved")) {
        TendingElectricAccessPlanner.run({
          profile: profile,
          directory: directory,
          proposalFile: proposalFile,
          clearanceFirst: clearanceFirst,
          setback: setback,
          geometrySeconds: geometrySeconds,
          sides: sides,
          stations: stations,
          cell: cell,
          vise: vise,
          layout: layout,
          reference: reference,
          toolBytes: toolBytes,
          fixtureScene: fixtureScene,
          fs: fs,
          armScene: armScene,
          armState: armState,
          converted: converted,
          carrier: carrier,
          manipulator: manipulator,
          tool: tool,
          ts: ts,
          hullCache: hullCache,
          exact: exact,
          world: world,
          fixturePoses: fixturePoses
        });
        return;
      }
      final stoppedEarly = TendingElectricAccessScreen.run({
        profile: profile,
        directory: directory,
        setback: setback,
        sides: sides,
        stations: stations,
        priorRows: priorRows,
        results: results,
        cell: cell,
        arm: arm,
        layout: layout,
        reference: reference,
        toolBytes: toolBytes,
        fixtureScene: fixtureScene,
        fs: fs,
        armScene: armScene,
        armState: armState,
        manipulator: manipulator,
        tool: tool,
        ts: ts,
        exact: exact,
        world: world,
        toolBody: toolBody,
        armBodies: armBodies,
        fixturePoses: fixturePoses,
        toolPose: toolPose,
        setActiveSide: side -> activeSide = side,
        hits: hits
      });
      if (stoppedEarly) return;
    }
    final report = {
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
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    TendingElectricAccessSupport.progress('Access study exported $directory/report.json');
  }
}
