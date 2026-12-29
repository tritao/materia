import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.Bom;
import materia.machine.structural.InsertBodies;
import materia.machine.tooling.SocketFixtureCad;
import materia.machine.tooling.SweptRemoval;
import materia.machine.tooling.ToolingSourceCasting;
import materia.assembly.AssemblyFrames as F;
import materia.project.FileAccess;
import materia.project.SceneArtifact;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingValidation.ToolingReadiness;
import materia.tooling.casting.InsertFixturePlanner;
import materia.tooling.casting.InsertFixturePlanner.InsertPlatePlan;
import materia.tooling.panel.PanelAssemblyPlan;
import materia.tooling.panel.PanelCodec;

/** The coupon uses the same source inserts, neutral carrier and exact graph as machine tooling. */
class HobberSocketFixture {
  @:processWide("counts this program's own checks, on its one thread")
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(action:() -> Void, expected:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }
  static function threadPair(plan:InsertPlatePlan, a:String, b:String):Bool {
    return plan.sites.count(site -> (a == site.id
      && b == "insert-" + site.insertId) || (b == site.id && a == "insert-" + site.insertId)) == 1;
  }

  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/machines/flexspline-hobber/studies/HobberSocketFixture.hx").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Cannot find socket coupon source";
      root = parent;
    }
    final out = root + "/machines/flexspline-hobber/build/socket-fixture";
    FileAccess.createDirectory(out);
    final plan = HobberSocketFixtureSetup.plan(hobber.HobberSkeleton.reference());
    final document = HobberSocketFixtureSetup.document(hobber.HobberSkeleton.reference());
    check(plan.sites.length == 2 && plan.masks.length == 0,
      "Both coupon sockets use their source fixing threads without masks");
    check(plan.penetrations.count(pen -> pen.kind == InsertSealed
      && pen.sourceHoleId != null && pen.sealingFace != null) == plan.sites.length,
      "Every insert-sealed carrier penetration traces to its source hole and sealing face");
    for (length in [20.0, 50.0]) {
      rejects(() -> InsertFixturePlanner.plate(document,
        HobberSocketFixtureSetup.options(document, [length])),
        "No stock fixture screw satisfies");
    }
    check(plan.validation.count(row -> row.rule == "tooling.fixture.accuracy.socket-fixture") == 1,
      "Fixture accuracy remains an explicit pending check");
    var validation = plan.validation.concat([
      ToolingReadiness.pending("tooling.fixture.wall-closure",
        ["coupon-walls"],
        "Wall closure, resin pressure and leak qualification remain pending"),
      ToolingReadiness.pending("tooling.fixture.process-retention",
        ["socket0", "socket1"],
        "Trial cure, release and mineral-cast anchorage with actual materials")
    ]);
    check(!ToolingReadiness.evaluate(validation).ready, "Geometry success cannot qualify this physical process");
    PanelAssemblyPlan.validate(plan.assembly);
    for (member in plan.assembly.members) {
      check(PanelCodec.encode(PanelCodec.decode(PanelCodec.encode(member.panel)))
        == PanelCodec.encode(member.panel),
        "Panel record roundtrip");
    }
    final assembly = SocketFixtureCad.assembly(plan, true);
    final parts = assembly.components();
    final poses = assembly.solvedPoses();
    function requirePose(id:String) {
      final pose = poses.get(id);
      if (pose == null) throw "Missing fixture pose: " + id;
      return pose;
    }
    final problems = assembly.validate();
    check(problems.length == 0, "Fixture assembly validates: " + problems.join("; "));
    final releaseChecks = materia.machine.tooling.ToolingReleaseExport.writeAssembly(document, assembly, out);
    check(!releaseChecks.any(row -> row.status == "fail"),
      "Socket mold release derives complete coverage without coating its steel sockets");
    validation = validation.concat(releaseChecks);
    check(MachineAssembly.decode(assembly.encode(), materia.machine.tooling.ToolingComponents.registry())
      .components().length == parts.length,
      "Fixture assembly recipes roundtrip");
    final removal = SocketFixtureCad.check(plan);
    final cavity = SocketFixtureCad.cavity(plan);
    check(removal.removal.removalOrder.length == parts.length - plan.document.input.inserts.length - 1,
      "Every removable component belongs to the computed graph");
    final cache = PosedParts();
    var exactPairs = 0;
    var retainedScrewVolume = 0.0;
    final castingRow = parts.filter(row -> row.id == "cured-casting")[0];
    final castShape = cache.posed(castingRow.component, requirePose(castingRow.id));
    {
      defer {
        castShape.close();
        cache.close();
      }
      for (i in 0...parts.length) {
        for (j in i + 1...parts.length) {
          final a = parts[i];
          final b = parts[j];
          if (threadPair(plan, a.id, b.id)) continue; // Declared thread engagement, released before translation.
          final poseA = requirePose(a.id);
          final poseB = requirePose(b.id);
          if (PosedParts.apart(cache.box(a.component, poseA), cache.box(b.component, poseB), 0)) continue;
          exactPairs++;
          final first = cache.posed(a.component, poseA);
          final second = cache.posed(b.component, poseB);
          first.shape.setThreadedFaces([]);
          second.shape.setThreadedFaces([]);
          defer {
            first.close();
            second.close();
          }
          check(SweptRemoval.intersectionVolume(first,
            second) < 0.001, 'Initial overlap ${a.id}/${b.id}');
        }
      }
      var excludedVolume = 0.0;
      for (site in plan.sites) {
        final source = plan.document.input.inserts.filter(insert -> insert.id == site.insertId)[0];
        final hole = source.holes.filter(hole -> hole.id == site.sourceHoleId)[0];
        final mouth = F.compose(requirePose("insert-" + source.id), hole.frame);
        check(Math.abs(mouth.x - site.entry.x) + Math.abs(mouth.y - site.entry.y)
          + Math.abs(mouth.z - site.entry.z) < 1e-7,
          "Source hole and fixture fixing are coaxial on the contact plane");
        check(hole.extent == Blind && hole.threadDepth == 6 && hole.depth == 25
          && site.insertion >= site.engagement
          && site.insertion + materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minTipGap
          <= hole.depth,
          "Stock fixing screw preserves the short thread, deeper bore and closed-end budget");
        final exterior = InsertBodies.part(source.body);
        final at = PosedParts.moved(exterior, F.compose(plan.document.setup.sourceToMold, source.pose));
        exterior.close();
        {
          defer at.close();
          check(SweptRemoval.intersectionVolume(castShape, at) < 0.001,
            "Casting excludes the full exterior and protected blind bore");
          excludedVolume += at.volume();
        }
        final screw =
          parts.filter(row -> row.id == site.id)[0].component as? materia.machine.standard.SocketHeadCapScrew
          ?? throw Exception('Expected SocketHeadCapScrew for ${site.id}');
        final t = plan.document.recipe.panel.measuredThickness;
        // Straight hex-key approach uses the selected screw's full across-corners profile.
        final z0 = cavity.z - 2 * t - 45;
        final z1 = cavity.z - t - site.washerThickness - screw.spec.headHeight - 0.1;
        final driver = materia.machine.component.PartRecordings
          .evaluate(b -> b.placeFrame(b.extrude(b.polygon(materia.cad.modeling.Polygon.regular(6,
          screw.spec.socketSize),
          materia.cad.modeling.Plane.XY().offset(z0)), z1 - z0),
          F.translation(site.entry.x, site.entry.y, 0)));
        defer driver.close();
        for (id in [plan.assembly.members[0].panel.id, plan.assembly.members[1].panel.id, "cured-casting"]) {
          final row = parts.filter(row -> row.id == id)[0];
          final body = cache.posed(row.component, requirePose(id));
          defer body.close();
          check(SweptRemoval.intersectionVolume(driver,
            body) < 0.001, "Driver approach blocked by " + id);
        }
      }
      check(Math.abs(castShape.volume() + excludedVolume - cavity.width * cavity.depth * cavity.height) < 0.01,
        "Exact source exterior subtraction leaves no rectangular pocket around a crimped tail");
      final upper = plan.assembly.members[1];
      final row = parts.filter(part -> part.id == upper.panel.id)[0];
      final plate = cache.posed(row.component, requirePose(row.id));
      final sweep = SweptRemoval.sweep(plate,
        Vector(0, 0, -removal.removal.travelMm));
      plate.close();
      var heldVolume = 0.0;
      {
        defer sweep.close();
        for (site in plan.sites) {
          final screw = parts.filter(part -> part.id == site.id)[0];
          final held = cache.posed(screw.component,
            requirePose(screw.id));
          held.shape.setThreadedFaces([]);
          {
            defer held.close();
            heldVolume += SweptRemoval.intersectionVolume(sweep, held);
          }
          check(removal.releaseBeforeTranslation.contains(site.id),
            "Source fixing screw must be released before withdrawal");
        }
      }
      retainedScrewVolume = heldVolume;
      check(heldVolume > 1, "Negative control: retained positioning screw heads block plate withdrawal");
      for (id in ["south-wall", "north-wall", "west-wall", "east-wall"]) {
        check(removal.removal.removalOrder.contains(id),
          "Wall withdrawal belongs to the exact graph");
      }
    }
    final reusable = Bom();
    final permanent = Bom();
    for (row in parts) {
      if (plan.document.input.inserts.count(insert -> row.id
        == "insert-" + insert.id) == 1) {
        permanent.addComponent(row.component);
      }
      else if (row.id != "cured-casting") reusable.addComponent(row.component);
    }
    final mix = ToolingSourceCasting.fromInput(plan.document.input).massProperties().mass;
    final steps:Array<{id:String, kind:String, members:Array<String>, after:Array<String>}> = [
      {id: "cure", kind: "process-evidence-pending", members: ["cured-casting"], after: []},
      {id: "release-threads", kind: "unscrew", members: removal.releaseBeforeTranslation, after: ["cure"]}
    ];
    var previous = "release-threads";
    for (id in removal.removal.removalOrder) {
      steps.push({id: "withdraw-" + id, kind: "translate", members: [id], after: [previous]});
      previous = "withdraw-" + id;
    }
    FileAccess.writeText(out + "/fixture-plan.json", ToolingCodec.canonical(plan) + "\n");
    FileAccess.writeText(out + "/demolding-steps.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({steps: steps, geometry: removal.removal}),
      "  "));
    FileAccess.writeText(out + "/bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        permanentSockets: permanent.lines(),
        mixKg: mix,
        reusableTooling: reusable.lines()
      }),
      "  "));
    FileAccess.writeText(out + "/fixture.assembly.json", assembly.encode());
    for (member in plan.assembly.members) {
      final drawing = materia.machine.tooling.PanelDrawing.drawing(member.panel);
      FileAccess.writeText(out + "/" + member.panel.id + ".panel.json", PanelCodec.encode(member.panel));
      FileAccess.writeText(out + "/" + member.panel.id + ".svg", materia.drawing.dxf.Svg.write(drawing));
      FileAccess.writeText(out + "/" + member.panel.id + ".dxf", materia.drawing.dxf.Dxf.write(drawing));
    }
    final baseScene = AssemblyPreview.scene(assembly, "blind-socket-fixture");
    final assemblyDefinition = baseScene.assemblyDefinition;
    if (assemblyDefinition == null) throw "Missing fixture assembly definition";
    final views = SocketFixtureCad.presentation(plan, assemblyDefinition);
    var scene = withPresentation(baseScene, views, baseScene.recipeDiagnostics);
    // CAD face winding must agree with its outward normals before the renderer culls back faces.
    for (part in scene.parts) {
      for (triangle in 0...(part.indexCount / 3).toInt()) {
        final ids = [for (corner in 0...3) part.indices.getInt32((triangle * 3 + corner) * 4)];
        final a = [for (axis in 0...3) part.vertices.getDouble(ids[0] * 24 + axis * 8)];
        final b = [for (axis in 0...3) part.vertices.getDouble(ids[1] * 24 + axis * 8) - a[axis]];
        final c = [for (axis in 0...3) part.vertices.getDouble(ids[2] * 24 + axis * 8) - a[axis]];
        final normal = [b[1] * c[2] - b[2] * c[1], b[2] * c[0] - b[0] * c[2], b[0] * c[1] - b[1] * c[0]];
        for (id in ids) {
          var agreement = 0.0;
          for (axis in 0...3) agreement += normal[axis] * part.normals.getDouble(id * 24 + axis * 8);
          if (agreement < -1e-12) throw "CAD triangle winding disagrees with its normal: " + part.id;
        }
      }
    }
    check(true, "Fixture triangle winding agrees with outward shading normals");
    for (part in scene.parts) materia.project.MeshClosure.validate(part);
    check(true, "Fixture declared solids have closed consistently wound mesh boundaries");
    check(views.defaultView == "assembled" && views.views.length == 3,
      "Fixture exposes the assembled default and two inspection views");
    check(views.explode.length == assembly.components().length, "All fixture parts have presentation offsets");
    final engineering = assembly.encode();
    final bom = materia.project.CanonicalJson.write(assembly.billOfMaterials().lines());
    final cursor = materia.project.presentation.PresentationEvaluator.reset(views).withExplode(1);
    final shown = materia.project.presentation.PresentationEvaluator.evaluate(assemblyDefinition,
      assembly.solvedPoses(),
      views,
      cursor,
      "");
    for (member in assembly.components()) {
      final actual = shown.poses.get(member.id);
      final source = assembly.solvedPoses().get(member.id);
      if (actual == null || source == null) throw "Missing fixture display pose";
      var dx = 0.0;
      var dy = 0.0;
      var dz = 0.0;
      if (member.id == plan.assembly.members[0].panel.id) dz = -75;
      else if (member.id == plan.assembly.members[1].panel.id) dz = -35;
      else if (member.id == "cured-casting") {
        dx = SocketFixtureCad.cavity(plan).width + 150;
        dz = 80;
      } else if (member.id == "south-wall") dy = -100;
      else if (member.id == "north-wall") dy = 100;
      else if (member.id == "west-wall") dx = -100;
      else if (member.id == "east-wall") dx = 100;
      else if (plan.document.input.inserts.count(i -> member.id == materia.tooling.ToolingIds.derive("insert-",
        i.id)) == 1) {
        dz = 60;
      }
      else {
        dz = -70;
      }
      check(Math.abs(actual.x - source.x - dx) < 1e-8
        && Math.abs(actual.y - source.y - dy) < 1e-8 && Math.abs(actual.z - source.z - dz) < 1e-8,
        "Slider endpoint preserves the former review displacement: " + member.id);
    }
    check(assembly.encode() == engineering
      && materia.project.CanonicalJson.write(assembly.billOfMaterials().lines()) == bom,
      "Explode evaluation leaves the engineering recipe and exported BOM unchanged");
    final presentation = materia.machine.tooling.ToolingPresentation.socket(plan, scene, removal, retainedScrewVolume);
    scene = withPresentation(scene, presentation,
      ["REVIEW ONLY: nominal catalogue exterior; fixture accuracy, sealing, wall closure and casting process unqualified."]);
    check(presentation.procedures[0].steps.map(step -> step.id).join("|") == steps.map(step -> step.id).join("|"),
      "Demoulding procedure exactly follows demolding-steps.json");
    final reset = materia.project.presentation.PresentationEvaluator.reset(presentation);
    final procedureCursor = materia.project.presentation.PresentationEvaluator.PresentationCursor(reset.view,
      reset.explode,
      "screws-left-fitted", reset.step, reset.progress);
    final fingerprint = materia.project.presentation.PresentationGeometry.fingerprint(scene);
    final failed = materia.project.presentation.PresentationEvaluator.evaluate(assemblyDefinition,
      poses,
      presentation,
      procedureCursor,
      fingerprint);
    check(failed.evidence == "Failed" && failed.visibility.get(plan.assembly.members[1].panel.id) == Shown,
      "Retained screw heads show a visible Failed plate withdrawal");
    final thicker = HobberSocketFixtureSetup.document(hobber.HobberSkeleton.reference(), 0.5, 2);
    final changedPlan = InsertFixturePlanner.plate(thicker, HobberSocketFixtureSetup.options(thicker, [25, 30, 35]));
    final changedAssembly = SocketFixtureCad.assembly(changedPlan, true);
    final changedScene = AssemblyPreview.scene(changedAssembly,
      "blind-socket-fixture");
    final changedFingerprint = materia.project.presentation.PresentationGeometry.fingerprint(changedScene);
    check(changedFingerprint != fingerprint, "Changing plate thickness changes the geometry fingerprint");
    final changedDefinition = changedScene.assemblyDefinition;
    if (changedDefinition == null) throw "Missing changed fixture assembly definition";
    final stale = materia.project.presentation.PresentationEvaluator.evaluate(changedDefinition,
      changedAssembly.solvedPoses(),
      presentation,
      procedureCursor,
      changedFingerprint);
    check(stale.evidence == "Stale", "Changed plate thickness makes cached evidence Stale");
    final bytes = SceneArtifact.encode(scene);
    check(SceneArtifact.decode(bytes).parts.length == scene.parts.length, "Scene save/reopen");
    FileAccess.write(out + "/socket-fixture-assembled.mtrg", bytes);

    FileAccess.writeText(out + "/review.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "Geometry review; not fabrication release",
        assertions: assertions,
        initialExactPairs: exactPairs,
        nominalMixMassKg: mix,
        releaseBeforeWithdrawalProved: true,
        validation: validation,
        fabrication: ToolingReadiness.evaluate(validation),
        blocking: removal.removal.blocking
      }),
      "  "));
    println('Socket fixture: $assertions assertions, $exactPairs exact initial pairs; source-derived carrier and removal order exported.');
  }

  static function withPresentation(data:materia.project.SceneArtifact.SceneArtifactData,
      presentation:Null<materia.presentation.AssemblyPresentation>,
      recipeDiagnostics:Null<Array<String>>):materia.project.SceneArtifact.SceneArtifactData return {
        extensions: data.extensions,
        lengthUnit: data.lengthUnit,
        metresPerUnit: data.metresPerUnit,
        parts: data.parts,
        assemblyDefinition: data.assemblyDefinition,
        assemblyState: data.assemblyState,
        presentation: presentation,
        recipeDocument: data.recipeDocument,
        recipeDiagnostics: recipeDiagnostics,
        machining: data.machining,
        mobileBase: data.mobileBase,
        missions: data.missions,
        robotTools: data.robotTools,
        robotSensors: data.robotSensors,
        machineMotion: data.machineMotion,
        controllers: data.controllers,
        signals: data.signals,
        project: data.project,
        printing: data.printing,
        wireCutting: data.wireCutting
      };
}
