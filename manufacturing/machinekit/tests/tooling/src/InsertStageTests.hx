import cadkit.modeling.Part;
import machinekit.component.ComponentValues;
import machinekit.design.DesignInterfaces;
import machinekit.structural.CastInsert;
import machinekit.structural.InsertHoles;
import machinekit.tooling.ToolingInsertCad;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertManufacturing;
import materia.casting.InsertManufacturing.InsertManufacturingCodec;
import materia.casting.InsertSpec.InsertBodyCodec;
import materia.casting.InsertStages.InsertStage;

class InsertStageTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-6, message);
  static function rejects(fn:() -> Void, expected:String):Void {
    var error = "";
    try fn() catch (e:Exception) error = '$e';
    check(error.contains(expected), 'Expected "$expected", got "$error"');
  }
  public static function main():Void run();

  static function postCure():Void {
    var insert =
      new CastInsert(CastInsert.precastHoles(CastInsert.manufacturedValues(materia.casting.InsertMaterial.C45Bright)
      .setToken("body",
      InsertBodyCodec.encode(Primitive(Cylinder(12, 12)))),
      InsertHoles.tappedBlind(InsertHoles.metricThread(machinekit.standard.FastenerThreads.coarse(4).mating()),
      12)).setToken("role",
      materia.casting.InsertSpec.InsertRole.HatchMount));
    var steelAssembly = new machinekit.assembly.MachineAssembly();
    steelAssembly.addComponent("hatch", insert);
    check(!machinekit.structural.AssemblyDesignChecks.check(steelAssembly).hasErrors(),
      "bonded steel retains the full threaded-hole policy wall");
    var baseReceiver = InsertHoles.records(InsertHoles.through(12.2, 12))[0];
    var receiver:materia.casting.InsertHole = {
      id: "hatch-receiver",
      frame: F.fromRotationMatrix(0, 0, 50, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      diameter: baseReceiver.diameter,
      depth: baseReceiver.depth,
      extent: materia.casting.InsertHole.HoleExtent.Blind,
      thread: baseReceiver.thread,
      tapDrill: baseReceiver.tapDrill,
      threadDepth: baseReceiver.threadDepth,
      clearanceDiameter: baseReceiver.clearanceDiameter,
      counterbore: baseReceiver.counterbore,
      relief: baseReceiver.relief,
      limits: {
        policyId: "receiver-test",
        threaded: null,
        minWall: 2.5,
        minBack: 5,
        minClearance: 2.5,
        overrides: []
      }
    };
    var bonds:Array<materia.casting.PostCureBond> = [{
      insertId: "hatch",
      receiver: receiver,
      adhesive: materia.casting.CastingInput.CastingTextInput.Unresolved("Adhesive coupon")
    }];
    function values():ComponentValues return new ComponentValues().setNumber("width",
      40).setNumber("depth", 40).setNumber("height",
      50).setToken("postCureBonds",
      materia.project.CanonicalJson.write(materia.casting.PostCureBond.PostCureBonds.records(bonds)));
    var foundation = new machinekit.structural.MineralFoundation(values(),
      [],
      null,
      [{
        id: "hatch",
        purpose: materia.casting.InsertSpec.InsertRole.HatchMount,
        part: insert,
        pose: F.translation(0, 0, 40)
      }]);
    check(foundation.castingMemberIds().length == 1, "bonded steel is not a pour member");
    var raw = foundation.body.asCastGeometry(), service = foundation.body.geometry();
    near(raw.volume(), 80000, "receiver does not exist in the as-cast part");
    near(raw.volume() - service.volume(), Math.PI * 6.1 * 6.1 * 12, "receiver exists only after drilling");
    raw.close();
    service.close();
    var input = machinekit.tooling.FoundationToolingAdapter.snapshot(foundation, "bonded-source", 1);
    check(input.inserts.length == 0 && input.postCureInserts.length == 1,
      "adapter distinguishes post-cure and cast-in steel");
    var encoded = materia.tooling.ToolingCodec.encodeInput(input),
      decoded = materia.tooling.ToolingCodec.decodeInput(encoded);
    check(decoded.postCureInserts[0].bond.receiver.id == "hatch-receiver",
      "delivered source retains receiver provenance");
    var oldFormat = materia.casting.CastingRecordCodec
      .withField(materia.casting.CastingRecordCodec.parseJsonValue(encoded), "version", 24);
    rejects(() -> materia.tooling.ToolingCodec.decodeInput(materia.project.CanonicalJson.write(oldFormat)),
      "Unsupported tooling source format or version");
    var fingerprint = materia.tooling.ToolingCodec.inputFingerprint(input);
    var pc0 = decoded.postCureInserts[0], pb = pc0.bond, pr = pb.receiver;
    decoded.postCureInserts[0] = {
      insert: pc0.insert,
      bond: {
        insertId: pb.insertId,
        receiver: {
          id: pr.id,
          frame: pr.frame,
          diameter: pr.diameter,
          depth: pr.depth + 1,
          extent: pr.extent,
          thread: pr.thread,
          tapDrill: pr.tapDrill,
          threadDepth: pr.threadDepth,
          clearanceDiameter: pr.clearanceDiameter,
          counterbore: pr.counterbore,
          relief: pr.relief,
          limits: pr.limits
        },
        adhesive: pb.adhesive
      }
    };
    check(materia.tooling.ToolingCodec.inputFingerprint(decoded) != fingerprint,
      "receiver machining dimensions enter the fingerprint");
    var checks = materia.tooling.casting.InsertQualifications.postCure(input);
    check(checks.count(check -> check.rule == "tooling.insert.post-cure-bond"
      && check.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending) == 1,
      "adhesive input blocks all bonded installations once");
    var saved = machinekit.assembly.MachineAssembly.decode(foundation.encode());
    var casting = cast(saved.components().filter(row -> row.id
      == "casting")[0].component, machinekit.structural.MineralCasting);
    check(casting.postCureBonds()[0].receiver.depth == 12, "portable assembly retains the post-cure source holes");
    rejects(() -> new machinekit.structural.MineralFoundation(values(), []),
      "receivers and insert placements must agree");
    function receiverAt(x:Float):materia.casting.InsertHole {
      var rf = receiver.frame;
      return {
        id: receiver.id,
        frame: new AssemblyFrame(x, rf.y, rf.z, rf.qx, rf.qy, rf.qz, rf.qw),
        diameter: receiver.diameter,
        depth: receiver.depth,
        extent: receiver.extent,
        thread: receiver.thread,
        tapDrill: receiver.tapDrill,
        threadDepth: receiver.threadDepth,
        clearanceDiameter: receiver.clearanceDiameter,
        counterbore: receiver.counterbore,
        relief: receiver.relief,
        limits: receiver.limits
      };
    }
    bonds = [{
      insertId: bonds[0].insertId,
      receiver: receiverAt(15),
      adhesive: bonds[0].adhesive
    }];
    rejects(() -> new machinekit.structural.MineralFoundation(values(),
      [],
      null,
      [{
        id: "hatch",
        purpose: materia.casting.InsertSpec.InsertRole.HatchMount,
        part: insert,
        pose: F.translation(15, 0, 40)
      }]),
      "breaks into a cavity or outside the casting");
    bonds = [{
      insertId: bonds[0].insertId,
      receiver: receiverAt(13),
      adhesive: bonds[0].adhesive
    }];
    rejects(() -> new machinekit.structural.MineralFoundation(values(),
      [],
      null,
      [{
        id: "hatch",
        purpose: materia.casting.InsertSpec.InsertRole.HatchMount,
        part: insert,
        pose: F.translation(13, 0, 40)
      }]),
      "declared radial wall");
  }

  public static function run():Void {
    postCure();
    var pattern =
      InsertHoles.tappedBlind(InsertHoles.metricThread(machinekit.standard.FastenerThreads.coarse(6).mating()),
      20);
    var holes = InsertHoles.records(pattern), h0 = holes[0], h0f = h0.frame;
    var first:materia.casting.InsertHole = {
      id: "pre",
      frame: new AssemblyFrame(-12, h0f.y, h0f.z, h0f.qx, h0f.qy, h0f.qz, h0f.qw),
      diameter: h0.diameter,
      depth: h0.depth,
      extent: h0.extent,
      thread: h0.thread,
      tapDrill: h0.tapDrill,
      threadDepth: h0.threadDepth,
      clearanceDiameter: h0.clearanceDiameter,
      counterbore: h0.counterbore,
      relief: h0.relief,
      limits: h0.limits
    };
    holes[0] = first;
    var s0 = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([first]))[0],
      s0f = s0.frame;
    var second:materia.casting.InsertHole = {
      id: "post",
      frame: new AssemblyFrame(12, s0f.y, s0f.z, s0f.qx, s0f.qy, s0f.qz, s0f.qw),
      diameter: s0.diameter,
      depth: s0.depth,
      extent: s0.extent,
      thread: s0.thread,
      tapDrill: s0.tapDrill,
      threadDepth: s0.threadDepth,
      clearanceDiameter: s0.clearanceDiameter,
      counterbore: s0.counterbore,
      relief: s0.relief,
      limits: s0.limits
    };
    holes.push(second);
    var material =
      materia.casting.InsertMaterial.InsertMaterials.specification(materia.casting.InsertMaterial.C45Bright);
    var baseMfg = InsertManufacturingCodec.draft(material);
    var manufacturing:InsertManufacturing = {
      material: baseMfg.material,
      blank: baseMfg.blank,
      holeRoutes: [
        {holeId: "pre", route: InsertHoleRoute.BeforeCasting},
        {holeId: "post", route: InsertHoleRoute.TransferAfterCasting}
      ],
      mountingRequirements: baseMfg.mountingRequirements,
      inspections: baseMfg.inspections,
      processReference: baseMfg.processReference
    };
    var values = CastInsert.boxValues(50,
      40, 20).setToken("role", materia.casting.InsertSpec.InsertRole.GenericMount).setToken("holes",
      InsertHoles.fromNeutral(holes)).setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec
      .record(materia.casting.InsertOrigin.Fabricated(manufacturing))));
    var source = new CastInsert(values), spec = source.insertSpec();
    var input:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
      id: "staged-insert",
      body: spec.body,
      holes: spec.holes,
      origin: spec.origin,
      anchorage: spec.anchorage,
      interfaces: spec.interfaces,
      material: source.insertMaterial(),
      pose: F.identity(),
      role: materia.casting.InsertSpec.InsertRole.GenericMount,
      label: "stage test",
      positionTolerance: 0.01,
      finish: materia.casting.InsertSpec.InsertFinish.AsSupplied
    };
    var raw = ToolingInsertCad.component(input), service = ToolingInsertCad.serviceComponent(input);
    check(raw.buildStage() == InsertStage.BeforeCasting && service.buildStage() == InsertStage.Service,
      "geometry stage is explicit");
    var rawFacet = DesignInterfaces.of(raw), serviceFacet = DesignInterfaces.of(service);
    if (rawFacet == null) throw "Missing pre-cast physical interfaces";
    if (serviceFacet == null) throw "Missing service interfaces";
    check(rawFacet.holes.length == 1 && rawFacet.holes[0].id == "pre",
      "pre-cast physical interface facet contains only its actual hole");
    check(serviceFacet.holes.length == 2 && raw.insertSpec().holes.length == 2,
      "full source design survives the pre-cast view without phantom physical interfaces");
    var drawing = machinekit.tooling.InsertDrawing.review(input).drawing, entries = 0, serviceNote = false;
    for (entity in drawing.entities()) {
      switch entity {
        case Curve(layer, segment):
          if (drawingkit.dxf.Drawing2D.layerName(layer) == "HOLE_ENTRY") {
            entries++;
            near(segment.arcCenter().x, -12, "raw drawing entry follows the pre-cast hole position");
          }
        case Label(_, _, _, text):
          if (text.indexOf("post datum offsets XYZ=37,20,20 ") == 0) serviceNote = true;
      }
    }
    check(entries == 2 && serviceNote, "raw drawings omit the future bore while retaining its service schedule");
    var assembly = new machinekit.assembly.MachineAssembly();
    assembly.addComponent("blank", raw);
    var restored = machinekit.assembly.MachineAssembly.decode(assembly.encode());
    var restoredPart = cast(restored.components()[0].component, CastInsert);
    var restoredFacet = DesignInterfaces.of(restoredPart);
    if (restoredFacet == null) throw "Missing restored pre-cast interfaces";
    check(restoredPart.buildStage() == InsertStage.BeforeCasting && restoredFacet.holes.length == 1,
      "portable assembly reconstruction retains the physical manufacturing stage");
    var stockValues = values.copy().setToken("body",
      InsertBodyCodec.encode(Primitive(Box(50, 40, 21)))).setToken("interfaces",
      materia.project.CanonicalJson.write(materia.casting.InterfaceRequirement.InterfaceRequirements.records([{
        id: "finished-top",
        geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(0, 0, 20)),
        route: materia.casting.InterfaceRequirement.InterfaceRoute.Ground,
        allowanceMm: 1,
        finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
        permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.Ground],
        positionToleranceMm: 0.01,
        datumReference: "primary",
        relationshipIds: []
      }])));
    var finished = new CastInsert(stockValues);
    var unfinished = new CastInsert(stockValues.copy().setToken("buildStage", InsertStage.BeforeCasting));
    near(finished.connector("top").frame.z, 20, "service top connector lies on the finished steel");
    near(unfinished.connector("top").frame.z, 21, "pre-cast top connector lies on the raw stock");
    var interfaces = DesignInterfaces.of(unfinished);
    if (interfaces == null) throw "Missing unfinished design interfaces";
    var rawStockHoles = InsertHoles.copy(interfaces);
    near(rawStockHoles[0].frame.z, 21, "pre-cast drilling starts on the raw stock surface");
    near(rawStockHoles[0].frame.z - rawStockHoles[0].depth,
      first.frame.z - first.depth,
      "extending drilling through stock preserves the finished blind bottom");
    near(rawStockHoles[0].frame.z - materia.casting.InsertHole.InsertHoleCodec.threadDepth(rawStockHoles[0]),
      first.frame.z - materia.casting.InsertHole.InsertHoleCodec.threadDepth(first),
      "extending tapping through stock preserves usable service thread");
    var stockInput:materia.tooling.casting.CastingToolingInput.CastingToolingInsert = {
      id: input.id,
      body: finished.insertSpec().body,
      holes: finished.insertSpec().holes,
      origin: finished.insertSpec().origin,
      anchorage: finished.insertSpec().anchorage,
      interfaces: finished.insertSpec().interfaces,
      material: input.material,
      pose: input.pose,
      role: input.role,
      label: input.label,
      positionTolerance: input.positionTolerance,
      finish: input.finish
    };
    var rawSchedule = false;
    for (entity in machinekit.tooling.InsertDrawing.review(stockInput).drawing.entities()) {
      if (entity is Label(_, _, _,
        text)) {
        if (text.indexOf("pre PRE-CAST machining entry XYZ=-12,0,21 / drill depth=" + rawStockHoles[0].depth)
          == 0) {
          rawSchedule = true;
        }
      }
    }
    check(rawSchedule,
      "raw manufacturing drawing gives the extended machining entry and depth, not only service dimensions");
    var owned:Array<Part> = [];
    {
      defer {
        for (part in owned) part.close();
      }
      var rawStock = unfinished.geometry();
      owned.push(rawStock);
      var finishedSteel = finished.geometry();
      owned.push(finishedSteel);
      var baseline = source.geometry();
      owned.push(baseline);
      var finishedExtra = finishedSteel.subtractAll([baseline]);
      owned.push(finishedExtra);
      var baselineExtra = baseline.subtractAll([finishedSteel]);
      owned.push(baselineExtra);
      near(finishedExtra.volume() + baselineExtra.volume(),
        0,
        "finished steel and finished blind holes match the exact no-stock source by symmetric difference");
      check(rawStock.volume() > finishedSteel.volume(), "raw physical steel retains stock until finishing");
      var a = raw.geometry();
      owned.push(a);
      var b = service.geometry();
      owned.push(b);
      var original = source.geometry();
      owned.push(original);
      check(a.valid() && b.valid() && a.volume() > b.volume(),
        "post-cast drilling removes material only in service geometry");
      var difference = original.subtractAll([b]);
      owned.push(difference);
      var reverse = b.subtractAll([original]);
      owned.push(reverse);
      near(difference.volume() + reverse.volume(),
        0,
        "service geometry equals the complete source CAD by symmetric difference");
      var saved = restoredPart.geometry();
      owned.push(saved);
      var savedDifference = saved.subtractAll([a]);
      owned.push(savedDifference);
      var savedReverse = a.subtractAll([saved]);
      owned.push(savedReverse);
      near(savedDifference.volume() + savedReverse.volume(),
        0,
        "restored pre-cast CAD equals original by symmetric difference");
      var postWitness = machinekit.component.PartRecordings.evaluate(doc -> doc.cylinderZ(1, 18, 19, 12, 0));
      owned.push(postWitness);
      var preWitness = machinekit.component.PartRecordings.evaluate(doc -> doc.cylinderZ(1, 18, 19, -12, 0));
      owned.push(preWitness);
      var postRaw = a.intersect(postWitness);
      owned.push(postRaw);
      var postService = b.intersect(postWitness);
      owned.push(postService);
      var preRaw = a.intersect(preWitness);
      owned.push(preRaw);
      near(postRaw.volume(), postWitness.volume(), "future bore is solid steel during casting at its actual location");
      near(postService.volume(), 0, "future bore exists after drilling in service");
      near(preRaw.volume(), 0, "declared pre-cast bore already exists at its own location");
    }
    var foundation = new machinekit.structural.MineralFoundation(new ComponentValues().setNumber("width",
      100).setNumber("depth", 80).setNumber("height", 100),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: raw,
        pose: F.translation(0, 0, 80),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      }]);
    rejects(() -> machinekit.tooling.FoundationToolingAdapter.snapshot(foundation, "wrong-stage", 1),
      "Foundation design requires a service-stage insert");
    println('InsertStageTests: $assertions assertions passed');
  }
}
