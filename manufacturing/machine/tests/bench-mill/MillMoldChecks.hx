import materia.cad.modeling.Vector;
import materia.casting.BoxAlgebra;
import materia.machine.assembly.PosedParts;
import materia.machine.tooling.CastingMoldCad;
import materia.machine.tooling.SweptRemoval;
import materia.machine.tooling.ToolingVolume;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.MoldCores;
import materia.tooling.process.OrthogonalSections.SectionAxis;

/** Real mill acceptance cases; source CAD is an independent reference to the planner. */
class MillMoldChecks {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function rejects(fn:() -> Void, label:String):Void {
    var failed = false;
    try fn() catch (e:Exception) {
      failed = true;
      println("Expected mold rejection: " + '$e');
    }
    check(failed, label);
  }

  static function equivalent(frame:BenchMillFrame, p:CastingMoldPlan):Void {
    final cache = PosedParts();
    defer cache.close();
    final original = cache.posed(frame.base.body, p.document.setup.sourceToMold);
    final rebuilt = CastingMoldCad.reconstructed(p);
    final a = original.subtractAll([rebuilt]);
    final b = rebuilt.subtractAll([original]);
    check(a.volume() + b.volume() < 1e-3, "actual foundation CAD symmetric difference");
    a.close();
    b.close();
    rebuilt.close();
    original.close();
  }

  static function junctionGeometry(frame:BenchMillFrame, p:CastingMoldPlan):Void {
    final support = materia.tooling.casting.CastingBoxSupport.check(p.document.input, "process.junction.box-geometry");
    if (support.any(item -> item.status
      == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported)) {
      for (insert in p.document.input.inserts) {
        if (insert.anchorage is Bolted(_, _)) {
          check(support.count(item -> item.affectedIds.contains(insert.id)
            && item.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
            "box-only junction check reports the exact anchor owner: " + insert.id);
        }
      }
      return;
    }

    final boundaries:Array<materia.tooling.process.FillAnalysis.FillBoundary> =
      [for (feature in p.document.input.features) {
        id: feature.id, box: CastingMoldPlanner.featureBox(p.document, feature)
      }];
    final resin = BoxAlgebra.subtract([p.envelope], [for (boundary in boundaries) boundary.box]);
    final report = materia.tooling.process.JunctionThickness.analyze(p.document.input.id,
      CastingMoldPlanner.fingerprint(p),
      resin,
      boundaries);
    check(report.converged, "actual mill junction diameter reaches its declared numerical tolerance");
    final owned:Array<materia.cad.modeling.Part> = [];
    defer {
      for (part in owned) {
        if (!part.shape.isClosed()) part.close();
      }
    }
    final cache = PosedParts();
    defer cache.close();
    final source = cache.posed(frame.base.body, p.document.setup.sourceToMold);
    owned.push(source);
    var area = 0.0;
    for (face in report.faces) {
      final b = face.region;
      area += if (face.axis
        == SectionAxis.X) b.depth * b.height else if (face.axis == SectionAxis.Y) b.width * b.height
        else b.width * b.depth;
    }
    check(Math.abs(area - source.shape.area()) < 1e-3,
      "mill exposed rectangles agree with actual foundation BREP area");
    for (extra in [-1e-5, 0.05]) {
      final ball = materia.cad.modeling.Part(materia.cad.Shape.sphere((extra
        < 0 ? report.lowerDiameterMm : report.upperDiameterMm) / 2 + extra));
      owned.push(ball);
      final placed = ball.translated(Vector(report.witness.x, report.witness.y, report.witness.z));
      owned.push(placed);
      final outside = placed.subtract(source);
      owned.push(outside);
      check(extra < 0 ? outside.volume() < 1e-3 : outside.volume() > 1e-3,
        extra < 0 ? "mill witness sphere lies inside actual foundation CAD"
        : "enlarged mill witness crosses actual foundation CAD");
    }
  }

  /** Real column source on the shared planner, without a kit export. */
  public static function columnPlan(frame:BenchMillFrame):Void {
    var count = 0;
    function verify(ok:Bool, message:String):Void {
      count++;
      if (!ok) throw message;
    }
    final plan = CastingMoldCad.plan(MillMoldSetup.document(frame, CastingShopRecipe.BOARD_THICKNESS_MM, Column),
      MillMoldSetup.options(frame, Column));
    for (source in plan.document.input.features) {
      if (source.kind
        != materia.casting.CastingFeature.CastingFeatureKind.InsertRecess) {
        final id = source.id;
        final records = plan.features.filter(feature -> feature.featureId == id);
        verify(records.length == 1 && records[0].kind == FeatureToolingKind.EPSFeature,
          "Column source cavity uses declared sacrificial EPS: " + id);
        verify(!plan.formers.any(former -> former.featureIds.contains(id)),
          "Deep cavity needs no unbuildable rigid former: " + id);
        verify(plan.cores.any(core -> records[0].memberIds.contains(core.id)),
          "Deep cavity has physical EPS stock: " + id);
      }
    }
    verify(plan.formers.length == 0, "Every deep column cavity has the declared sacrificial construction route");
    verify(!plan.validation.any(record -> record.rule == "tooling.feature.box-geometry"
      && record.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported),
      "Column curved step cavities have exact supported tooling");
    final source = CastingMoldCad.source(plan);
    final reconstructed = CastingMoldCad.reconstructed(plan);
    var missing:Null<materia.cad.modeling.Part> = null;
    var extra:Null<materia.cad.modeling.Part> = null;
    try {
      missing = source.subtract(reconstructed);
      extra = reconstructed.subtract(source);
      verify(missing.volume() + extra.volume() < 1e-5, "Stepped column mold reconstructs the exact source resin");
    } catch (error:Exception) {
      extra?.close();
      missing?.close();
      reconstructed.close();
      source.close();
      throw error;
    }
    extra.close();
    missing.close();
    reconstructed.close();
    source.close();
    for (record in CastingMoldCad.corePanelFit(plan)) {
      verify(record.status
        == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass,
        record.message);
    }
    println('Column mold plan: $count assertions passed');
  }

  public static function run(frame:BenchMillFrame,
      p:CastingMoldPlan,
      report:materia.machine.tooling.CastingMoldCad.CastingMoldReview):Void {
    check(p.cores.length == 10 && p.fixtures.length == 12, "actual mill pocket and insert inventory");
    check(p.features.length == p.document.input.features.length && p.features.length == 31,
      "every full-frame feature classified");
    for (name in ["reconstruction", "coverage", "assembly-graph", "demolding-graph"]) {
      check(report.validation.count(v -> v.rule == "tooling.cad." + name && v.status == "pass") == 1,
        "CAD review owns its " + name + " evidence");
    }
    var missingContext = "";
    try materia.machine.tooling.FoundationToolingAdapter.castingReview(frame.base,
      p.document) catch (error:Exception) missingContext = '$error';
    check(missingContext.contains("Foundation casting review source differs from document"),
      "design review cannot silently trust the mold document's assembly context");
    final design = materia.machine.tooling.FoundationToolingAdapter.castingReview(frame.base,
      p.document,
      MillMoldSetup.input(frame).interfaceContext);
    check(design.validation.length > 0 && design.metrics.liftingPointCount
      == p.document.input.inserts.count(i -> i.role == materia.casting.InsertSpec.InsertRole.LiftingMount),
      "source-level design metrics map into foundation integrity");
    check(report.symmetricDifferenceMm3 < 1e-3 && !report.fabrication.ready,
      "review geometry passes without fabricating readiness");
    final rowGroups = report.assemblyGroups.filter(group -> group.members.any(id -> p.cores.count(core -> core.id
      == id) == 1));
    check(rowGroups.length == 2 && report.permanentGroups.length == 3,
      "two shared row fixtures and the bed-attached closures");
    final anchored = p.document.input.inserts.filter(insert -> switch insert.anchorage {
      case Bolted(_, _):
        true;
      default:
        false;
    });
    check(report.assemblyGroups.length == rowGroups.length + anchored.length,
      "each anchored insert has its own rigid insertion group alongside the core rows");
    final first = report.assembly.assemblyOrder[0];
    check(first == "bed"
      || report.permanentGroups.count(group -> group.id == first && group.members.contains("bed")) == 1,
      "the bed, with its cured closures, installs first");
    check(!p.changeRequests.any(c -> c.kind == "lifting-points"),
      "source lifting connections clear their design request");
    check(p.validation.count(check -> check.rule == "tooling.handling.flip" && check.status == "pending") == 1,
      "rigging and flip evidence remain pending independently");
    check(p.options.precision.length == p.document.input.inserts.length
      && p.options.foundationJointProcesses.length == 0,
      "process choices cover the source while the joint compound and cure evidence stay unresolved");
    check(!p.changeRequests.any(request -> request.kind
      == materia.tooling.casting.CastingMoldPlan.DesignChangeKind.FoundationJointDefinition),
      "the declared source joint clears its definition request");
    final rawWithoutJoint = materia.tooling.ToolingCodec.copyInput(p.document.input);
    final origContext = rawWithoutJoint.interfaceContext;
    if (origContext == null) throw "Mill source joint requires assembly context";
    final withoutJoint:materia.tooling.casting.CastingToolingInput = {
      id: rawWithoutJoint.id,
      revision: rawWithoutJoint.revision,
      lengthUnit: rawWithoutJoint.lengthUnit,
      datumScheme: rawWithoutJoint.datumScheme,
      interfaceContext: {
        bodyMember: origContext.bodyMember,
        inserts: origContext.inserts,
        relationships: origContext.relationships,
        sources: origContext.sources,
        foundationJoints: [],
        jointSources: {bodies: [], inserts: [], screws: []}
      },
      interfaces: rawWithoutJoint.interfaces,
      envelope: rawWithoutJoint.envelope,
      features: rawWithoutJoint.features,
      postCureInserts: rawWithoutJoint.postCureInserts,
      inserts: rawWithoutJoint.inserts,
      liftingPoints: rawWithoutJoint.liftingPoints
    };
    final missingJoint = materia.tooling.casting.FoundationJointQualification.missingSource(withoutJoint);
    check(missingJoint != null && missingJoint.affectedIds.length == 4,
      "removing the source joint restores the four mounting-interface requests");
    check(!p.formers.any(former -> former.volume.id.startsWith("bed-backing-")),
      "rebated steel receivers remove the backing sliver formers");
    check(!p.changeRequests.any(request -> request.kind
      == materia.tooling.casting.CastingMoldPlan.DesignChangeKind.InterfaceAllowance),
      "explicit finishing stock clears the source allowance requests");

    equivalent(frame, p);
    junctionGeometry(frame, p);
    for (c in p.cores.filter(c -> c.support.kind == materia.tooling.casting.CoreSupport.CoreSupportKind.Bridge)) {
      check(c.layers.length > 0, "every bridge core has wire-cut stock");
      for (layer in c.layers) {
        check(layer.block.width <= p.document.recipe.core.width
          && layer.block.depth <= p.document.recipe.core.depth && layer.block.height <= p.document.recipe.core.height,
          "EPS layers fit the declared stock dimensions");
      }
      MoldCores.singleBox(MoldCores.layerRegion(c.layers[0]), c.id);
      final last = MoldCores.singleBox(MoldCores.layerRegion(c.layers[c.layers.length - 1]), c.id);
      final cavity = MoldCores.singleBox(c.cavity, c.id);
      check(Math.abs(last.z + last.height + c.support.adhesiveThickness - cavity.z - cavity.height) < 1e-7,
        "glue line included in foam height");
      for (index in 1...c.layers.length) {
        final before = MoldCores.singleBox(MoldCores.layerRegion(c.layers[index - 1]), c.id);
        final after = MoldCores.singleBox(MoldCores.layerRegion(c.layers[index]), c.id);
        check(Math.abs(after.z - before.z - before.height - c.support.adhesiveThickness) < 1e-7,
          "interlayer glue line included");
      }
    }
    for (f in p.formers) {
      final solid = ToolingVolume.geometryOf(f.volume);
      check(solid.valid() && solid.shape.subshapeCount(CadKit.ShapeKind.Solid) == 1,
        "each former is one physical connected solid");
      solid.close();
    }
    check(p.cores.count(c -> c.support.registrationProfiles.length == 1) == 4,
      "all access EPS cores retain exact router-relief sealing profiles");
    final mismatched = CastingMoldPlanner.plan(p.document, p.options);
    final profiled = mismatched.cores.filter(c -> c.support.registrationProfiles.length > 0)[0];
    final rp0 = profiled.support.registrationProfiles[0];
    profiled.support.registrationProfiles[0] = {
      panelId: rp0.panelId,
      operationId: rp0.operationId,
      contour: rp0.contour,
      pose: rp0.pose,
      depth: rp0.depth + 1,
      subtract: rp0.subtract
    };
    rejects(() -> CastingMoldPlanner.validate(mismatched), "former sealing profile must match panel operation");
    check(p.changeRequests.count(c -> c.kind == "release-alternative")
      == materia.tooling.casting.CastingStrategies.resolve(p.document).count(f -> f.strategy
      == "reusable-former") + p.formers.count(f -> f.featureIds.length == 0),
      "every zero-draft rigid feature has a release decision");
    check(p.validation.count(v -> v.rule.startsWith("tooling.fixture.attachment."))
      == p.fixtures.count(fixture -> MoldFixtures.volumes(fixture).length > 0),
      "fixture attachments are tooling pending records");
    check(!p.changeRequests.any(c -> c.kind == "fixture-attachment"),
      "tool-only fixture attachments are not casting changes");
    check(report.handling.castingMassKg > 0
      && report.demoldingSteps[report.demoldingSteps.length - 1].kind == "flip-to-service",
      "mass/CoM and flip appear in demolding sequence");
    for (corner in ["LeftFront", "LeftRear", "RightFront", "RightRear"]) {
      final stems = p.document.input.features.filter(feature -> feature.id == "foot-stem-" + corner);
      check(stems.length == 1 && stems[0].geometry.pose.z + materia.casting.CastingFeature.CastingGeometrySolids
        .height(stems[0].geometry.solid) == frame.casting.footAccessFloor,
        "foot stem ends at its authored access-floor contact");
    }

    final sourceFixings = [for (fixture in p.fixtures) for (fixing in fixture.fixings) fixing];
    check(sourceFixings.length == 8, "column anchors and lifting connections get source-thread fixture screws");
    for (fixture in p.fixtures) {
      for (fixing in fixture.fixings) {
        final insert = p.document.input.inserts.filter(i -> i.id == fixture.insertId)[0];
        final hole = insert.holes.filter(h -> h.id == fixing.sourceHoleId)[0];
        final penetration = materia.tooling.casting.CastingMoldPlan.MoldOpenings.records(p,
          fixture.insertId).filter(pen -> pen.sourceHoleId == hole.id)[0];
        check(hole.thread != null && hole.extent == materia.casting.InsertHole.HoleExtent.Blind
          && penetration.plug == null
          && fixing.engagement + materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minTipGap <= hole.depth
          + 1e-7 && materia.casting.InsertSpec.InsertBodyCodec.height(insert.body) - hole.depth >= hole.limits.minBack,
          "source fixing preserves the blind C45 back wall and has no buried plug");
      }
    }
    for (f in p.fixtures.filter(fixture -> MoldFixtures.volumes(fixture).length > 0)) {
      final volume = MoldFixtures.datum(f);
      check(p.seals.count(seal -> seal.volume.id == "receiver-seal-" + volume.id
        && seal.insertId == f.insertId) == 1,
        "datum receiver relief has its actual cured closure");
      final datum = ToolingVolume.geometryOf(volume);
      check(datum.valid() && datum.solidCount() == 1, "bored datum support remains one valid connected solid");
      datum.close();
      check(MoldFixtures.lateral(f).baselineMm >= p.document.recipe.hardware.fixturePinSpacing
        && MoldFixtures.datum(f).cuts.length >= 2,
        "fixture has pin/slot and clearance-only fixing cuts");
      check(materia.tooling.casting.CastingMoldPlan.MoldOpenings.records(p, f.insertId).length == 2 + f.fixings.length,
        "fixture bed cuts have explicit sealing face records");
    }
    for (f in p.fixtures.filter(fixture -> MoldFixtures.volumes(fixture).length > 0)) {
      for (id in [MoldFixtures.lateral(f).primaryId, MoldFixtures.lateral(f).secondaryId]) {
        check(report.demolding.removalOrder.indexOf(id)
          < report.demolding.removalOrder.indexOf(MoldFixtures.datum(f).id),
          "through-bed pins withdraw before datum supports");
        check(Math.abs(MoldFixtures.withdrawal(f).x) < 0.9
          || report.assembly.assemblyOrder.indexOf(MoldFixtures.datum(f).id)
          < report.assembly.assemblyOrder.indexOf(id),
          "datum supports seat before pins enter from below");
      }
    }
    final savedAssembly = CastingMoldCad.assembly(p).encode();
    final moldRegistry = materia.machine.milling.MillingComponents.registry();
    materia.machine.tooling.ToolingComponents.register(moldRegistry);
    final restoredAssembly = materia.machine.assembly.MachineAssembly.decode(savedAssembly, moldRegistry);
    restoredAssembly.validate();
    check(restoredAssembly.encode() == savedAssembly, "full hardware assembly round-trips within connector limits");
    var unknown = "";
    try {
      final invalid = materia.tooling.ToolingCodec.copyInput(p.document.input);
      final f0 = invalid.features[0];
      invalid.features[0] = {
        id: f0.id,
        kind: cast("future-feature", materia.casting.CastingFeature.CastingFeatureKind),
        geometry: f0.geometry,
        openings: f0.openings,
        draft: f0.draft,
        cornerRadius: f0.cornerRadius,
        owner: f0.owner,
        adjustable: f0.adjustable
      };
      materia.tooling.ToolingCodec.copyInput(invalid);
    } catch (e:Exception) {
      unknown = '$e';
    }
    check(unknown.contains("Unknown casting feature kind"), "unknown feature kinds cannot inherit a strategy");
    final permuted = p.document.input.features.copy();
    permuted.reverse();
    final strategies = materia.tooling.casting.CastingStrategies.resolve(p.document);
    check(materia.tooling.ToolingCodec.canonical(CastingMoldPlanner.ownershipOrder(permuted,
      strategies))
      == materia.tooling.ToolingCodec.canonical(CastingMoldPlanner.ownershipOrder(p.document.input.features,
      strategies)),
      "raw feature permutation preserves the actual ownership ordering before codec sorting");
    final unsupported = materia.tooling.ToolingCodec.copy(p.document);
    final unsupportedStrategies = materia.tooling.casting.CastingStrategies.resolve(unsupported);
    final unsupportedChoice = unsupportedStrategies[0];
    final unsupportedStrategy = materia.tooling.casting.CastingSetup.CoreStrategy.Unsupported;
    final unsupportedKind = unsupported.input.features.filter(feature -> feature.id
      == unsupportedChoice.featureId)[0].kind;
    for (i in 0...unsupported.recipe.featureRules.length) {
      final rule = unsupported.recipe.featureRules[i];
      if (rule.kind == unsupportedKind) {
        unsupported.recipe.featureRules[i] = {
          kind: rule.kind,
          opening: rule.opening,
          strategy: unsupportedStrategy,
          priority: rule.priority,
          preferredAxis: rule.preferredAxis,
          useEPSAboveBoardThickness: rule.useEPSAboveBoardThickness
        };
      }
    }
    final partial = CastingMoldPlanner.plan(unsupported, p.options);
    final assessment = CastingMoldCad.assess(partial);
    check(assessment.geometry == null && assessment.diagnostics.hasErrors() && !partial.fabrication.ready,
      "unsupported feature reports through shared Diagnostics without CAD fabrication claims");
    final maskCache = PosedParts();
    defer maskCache.close();
    for (i in p.document.input.inserts) {
      final steel = CastingMoldCad.steel(p, i.id);
      for (protection in p.fixtures.filter(f -> f.insertId == i.id)[0].boreMasks) {
        final hole = i.holes.filter(h -> h.id == protection.sourceHoleId)[0];
        final hardware = p.hardware.filter(h -> h.id == protection.hardwareId)[0];
        final world = maskCache.posed(materia.machine.tooling.ToolingPin.boreMask(hole), hardware.pose);
        final overlap = steel.intersect(world);
        check(overlap.volume() < 1e-5, "each bore mask follows its actual source hole and frame");
        overlap.close();
        world.close();
      }
      steel.close();
    }
    final changed = CastingMoldPlanner.plan(MillMoldSetup.document(frame, 17.8), MillMoldSetup.options(frame));
    check(CastingMoldPlanner.fingerprint(changed) != CastingMoldPlanner.fingerprint(p),
      "measured stock invalidates package");
    equivalent(frame, changed);
    final bare = BenchMillFrame.create(frame.layout, null, null, frame.casting);
    final simple = CastingMoldPlanner.plan(MillMoldSetup.document(bare),
      MillMoldSetup.options(bare));
    check(simple.features.length < p.features.length
      && p.features.count(f -> f.featureId == "rear-y-drive-seat") == 1,
      "optional XY interfaces come from full source instance");
    equivalent(bare, simple);
    var restored = CastingMoldPlanner.plan(p.document, p.options);
    restored.openings.pop();
    rejects(() -> CastingMoldPlanner.validate(restored), "unclassified contact opening");
    restored = CastingMoldPlanner.plan(p.document, p.options);
    final c0 = restored.cores[0];
    final smaller = MoldCores.singleBox(c0.cavity, c0.id);
    restored.cores[0] = {
      id: c0.id,
      featureId: c0.featureId,
      cavity: materia.tooling.casting.MoldRegions.box({
        x: smaller.x,
        y: smaller.y,
        z: smaller.z,
        width: smaller.width,
        depth: smaller.depth,
        height: smaller.height - 2
      }),
      foamEnvelope: c0.foamEnvelope,
      layers: c0.layers,
      coveringThickness: c0.coveringThickness,
      support: c0.support
    };
    rejects(() -> CastingMoldCad.review(restored), "missing pocket geometry");
    restored = CastingMoldPlanner.plan(p.document, p.options);
    final datum0 = MoldFixtures.datum(restored.fixtures[0]);
    final piece0 = datum0.pieces[0];
    datum0.pieces[0] = {
      x: piece0.x,
      y: piece0.y,
      z: piece0.z + 30,
      width: piece0.width,
      depth: piece0.depth,
      height: piece0.height
    };
    rejects(() -> CastingMoldCad.review(restored), "displaced insert datum fixture");
    final core = p.cores.filter(c -> c.featureId.startsWith("foot-access-"))[0];
    final direction = MoldCores.withdrawal(core, p.panels.members.concat(p.supportPanels));
    final access = materia.machine.structural.CastingRegionCad.part(core.cavity);
    final castingPart = CastingMoldCad.source(p);
    rejects(() -> SweptRemoval.analyze([
      {id: core.id, part: access, direction: Vector(-direction.x, -direction.y, -direction.z)},
      {id: "casting", part: castingPart, direction: Vector(0, 0, 1)}
    ]),
      "inward foot access tooling trapped against actual casting");
    access.close();
    castingPart.close();
    final review = report;
    final memberIds = [for (m in CastingMoldCad.assembly(p).components()) m.id];
    final playback = materia.machine.tooling.MoldPlayback.frames(p, review, memberIds);
    final install = playback.filter(f -> f.phase == materia.machine.tooling.MoldPlayback.MoldPlaybackPhase.Assembly);
    final demold = playback.filter(f -> f.phase == materia.machine.tooling.MoldPlayback.MoldPlaybackPhase.Demolding);
    check(install.length == review.assemblyPlan.steps.length, "one playback snapshot per planned assembly operation");
    for (i in 0...review.assemblyPlan.steps.length) {
      check(install[i].stepId == review.assemblyPlan.steps[i].id,
        "playback preserves the manufacturing assembly plan");
    }
    check(demold.length == review.demoldingSteps.length,
      "playback uses the actual demolding steps including release/flip");
    check(install[install.length - 1].visibleMemberIds.length == memberIds.length,
      "final installation snapshot contains every hardware component");
    check(demold[demold.length - 1].visibleMemberIds.join(",") == "cured-casting",
      "final scene retains the released casting");
    check(demold[demold.length - 1].status == review.demoldingSteps[review.demoldingSteps.length - 1].status,
      "pending lift qualification stays visible in playback");
    memberIds.reverse();
    check(materia.tooling.ToolingCodec.canonical(playback)
      == materia.tooling.ToolingCodec.canonical(materia.machine.tooling.MoldPlayback.frames(p,
      review,
      memberIds)),
      "playback deterministic under member permutation");
    final staleReview:materia.machine.tooling.CastingMoldCad.CastingMoldReview = {
      fingerprint: "stale",
      handling: review.handling,
      demoldingSteps: review.demoldingSteps,
      assemblyPlan: review.assemblyPlan,
      symmetricDifferenceMm3: review.symmetricDifferenceMm3,
      sourceVolumeMm3: review.sourceVolumeMm3,
      reconstructedVolumeMm3: review.reconstructedVolumeMm3,
      assembly: review.assembly,
      demolding: review.demolding,
      permanentGroups: review.permanentGroups,
      assemblyGroups: review.assemblyGroups,
      validation: review.validation,
      fabrication: review.fabrication,
      assemblyMotions: review.assemblyMotions,
      demoldingMotions: review.demoldingMotions
    };
    var staleError = "";
    try materia.machine.tooling.MoldPlayback.frames(p,
      staleReview, memberIds) catch (error:Exception) staleError = '$error';
    check(staleError.contains("Stale playback review"), "playback rejects stale CAD evidence");
    var missingError = "";
    try materia.machine.tooling.MoldPlayback.frames(p,
      review, memberIds.filter(id -> id != "bed")) catch (error:Exception) missingError = '$error';
    check(missingError.contains("Unknown playback member: bed"), "playback cannot silently omit a checked member");
    final group = review.assemblyGroups[0];
    var cycleError = "";
    group.members.push(group.id);
    try materia.machine.tooling.MoldPlayback.frames(p,
      review, memberIds) catch (error:Exception) cycleError = '$error';
    group.members.pop();
    check(cycleError.contains("Cyclic playback group"), "playback reports cyclic group expansion");
    println('MillMoldChecks: $assertions assertions passed');
  }
}
