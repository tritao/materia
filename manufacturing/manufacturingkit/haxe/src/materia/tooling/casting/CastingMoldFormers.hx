package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.BoxAlgebra;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.CastingProfileGeometry;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.casting.CastingMoldPlan.DesignChangeKind;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.MoldFormer;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelJoints.PanelJointKind;

/** Datum fixture placement, board-contact splitting, envelope filler formers, and final readiness assembly. */
class CastingMoldFormers {
  public static function addFixture(result:CastingMoldPlan,
      d:ToolingDocument,
      e:MoldBox,
      b:MoldBox,
      bodies:Map<String, MoldBox>,
      ordered:Array<materia.casting.CastingFeature>,
      strategies:Array<materia.tooling.casting.CastingStrategies.ResolvedFeatureStrategy>,
      postObstacles:Null<Array<MoldBox>>,
      i:materia.tooling.casting.CastingToolingInput.CastingToolingInsert):Void {
    var r = d.recipe, t = r.panel.measuredThickness;
    var bed = result.panels.members[0];
    var pose = F.compose(d.setup.sourceToMold, i.pose),
      face = InsertFixturePlanner.mountingFace(i,
        d.setup.sourceToMold,
        r.hardware,
        result.panels.members.concat(result.supportPanels)),
      normal = F.transformVector(face,
        0,
        0,
        1),
      body = bodies.get(i.id);
    if (body == null) throw "Missing insert body";
    // A source mounting face already seated on a panel fixes through that
    // panel, as in the single-pocket case. Separate datums bridge a gap.
    var direct = r.hardware.fixtureReceiver == materia.tooling.ToolingRecipe.FixtureReceiver.PanelWhenCoplanar;
    var receiver = (direct || face.z < e.z - 1e-7
      || normal.z > -1 + 1e-8) ? DatumFixtures.panelOnFace(result.panels.members.concat(result.supportPanels),
      face) : null;
    if (receiver != null || normal.z > -1 + 1e-8) {
      if (receiver == null && normal.z > 1 - 1e-8) receiver = CoreSupports.insertCarrier(result, i.id, face, body);
      if (receiver == null) throw "Insert mounting face needs an accessible receiver panel: " + i.id;
      DatumFixtures.addPanel(result, i, face, receiver);
      result.features.push({
        featureId: d.input.features.filter(f -> f.kind == CastingFeatureKind.InsertRecess && f.owner == i.id)[0].id,
        kind: InsertFeature,
        memberIds: [materia.tooling.ToolingIds.derive("insert-", i.id)]
      });
      return;
    }
    var dt = r.hardware.datumThickness, pw = InsertFixturePlanner.requiredPostWidth(d.input, r);
    for (hole in InsertFixturePlanner.availableHoles(i)) {
      if (InsertFixturePlanner.facing(F.compose(pose, hole.frame),
        face)) {
        var diameter = hole.thread?.majorDiameter ?? hole.diameter;
        if (hole.counterbore != null) diameter = Math.max(diameter, hole.counterbore.diameter);
        pw = Math.max(pw, diameter + 2 * r.minimumLigament);
      }
    }
    var pocketId:Null<String> = null;
    var pad:MoldBox = {x: body.x,
      y: body.y, z: face.z - dt, width: body.width, depth: body.depth, height: dt},
      pieces = [pad],
      withdrawal = {
        x: 0.0,
        y: 0.0,
        z: -1.0
      };
    var baseZ = Math.min(pad.z, b.z - dt), postHeight = pad.z - baseZ;
    // Keep the datum's locating centre and mask support, and include
    // every selected source fixing's clearance chase in its post.
    // An off-centre source thread must not silently become an unused mask.
    var postX = face.x - pw / 2, postY = face.y - pw / 2, postWidth = pw, postDepth = pw;
    for (hole in InsertFixturePlanner.availableHoles(i)) {
      var fixing = InsertFixturePlanner.select(hole, pose, face, r.hardware);
      if (fixing == null) continue;
      var margin = fixing.clearanceDiameter / 2 + r.minimumLigament;
      var x = Math.min(postX, fixing.entry.x - margin), y = Math.min(postY, fixing.entry.y - margin);
      postWidth = Math.max(postX + postWidth, fixing.entry.x + margin) - x;
      postDepth = Math.max(postY + postDepth, fixing.entry.y + margin) - y;
      postX = x;
      postY = y;
    }
    var post:MoldBox = {x: postX, y: postY, z: baseZ, width: postWidth, depth: postDepth, height: postHeight};
    var bedPad = if (pad.z >= b.z - 1e-7 && postHeight > 1e-7) {
      var bedPadWidth = Math.min(body.width, post.width);
      var bedPadDepth = Math.min(body.depth, post.depth);
      {
        x: Math.max(body.x, Math.min(post.x, body.x + body.width - bedPadWidth)),
        y: Math.max(body.y, Math.min(post.y, body.y + body.depth - bedPadDepth)),
        z: pad.z,
        width: bedPadWidth,
        depth: bedPadDepth,
        height: pad.height
      };
    } else {
      BoxAlgebra.copy(pad);
    }
    var bedPieces = [bedPad];
    if (postHeight > 1e-7) bedPieces.push(BoxAlgebra.copy(post));
    var obstacles = postObstacles;
    var bedClear = false;
    if (obstacles != null) {
      bedClear = true;
      for (piece in bedPieces) {
        for (obstacle in obstacles) {
          if (BoxAlgebra.intersection(piece, obstacle) != null) {
            bedClear = false;
            break;
          }
        }
        if (!bedClear) break;
      }
    }
    var access = bedClear ? [] : ordered.filter(f -> f.kind != CastingFeatureKind.InsertRecess
      && strategies.count(s -> s.featureId == f.id
      && (s.strategy == CoreStrategy.ReusableFormer || s.strategy == CoreStrategy.SacrificialEPS)
      && s.withdrawal != null && Math.abs(s.withdrawal.x) > 0.9) == 1
      && MoldRegions.overlaps(MoldRegions.feature(d, f.id),
      MoldRegions.box(pad),
      1e-7,
      f.id));
    if (bedClear) pad = bedPad;
    if (access.length > 0) {
      var dir = strategies.filter(s -> s.featureId == access[0].id)[0].withdrawal;
      if (dir == null) throw "Missing side fixture direction";
      withdrawal = {x: dir.x, y: dir.y, z: dir.z};
      pad = dir.x > 0 ? {
        x: body.x, y: body.y, z: face.z - dt, width: b.x + b.width + 3 * t - body.x, depth: body.depth, height: dt
      }
        : {
          x: b.x - 3 * t,
          y: body.y,
          z: face.z - dt,
          width: body.x + body.width - b.x + 3 * t,
          depth: body.depth,
          height: dt
        };
      pieces = [pad];
    } else {
      var padEntersBed = pad.z < b.z - 1e-7;
      if (padEntersBed) {
        var inset = r.routerDiameter / 2 + r.minimumLigament;
        pad = {
          x: body.x + inset,
          y: body.y + inset,
          z: face.z - dt,
          width: body.width - 2 * inset,
          depth: body.depth - 2 * inset,
          height: dt
        };
        if (pad.width <= r.routerDiameter
          || pad.depth <= r.routerDiameter) {
          throw "Insert too small for sealed relieved datum socket: " + i.id;
        }
      }
      pieces = [pad];
      var padBaseZ = Math.min(pad.z, b.z - dt), height = pad.z - padBaseZ;
      if (height > 1e-8) {
        pieces.push({
          x: padEntersBed ? pad.x : post.x,
          y: padEntersBed ? pad.y : post.y,
          z: padBaseZ,
          width: padEntersBed ? pad.width : post.width,
          depth: padEntersBed ? pad.depth : post.depth,
          height: height
        });
      }
      // A pad less than one datum thickness above the bed crosses its
      // surface. Its full section, including locator support, needs a socket.
      var socket:MoldBox = padEntersBed ? {
        x: pad.x, y: pad.y, z: b.z - dt, width: pad.width, depth: pad.depth, height: dt
      }
        : {x: post.x, y: post.y, z: b.z - dt, width: post.width, depth: post.depth, height: dt};
      var op = PanelJoints.operation(materia.tooling.ToolingIds.derive("datum-", i.id),
        Pocket,
        PanelContours.relievedRectangle(socket.x - bed.pose.x + socket.width / 2,
        socket.y - bed.pose.y + socket.depth / 2,
        socket.width,
        socket.depth,
        r.routerDiameter / 2),
        dt,
        r.routerDiameter,
        MachiningSide.PositiveZ,
        false,
        r.routerDiameter);
      pocketId = op.id;
      bed.panel.operations.push(op);
      bed.panel.contactOpenings.push(op.id);
      result.openings.push({
        panelId: "bed",
        operationId: op.id,
        kind: ToolingOpening,
        sealingIds: [materia.tooling.ToolingIds.derive("datum-", i.id)],
        protection: null,
        sealSpec: r.hardware.sealMaterial
      });
    }
    var datum:MoldVolume = {
      id: materia.tooling.ToolingIds.derive("datum-", i.id),
      material: SteelStock,
      cuts: [],
      regions: [],
      profiles: [],
      pieces: BoxAlgebra.subtract(pieces, [])
    };
    DatumFixtures.add(result, i, face, datum, withdrawal, bed, pocketId);
    result.features.push({
      featureId: d.input.features.filter(f -> f.kind == CastingFeatureKind.InsertRecess && f.owner == i.id)[0].id,
      kind: InsertFeature,
      memberIds: [materia.tooling.ToolingIds.derive("insert-", i.id), datum.id]
    });
    result.validation
      .push(materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.fixture.attachment." + i.id,
      [i.id],
      "Bed pins register the nominal support only. Qualify insert XY location/clamping, datum accuracy and release. Screws use declared source threads only."));
  }

  public static function splitBoardContacts(plan:CastingMoldPlan):Void {
    var replacements = new Map<String, Array<String>>(), formers:Array<MoldFormer> = [];
    for (former in plan.formers) {
      var volume = former.volume;
      if (former.draftDegrees != 0 || volume.pieces.length <= 1
        || volume.regions.length > 0 || volume.profiles.length > 0 || volume.cuts.length > 0) {
        formers.push(former);
        continue;
      }
      var bounds = MoldCores.stockBounds(MoldRegions.tooling(volume), volume.id);
      var direction = former.withdrawal;
      var height = Math.abs(direction.x)
        * bounds.width + Math.abs(direction.y) * bounds.depth + Math.abs(direction.z) * bounds.height;
      var thickest = 0.0;
      for (stock in plan.document.recipe.former.stocks) thickest = Math.max(thickest, stock.measuredThickness);
      if (height > thickest + 1e-7) {
        // Tall formers retain their shared screwed panel-box construction.
        formers.push(former);
        continue;
      }
      var ids:Array<String> = [];
      for (index in 0...volume.pieces.length) {
        var id = materia.tooling.ToolingIds.derive("", volume.id, "-board-" + index);
        ids.push(id);
        formers.push({
          volume: {
            id: id,
            material: volume.material,
            pieces: [volume.pieces[index]],
            regions: [],
            profiles: [],
            cuts: []
          },
          featureIds: former.featureIds.copy(),
          withdrawal: former.withdrawal,
          draftDegrees: former.draftDegrees
        });
      }
      replacements.set(volume.id, ids);
    }
    function expand(ids:Array<String>):Array<String> {
      var result:Array<String> = [];
      for (id in ids) result = result.concat(replacements.exists(id) ? replacements.get(id) : [id]);
      std.Comparison.sort(result);
      return result;
    }
    for (i in 0...plan.features.length) {
      var feature = plan.features[i];
      plan.features[i] = {featureId: feature.featureId, kind: feature.kind, memberIds: expand(feature.memberIds)};
    }
    for (i in 0...plan.openings.length) {
      var opening = plan.openings[i];
      plan.openings[i] = {
        panelId: opening.panelId,
        operationId: opening.operationId,
        kind: opening.kind,
        sealingIds: expand(opening.sealingIds),
        sealSpec: opening.sealSpec,
        protection: opening.protection
      };
    }
    plan.formers.truncate(0);
    for (former in formers) plan.formers.push(former);
  }

  public static function addEnvelopeFormers(plan:CastingMoldPlan, outside:materia.casting.CastingRegion):Void {
    if (MoldRegions.volume(outside, plan.document.input.id) <= 1e-7) return;
    var boxes = MoldRegions.boxes(outside);
    var regions:Array<materia.casting.CastingRegion> = [];
    if (boxes != null) {
      for (group in BoxAlgebra.groups(boxes))
        regions.push(materia.casting.CastingRegion.Union([for (piece in group) MoldRegions.box(piece)]));
    } else {
      var kernel = CastingMoldPlanner.geometry;
      if (kernel == null) throw "Exact envelope tooling kernel required: " + plan.document.input.id;
      var section:Null<materia.casting.CastingSection.CastingPrismSection> = null;
      for (axis in [{x: 1.0, y: 0.0, z: 0.0}, {x: 0.0, y: 1.0, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}]) {
        section = kernel.prismaticSection(outside, axis, 1e-5, plan.document.input.id);
        if (section != null) break;
      }
      if (section == null) throw "Envelope filler is not a straight prism: " + plan.document.input.id;
      var sections = [section];
      for (slice in sections) {
        for (outer in slice.contours) {
          if (outer.depth % 2 == 0) {
            var contours = [outer];
            for (hole in slice.contours) {
              if (hole.depth == outer.depth + 1 && CastingProfileGeometry.inside(outer.contour,
                hole.contour[0].start.x,
                hole.contour[0].start.y)) {
                contours.push(hole);
              }
            }
            regions.push(MoldRegions.section(contours, slice.pose, slice.depth));
          }
        }
      }
    }
    regions.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
    for (index in 0...regions.length) {
      var region = regions[index], bounds = MoldRegions.exactBounds(region, plan.document.input.id);
      var shell = plan.cavity, body = plan.envelope;
      var direction = if (bounds.z + bounds.height <= body.z + 1e-7) {x: 0.0, y: 0.0, z: -1.0};
      else if (Math.abs(bounds.x - shell.x) + Math.abs(bounds.width
        - shell.width) + Math.abs(bounds.y - shell.y) + Math.abs(bounds.depth - shell.depth) < 1e-7
        && Math.abs(bounds.z + bounds.height - shell.z - shell.height) < 1e-7) {
          x: 0.0,
          y: 0.0,
          z: 1.0
        };
      else if (Math.abs(bounds.x - shell.x) < 1e-7) {x: -1.0, y: 0.0, z: 0.0};
      else if (Math.abs(bounds.x + bounds.width - shell.x - shell.width) < 1e-7) {x: 1.0, y: 0.0, z: 0.0};
      else if (Math.abs(bounds.y - shell.y) < 1e-7) {x: 0.0, y: -1.0, z: 0.0};
      else if (Math.abs(bounds.y + bounds.depth - shell.y - shell.depth) < 1e-7) {x: 0.0, y: 1.0, z: 0.0};
      else throw "Envelope filler has no exterior withdrawal: " + plan.document.input.id;
      var id = materia.tooling.ToolingIds.derive("envelope-former-", plan.document.input.id, "-" + index);
      var pieces = MoldRegions.boxes(region);
      plan.formers.push({
        volume: {
          id: id,
          material: FormerStock,
          pieces: pieces ?? [],
          regions: pieces == null ? [region] : [],
          profiles: [],
          cuts: []
        },
        featureIds: [],
        draftDegrees: 0,
        withdrawal: direction
      });
    }
  }

  public static function finish(result:CastingMoldPlan,
      strategies:Array<materia.tooling.casting.CastingStrategies.ResolvedFeatureStrategy>):CastingMoldPlan {
    var d = result.document, o = result.options;
    for (strategy in strategies) {
      if (strategy.strategy == CoreStrategy.ReusableFormer) {
        var feature = d.input.features.filter(feature -> feature.id == strategy.featureId)[0];
        var axis = F.transformVector(d.setup.sourceToMold,
          feature.draft.axis.x,
          feature.draft.axis.y,
          feature.draft.axis.z);
        var direction = strategy.withdrawal;
        var aligned = direction != null
          && axis.x * direction.x + axis.y * direction.y + axis.z * direction.z > 1 - 1e-8;
        if (feature.draft.degrees == 0 || !aligned) {
          CastingMoldSupport.request(result,
            "draft-" + feature.id,
            ReleaseAlternative,
            [feature.id],
            "Rigid former needs positive source draft aligned with its withdrawal, or a declared sacrificial alternative.",
            "tooling.former.draft." + feature.id);
        }
        else {
          result.validation.push(materia.tooling.process.FillAnalysis.check("tooling.former.draft." + feature.id,
            [feature.id],
            Pass,
            "Positive source draft is aligned with the declared withdrawal; CAD verifies the complete removal sweep.",
            []));
        }
      }
    }
    for (former in result.formers) {
      if (former.featureIds.length == 0 && former.draftDegrees == 0) {
        CastingMoldSupport.request(result,
          "draft-" + former.volume.id,
          ReleaseAlternative,
          [former.volume.id],
          (former.volume.id.startsWith("envelope-former-")
          ? "Envelope-shaping zero-draft rigid former needs release qualification or a supported source/setup alternative."
          : "Bed-backing zero-draft rigid former needs a source/setup or supported sacrificial-tooling change; draft on a different feature does not qualify this part."),
          "tooling.former.draft." + former.volume.id);
      }
    }
    var handlingQualified = CastHandling.qualified(d, o, result.handling);
    if (result.handling.requiresFlip && !CastHandling.sourceDeclared(d) && !handlingQualified) {
      CastingMoldSupport.request(result,
        "handling-source-points",
        LiftingPoints,
        [d.input.id],
        "Declare lifting inserts with unoccupied pre-cast threads, or a qualified external cradle.",
        "tooling.handling.lifting-points");
    }
    else {
      result.validation.push(materia.tooling.process.FillAnalysis.check("tooling.handling.lifting-points",
        [d.input.id].concat(CastHandling.liftingIds(d)),
        Pass,
        "Source lifting connections are declared, a cradle is qualified, or this setup needs no flip.",
        []));
    }
    result.validation.push(materia.tooling.process.FillAnalysis.check("tooling.handling.flip",
      [d.input.id],
      !result.handling.requiresFlip || handlingQualified ? Pass : Pending,
      "Equipment capacity, measured mass/CoM and the flip procedure require separate handling evidence.",
      []));
    for (seat in o.precision) {
      var source = d.input.inserts.filter(i -> i.id == seat.insertId)[0];
      var stock = InterfaceQualification.finishingStock(d.input, source);
      if (stock.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) result.validation.push(stock);
      else CastingMoldSupport.requestDecision(result, "allowance-" + seat.insertId, InterfaceAllowance, stock);
      var replication = InterfaceQualification.replicationRequirement(source, seat);
      if (replication != null) result.validation.push(replication);
    }
    for (insert in d.input.inserts) {
      if (insert.origin is Fabricated(manufacturing)) {
        for (report in InsertManufacturingPlan.mountingHoleReports(manufacturing)) {
          if (report.status
            == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail) {
            var rule = InsertManufacturingPlan.mountingRule(insert.id, report.holeId);
            var finding = result.validation.filter(check -> check.rule == rule)[0];
            CastingMoldSupport.requestDecision(result,
              "hole-route-" + insert.id + "-" + report.holeId,
              DesignChangeKind.MountingHoleRoute,
              finding);
          }
        }
      }
    }
    var missingJoint = FoundationJointQualification.missingSource(d.input);
    if (missingJoint != null) {
      CastingMoldSupport.requestDecision(result,
        "foundation-joint-source",
        DesignChangeKind.FoundationJointDefinition,
        missingJoint);
    }

    var validation = result.validation.concat([
      materia.tooling.ToolingValidation.ToolingReadiness.pending("closure-loads",
        [d.input.id],
        "Wall/pad clamps, braces and uplift capacity require qualification"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("materials-process",
        [d.recipe.id],
        "Adhesive, covering, receiver-closure compound, release and cure compatibility require qualification"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("precision-interfaces",
        [d.input.id],
        "Replication and grout interfaces require evidence"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("anchorage-compaction",
        [d.input.id],
        "Anchorage and compaction loads require evidence")
    ]);
    if (d.input.inserts.length > 0) {
      validation.push(materia.tooling.ToolingValidation.ToolingReadiness.pending("insert-fixtures",
        [for (i in d.input.inserts) i.id],
        "Attachment, datum accuracy and thread protection require evidence"));
    }
    var finished:CastingMoldPlan = {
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
      openings: result.openings,
      hardware: result.hardware,
      changeRequests: result.changeRequests,
      validation: validation,
      fabrication: materia.tooling.ToolingValidation.ToolingReadiness.evaluate(validation)
    };
    CastingMoldValidation.validate(finished);
    return finished;
  }
}
