package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldPlan.CastingMoldOptions;
import materia.tooling.casting.CastingMoldPlan.MoldOpenings;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.casting.MoldPanels.RaisedWalls;

/** Single-pocket bridge/bed-socket mold template planner. */
class CastingMoldSinglePocket {
  static function singlePocketOptions(d:ToolingDocument):CastingMoldOptions return {
    foundationJointProcesses: [],
    replicationJigs: [],
    precision: [for (insert in d.input.inserts) {
      insertId: insert.id, jigReference: null,
      masterReference: null, masterFlatnessMm: null, releaseSpec: null, holeProtectionReference: null, evidence: []
    }],
    compaction: {
      method: Undeclared,
      bedInterfaceReference: null,
      frequencyHz: null,
      amplitudeMm: null,
      durationSeconds: null,
      evidence: []
    },
    serviceOrientation: F.identity(),
    overlapRule: ReservedThenPriority,
    liftingEvidence: []
  };

  public static function planSinglePocket(input:ToolingDocument):CastingMoldPlan {
    final d = ToolingCodec.copy(input);
    final r = d.recipe;
    for (insert in d.input.inserts) {
      if (insert.anchorage is Bolted(_, _)) {
        throw "Unsupported non-box anchor occupancy: " + insert.id;
      }
    }
    final b = CastingMoldSupport.envelope(d);
    final t = r.panel.measuredThickness;
    final seat = t / 2;
    if (seat < r.minimumLigament) throw "Bed sockets leave insufficient stock";
    final seeded = CastingMoldSupport.seed(d, singlePocketOptions(d), b, b, [], RaisedWalls.NorthSouth);
    final result:CastingMoldPlan = {
      construction: SinglePocket,
      id: "single-pocket-box",
      document: seeded.document,
      sourceFingerprint: seeded.sourceFingerprint,
      options: seeded.options,
      handling: seeded.handling,
      envelope: seeded.envelope,
      cavity: seeded.cavity,
      panels: seeded.panels,
      supportPanels: seeded.supportPanels,
      cores: seeded.cores,
      coreUnits: seeded.coreUnits,
      formers: seeded.formers,
      seals: seeded.seals,
      fixtures: seeded.fixtures,
      features: seeded.features,
      openings: seeded.openings,
      hardware: seeded.hardware,
      changeRequests: seeded.changeRequests,
      validation: seeded.validation,
      fabrication: seeded.fabrication
    };
    final assembly = result.panels;
    final penetrations = MoldOpenings.records(result);
    final supportPanels = result.supportPanels;
    final cores = result.cores;
    for (f in d.input.features) {
      if (f.kind != CastingFeatureKind.InsertRecess) {
        final strategy = CastingStrategies.resolve(d).filter(s -> s.featureId == f.id)[0];
        if (strategy.strategy != CoreStrategy.SacrificialEPS) throw "Box template supports EPS only";
        final cb = CastingMoldSupport.featureBox(d, f);
        if (cb.x <= b.x || cb.y <= b.y || cb.x + cb.width >= b.x + b.width
          || cb.y + cb.depth >= b.y + b.depth) {
          throw "EPS core needs an internal pocket accessible through fill face";
        }
        cores.push(MoldCoreLayers.box(cb, f.id, r, CoreSupports.kind(cb, b), true));
      }
    }
    if (cores.length != 1 || d.input.inserts.length != 1) throw "Single-pocket template needs one core and one insert";
    cores[0] = CoreSupports.build(cores[0], b, r, assembly.members[0], supportPanels, penetrations);
    final insert = d.input.inserts[0];
    final dimensions = InsertBodies.box(insert.body, insert.id);
    final ip = F.compose(d.setup.sourceToMold,
      insert.pose);
    final ib = CastingMoldSupport.box(dimensions.width,
      dimensions.depth,
      dimensions.height,
      ip);
    final face = F.compose(ip,
      F.translation(0, 0, dimensions.height));
    final normal = F.transformVector(face,
      0,
      0,
      1);
    if (Math.abs(face.z - b.z) > 1e-7 || normal.z > -1 + 1e-8
      || Math.abs(CastingMoldSupport.volume(CastingMoldSupport.clipped(ib,
      b)) - CastingMoldSupport.volume(ib)) > 1e-5) {
      throw "Insert mounting face must seat on bed with fixing bore";
    }
    final openings = [for (record in penetrations) MoldOpenings.fromRecord(record)];
    for (core in cores) {
      for (hardware in core.support.hardware) result.hardware.push(hardware);
    }
    final withOpenings:CastingMoldPlan = {
      construction: result.construction,
      id: result.id,
      document: result.document,
      sourceFingerprint: result.sourceFingerprint,
      options: result.options,
      handling: result.handling,
      envelope: result.envelope,
      cavity: result.cavity,
      panels: result.panels,
      supportPanels: result.supportPanels,
      cores: result.cores,
      coreUnits: result.coreUnits,
      formers: result.formers,
      seals: result.seals,
      fixtures: result.fixtures,
      features: result.features,
      openings: openings,
      hardware: result.hardware,
      changeRequests: result.changeRequests,
      validation: result.validation,
      fabrication: result.fabrication
    };
    DatumFixtures.addPanel(withOpenings, insert, face, assembly.members[0]);
    final fixtureChecks = withOpenings.validation.copy();
    final coreUnits = CastingMoldSupport.coreUnits(d.input, cores);
    final features:Array<materia.tooling.casting.CastingMoldPlan.FeatureTooling> = [for (core in cores) {
      featureId: core.featureId, kind: EPSFeature, memberIds: [core.id]
    }];
    for (feature in d.input.features) {
      if (feature.kind == CastingFeatureKind.InsertRecess) {
        final owner = feature.owner;
        if (owner == null) throw "Insert recess needs its source owner: " + feature.id;
        features.push({featureId: feature.id, kind: InsertFeature, memberIds: [owner]});
      }
    }
    var validation = [
      materia.tooling.ToolingValidation.ToolingReadiness.pending("core-restraint",
        [cores[0].id],
        "Adhesive, pad attachment and uplift capacity require qualification"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("insert-datums",
        [insert.id],
        "Independent datum accuracy and thread engagement require qualification"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("anchorage-finishing",
        [insert.id],
        "Anchorage and precision finishing require evidence"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("materials-process",
        [d.recipe.id],
        "Seals, resin/EPS compatibility and cure require evidence"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("loads-handling",
        [d.input.id],
        "Compaction, closure loads and handling require qualification")
    ];
    validation = validation.concat(fixtureChecks);
    validation = validation.concat(InterfaceQualification.source(d.input)
      .concat(InsertQualifications.postCure(d.input))).concat(FoundationJointQualification.source(d.input));
    if (F.transformVector(d.setup.sourceToMold, 0, 0, 1).z < 0) {
      withOpenings.changeRequests.push({
        id: "lifting-flip",
        kind: materia.tooling.casting.CastingMoldPlan.DesignChangeKind.LiftingPoints,
        sourceIds: [d.input.id],
        reason: "Provide qualified lifting points and handling for the inverted casting",
        blockingChecks: ["loads-handling"]
      });
    }
    validation = validation.concat(InsertQualifications.check(d.input.inserts));
    validation = validation.concat(InsertQualifications.manufacturing(d.input.inserts));
    for (source in d.input.inserts) {
      final stock = InterfaceQualification.finishingStock(d.input, source);
      validation.push(stock);
      if (stock.status != materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) {
        withOpenings.changeRequests.push({
          id: "allowance-" + source.id,
          kind: materia.tooling.casting.CastingMoldPlan.DesignChangeKind.InterfaceAllowance,
          sourceIds: [source.id],
          reason: stock.message,
          blockingChecks: [stock.rule]
        });
      }
    }
    final finalPlan:CastingMoldPlan = {
      construction: withOpenings.construction,
      id: withOpenings.id,
      document: withOpenings.document,
      sourceFingerprint: withOpenings.sourceFingerprint,
      options: withOpenings.options,
      handling: withOpenings.handling,
      envelope: withOpenings.envelope,
      cavity: withOpenings.cavity,
      panels: withOpenings.panels,
      supportPanels: withOpenings.supportPanels,
      cores: withOpenings.cores,
      coreUnits: coreUnits,
      formers: withOpenings.formers,
      seals: withOpenings.seals,
      fixtures: withOpenings.fixtures,
      features: features,
      openings: withOpenings.openings,
      hardware: withOpenings.hardware,
      changeRequests: withOpenings.changeRequests,
      validation: validation,
      fabrication: materia.tooling.ToolingValidation.ToolingReadiness.evaluate(validation)
    };
    CastingMoldValidation.validate(finalPlan);
    return finalPlan;
  }
}
