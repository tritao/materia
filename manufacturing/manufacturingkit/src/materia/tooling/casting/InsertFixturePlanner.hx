package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertHole;
import materia.casting.InsertHole.InsertHoleCodec;
import materia.tooling.ToolingRecipe.ToolingHardware;
import materia.tooling.panel.PanelPlan.PanelOperationKind;

typedef FixtureScrewStock = {
  var thread:InsertThread;
  var lengths:Array<Float>;
  /** Nominal threaded span from the tip, clipped to each selected stock length. */
  var threadedLength:Float;
  var washerThickness:Float;
  var driverDiameter:Float;
  var driverToolDiameter:Float;
}

typedef InsertPlateOptions = {
  var id:String;
  var insertIds:Array<String>;
  var contactZ:Float;
  var edgeMargin:Float;
  var locatorEndInset:Float;
  var locatorSideInset:Float;
  var screwStock:Array<FixtureScrewStock>;
}

typedef InsertPlateSite = {
  var id:String;
  var insertId:String;
  var sourceHoleId:String;
  var entry:AssemblyFrame;
  var thread:InsertThread;
  var screwLength:Float;
  var insertion:Float;
  var engagement:Float;
  var clearanceDiameter:Float;
  var washerThickness:Float;
  var driverDiameter:Float;
  var plug:Null<{diameter:Float, length:Float, materialSpec:String}>;
}

typedef InsertPlatePlan = {
  var document:materia.tooling.ToolingDocument;
  var options:InsertPlateOptions;
  var assembly:materia.tooling.panel.PanelAssemblyPlan.PanelAssemblyRecord;
  var sites:Array<InsertPlateSite>;
  var penetrations:Array<CastingMoldPlan.PenetrationPlan>;
  var primary:{x:Float, y:Float};
  var secondary:{x:Float, y:Float};
  var clampPoints:Array<{x:Float, y:Float}>;
  var validation:Array<materia.tooling.ToolingValidation>;
  var changeRequests:Array<materia.tooling.casting.CastingMoldPlan.DesignChangeRequest>;
  var masks:Array<{insertId:String, protection:materia.tooling.casting.CastingMoldPlan.BoreMaskProtection}>;
}

/** All mold constructions use the same source-thread access and axial depth budget. */
class InsertFixturePlanner {
  /** The declared stock width is a minimum. Source-thread clearance and the
   * existing primary/secondary pin ligaments determine the usable datum post. */
  public static function requiredPostWidth(input:CastingToolingInput, recipe:materia.tooling.ToolingRecipe):Float {
    final h = recipe.hardware;
    final pin = h.fixturePinDiameter + recipe.jointClearance;
    var width = h.datumPostWidth;
    for (insert in input.inserts) {
      for (end in materia.casting.InsertSpec.InsertBodyCodec.planarEndFrames(insert.body)) {
        final face = F.compose(insert.pose, end);
        for (hole in availableHoles(insert)) {
          final fixing = select(hole, insert.pose, face, h);
          if (fixing == null) continue;
          final spacing = Math.max(h.fixturePinSpacing,
            fixing.clearanceDiameter + pin + h.secondaryPinTravel + 2 * recipe.minimumLigament);
          width = Math.max(width, spacing + pin + h.secondaryPinTravel + 2 * recipe.minimumLigament);
        }
      }
    }
    return width;
  }

  /** Reuse only source threads. Prefer an actual panel receiver, then a
   * bed-facing end; equal choices keep the authored positive-end convention.
   * An unresolved hole route may nominate a face but never becomes a fixing. */
  public static function mountingFace(insert:CastingToolingInput.CastingToolingInsert,
      sourceToMold:AssemblyFrame,
      hardware:ToolingHardware,
      ?panels:Array<materia.tooling.panel.PanelAssemblyPlan.PanelPlacement>):AssemblyFrame {
    final stock = F.compose(sourceToMold,
      insert.pose);
    final ends = materia.casting.InsertSpec.InsertBodyCodec.planarEndFrames(insert.body);
    var selected = F.compose(stock, ends[0]);
    var best = Math.NEGATIVE_INFINITY;
    final available = availableHoles(insert);
    for (end in ends) {
      final face = F.compose(stock, end);
      final usable = available.any(hole -> select(hole, stock, face, hardware) != null);
      if (!usable && !unresolvedFixing(insert, stock, face, hardware)) continue;
      final normal = F.transformVector(face, 0, 0, 1);
      final direct = panels != null && DatumFixtures.panelOnFace(panels, face) != null;
      final score = (direct ? 4 : 0) - normal.z;
      if (score > best + 1e-8) {
        selected = face;
        best = score;
      }
    }
    return selected;
  }

  public static function physicalEnd(insert:CastingToolingInput.CastingToolingInsert,
      sourceToMold:AssemblyFrame,
      face:AssemblyFrame):Bool {
    final stock = F.compose(sourceToMold, insert.pose);
    return materia.casting.InsertSpec.InsertBodyCodec.planarEndFrames(insert.body)
      .count(end -> materia.tooling.ToolingCodec.canonical(F.compose(stock,
      end)) == materia.tooling.ToolingCodec.canonical(face)) == 1;
  }

  public static function holes(insert:materia.tooling
    .casting.CastingToolingInput.CastingToolingInsert):Array<InsertHole> return materia.casting.InsertStages.holes({
      body: insert.body,
      holes: insert.holes,
      origin: insert.origin,
      anchorage: insert.anchorage,
      interfaces: insert.interfaces
    },
    materia.casting.InsertStages.InsertStage.BeforeCasting);

  public static function availableHoles(insert:materia.tooling
    .casting.CastingToolingInput.CastingToolingInsert):Array<InsertHole> {
    final occupied = materia.casting.InsertAnchorage.InsertAnchorageCodec.occupiedHoleIds(insert.anchorage);
    return holes(insert).filter(hole -> !occupied.contains(hole.id));
  }

  public static function unresolvedFixing(insert:materia.tooling.casting.CastingToolingInput.CastingToolingInsert,
      pose:AssemblyFrame,
      face:AssemblyFrame,
      hardware:ToolingHardware):Bool {
    switch insert.origin {
      case Catalogue(_):
        return false;
      case Fabricated(manufacturing):
        for (hole in insert.holes) {
          if (hole.thread != null
            && !manufacturing.holeRoutes.any(route -> route.holeId == hole.id)) {
            final requirements =
              manufacturing.mountingRequirements.filter(requirement -> requirement.holeId == hole.id);
            if (requirements.length > 0) {
              switch materia.casting.HoleClearanceBudget.HoleClearanceBudgets.choose(requirements[0].budget,
                requirements[0].permittedRoutes) {
                case AwaitInputs(_):
                case UsePreCast(_), UseTransfer(_), ProposeTransfer(_), ChangeDesign(_):
                  continue;
              }
            }
            // Inspect only an existing hole's physical raw-stock geometry.
            // The source route and clearance budget remain untouched.
            final spec:materia.casting.InsertSpec = {
              body: insert.body,
              holes: insert.holes,
              origin: insert.origin,
              anchorage: insert.anchorage,
              interfaces: insert.interfaces
            };
            for (candidate in materia.casting.InsertStages.rawGeometryForServiceHoles(spec, [hole.id])) {
              if (select(candidate,
                pose,
                face,
                hardware) != null) {
                return true;
              }
            }
          }
        }
    }
    return false;
  }

  public static function missingFixing(insert:materia.tooling.casting.CastingToolingInput.CastingToolingInsert,
      pose:AssemblyFrame,
      face:AssemblyFrame,
      hardware:ToolingHardware):{
        change:Null<materia.tooling.casting.CastingMoldPlan.DesignChangeRequest>,
        check:materia.tooling.ToolingValidation
      } {
    if (unresolvedFixing(insert, pose, face, hardware)) {
      return {
        change: null,
        check: materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.fixture.hole-stage." + insert.id,
          [insert.id],
          "Fixture blocked until the source declares whether its fixing thread exists before casting.")
      };
    }
    final rule = "tooling.fixture.source-hole." + insert.id;
    return {
      change: {
        id: materia.tooling.ToolingIds.derive("fixture-hole-", insert.id),
        kind: materia.tooling.casting.CastingMoldPlan.DesignChangeKind.InsertFixtureHole,
        sourceIds: [insert.id],
        reason: "Declare an accessible pre-cast steel thread facing the fixture; tooling creates no source hole.",
        blockingChecks: [rule]
      },
      check: materia.tooling.ToolingValidation.ToolingReadiness.pending(rule,
        [insert.id],
        "Fixture blocked: no usable source thread declared before casting.")
    };
  }

  public static function validateMissingFixing(insert:materia.tooling.casting.CastingToolingInput.CastingToolingInsert,
      pose:AssemblyFrame,
      face:AssemblyFrame,
      hardware:ToolingHardware,
      validation:Array<materia.tooling.ToolingValidation>,
      changes:Array<materia.tooling.casting.CastingMoldPlan.DesignChangeRequest>):Void {
    final decision = missingFixing(insert,
      pose, face, hardware);
    final matches = validation.filter(row -> row.rule == decision.check.rule);
    if (matches.length != 1 || materia.tooling.ToolingCodec.canonical(matches[0]) != materia.tooling.ToolingCodec
      .canonical(decision.check)) {
      throw "Missing fixing decision differs from source hole stages: " + insert.id;
    }
    final change = decision.change;
    final requests = changes.filter(row -> row.id == materia.tooling.ToolingIds.derive("fixture-hole-",
      insert.id));
    if (change == null ? requests.length != 0 : requests.length != 1
      || materia.tooling.ToolingCodec.canonical(requests[0]) != materia.tooling.ToolingCodec
      .canonical(change)) {
      throw "Missing fixing change request differs from source hole stages: " + insert.id;
    }
  }

  /** Reusable two-plate datum carrier. Only source holes facing the plate are used.
   * Screw lengths are selected from declared stock after the complete depth budget.
   * This constructs no thread in tooling and makes no fixture-accuracy claim.
   */
  public static function plate(document:materia.tooling.ToolingDocument, options:InsertPlateOptions):InsertPlatePlan {
    final d = materia.tooling.ToolingCodec.copy(document);
    options = copyOptions(options);
    final supportFace = F.fromRotationMatrix(0, 0, options.contactZ, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    materia.tooling.ToolingIds.validate(options.id);
    for (value in [options.edgeMargin, options.locatorEndInset, options.locatorSideInset]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Fixture plate layout dimensions must be positive";
      }
    }
    if (!Math.isFinite(options.contactZ) || options.insertIds == null || options.insertIds.length == 0
      || options.screwStock == null) {
      throw "Fixture plate needs a contact plane and selected inserts";
    }
    final ids = options.insertIds.copy();
    std.Comparison.sort(ids);
    options = {
      id: options.id,
      insertIds: ids.copy(),
      contactZ: options.contactZ,
      edgeMargin: options.edgeMargin,
      locatorEndInset: options.locatorEndInset,
      locatorSideInset: options.locatorSideInset,
      screwStock: options.screwStock
    };
    for (choice in options.screwStock) {
      if (choice.lengths == null || choice.lengths.length == 0) throw "Fixture screw stock needs declared lengths";
      if (!Math.isFinite(choice.threadedLength)
        || choice.threadedLength <= 0) {
        throw "Fixture screw stock needs a positive threaded length";
      }
      std.Comparison.sort(choice.lengths);
      for (i in 0...choice.lengths.length) {
        if (!Math.isFinite(choice.lengths[i]) || choice.lengths[i] <= 0 || (i > 0
          && choice.lengths[i] == choice.lengths[i - 1])) {
          throw "Fixture screw stock lengths must be positive and unique";
        }
      }
    }
    options.screwStock.sort((a, b) -> std.Comparison.compare(materia.tooling.ToolingCodec.canonical(a.thread),
      materia.tooling.ToolingCodec.canonical(b.thread)));
    for (i in 0...ids.length) {
      if (i > 0 && ids[i] == ids[i - 1]) throw "Duplicate fixture insert: " + ids[i];
    }
    final xs:Array<Float> = [];
    final ys:Array<Float> = [];
    final zs:Array<Float> = [];
    for (prism in d.input.envelope) {
      final pose = F.compose(d.setup.sourceToMold, prism.pose);
      for (point in prism.profile) {
        for (z in [0.0, prism.height]) {
          final at = F.transformPoint(pose, point.x, point.y, z);
          xs.push(at.x);
          ys.push(at.y);
          zs.push(at.z);
        }
      }
    }
    std.Comparison.sort(xs);
    std.Comparison.sort(ys);
    std.Comparison.sort(zs);
    final minX = xs[0] - options.edgeMargin;
    final minY = ys[0] - options.edgeMargin;
    final width = xs[xs.length - 1] - xs[0] + 2 * options.edgeMargin;
    final depth = ys[ys.length - 1] - ys[0] + 2 * options.edgeMargin;
    if (2 * options.locatorEndInset >= width || 2 * options.locatorSideInset >= depth || options.locatorSideInset
      >= options.edgeMargin) {
      throw "Fixture locators and clamps must stay outside the casting footprint";
    }
    final primary = {x: options.locatorEndInset, y: options.locatorSideInset};
    final secondary = {x: width - options.locatorEndInset, y: options.locatorSideInset};
    final clamps = [
      {x: primary.x, y: depth - options.locatorSideInset},
      {x: secondary.x, y: depth - options.locatorSideInset}
    ];
    final recipe = d.recipe;
    final hardware = recipe.hardware;
    final thickness = recipe.panel.measuredThickness;
    var pair = materia.tooling.panel.PanelJoints.pinBolt(options.id,
      recipe.panel, {
        pinDiameter: hardware.fixturePinDiameter,
        clearance: recipe.jointClearance,
        secondaryTravel: hardware.secondaryPinTravel,
        boltHole: hardware.supportClearanceDiameter,
        router: hardware.fixtureSlotToolDiameter,
        ligament: recipe.minimumLigament,
        layout: {width: width, height: depth, primary: primary, secondary: secondary, bolt: clamps[0]}
      });
    final baseJoint = pair.joint;
    pair = {
      fixed: pair.fixed,
      moving: pair.moving,
      joint: {
        id: baseJoint.id,
        kind: baseJoint.kind,
        fixedId: baseJoint.fixedId,
        movingId: baseJoint.movingId,
        fixedFrame: baseJoint.fixedFrame,
        movingFrame: baseJoint.movingFrame,
        clearance: baseJoint.clearance,
        closure: baseJoint.closure,
        liningAllowance: recipe.jointLiningAllowance,
        machiningAllowance: recipe.jointMachiningAllowance,
        fits: baseJoint.fits,
        seat: baseJoint.seat,
        pins: baseJoint.pins
      }
    };
    for (panel in [pair.fixed, pair.moving]) {
      final closure = withThrough(materia.tooling.panel.PanelJoints.operation("second-closure",
        Drill,
        materia.tooling.panel.PanelContours.circle(clamps[1].x, clamps[1].y, hardware.supportClearanceDiameter / 2),
        thickness,
        hardware.supportClearanceDiameter),
        true);
      panel.operations.push(closure);
    }
    final sites:Array<InsertPlateSite> = [];
    final changes:Array<materia.tooling.casting.CastingMoldPlan.DesignChangeRequest> = [];
    final masks:Array<{insertId:String, protection:materia.tooling.casting.CastingMoldPlan.BoreMaskProtection}> = [];
    var validation = InsertQualifications.check(d.input.inserts.filter(row -> ids.contains(row.id)));
    final onFormFace = Math.abs(options.contactZ - zs[0]) <= 1e-7;
    if (!onFormFace) {
      validation.push(materia.tooling.ToolingValidation.ToolingReadiness
        .pending("tooling.fixture.integration." + options.id,
        ids,
        "Carrier is not on the casting envelope's lower form face; integrate the separate bed, support and sealing paths"));
    }
    final outsideScope = d.input.inserts.filter(row -> !ids.contains(row.id));
    if (outsideScope.length > 0) {
      validation.push(materia.tooling.ToolingValidation.ToolingReadiness
        .pending("tooling.fixture.coverage." + options.id,
        [for (row in outsideScope) row.id],
        "Inserts outside this carrier's declared scope require their own fixture and hole protection"));
    }
    for (id in ids) {
      final matches = d.input.inserts.filter(row -> row.id == id);
      if (matches.length != 1) throw "Unknown fixture insert: " + id;
      final insert = matches[0];
      final count = sites.length;
      validation = validation.concat(protectionValidation(insert));
      final pose = F.compose(d.setup.sourceToMold, insert.pose);
      for (hole in availableHoles(insert)) {
        final fixing = select(hole, pose, supportFace, hardware);
        if (fixing == null) continue;
        final thread = hole.thread;
        if (thread == null) continue;
        final sealRadius = switch materia.casting.InsertSpec.InsertBodyCodec.mouth(insert.body) {
          case Box(boxWidth, boxDepth, _):
            Math.min(boxWidth / 2 - Math.abs(hole.frame.x), boxDepth / 2 - Math.abs(hole.frame.y));
          case Cylinder(diameter, _):
            diameter / 2 - Math.sqrt(hole.frame.x * hole.frame.x + hole.frame.y * hole.frame.y);
        };
        if (sealRadius - fixing.clearanceDiameter / 2
          < hardware.sealMargin - 1e-7) {
          throw "Fixture insert sealing margin exceeded: " + id + "/" + hole.id;
        }
        final stock = options.screwStock.filter(row -> materia.tooling.ToolingCodec.canonical(row.thread)
          == materia.tooling.ToolingCodec.canonical(thread));
        if (stock.length != 1) throw "Fixture screw stock must identify one source thread: " + id + "/" + hole.id;
        final choice = stock[0];
        for (value in [choice.washerThickness,
          choice.driverDiameter, choice.driverToolDiameter]) {
          if (!Math.isFinite(value)
            || value <= 0) {
            throw "Fixture screw hardware dimensions must be positive";
          }
        }
        if (choice.driverDiameter <= fixing.clearanceDiameter) throw "Fixture driver access must pass the screw head";
        final lengths = choice.lengths.copy();
        std.Comparison.sort(lengths);
        var length:Null<Float> = null;
        final limits = InsertHoleCodec.threadLimits(hole);
        var tipDepth = hole.relief == null ? InsertHoleCodec.threadDepth(hole) : hole.depth;
        if (fixing.plug != null) tipDepth = Math.min(tipDepth, hole.depth - fixing.plug.length);
        for (candidate in lengths) {
          if (!Math.isFinite(candidate) || candidate <= 0) throw "Fixture screw stock lengths must be positive";
          final insertion = candidate - thickness - choice.washerThickness;
          final bearing = F.compose(fixing.entry, F.translation(0, 0, -thickness - choice.washerThickness));
          final fit = materia.casting.ThreadedFastenerFit.checkIntervals(hole,
            fixing.entry,
            {shankLength: candidate, threadedLength: Math.min(candidate, choice.threadedLength), bearingFrame: bearing},
            id + "/" + hole.id);
          if (length == null && !fit.any(check -> !check.passed)
            && insertion + limits.minTipGap <= tipDepth + 1e-7) {
            length = candidate;
          }
        }
        if (length
          == null) {
          throw "No stock fixture screw satisfies source thread engagement and tip gap: " + id + "/" + hole.id;
        }
        final x = fixing.entry.x - minX;
        final y = fixing.entry.y - minY;
        final holeHash = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(hole.id)).toHex();
        final siteId = materia.tooling.ToolingIds.derive("fixture-",
          id,
          "-" + holeHash.slice(holeHash.startIndex(), holeHash.utf8Bytes().textIndex(12)));
        final clearance = withThrough(materia.tooling.panel.PanelJoints.operation(siteId,
          Drill,
          materia.tooling.panel.PanelContours.circle(x, y, fixing.clearanceDiameter / 2),
          thickness,
          fixing.clearanceDiameter),
          true);
        pair.moving.operations.push(clearance);
        pair.moving.contactOpenings.push(siteId);
        final access = withThrough(materia.tooling.panel.PanelJoints.operation(materia.tooling.ToolingIds.derive("",
          siteId,
          "-access"),
          InsideProfile,
          materia.tooling.panel.PanelContours.circle(x, y, choice.driverDiameter / 2),
          thickness,
          choice.driverToolDiameter),
          true);
        pair.fixed.operations.push(access);
        sites.push({
          id: siteId,
          insertId: id,
          sourceHoleId: hole.id,
          entry: fixing.entry,
          thread: thread,
          screwLength: length,
          insertion: length - thickness - choice.washerThickness,
          engagement: fixing.engagement,
          clearanceDiameter: fixing.clearanceDiameter,
          washerThickness: choice.washerThickness,
          driverDiameter: choice.driverDiameter,
          plug: fixing.plug
        });
      }
      for (hole in availableHoles(insert)) {
        if (sites.any(site -> site.insertId == id && site.sourceHoleId == hole.id)) continue;
        final holeHash = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(hole.id)).toHex();
        final maskId = materia.tooling.ToolingIds.derive("mask-",
          id,
          "-" + holeHash.slice(holeHash.startIndex(), holeHash.utf8Bytes().textIndex(12)));
        final entry = F.compose(pose, hole.frame);
        final axis = F.transformVector(entry, 0, 0, -1);
        masks.push({insertId: id, protection: mask(hole, maskId, hardware.plugDepth, axis)});
      }
      if (sites.length == count) {
        final decision = missingFixing(insert, pose, supportFace, hardware);
        final change = decision.change;
        if (change != null) changes.push(change);
        validation.push(decision.check);
      }
    }
    final penetrations:Array<CastingMoldPlan.PenetrationPlan> = [];
    for (panel in [pair.fixed, pair.moving]) {
      for (operation in panel.operations) {
        if (!operation.through || operation.kind == OutsideProfile) continue;
        final matches = sites.filter(site -> panel.id == pair.moving.id && operation.id == site.id);
        final site:Null<InsertPlateSite> = onFormFace && matches.length == 1 ? matches[0] : null;
        penetrations.push({
          panelId: panel.id,
          operationId: operation.id,
          kind: site == null ? OutsideCasting : InsertSealed,
          insertId: site?.insertId,
          sourceHoleId: site?.sourceHoleId,
          coreId: null,
          sealMargin: hardware.sealMargin,
          sealMaterial: hardware.sealMaterial,
          sealingFace: site?.entry,
          plug: site?.plug
        });
      }
    }
    final baseAssembly = materia.tooling.panel.PanelAssemblyPlan.pair(pair,
      F.translation(minX, minY, options.contactZ - 2 * thickness));
    final assembly:materia.tooling.panel.PanelAssemblyPlan.PanelAssemblyRecord = {
      id: baseAssembly.id,
      joints: baseAssembly.joints,
      members: [for (member in baseAssembly.members) {
        panel: member.panel,
        pose: member.pose,
        withdrawal: {x: 0, y: 0, z: -1}
      }]
    };
    materia.tooling.panel.PanelAssemblyPlan.validate(assembly);
    validation.push(materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.fixture.accuracy." + options.id,
      ids,
      "Locator fit and six-DOF fixture accuracy require an allocated tolerance budget and physical evidence"));
    validation.push(materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.fixture.seal." + options.id,
      ids,
      "Source thread fixing has no bore mask; qualify the mouth-face seal and release before casting"));
    return {
      document: d,
      options: options,
      assembly: assembly,
      sites: sites,
      penetrations: penetrations,
      primary: primary,
      secondary: secondary,
      clampPoints: clamps,
      validation: validation,
      changeRequests: changes,
      masks: masks
    };
  }

  static function withThrough(op:materia.tooling.panel.PanelPlan.PanelOperation,
      through:Bool):materia.tooling.panel.PanelPlan.PanelOperation return {
        id: op.id,
        kind: op.kind,
        contour: op.contour,
        side: op.side,
        setupId: op.setupId,
        depth: op.depth,
        through: through,
        toolDiameter: op.toolDiameter,
        reliefToolDiameter: op.reliefToolDiameter,
        accessVia: op.accessVia
      };

  static function copyOptions(options:InsertPlateOptions):InsertPlateOptions {
    if (options == null || options.insertIds == null
      || options.screwStock == null) {
      throw "Fixture plate needs selected inserts and declared screw stock";
    }
    materia.casting.CastingFeatureCodec.fields(options,
      ["id", "insertIds", "contactZ", "edgeMargin", "locatorEndInset", "locatorSideInset", "screwStock"]);
    final stock:Array<FixtureScrewStock> = [];
    for (row in options.screwStock) {
      materia.casting.CastingFeatureCodec.fields(row,
        ["thread", "lengths", "threadedLength", "washerThickness", "driverDiameter", "driverToolDiameter"]);
      if (row.thread == null || row.lengths == null) throw "Fixture screw stock needs a source thread and lengths";
      final t = row.thread;
      stock.push({
        thread: {
          designation: t.designation,
          majorDiameter: t.majorDiameter,
          pitch: t.pitch,
          starts: t.starts,
          hand: t.hand,
          internal: t.internal,
          toleranceClass: t.toleranceClass,
          profile: t.profile
        },
        lengths: row.lengths.copy(),
        threadedLength: row.threadedLength,
        washerThickness: row.washerThickness,
        driverDiameter: row.driverDiameter,
        driverToolDiameter: row.driverToolDiameter
      });
    }
    return {
      id: options.id,
      insertIds: options.insertIds.copy(),
      contactZ: options.contactZ,
      edgeMargin: options.edgeMargin,
      locatorEndInset: options.locatorEndInset,
      locatorSideInset: options.locatorSideInset,
      screwStock: stock
    };
  }

  public static function validatePlate(plan:InsertPlatePlan):Void {
    final rebuilt = plate(plan.document, plan.options);
    if (materia.tooling.ToolingCodec.canonical(rebuilt) != materia.tooling.ToolingCodec.canonical(plan))
      throw "Insert fixture plan differs from source holes and declared setup";
  }

  public static function protectionValidation(insert:materia.tooling
    .casting.CastingToolingInput.CastingToolingInsert):Array<materia.tooling.ToolingValidation> {
    final result:Array<materia.tooling.ToolingValidation> = [];
    for (hole in availableHoles(insert)) {
      final thread = hole.thread;
      if (thread == null) continue;
      final reason = if (hole.counterbore != null) "A separate counterbore sealing cap must be specified."
        else if (thread.profile != Metric || thread.hand != Right
        || thread.starts != 1) "Select protection hardware for this non-standard set-screw thread." else null;
      if (reason != null) {
        result.push({
          rule: "tooling.fixture.hole-protection." + insert.id + "." + hole.id,
          affectedIds: [insert.id, hole.id],
          status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported,
          severity: materia.tooling.ToolingDiagnostic.ToolingSeverity.Error,
          message: reason,
          evidence: []
        });
      }
    }
    return result;
  }

  public static function mask(hole:InsertHole, id:String, plugLength:Float,
      withdrawal:{x:Float, y:Float, z:Float}):materia.tooling.casting.CastingMoldPlan.BoreMaskProtection {
    final threaded = hole.thread != null;
    if (threaded
      && plugLength > InsertHoleCodec.threadDepth(hole)) {
      throw "Threaded plug exceeds usable source thread: " + hole.id;
    }
    if (threaded && plugLength * (hole.extent == Through ? 2 : 1) + InsertHoleCodec.threadLimits(hole).minTipGap
      > hole.depth + 1e-7) {
      throw "Thread protection exceeds source hole depth budget: " + hole.id;
    }
    return {
      sourceHoleId: hole.id,
      hardwareId: id,
      plugLength: threaded ? plugLength : null,
      farEndId: threaded && hole.extent == Through ? materia.tooling.ToolingIds.derive("far-end-", id) : null,
      withdrawal: withdrawal
    };
  }

  /** Entry depth before full teeth begin, in the source hole's own frame. */
  public static function threadStart(hole:InsertHole):Float {
    final counterbore = hole.counterbore;
    return counterbore?.depth ?? 0.0;
  }
  public static function minimumInsertion(hole:InsertHole):Float return threadStart(hole)
    + InsertHoleCodec.threadLimits(hole).minEngagement;

  /**
   * The longest planned fixture screw, grip plus insertion. The ISO 4762 preferred lengths end at 200 mm, and up to 5 mm
   * of that goes through the washer under the head.
   */
  public static inline final LONGEST_FIXTURE_SCREW_MM = 195.0;

  /** How a fixing of this planned length is made: a standard screw, or a cut stud where no screw is long enough. */
  public static function fixingKind(length:Float):materia.tooling.casting.CoreSupport.SupportHardwareKind
    return length > LONGEST_FIXTURE_SCREW_MM ? FixtureStud : FixtureScrew;

  /** Hole +Z points into steel; support-face +Z points out of steel. */
  public static function facing(entry:AssemblyFrame, face:AssemblyFrame):Bool {
    final axis = F.transformVector(entry, 0, 0, 1);
    final normal = F.transformVector(face, 0, 0, 1);
    final alignment = axis.x * normal.x + axis.y * normal.y + axis.z * normal.z;
    final distance = (entry.x - face.x) * normal.x + (entry.y - face.y) * normal.y + (entry.z - face.z) * normal.z;
    return alignment <= -1 + 1e-8 && Math.abs(distance) <= 1e-7;
  }

  public static function select(hole:InsertHole,
      insertToMold:AssemblyFrame,
      supportFace:AssemblyFrame,
      hardware:ToolingHardware):Null<{
        entry:AssemblyFrame,
        engagement:Float,
        insertion:Float,
        clearanceDiameter:Float,
        plug:Null<{diameter:Float, length:Float, materialSpec:String}>
      }> {
    final entry = F.compose(insertToMold, hole.frame);
    final thread = hole.thread;
    if (thread == null || !facing(entry, supportFace)) return null;
    if (hole.extent == Through
      && hardware.plugMaterial != "steel") {
      throw "Unsupported threaded fixing plug material: " + hardware.plugMaterial;
    }
    final plug = hole.extent == Through ? {
      diameter: thread.majorDiameter, length: hardware.plugDepth, materialSpec: hardware.plugMaterial
    }
      : null;
    final limits = InsertHoleCodec.threadLimits(hole);
    final insertion = minimumInsertion(hole);
    final occupied = insertion + limits.minTipGap + (plug?.length ?? 0);
    final tipDepth = hole.relief == null ? InsertHoleCodec.threadDepth(hole) : hole.depth;
    if (occupied > hole.depth + 1e-7 || insertion > InsertHoleCodec.threadDepth(hole) + 1e-7
      || insertion + limits.minTipGap > tipDepth + 1e-7) {
      return null;
    }
    return {
      entry: entry,
      engagement: limits.minEngagement,
      insertion: insertion,
      clearanceDiameter: hole.clearanceDiameter,
      plug: plug
    };
  }
}
