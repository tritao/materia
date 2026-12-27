package materia.tooling.process;

import materia.assembly.AssemblyFrames as F;
import materia.casting.BoxAlgebra;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.tooling.casting.CastingMoldPlanner;

import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingIds;
import materia.tooling.ToolingValidation;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.process.CastingProcessSpec;
import materia.tooling.process.FillAnalysis;
import materia.tooling.process.OrthogonalSections;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.process.CastingProcessSpec.ProcessSpecs;
import materia.tooling.process.FillAnalysis.FillReport;
import materia.tooling.process.OrthogonalSections.OrthogonalSectionReport;
import materia.tooling.process.OrthogonalSections.SectionAxis;

enum abstract CastabilityAction(String) to String {
  var WidenPassage = "widen-passage";
  var ReduceSection = "reduce-section";
  var RouteVent = "route-vent";
  var ReviewCeiling = "review-ceiling-or-setup";
  var SplitOrSacrificial = "split-or-sacrificial";
  var QualifyBreakout = "qualify-breakout";
  var AnalyzeJunction = "analyze-junction";
  var DeclareLimit = "declare-process-limit";
  var DeclareLiftingPoint = "declare-lifting-point";
}

enum abstract ProposalOwner(String) to String {
  var DesignReview = "design-review";
  var ToolingReview = "tooling-review";
  var ProcessReview = "process-review";
}

/** A review alternative, never an applied edit or a claim of a routed vent.
 * Dimensions and locations are finished geometry in mold coordinates, mm.
 * Unknown parameter mappings remain explicit; the source design owns acceptance.
 */
typedef CastabilityProposal = {
  var id:String;
  var rule:String;
  var sourceIds:Array<String>;
  var action:CastabilityAction;
  var owner:ProposalOwner;
  var measuredMm:Null<Float>;
  var targetMm:Null<Float>;
  var axis:Null<SectionAxis>;
  var region:Null<MoldBox>;
  var point:Null<{x:Float, y:Float, z:Float}>;
  var instruction:String;
  var sourceParameterId:Null<String>;
  var proposedValue:Null<Float>;
}

typedef CastabilityReport = {
  var sourceFingerprint:String;
  var processFingerprint:String;
  var minimumOpposingFaceSpanMm:Null<Float>;
  var designMetrics:CastingDesignMetrics;
  var maximumInscribedThicknessMm:Null<Float>;
  var maximumDiameterLowerMm:Null<Float>;
  var maximumDiameterUpperMm:Null<Float>;
  var validation:Array<ToolingValidation>;
  var proposals:Array<CastabilityProposal>;
}

typedef CastingDesignMetrics = {
  var minimumCornerRadiusMm:Null<Float>;
  var minimumInsertEdgeMm:Null<Float>;
  var minimumEmbeddedDepthMm:Null<Float>;
  var minimumFixingAccessLandMm:Null<Float>;
  var liftingPointCount:Int;
  var checkedRemovalDirections:Int;
  var blockedRemovalDirections:Int;
}

typedef CastingDesignReport = {
  var validation:Array<ToolingValidation>;
  var proposals:Array<CastabilityProposal>;
  var metrics:CastingDesignMetrics;
}

typedef CastabilityAnalysisInput = {
  var fill:Null<FillReport>;
  var sections:Null<OrthogonalSectionReport>;
  var expectedSourceFingerprint:String;
  var expectedProcessFingerprint:String;
  var ?plannerChecks:Array<ToolingValidation>;
  var ?aggregate:AggregateGate.AggregateReport;
}

private typedef ProposalDetails = {
  var ?measured:Float;
  var ?target:Float;
  var ?axis:SectionAxis;
  var ?region:MoldBox;
  var ?point:{x:Float, y:Float, z:Float};
}

/** Cheap screening over exact shared section/fill records. No CFD, adhesion,
 * geometry edits or duplicate sweep solver.
 */
class CastabilityAnalysis {
  static function sources(ids:Array<String>):Array<String> {
    final out:Array<String> = [];
    for (id in ids) {
      if (!out.contains(id)) out.push(id);
    }
    std.Comparison.sort(out);
    return out;
  }

  static function proposal(rule:String,
      ids:Array<String>,
      action:CastabilityAction,
      owner:ProposalOwner,
      instruction:String,
      ?details:ProposalDetails):CastabilityProposal {
    final target = details?.target;
    final record:CastabilityProposal = {
      id: "proposal",
      rule: rule,
      sourceIds: sources(ids),
      action: action,
      owner: owner,
      measuredMm: details?.measured,
      targetMm: target,
      axis: details?.axis,
      region: details?.region,
      point: details?.point,
      instruction: instruction,
      sourceParameterId: null,
      proposedValue: target
    };
    final digest = ToolingCodec.digest(record);
    return {
      id: ToolingIds.derive("proposal-", digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(24))),
      rule: record.rule,
      sourceIds: record.sourceIds,
      action: record.action,
      owner: record.owner,
      measuredMm: record.measuredMm,
      targetMm: record.targetMm,
      axis: record.axis,
      region: record.region,
      point: record.point,
      instruction: record.instruction,
      sourceParameterId: record.sourceParameterId,
      proposedValue: record.proposedValue
    };
  }

  public static function aggregateProposals(report:AggregateGate.AggregateReport):Array<CastabilityProposal> return [for (finding in report.failures)
    proposal(AggregateGate.rule(finding.gap.kind),
    finding.gap.sourceIds,
    WidenPassage,
    DesignReview,
    "Source decision required: increase this material gap or select a finer qualified mix. Geometry is unchanged.",
    {
      measured: finding.gap.measuredMm,
      target: finding.requiredMm,
      axis: finding.gap.axis,
      region: finding.gap.region
    })];

  public static function analyze(document:ToolingDocument,
      raw:CastingProcessSpec,
      input:CastabilityAnalysisInput):CastabilityReport {
    final fill = input.fill;
    final sections = input.sections;
    final expectedSourceFingerprint = input.expectedSourceFingerprint;
    final expectedProcessFingerprint = input.expectedProcessFingerprint;
    final plannerChecks = input.plannerChecks;
    var aggregate = input.aggregate;
    final d = ToolingCodec.copy(document);
    final spec = ProcessSpecs.copy(raw);
    if (spec.recipeFingerprint != ToolingCodec.recipeFingerprint(d.recipe)) throw "Stale castability recipe";
    if ((sections != null && (fill == null
      || sections.sourceFingerprint != expectedSourceFingerprint || sections.spans.length == 0)) || (fill != null
      && fill.sourceFingerprint != expectedSourceFingerprint)) {
      throw "Mismatched castability section/fill source";
    }
    if (fill != null
      && fill.processFingerprint != expectedProcessFingerprint) {
      throw "Mismatched castability fill process";
    }
    var checks:Array<ToolingValidation> = [];
    var proposals:Array<CastabilityProposal> = [];
    final root = d.input.id;
    final limits = spec.castability;
    final levelOne = sourceReview(d);
    checks = checks.concat(levelOne.validation);
    proposals = proposals.concat(levelOne.proposals);
    var minimum:Null<Float> = null;
    var maximum:Null<Float> = null;
    if (sections == null) {
      final geometry = materia.tooling.casting.CastingSourceRegions.derive(d);
      var ids:Array<String> = [];
      for (check in geometry.validation) {
        if (check.status == Unsupported) {
          for (id in check.affectedIds) {
            ids.push(id);
          }
        }
      }
      ids = sources(ids);
      if (ids.length == 0) ids = [root];
      for (rule in aggregate
        == null ? [for (kind in AggregateGate.kinds()) AggregateGate.rule(kind)] : []) {
        checks.push(FillAnalysis.check(rule,
          ids,
          Unsupported,
          "No exact section interval is available for this geometry; no box or scalar substitute is credited.",
          []));
      }
    } else {
      final spans = sections.spans.copy();
      spans.sort((a,
        b) -> a.thicknessMm != b.thicknessMm ? std.Comparison.compare(a.thicknessMm,
        b.thicknessMm) : std.Comparison.compare(a.id,
        b.id));
      minimum = spans[0].thicknessMm;
      maximum = sections.maximumInscribedThicknessMm;
      if (spec.compound.thickness is Section(limit)) {
        final bound = sections.junction;
        if (bound.lowerDiameterMm > limit + 1e-7) {
          proposals.push(proposal("process.compound.datasheet",
            bound.witnessSourceIds,
            ReduceSection,
            DesignReview,
            "Reduce the section near this witness or select a compound whose datasheet admits it; recheck structural performance.",
            {measured: bound.lowerDiameterMm, target: limit, point: bound.witness}));
        }
        else if (bound.upperDiameterMm > limit + 1e-7) {
          proposals.push(proposal("process.compound.datasheet",
            bound.witnessSourceIds,
            AnalyzeJunction,
            ProcessReview,
            "Refine the section interval until it resolves the datasheet threshold; no midpoint acceptance.",
            {target: limit, point: bound.witness}));
        }
      }
    }
    if (aggregate == null && sections != null) {
      aggregate = AggregateGate.withFill(root,
        AggregateGate.fromSections(d, expectedSourceFingerprint, limits, sections),
        fill);
    }
    if (aggregate != null) {
      checks = checks.concat(aggregate.validation);
      proposals = proposals.concat(aggregateProposals(aggregate));
    }
    if (fill != null) {
      // Keep the exact fill rule/status/ownership: suggestions do not clear it.
      for (check in fill.validation) {
        checks.push(check);
        if (check.rule == "process.fill.air-escape-width" && check.status != Pass) {
          proposals.push(proposal(check.rule,
            check.affectedIds,
            check.status == Pending ? DeclareLimit : ReviewCeiling,
            check.status == Pending ? ProcessReview : ToolingReview,
            check.status == Pending ? "Declare the recipe ceiling air-escape-width limit and rerun filling checks."
            : "Evaluate another setup or design a vent route for these ceilings; verify its access and seal before replanning."));
        }
      }
      for (pocket in fill.trappedPockets) {
        proposals.push(proposal("process.fill.trap." + pocket.id,
          pocket.sourceIds,
          RouteVent,
          ToolingReview,
          "Route a continuous vent from this candidate ceiling point to atmosphere, with a sealing/plug plan; if it crosses casting material, request a source change. For a hardware-bounded recess, an explicitly specified pre-pour fill/seal is an alternative: model its actual occupied volume before treating the recess as closed. Rerun topology and CAD.",
          {point: pocket.proposedVentPoint}));
      }
    }
    final strategies = materia.tooling.casting.CastingStrategies.resolve(d);
    strategies.sort((a, b) -> std.Comparison.compare(a.featureId, b.featureId));
    for (strategy in strategies) {
      final source = d.input.features.filter(feature -> feature.id == strategy.featureId)[0];
      final parent = source.id;
      var rule = "process.castability.release." + parent;
      if (strategy.strategy == SacrificialEPS) {
        checks.push(FillAnalysis.check(rule,
          [parent],
          Pending,
          "EPS breakout accessibility, fragment size and release need a physical trial; a rigid-member sweep does not establish breakup access.",
          []));
        proposals.push(proposal(rule,
          [parent],
          QualifyBreakout,
          ToolingReview,
          "Trial breakout through the declared opening after fixture release; record access, remaining foam and damage against this source revision."));
      } else if (strategy.strategy == ReusableFormer) {
        final draftRule = "tooling.former.draft." + strategy.featureId;
        final actual = plannerChecks?.filter(v -> v.rule == draftRule) ?? [];
        if (actual.length > 0) {
          for (check in actual) checks.push(check);
          rule = draftRule;
        } else {
          checks.push(FillAnalysis.check(rule,
            [parent],
            Pending,
            "Run the real planner and exact swept removal checks for rigid-former extraction; adhesion needs physical evidence.",
            []));
        }
        if (actual.length == 0 || actual.any(v -> v.status != Pass)) {
          proposals.push(proposal(rule,
            [parent],
            SplitOrSacrificial,
            DesignReview,
            "Declare supported positive source draft aligned with withdrawal, or a supported sacrificial alternative; rerun planning and complete CAD removal checks."));
        }
      } else {
        checks.push(FillAnalysis.check(rule, [parent], Unsupported, "Feature has no supported tooling strategy.", []));
        proposals.push(proposal(rule,
          [parent],
          SplitOrSacrificial,
          ToolingReview,
          "Select an explicit supported tooling strategy and rerun planning before designing its release."));
      }
    }
    checks.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    proposals.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return {
      sourceFingerprint: expectedSourceFingerprint,
      processFingerprint: expectedProcessFingerprint,
      minimumOpposingFaceSpanMm: minimum,
      designMetrics: levelOne.metrics,
      maximumInscribedThicknessMm: maximum,
      maximumDiameterLowerMm: sections?.junction?.lowerDiameterMm,
      maximumDiameterUpperMm: sections?.junction?.upperDiameterMm,
      validation: checks,
      proposals: proposals
    };
  }

  /** Source-only screening shared by design diagnostics and the mold review. */
  public static function sourceReview(document:ToolingDocument):CastingDesignReport {
    final d = ToolingCodec.copy(document);
    final limits = d.recipe.designReview;
    final checks:Array<ToolingValidation> = [];
    var proposals:Array<CastabilityProposal> = [];
    var minimumCornerRadiusMm:Null<Float> = null;
    var minimumInsertEdgeMm:Null<Float> = null;
    var minimumEmbeddedDepthMm:Null<Float> = null;
    var minimumFixingAccessLandMm:Null<Float> = null;
    final liftingPointCount = materia.tooling.casting.CastHandling.liftingIds(d).length;
    var checkedRemovalDirections = 0;
    var blockedRemovalDirections = 0;
    function report():CastingDesignReport {
      checks.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
      proposals.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      return {
        validation: checks,
        proposals: proposals,
        metrics: {
          minimumCornerRadiusMm: minimumCornerRadiusMm,
          minimumInsertEdgeMm: minimumInsertEdgeMm,
          minimumEmbeddedDepthMm: minimumEmbeddedDepthMm,
          minimumFixingAccessLandMm: minimumFixingAccessLandMm,
          liftingPointCount: liftingPointCount,
          checkedRemovalDirections: checkedRemovalDirections,
          blockedRemovalDirections: blockedRemovalDirections
        }
      };
    }
    function finding(rule:String,
        id:String,
        measured:Float,
        threshold:Null<Float>,
        message:String,
        ?parameter:String,
        ?value:Float,
        minimum:Bool = true):Void {
      final status = if (threshold
        == null) Pending else if ((if (minimum) measured + 1e-7 >= threshold else measured <= threshold + 1e-7)) Pass
        else Fail;
      checks.push(FillAnalysis.check(rule, [id], status, message, []));
      if (status != Pass) {
        final proposal:CastabilityProposal = {
          id: "proposal",
          rule: rule,
          sourceIds: [id],
          action: DeclareLimit,
          owner: DesignReview,
          measuredMm: measured,
          targetMm: threshold,
          axis: null,
          region: null,
          point: null,
          instruction: message,
          sourceParameterId: parameter,
          proposedValue: value
        };
        final digest = ToolingCodec.digest(proposal);
        proposals.push({
          id: "proposal-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(24)),
          rule: proposal.rule,
          sourceIds: proposal.sourceIds,
          action: proposal.action,
          owner: proposal.owner,
          measuredMm: proposal.measuredMm,
          targetMm: proposal.targetMm,
          axis: proposal.axis,
          region: proposal.region,
          point: proposal.point,
          instruction: proposal.instruction,
          sourceParameterId: proposal.sourceParameterId,
          proposedValue: proposal.proposedValue
        });
      }
    }
    final radiusByFeature = Map<String, Float>();
    for (feature in d.input.features) {
      if (feature.kind != InsertRecess) {
        final parent = feature.id;
        final radius = materia.casting.CastingProfileGeometry
          .minimumInternalRadius(materia.casting.CastingFeatureContours.contour(feature));
        radiusByFeature.set(parent, radius);
      }
    }
    for (radius in radiusByFeature) {
      minimumCornerRadiusMm = minimumCornerRadiusMm
        == null ? radius : Math.min(minimumCornerRadiusMm,
        radius);
    }
    final parents = [for (parent in radiusByFeature.keys()) parent];
    std.Comparison.sort(parents);
    for (parent in parents) {
      finding("process.level1.corner-radius." + parent,
        parent,
        radiusByFeature.get(parent),
        limits.minimumCornerRadiusMm,
        "Authored source wall-profile radius needs the recipe minimum; any change requires design acceptance and replanning.",
        null,
        limits.minimumCornerRadiusMm);
    }
    final liftCount = materia.tooling.casting.CastHandling.liftingIds(d).length;
    finding("process.level1.lifting-points",
      d.input.id,
      liftCount,
      limits.minimumLiftingPoints == null ? null : 1.0 * limits.minimumLiftingPoints,
      "Typed lifting-point count versus recipe requirement; load capacity, CoM and a qualified cradle remain separate evidence.",
      null,
      null);
    // Geometry capability is separate from anchor bearing/capacity evidence.
    // Findings retain exact source IDs.
    final support = materia.tooling.casting.CastingBoxSupport.check(d.input, "process.level1.geometry");
    final unsupported = support.filter(check -> check.status == Unsupported);
    final geometryOwners = Map<String, Array<String>>();
    final geometryMessages = Map<String, Array<String>>();
    for (check in unsupported) {
      final owners:Array<String> = [];
      for (id in check.affectedIds) {
        final parent = id;
        if (!owners.contains(parent)) owners.push(parent);
      }
      std.Comparison.sort(owners);
      final key = ToolingCodec.canonical(owners);
      geometryOwners.set(key, owners);
      var messages = geometryMessages.get(key);
      if (messages == null) {
        messages = [];
        geometryMessages.set(key, messages);
      }
      if (!messages.contains(check.message)) messages.push(check.message);
    }
    for (key => value in geometryOwners) {
      final owners = value;
      final messages = geometryMessages.get(key);
      if (owners == null || messages == null) continue;
      std.Comparison.sort(messages);
      final suffix = if (owners.length == 1) owners[0] else {
        final keyHash = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(key)).toHex();
        "group." + keyHash.slice(keyHash.startIndex(), keyHash.utf8Bytes().textIndex(20));
      };
      checks.push(FillAnalysis.check("process.level1.geometry." + suffix,
        owners, Unsupported, messages.join(" "), []));
    }

    var envelope:Null<MoldBox> = null;
    try envelope = CastingMoldPlanner.envelope(d) catch (error:Exception) {
      if (unsupported.length == 0) {
        checks.push(FillAnalysis.check("process.level1.geometry",
          [d.input.id],
          Unsupported,
          "Source-only box screening cannot represent this envelope: " + '$error',
          []));
      }
    }

    for (insert in d.input.inserts) {
      final dimensions = switch insert.body {
        case Primitive(materia.casting.CastingSolid.Box(width, depth, height)):
          {width: width, depth: depth, height: height};
        case _:
          null;
      };
      if (dimensions == null) {
        for (name in ["insert-edge", "insert-cover", "fixing-access"]) {
          checks.push(FillAnalysis.check("process.level1." + name + "." + insert.id,
            [insert.id],
            Unsupported,
            "This source-only insert screen requires exact box stock; no cylindrical stock bound is substituted.",
            []));
        }
        continue;
      }
      if (insert.holes.length > 0) {
        final lands = [for (hole in insert.holes) materia.casting.InsertHoleGeometry.radialWall(dimensions.width,
          dimensions.depth,
          dimensions.height,
          hole)];
        std.Comparison.sort(lands);
        final land = lands[0];
        minimumFixingAccessLandMm = minimumFixingAccessLandMm == null
          ? land : Math.min(minimumFixingAccessLandMm,
          land);
        finding("process.level1.fixing-access." + insert.id,
          insert.id,
          land,
          limits.minimumFixingAccessMm,
          "Declared bore-to-edge access land compared with recipe minimum; tool/fixture accessibility remains a separate check.",
          "input.inserts." + insert.id + ".holes",
          null);
      } else {
        checks.push(FillAnalysis.check("process.level1.fixing-access." + insert.id,
          [insert.id],
          Pending,
          "No source bore specifies fixing access; qualify an external attachment or revise the source interface.",
          []));
      }
      final insertToMold = F.compose(d.setup.sourceToMold, insert.pose);
      final axial = ![
        F.transformVector(insertToMold, 1, 0, 0),
        F.transformVector(insertToMold, 0, 1, 0),
        F.transformVector(insertToMold, 0, 0, 1)
      ].any(axis -> materia.casting.CastingBounds.axis(axis) == null);
      if (envelope == null || !axial) {
        for (name in ["insert-edge", "insert-cover"]) {
          checks.push(FillAnalysis.check("process.level1." + name + "." + insert.id,
            [insert.id],
            Unsupported,
            "This source-only distance/embedded-depth screen requires exact axis-aligned body and insert boxes.",
            []));
        }
        continue;
      }
      final box = CastingMoldPlanner.box(dimensions.width, dimensions.depth, dimensions.height, insertToMold);
      final edge = Math.min(Math.min(box.x - envelope.x, envelope.x + envelope.width - box.x - box.width),
        Math.min(box.y - envelope.y, envelope.y + envelope.depth - box.y - box.depth));
      final wet = BoxAlgebra.intersection(box, envelope);
      final embed = wet == null ? 0 : wet.width * wet.depth * wet.height / (dimensions.width * dimensions.depth);
      minimumInsertEdgeMm = minimumInsertEdgeMm == null ? edge : Math.min(minimumInsertEdgeMm,
        edge);
      minimumEmbeddedDepthMm = minimumEmbeddedDepthMm == null
        ? embed : Math.min(minimumEmbeddedDepthMm,
        embed);
      var proposed:Null<Float> = limits.minimumInsertEdgeMm == null ? null : dimensions.width - 2 * Math.max(0,
        limits.minimumInsertEdgeMm - edge);
      // Only propose a width change when it actually improves the limiting edge.
      final candidateWidth = proposed;
      if (candidateWidth != null) {
        for (hole in insert.holes) {
          if (materia.casting.InsertHoleGeometry.radialWall(candidateWidth,
            dimensions.depth,
            dimensions.height,
            hole) < Math.max(d.recipe.minimumLigament,
            hole.limits.minWall)) {
            proposed = null;
          }
        }
        if (proposed != null) {
          final smaller = CastingMoldPlanner.box(proposed,
            dimensions.depth,
            dimensions.height,
            F.compose(d.setup.sourceToMold, insert.pose));
          final improved = Math.min(Math.min(smaller.x - envelope.x,
            envelope.x + envelope.width - smaller.x - smaller.width),
            Math.min(smaller.y - envelope.y, envelope.y + envelope.depth - smaller.y - smaller.depth));
          final requiredEdge = limits.minimumInsertEdgeMm;
          if (requiredEdge != null && improved < requiredEdge - 1e-7) proposed = null;
        }
      }
      if (proposed != null) {
        final features = materia.casting.CastingFeatureCodec.copy(d.input.features);
        final recesses = features.filter(feature -> feature.owner == insert.id);
        if (recesses.length == 0 || recesses.any(feature -> !feature.adjustable
          .contains(materia.casting.CastingFeature.CastingDimension.Width))) {
          proposed = null;
        }
        else {
          final solid =
            materia.casting.CastingFeature.CastingGeometrySolid.Insert(materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(proposed,
            dimensions.depth,
            dimensions.height)));
          for (i in 0...features.length) {
            final feature = features[i];
            if (feature.owner == insert.id) {
              features[i] = {
                id: feature.id,
                kind: feature.kind,
                geometry: {solid: solid, pose: feature.geometry.pose},
                openings: feature.openings,
                draft: feature.draft,
                cornerRadius: feature.cornerRadius,
                owner: feature.owner,
                adjustable: feature.adjustable
              };
            }
          }
          try materia.casting.CastingCavities.derive(d.input.envelope, features) catch (_:Exception) proposed = null;
        }
      }
      finding("process.level1.insert-edge." + insert.id,
        insert.id,
        edge,
        limits.minimumInsertEdgeMm,
        "Insert side edge distance needs the recipe minimum; any width change requires design acceptance and replanning.",
        "input.inserts." + insert.id + ".body.solid.width",
        proposed);
      finding("process.level1.insert-cover." + insert.id,
        insert.id,
        embed,
        limits.minimumInsertCoverMm,
        "Average embedded depth (intersection volume / seat area) is a geometric screen, not anchorage capacity.",
        "input.inserts." + insert.id + ".body.solid.height",
        null);

    }
    final requiredLifts = limits.minimumLiftingPoints;
    if (requiredLifts != null && liftCount < requiredLifts && envelope != null) {
      // Embedded-anchor moments have their own exact analytic mass path;
      // needing native fill does not itself prevent a source mass estimate.
      final massNeedsKernel = materia.tooling.casting.CastingBoxSupport.check(d.input,
        "tooling.handling.geometry", false).any(check -> check.status == Unsupported);
      if (!massNeedsKernel || CastingMoldPlanner.geometry != null) {
        proposals = proposals.concat(liftingCandidates(d,
          envelope,
          requiredLifts));
      }
    }
    final resin = envelope == null || unsupported.length > 0 ? null : BoxAlgebra.subtract([envelope],
      [for (feature in d.input.features) CastingMoldPlanner.featureBox(d, feature)]);
    for (strategy in materia.tooling.casting.CastingStrategies.resolve(d)) {
      final rule = "process.level1.removal-direction." + strategy.featureId;
      if (strategy.strategy != ReusableFormer || strategy.withdrawal == null || limits.removalClearanceMm == null) {
        checks.push(FillAnalysis.check(rule,
          [strategy.featureId],
          Pending,
          "Declare a rigid withdrawal and recipe clearance, or qualify sacrificial breakout.",
          []));
        continue;
      }
      if (envelope == null || resin == null) {
        checks.push(FillAnalysis.check(rule,
          [strategy.featureId],
          Unsupported,
          "The source-only box sweep cannot represent this resin geometry; complete native removal checks remain required.",
          []));
        continue;
      }
      final direction = strategy.withdrawal;
      if ([direction.x, direction.y, direction.z].count(v -> Math.abs(v) > 1e-7) != 1) {
        checks.push(FillAnalysis.check(rule,
          [strategy.featureId],
          Unsupported,
          "Source-only sweep supports axis-aligned withdrawal; exact CAD remains required.",
          []));
        continue;
      }
      final feature = d.input.features.filter(f -> f.id == strategy.featureId)[0];
      final box = CastingMoldPlanner.featureBox(d,
        feature);
      final clearance = limits.removalClearanceMm;
      if (clearance == null) continue;
      final distance = envelope.width + envelope.depth + envelope.height + clearance;
      var bx = box.x;
      var by = box.y;
      var bz = box.z;
      var bw = box.width;
      var bd = box.depth;
      var bh = box.height;
      if (Math.abs(direction.x) < 1e-7) {
        bx -= clearance;
        bw += 2 * clearance;
      }
      if (Math.abs(direction.y) < 1e-7) {
        by -= clearance;
        bd += 2 * clearance;
      }
      if (Math.abs(direction.z) < 1e-7) {
        bz -= clearance;
        bh += 2 * clearance;
      }
      final sweep:MoldBox = {
        x: bx + Math.min(0, direction.x * distance),
        y: by + Math.min(0, direction.y * distance),
        z: bz + Math.min(0, direction.z * distance),
        width: bw + Math.abs(direction.x * distance),
        depth: bd + Math.abs(direction.y * distance),
        height: bh + Math.abs(direction.z * distance)
      };
      final blocked = resin.any(piece -> BoxAlgebra.intersection(piece, sweep) != null);
      checkedRemovalDirections++;
      if (blocked) blockedRemovalDirections++;
      checks.push(FillAnalysis.check(rule,
        [strategy.featureId],
        blocked ? Fail : Pass,
        "Exact orthogonal source-resin sweep in the declared direction; tooling-to-tooling blocking is a later CAD check.",
        []));
    }
    return report();
  }

  /** Review locations only: creating a source insert is not a scalar edit.
   * Supported box geometry uses handling's existing density-weighted moments.
   * Source authoring must verify material, access and actual anchor occupancy. */
  static function liftingCandidates(d:ToolingDocument, envelope:MoldBox, count:Int):Array<CastabilityProposal> {
    if (count > ToolingCodec.MAX_RECORDS) return []; // The source cannot contain more insert records.
    final moments = materia.tooling.casting.CastHandling.moments(d);
    final inverse = F.inverse(d.setup.sourceToMold);
    final mold = moments.centerOfMassMoldMm;
    final center = F.transformPoint(inverse, mold.x, mold.y, mold.z);
    final source = CastingMoldPlanner.box(envelope.width,
      envelope.depth,
      envelope.height,
      F.compose(inverse, F.translation(envelope.x + envelope.width / 2, envelope.y + envelope.depth / 2, envelope.z)));
    final result:Array<CastabilityProposal> = [];
    for (location in materia.casting.InsertAnchorage.InsertAnchorSelection.liftingPositions(source, center, count)) {
      final x = location.x;
      final y = location.y;
      final point = F.transformPoint(d.setup.sourceToMold, x, y, location.z);
      final proposal:CastabilityProposal = {
        id: "proposal",
        rule: "process.level1.lifting-points",
        sourceIds: [d.input.id],
        action: DeclareLiftingPoint,
        owner: DesignReview,
        measuredMm: null,
        targetMm: null,
        axis: null,
        region: null,
        point: point,
        instruction: "Review a source lifting connection at source XYZ="
          + x + "," + y + "," + (source.z + source.height)
          + " for nominal casting mass " + moments.massKg + " kg. The candidate pattern surrounds the projected CoM; "
          + "verify solid material, access, policy-compliant source threads, bolted anchorage and rigging capacity on replan.",
        sourceParameterId: null,
        proposedValue: null
      };
      final digest = ToolingCodec.digest(proposal);
      result.push({
        id: "proposal-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(24)),
        rule: proposal.rule,
        sourceIds: proposal.sourceIds,
        action: proposal.action,
        owner: proposal.owner,
        measuredMm: proposal.measuredMm,
        targetMm: proposal.targetMm,
        axis: proposal.axis,
        region: proposal.region,
        point: proposal.point,
        instruction: proposal.instruction,
        sourceParameterId: proposal.sourceParameterId,
        proposedValue: proposal.proposedValue
      });
    }
    return result;
  }

  /** Explicitly accepted mapped edit, returned as a detached source revision.
   * Unsupported mappings never become guessed source edits.
   */
  public static function apply(document:ToolingDocument, proposal:CastabilityProposal):ToolingDocument {
    final available = sourceReview(document).proposals.filter(p -> p.id == proposal.id
      && ToolingCodec.canonical(p) == ToolingCodec.canonical(proposal));
    if (available.length != 1 || proposal.sourceParameterId == null
      || proposal.proposedValue == null) {
      throw "Unmapped or stale source proposal";
    }
    final d = ToolingCodec.copy(document);
    final inserts = d.input.inserts.filter(i -> proposal.sourceParameterId
      == "input.inserts." + i.id + ".body.solid.width");
    final proposedValue = proposal.proposedValue;
    if (proposedValue == null) throw "Unsupported accepted source parameter";
    if (inserts.length != 1 || proposedValue <= 0) throw "Unsupported accepted source parameter";
    final insert = inserts[0];
    final dimensions = InsertBodies.box(insert.body, insert.id);
    final nextBody = materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Box(proposedValue,
      dimensions.depth,
      dimensions.height));
    final nextInserts = [for (item in d.input.inserts) item.id == insert.id ? {
      id: item.id,
      body: nextBody,
      holes: item.holes,
      origin: item.origin,
      anchorage: item.anchorage,
      interfaces: item.interfaces,
      material: item.material,
      pose: item.pose,
      role: item.role,
      label: item.label,
      positionTolerance: item.positionTolerance,
      finish: item.finish
    } : item];
    final nextFeatures = [for (feature in d.input.features) feature.owner == insert.id ? {
      id: feature.id,
      kind: feature.kind,
      geometry: {
        solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(nextBody),
        pose: feature.geometry.pose
      },
      openings: feature.openings,
      draft: feature.draft,
      cornerRadius: feature.cornerRadius,
      owner: feature.owner,
      adjustable: feature.adjustable
    } : feature];
    final nextInput:materia.tooling.casting.CastingToolingInput = {
      id: d.input.id,
      revision: d.input.revision + 1,
      lengthUnit: d.input.lengthUnit,
      datumScheme: d.input.datumScheme,
      interfaceContext: d.input.interfaceContext,
      interfaces: d.input.interfaces,
      envelope: d.input.envelope,
      features: nextFeatures,
      postCureInserts: d.input.postCureInserts,
      inserts: nextInserts,
      liftingPoints: d.input.liftingPoints
    };
    materia.casting.CastingCavities.derive(nextInput.envelope, nextInput.features);
    final nextSetup:materia.tooling.casting.CastingSetup = {
      id: d.setup.id,
      revision: d.setup.revision + 1,
      sourceFingerprint: ToolingCodec.inputFingerprint(nextInput),
      sourceToMold: d.setup.sourceToMold,
      fillHeightMm: d.setup.fillHeightMm,
      freeboardMm: d.setup.freeboardMm
    };
    return ToolingCodec.copy({input: nextInput, setup: nextSetup, recipe: d.recipe});
  }
}
