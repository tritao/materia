package materia.tooling.casting;

import materia.casting.BoxAlgebra;

import materia.assembly.AssemblyFrames as F;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.ToolingIds;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.BoreMaskProtection;
import materia.tooling.casting.CastingMoldPlan.InsertFixtureFixing;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.CastingMoldPlan.MoldInsertFixture;
import materia.tooling.casting.CastingMoldPlan.MoldOpenings;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.CastingMoldPlan.PenetrationPlan;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;
import materia.tooling.casting.CoreSupport;
import materia.tooling.casting.CoreSupport.SupportHardware;
import materia.tooling.panel.PanelAssemblyPlan.PanelPlacement;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelJoints;

/** Nominal supports, located by pins and clamped into source steel threads.
 * Loose pins/screws/masks must be released before the solid-only removal graphs.
 * No source insert thread or pin hole is invented.
 */
class DatumFixtures {
  /** Match an authored mounting plane to a real shell contact plane. The
   * subsequent contact and penetration checks prove the footprint and holes.
   */
  public static function panelOnFace(panels:Array<PanelPlacement>,
      face:materia.assembly.AssemblyRecord.AssemblyFrame):Null<PanelPlacement> {
    final matches:Array<PanelPlacement> = [];
    for (panel in panels) {
      if (contactSurface(panel, face) != null) matches.push(panel);
    }
    if (matches.length > 1) throw "Insert mounting plane matches multiple receiver panels";
    return matches.length == 0 ? null : matches[0];
  }

  /** Shared finished contact plane, including a routed receiver floor. */
  public static function contactSurface(panel:PanelPlacement,
      face:materia.assembly.AssemblyRecord.AssemblyFrame):Null<Float> {
    final t = panel.panel.stock.measuredThickness;
    final surface:Null<Float> = switch panel.panel.contactFace {
      case materia.tooling.ToolingEnums.ContactFace.PositiveZ:
        t;
      case materia.tooling.ToolingEnums.ContactFace.NegativeZ:
        0.0;
      case materia.tooling.ToolingEnums.ContactFace.None:
        null;
      default:
        throw "Unknown fixture panel contact face";
    };
    if (surface == null) return null;
    final local = F.compose(F.inverse(panel.pose), face);
    final normal = F.transformVector(local, 0, 0, 1);
    final expected = panel.panel.contactFace == materia.tooling.ToolingEnums.ContactFace.PositiveZ ? -1.0 : 1.0;
    if (normal.z * expected < 1 - 1e-8
      || !materia.casting.CastingProfileGeometry.inside(PanelContours.outside(panel.panel),
      local.x,
      local.y)) {
      return null;
    }
    if (Math.abs(local.z - surface) < 1e-7) return surface;
    for (operation in panel.panel.operations) {
      if (!operation.through
        && (operation.kind == Pocket || operation.kind == Rebate)) {
        final floor = operation.side == MachiningSide.PositiveZ ? t - operation.depth : operation.depth;
        if (Math.abs(local.z - floor) < 1e-7 && materia.casting.CastingProfileGeometry.inside(operation.contour,
          local.x,
          local.y)) {
          return floor;
        }
      }
    }
    return null;
  }

  static function panelGrip(panel:PanelPlacement, entry:materia.assembly.AssemblyRecord.AssemblyFrame):Float {
    final local = F.compose(F.inverse(panel.pose), entry);
    final axis = F.transformVector(local, 0, 0, 1);
    if (Math.abs(axis.z) < 1 - 1e-7) throw "Panel fixing is not normal to its receiver";
    final t = panel.panel.stock.measuredThickness;
    final grip = axis.z > 0 ? local.z : t - local.z;
    if (grip <= 0 || grip > t + 1e-7) throw "Panel fixing has no positive receiver stack";
    return grip;
  }

  /** Nominal access preference only; the native swept-removal graph verifies it.
   * Side fixtures expose the through bore toward the open core behind the seat.
   * Bed fixtures expose the mounting face. Blind holes always withdraw at entry.
   */
  static function maskWithdrawal(p:CastingMoldPlan,
      insert:CastingToolingInsert,
      hole:materia.casting.InsertHole,
      withdrawal:{x:Float, y:Float, z:Float}):{
        x:Float,
        y:Float,
        z:Float
      } {
    final stock = F.compose(p.document.setup.sourceToMold, insert.pose);
    final entry = F.compose(stock, hole.frame), axis = F.transformVector(entry, 0, 0, 1);
    var sign = -1.0;
    if (hole.thread == null && hole.extent == materia.casting.InsertHole.HoleExtent.Through) {
      final preferred = F.transformVector(stock, 0, 0, Math.abs(withdrawal.z) < 0.9 ? -1 : 1);
      if (axis.x * preferred.x + axis.y * preferred.y + axis.z * preferred.z > 0) sign = 1;
    }
    return {x: sign * axis.x, y: sign * axis.y, z: sign * axis.z};
  }
  public static function add(p:CastingMoldPlan,
      i:CastingToolingInsert,
      face:materia.assembly.AssemblyRecord.AssemblyFrame,
      datum:MoldVolume,
      withdrawal:{x:Float, y:Float, z:Float},
      bed:PanelPlacement,
      pocketId:Null<String>):Void {
    final precastHoles = InsertFixturePlanner.availableHoles(i);
    for (check in InsertFixturePlanner.protectionValidation(i)) p.validation.push(check);
    final r = p.document.recipe,
      h = r.hardware,
      dt = h.datumThickness,
      pw = InsertFixturePlanner.requiredPostWidth(p.document.input,
        r);
    var cx = face.x, cy = face.y, floor = p.cavity.z - dt;
    if (Math.abs(withdrawal.x) > 0.9) {
      cx = withdrawal.x
        > 0 ? p.cavity.x + p.cavity.width + 2 * r.panel.measuredThickness : p.cavity.x - 2 * r.panel.measuredThickness;
      floor = p.cavity.z;
      final top = face.z - dt;
      if (top > floor) {
        datum.pieces.push({
          x: cx - pw / 2,
          y: cy - pw / 2,
          z: floor,
          width: pw,
          depth: pw,
          height: top - floor
        });
      }
      final subtracted = BoxAlgebra.subtract(datum.pieces, []);
      datum.pieces.truncate(0);
      for (piece in subtracted) datum.pieces.push(piece);
    }
    final id = datum.id,
      pinDiameter = h.fixturePinDiameter,
      d = pinDiameter + r.jointClearance,
      embed = h.fixturePinEmbed;
    final primary = ToolingIds.derive("", id, "-primary-pin"), secondary = ToolingIds.derive("", id, "-secondary-pin");
    var pinSpacing = h.fixturePinSpacing, pinAlongY = false;
    for (hole in precastHoles) {
      final fixing = InsertFixturePlanner.select(hole, F.compose(p.document.setup.sourceToMold, i.pose), face, h);
      if (fixing != null) {
        pinSpacing = Math.max(pinSpacing,
          fixing.clearanceDiameter + d + h.secondaryPinTravel + 2 * r.minimumLigament);
      }
    }
    final feet = datum.pieces.filter(piece -> Math.abs(piece.z - floor) < 1e-7);
    final requiredSpan = pinSpacing + d + h.secondaryPinTravel + 2 * r.minimumLigament;
    final alongX = feet.any(piece -> piece.width >= requiredSpan);
    final alongY = feet.any(piece -> piece.depth >= requiredSpan);
    function clearFixings(vertical:Bool):Int {
      var count = 0;
      for (hole in precastHoles) {
        final fixing = InsertFixturePlanner.select(hole, F.compose(p.document.setup.sourceToMold, i.pose), face, h);
        if (fixing == null) continue;
        final bore = PanelContours.circle(fixing.entry.x, fixing.entry.y, fixing.clearanceDiameter / 2);
        var clear = true;
        for (index in 0...2) {
          final offset = index == 0 ? -pinSpacing / 2 : pinSpacing / 2;
          final x = cx + (vertical ? 0 : offset);
          final y = cy + (vertical ? offset : 0);
          final locator = index == 0 ? PanelContours.circle(x, y, d / 2) : PanelContours.obround(x,
            y,
            d + (vertical ? 0 : h.secondaryPinTravel),
            d + (vertical ? h.secondaryPinTravel : 0));
          if (materia.casting.CastingProfileGeometry.distanceBetween(bore,
            locator) < r.minimumLigament - 1e-7) {
            clear = false;
          }
        }
        if (clear) count++;
      }
      return count;
    }
    if (!alongX && !alongY) {
      // An undersized support remains blocked by the bore/ligament checks.
      pinSpacing = h.fixturePinSpacing;
    } else if (alongY && (!alongX || clearFixings(true) > clearFixings(false))) {
      pinAlongY = true;
    }
    for (index in 0...2) {
      final operationId = index == 0 ? primary : secondary;
      final offset = index == 0 ? -pinSpacing / 2 : pinSpacing / 2;
      final x = cx + (pinAlongY ? 0 : offset), y = cy + (pinAlongY ? offset : 0);
      final diameter = d;
      final depth = r.panel.measuredThickness;
      final baseOp = PanelJoints.operation(operationId,
        Drill,
        PanelContours.circle(x - bed.pose.x, y - bed.pose.y, diameter / 2),
        depth,
        diameter);
      final operation:materia.tooling.panel.PanelPlan.PanelOperation = {
        id: baseOp.id,
        kind: baseOp.kind,
        contour: baseOp.contour,
        side: baseOp.side,
        setupId: baseOp.setupId,
        depth: baseOp.depth,
        through: true,
        toolDiameter: baseOp.toolDiameter,
        reliefToolDiameter: baseOp.reliefToolDiameter,
        accessVia: pocketId
      };
      bed.panel.operations.push(operation);
      bed.panel.contactOpenings.push(operation.id);
      p.openings.push({
        panelId: bed.panel.id,
        operationId: operation.id,
        kind: ToolingOpening,
        sealingIds: [datum.id],
        protection: null,
        sealSpec: h.sealMaterial
      });
      MoldOpenings.attach(p,
        {
          panelId: bed.panel.id,
          operationId: operation.id,
          kind: InsertSealed,
          insertId: i.id,
          coreId: null,
          sealMargin: 0,
          sealMaterial: h.sealMaterial,
          sealingFace: F.translation(x, y, floor),
          plug: null
        });
      final receiver = index == 1 ? PanelContours.obround(x,
        y,
        d + (pinAlongY ? 0 : h.secondaryPinTravel),
        d + (pinAlongY ? h.secondaryPinTravel : 0)) : PanelContours.circle(x,
        y,
        d / 2);
      if (index == 1 && h.fixtureSlotToolDiameter > d + 1e-7) throw "Fixture secondary-slot cutter exceeds slot width";
      final receiverDepth = embed;
      final machining = PanelJoints.operation(operationId,
        index == 1 ? Pocket : Drill,
        receiver,
        receiverDepth,
        index == 1 ? h.fixtureSlotToolDiameter : d, {
          side: MachiningSide.NegativeZ,
          through: Math.abs(floor + receiverDepth - face.z) < 1e-7
        });
      datum.cuts.push({operation: machining, pose: F.translation(0, 0, floor)});
      p.hardware.push({
        id: operationId,
        kind: FixturePin,
        diameter: pinDiameter,
        length: floor - bed.pose.z + embed,
        pose: F.translation(x, y, bed.pose.z)
      });
    }
    final fixings:Array<InsertFixtureFixing> = [];
    var sourceCandidates = 0;
    for (hole in precastHoles) {
      final selected = InsertFixturePlanner.select(hole, F.compose(p.document.setup.sourceToMold, i.pose), face, h);
      if (selected == null) continue;
      final entry = selected.entry, engagement = selected.engagement;
      final thread = hole.thread;
      if (thread == null) continue;
      sourceCandidates++;
      final diameter = selected.clearanceDiameter;
      // A straight clearance bore must remain inside the supporting datum.
      final path:Array<MoldBox> = [{
        x: entry.x - diameter / 2,
        y: entry.y - diameter / 2,
        z: Math.max(floor, bed.pose.z + r.panel.measuredThickness),
        width: diameter,
        depth: diameter,
        height: entry.z - Math.max(floor, bed.pose.z + r.panel.measuredThickness)
      }];
      if (path[0].height > 1e-7 && BoxAlgebra.volume(BoxAlgebra.subtract(path, datum.pieces)) > 1e-7) continue;
      final fixingId = ToolingIds.derive("fixing-", i.id + "-" + hole.id);
      final baseClearance = PanelJoints.operation(fixingId,
        Drill,
        PanelContours.circle(entry.x - bed.pose.x, entry.y - bed.pose.y, diameter / 2),
        r.panel.measuredThickness,
        diameter);
      final clearance:materia.tooling.panel.PanelPlan.PanelOperation = {
        id: baseClearance.id,
        kind: baseClearance.kind,
        contour: baseClearance.contour,
        side: baseClearance.side,
        setupId: baseClearance.setupId,
        depth: baseClearance.depth,
        through: true,
        toolDiameter: baseClearance.toolDiameter,
        reliefToolDiameter: baseClearance.reliefToolDiameter,
        accessVia: pocketId
      };
      final conflicts = bed.panel.operations.filter(other -> other.kind != OutsideProfile
        && other.id != pocketId && materia.casting.CastingProfileGeometry.distanceBetween(clearance.contour,
        other.contour) < r.minimumLigament - 1e-7);
      if (conflicts.length > 0) continue;
      bed.panel.operations.push(clearance);
      bed.panel.contactOpenings.push(fixingId);
      p.openings.push({
        panelId: bed.panel.id,
        operationId: fixingId,
        kind: ToolingOpening,
        sealingIds: [ToolingIds.derive("insert-", i.id), datum.id],
        protection: null,
        sealSpec: h.sealMaterial
      });
      MoldOpenings.attach(p,
        {
          panelId: bed.panel.id,
          operationId: fixingId,
          kind: InsertSealed,
          insertId: i.id,
          sourceHoleId: hole.id,
          coreId: null,
          sealMargin: h.sealMargin,
          sealMaterial: h.sealMaterial,
          sealingFace: F.translation(entry.x, entry.y, floor),
          plug: selected.plug
        });
      if (selected.plug != null) {
        final plug = selected.plug;
        p.hardware.push({
          id: ToolingIds.derive("resin-plug-", i.id + "-" + hole.id),
          kind: BorePlug,
          diameter: plug.diameter,
          length: plug.length,
          pose: F.compose(entry, F.translation(0, 0, hole.depth - plug.length))
        });
      }
      final depth = entry.z - floor;
      if (depth > 1e-7) {
        final receiver = PanelJoints.operation(fixingId,
          Drill,
          PanelContours.circle(entry.x, entry.y, diameter / 2),
          depth,
          diameter, {
            side: MachiningSide.NegativeZ,
            through: true
          });
        datum.cuts.push({operation: receiver, pose: F.translation(0, 0, floor)});
      }
      final fixingLength = entry.z - bed.pose.z + selected.insertion;
      p.hardware.push({
        id: fixingId,
        kind: InsertFixturePlanner.fixingKind(fixingLength),
        diameter: thread.majorDiameter,
        length: fixingLength,
        pose: F.fromRotationMatrix(entry.x, entry.y, bed.pose.z, [1, 0, 0, 0, -1, 0, 0, 0, -1])
      });
      fixings.push({
        sourceHoleId: hole.id,
        hardwareId: fixingId,
        panelId: bed.panel.id,
        operationId: fixingId,
        entry: entry,
        engagement: engagement,
        threadSpec: thread.designation
      });
    }
    if (fixings.length == 0 && sourceCandidates == 0) {
      final decision = InsertFixturePlanner.missingFixing(i,
        F.compose(p.document.setup.sourceToMold, i.pose), face, h),
        change = decision.change;
      if (change != null) p.changeRequests.push(change);
      p.validation.push(decision.check);
    }
    if (fixings.length == 0
      && sourceCandidates > 0) {
      p.validation
        .push(materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.fixture.clearance." + i.id,
        [i.id, datum.id],
        "Source threads exist, but the support/locator layout leaves no clear screw path; revise the tooling fixture."));
    }
    final masks:Array<BoreMaskProtection> = [];
    for (hole in precastHoles) {
      if (fixings.any(f -> f.sourceHoleId == hole.id)) continue;
      if (h.plugMaterial != "steel") throw "Unsupported nominal bore-mask material";
      final entry = F.compose(F.compose(p.document.setup.sourceToMold, i.pose), hole.frame);
      final protection = InsertFixturePlanner.mask(hole,
        ToolingIds.derive("mask-", i.id + "-" + hole.id),
        h.plugDepth,
        maskWithdrawal(p, i, hole, withdrawal));
      final mask:SupportHardware = {
        id: ToolingIds.derive("mask-", i.id + "-" + hole.id),
        kind: BoreMask,
        diameter: hole.thread?.majorDiameter ?? hole.diameter,
        length: protection.plugLength ?? hole.depth,
        pose: entry
      };
      p.hardware.push(mask);
      masks.push(protection);
      if (protection.farEndId != null) {
        p.hardware.push({
          id: protection.farEndId,
          kind: BorePlug,
          diameter: mask.diameter,
          length: mask.length,
          pose: F.compose(entry, F.translation(0, 0, hole.depth - mask.length))
        });
      }
    }
    final location = DatumFixtureLocation.plan(i,
      p.document.setup.sourceToMold,
      {mountingFace: face, datum: datum, fixings: fixings});
    p.validation.push(DatumFixtureLocation.validation(i.id, location));
    if (pocketId != null) MoldPanelReceivers.datum(p, i.id, bed, datum, pocketId);
    p.fixtures.push({
      insertId: i.id,
      location: location,
      support: OnDatum(datum, withdrawal, {primaryId: primary, secondaryId: secondary, baselineMm: pinSpacing}),
      mountingFace: face,
      attachmentEvidence: [],
      assemblyClearance: {x: withdrawal.x, y: withdrawal.y, z: Math.abs(withdrawal.x) > 0.9 ? 0 : 1},
      fixings: fixings,
      boreMasks: masks
    });
  }

  static function fixingId(p:CastingMoldPlan,
      insertId:String, holeId:String):String return p.construction == SinglePocket ? ToolingIds.derive("insert-fixing-",
    holeId) : ToolingIds.derive("fixing-",
    insertId + "-" + holeId);

  static function maskId(p:CastingMoldPlan, insertId:String, holeId:String):String return ToolingIds.derive("mask-",
    p.construction == SinglePocket ? holeId : insertId + "-" + holeId);

  public static function plugId(p:CastingMoldPlan, insertId:String,
      holeId:String):String return ToolingIds.derive("resin-plug-",
    p.construction == SinglePocket ? holeId : insertId + "-" + holeId);

  public static function memberId(p:CastingMoldPlan,
      insertId:String):String return p.construction == SinglePocket ? insertId : ToolingIds.derive("insert-",
    insertId);

  static function panelMaskDiameter(hole:materia.casting.InsertHole, r:materia.tooling.ToolingRecipe):Float {
    final maskDiameter = hole.thread?.majorDiameter ?? hole.diameter;
    return Math.max(hole.clearanceDiameter, maskDiameter + r.jointClearance);
  }

  /** One direct receiver for a bed, wall or dry carrier. Every source-facing
   * mask has a clearance access hole, so release never needs a resin-side
   * counterbore or a thread invented in the tooling.
   */
  public static function addPanel(p:CastingMoldPlan,
      insert:CastingToolingInsert,
      face:materia.assembly.AssemblyRecord.AssemblyFrame,
      panel:PanelPlacement):Void {
    final r = p.document.recipe;
    final h = r.hardware;
    final thickness = panel.panel.stock.measuredThickness;
    final stock = F.compose(p.document.setup.sourceToMold, insert.pose);
    final inverse = F.inverse(panel.pose);
    final fixings:Array<InsertFixtureFixing> = [];
    final masks:Array<BoreMaskProtection> = [];
    function access(id:String,
        hole:materia.casting.InsertHole,
        entry:materia.assembly.AssemblyRecord.AssemblyFrame,
        diameter:Float,
        plug:Null<{diameter:Float, length:Float, materialSpec:String}>):Void {
      final point = F.transformPoint(inverse, entry.x, entry.y, entry.z);
      final baseOp = PanelJoints.operation(id,
        Drill,
        PanelContours.circle(point.x, point.y, diameter / 2),
        thickness,
        diameter, {
          side: MachiningSide.PositiveZ,
          through: true
        });
      final bounds = materia.casting.CastingProfileGeometry.bounds(baseOp.contour);
      final parents = panel.panel.operations.filter(parent -> !parent.through && (parent.kind == Pocket
        || parent.kind == Rebate) && Math.abs((parent.side == MachiningSide.PositiveZ ? thickness - parent.depth
        : parent.depth) - point.z) < 1e-7 && materia.casting.CastingProfileGeometry.containsRect(parent.contour,
        bounds.x,
        bounds.y,
        bounds.width,
        bounds.height));
      if (parents.length > 1) throw "Ambiguous fixing access rebate: " + insert.id;
      final operation:materia.tooling.panel.PanelPlan.PanelOperation = parents.length == 1 ? {
        id: baseOp.id,
        kind: baseOp.kind,
        contour: baseOp.contour,
        side: parents[0].side,
        setupId: parents[0].setupId,
        depth: baseOp.depth,
        through: baseOp.through,
        toolDiameter: baseOp.toolDiameter,
        reliefToolDiameter: baseOp.reliefToolDiameter,
        accessVia: parents[0].id
      } : baseOp;
      panel.panel.operations.push(operation);
      panel.panel.contactOpenings.push(id);
      p.openings.push({
        panelId: panel.panel.id,
        operationId: id,
        kind: ToolingOpening,
        sealingIds: [memberId(p, insert.id)],
        protection: null,
        sealSpec: h.sealMaterial
      });
      MoldOpenings.attach(p,
        {
          panelId: panel.panel.id,
          operationId: id,
          kind: InsertSealed,
          insertId: insert.id,
          sourceHoleId: hole.id,
          coreId: null,
          sealMargin: h.sealMargin,
          sealMaterial: h.sealMaterial,
          sealingFace: face,
          plug: plug
        });
    }
    for (hole in InsertFixturePlanner.availableHoles(insert)) {
      final entry = F.compose(stock, hole.frame);
      final axis = F.transformVector(entry, 0, 0, 1);
      final selected = InsertFixturePlanner.select(hole, stock, face, h);
      if (selected != null) {
        final id = fixingId(p, insert.id, hole.id);
        final thread = hole.thread;
        if (thread == null) continue;
        access(id, hole, entry, selected.clearanceDiameter, selected.plug);
        final grip = panelGrip(panel, entry);
        final head = F.compose(F.compose(entry, F.translation(0, 0, -grip)),
          F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
        p.hardware.push({
          id: id,
          kind: InsertFixturePlanner.fixingKind(grip + selected.insertion),
          diameter: thread.majorDiameter,
          length: grip + selected.insertion,
          pose: head
        });
        fixings.push({
          sourceHoleId: hole.id,
          hardwareId: id,
          panelId: panel.panel.id,
          operationId: id,
          entry: entry,
          engagement: selected.engagement,
          threadSpec: thread.designation
        });
        final cap:Null<{diameter:Float, length:Float, materialSpec:String}> = selected.plug;
        if (cap != null) {
          p.hardware.push({
            id: plugId(p, insert.id, hole.id),
            kind: BorePlug,
            diameter: cap.diameter,
            length: cap.length,
            pose: F.compose(entry, F.translation(0, 0, hole.depth - cap.length))
          });
        }
        continue;
      }
      if (h.plugMaterial != "steel") throw "Unsupported nominal bore-mask material";
      final id = maskId(p, insert.id, hole.id);
      final mask = InsertFixturePlanner.mask(hole, id, h.plugDepth, {x: -axis.x, y: -axis.y, z: -axis.z});
      masks.push(mask);
      final diameter = hole.thread?.majorDiameter ?? hole.diameter;
      final length = mask.plugLength ?? hole.depth;
      p.hardware.push({id: id, kind: BoreMask, diameter: diameter, length: length, pose: entry});
      if (mask.farEndId != null) {
        p.hardware.push({
          id: mask.farEndId,
          kind: BorePlug,
          diameter: diameter,
          length: length,
          pose: F.compose(entry, F.translation(0, 0, hole.depth - length))
        });
      }
      if (InsertFixturePlanner.facing(entry, face)) {
        access(ToolingIds.derive("access-", id),
          hole,
          entry,
          panelMaskDiameter(hole, r),
          null);
      }
    }
    final copiedPanel = PanelCodec.copy(panel.panel);
    var replaced = false;
    for (i in 0...p.panels.members.length) {
      if (p.panels.members[i] == panel) {
        p.panels.members[i] = {panel: copiedPanel, pose: panel.pose, withdrawal: panel.withdrawal};
        replaced = true;
      }
    }
    for (i in 0...p.supportPanels.length) {
      if (p.supportPanels[i] == panel) {
        p.supportPanels[i] = {panel: copiedPanel, pose: panel.pose, withdrawal: panel.withdrawal};
        replaced = true;
      }
    }
    if (!replaced) {
      panel.panel.operations.truncate(0);
      for (op in copiedPanel.operations) panel.panel.operations.push(op);
      panel.panel.contactOpenings.truncate(0);
      for (id in copiedPanel.contactOpenings) panel.panel.contactOpenings.push(id);
    }
    final location = DatumFixtureLocation.onPanel(insert, p.document.setup.sourceToMold, face, panel, fixings);
    p.fixtures.push({
      insertId: insert.id,
      location: location,
      support: OnPanel(panel.panel.id),
      mountingFace: face,
      fixings: fixings,
      boreMasks: masks,
      attachmentEvidence: [],
      assemblyClearance: {x: 0, y: 0, z: 1}
    });
    for (check in InsertFixturePlanner.protectionValidation(insert)) p.validation.push(check);
    p.validation.push(DatumFixtureLocation.validation(insert.id, location));
    if (fixings.length == 0) {
      final decision = InsertFixturePlanner.missingFixing(insert, stock, face, h);
      p.validation.push(decision.check);
      if (decision.change != null) p.changeRequests.push(decision.change);
    }
  }

  static function receiver(p:CastingMoldPlan, id:String):PanelPlacement {
    final matches = p.panels.members.concat(p.supportPanels).filter(member -> member.panel.id == id);
    if (matches.length != 1) throw "Fixture needs one receiver panel: " + id;
    return matches[0];
  }

  static function sourceInsert(p:CastingMoldPlan, id:String):CastingToolingInsert {
    final matches = p.document.input.inserts.filter(insert -> insert.id == id);
    if (matches.length != 1) throw "Fixture needs one source insert: " + id;
    return matches[0];
  }

  /** Check an insert-covered panel bore before any native CAD is built. */
  public static function validatePanelSeal(p:CastingMoldPlan, record:PenetrationPlan):Void {
    final fixtures = p.fixtures.filter(fixture -> fixture.insertId == record.insertId);
    if (fixtures.length != 1) throw "Insert panel seal needs one fixture";
    final fixture = fixtures[0];
    final insert = sourceInsert(p, fixture.insertId);
    if (record.panelId != MoldFixtures.panelId(fixture)) throw "Insert seal references wrong receiver panel";
    final panel = receiver(p,
      record.panelId);
    final operations = panel.panel.operations.filter(op -> op.id == record.operationId);
    final holes = InsertFixturePlanner.availableHoles(insert).filter(hole -> hole.id == record.sourceHoleId);
    if (operations.length != 1 || holes.length != 1) throw "Insert penetration has no unique source hole/operation";
    final operation = operations[0];
    final hole = holes[0];
    final face = fixture.mountingFace;
    final entry = F.compose(F.compose(p.document.setup.sourceToMold, insert.pose), hole.frame);
    if (!InsertFixturePlanner.facing(entry, face) || ToolingCodec.canonical(record.sealingFace)
      != ToolingCodec.canonical(face)) {
      throw "Insert sealing face differs from source fixture";
    }
    final fixings = fixture.fixings.filter(fixing -> fixing.sourceHoleId == hole.id
      && fixing.operationId == operation.id);
    final masks = fixture.boreMasks.filter(mask -> mask.sourceHoleId == hole.id && ToolingIds.derive("access-",
      mask.hardwareId) == operation.id);
    if (fixings.length + masks.length != 1) throw "Insert seal references wrong fixing or mask access hole";
    final diameter = fixings.length == 1 ? hole.clearanceDiameter : panelMaskDiameter(hole, p.document.recipe);
    final local = F.transformPoint(F.inverse(panel.pose), entry.x, entry.y, entry.z);
    final expected = PanelContours.circle(local.x, local.y, diameter / 2);
    if (operation.kind != Drill || !operation.through
      || operation.depth != panel.panel.stock.measuredThickness || ToolingCodec.canonical(operation.contour)
      != ToolingCodec.canonical(expected)) {
      throw "Panel fixture needs a source-sized clearance/access bore";
    }
    final selected = fixings.length == 1 ? InsertFixturePlanner.select(hole,
      F.compose(p.document.setup.sourceToMold, insert.pose),
      face,
      p.document.recipe.hardware) : null;
    if ((fixings.length == 1
      && selected == null) || ToolingCodec.canonical(record.plug) != ToolingCodec.canonical(selected?.plug)) {
      throw "Panel fixture protection differs from source depth budget";
    }
    final margin = record.sealMargin;
    if (!Math.isFinite(margin) || margin < p.document.recipe.hardware.sealMargin
      || record.sealMaterial != p.document.recipe.hardware.sealMaterial) {
      throw "Panel fixture seal differs from recipe";
    }
    final at = F.transformPoint(F.inverse(face), entry.x, entry.y, entry.z);
    final radius = diameter / 2 + margin;
    switch materia.casting.InsertSpec.InsertBodyCodec.mouth(insert.body) {
      case Box(width, depth, _):
        if (Math.abs(at.x) + radius > width / 2 + 1e-7
          || Math.abs(at.y) + radius > depth / 2 + 1e-7) {
          throw "Insert sealing margin exceeded";
        }
      case Cylinder(outside, _):
        if (Math.sqrt(at.x * at.x + at.y * at.y) + radius > outside / 2 + 1e-7) throw "Insert sealing margin exceeded";
    }
  }

  public static function validatePanel(p:CastingMoldPlan, fixture:MoldInsertFixture):Void {
    final source = sourceInsert(p, fixture.insertId);
    final panel = receiver(p, MoldFixtures.panelId(fixture));
    final stock = F.compose(p.document.setup.sourceToMold, source.pose);
    final face = fixture.mountingFace;
    if (!InsertFixturePlanner.physicalEnd(source,
      p.document.setup.sourceToMold, face)) {
      throw "Panel fixture face differs from source planar ends: " + source.id;
    }
    final holes = InsertFixturePlanner.availableHoles(source);
    if (fixture.fixings.length + fixture.boreMasks.length
      != holes.length) {
      throw "Every pre-cast source hole needs a fixing screw or bore mask";
    }
    final openings = MoldOpenings.records(p, source.id);
    var expectedOpenings = 0;
    for (hole in holes) {
      final entry = F.compose(stock, hole.frame);
      final axis = F.transformVector(entry, 0, 0, 1);
      final fixings = fixture.fixings.filter(fixing -> fixing.sourceHoleId == hole.id);
      final masks = fixture.boreMasks.filter(mask -> mask.sourceHoleId == hole.id);
      if (fixings.length + masks.length != 1) throw "Source hole protection must be unique";
      if (fixings.length == 1) {
        final thread = hole.thread;
        if (thread == null) continue;
        final fixing = fixings[0];
        final selected = InsertFixturePlanner.select(hole, stock, face, p.document.recipe.hardware);
        if (selected == null || hole.thread == null || fixing.hardwareId != fixingId(p, source.id,
          hole.id) || fixing.panelId != panel.panel.id || fixing.operationId != fixing.hardwareId || fixing.engagement
          != selected.engagement || fixing.threadSpec != thread.designation || ToolingCodec.canonical(fixing.entry)
          != ToolingCodec.canonical(entry)) {
          throw "Fixture fixing differs from source hole";
        }
        final hardware = p.hardware.filter(item -> item.id == fixing.hardwareId);
        final grip = panelGrip(panel, entry);
        final head = F.compose(F.compose(entry, F.translation(0, 0, -grip)),
          F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
        if (hardware.length != 1 || hardware[0].kind != InsertFixturePlanner.fixingKind(hardware[0].length)
          || hardware[0].diameter != thread.majorDiameter
          || hardware[0].length != grip + selected.insertion || ToolingCodec.canonical(hardware[0].pose)
          != ToolingCodec.canonical(head)) {
          throw "Panel fixing hardware differs from source engagement and stack";
        }
        final cap:Null<{diameter:Float, length:Float, materialSpec:String}> = selected.plug;
        if (cap != null) {
          final caps = p.hardware.filter(item -> item.id == plugId(p, source.id, hole.id));
          final position = F.compose(entry, F.translation(0, 0, hole.depth - cap.length));
          if (caps.length != 1 || caps[0].kind != BorePlug
            || caps[0].diameter != cap.diameter || caps[0].length != cap.length || ToolingCodec.canonical(caps[0].pose)
            != ToolingCodec.canonical(position)) {
            throw "Missing or inconsistent panel fixing end plug";
          }
        }
        expectedOpenings++;
      } else {
        final mask = masks[0];
        final id = maskId(p, source.id, hole.id);
        final expected = InsertFixturePlanner.mask(hole,
          id,
          p.document.recipe.hardware.plugDepth,
          {x: -axis.x, y: -axis.y, z: -axis.z});
        final hardware = p.hardware.filter(item -> item.id == id);
        final length = mask.plugLength ?? hole.depth;
        if (ToolingCodec.canonical(mask) != ToolingCodec.canonical(expected) || hardware.length != 1
          || hardware[0].kind != BoreMask || hardware[0].diameter != (hole.thread?.majorDiameter ?? hole.diameter)
          || hardware[0].length != length || ToolingCodec.canonical(hardware[0].pose)
          != ToolingCodec.canonical(entry)) {
          throw "Bore mask differs from source hole depth budget";
        }
        if (mask.farEndId != null) {
          final caps = p.hardware.filter(item -> item.id == mask.farEndId);
          final position = F.compose(entry, F.translation(0, 0, hole.depth - length));
          if (caps.length != 1
            || caps[0].kind != BorePlug || caps[0].length != length || ToolingCodec.canonical(caps[0].pose)
            != ToolingCodec.canonical(position)) {
            throw "Missing source mask end plug";
          }
        }
        if (InsertFixturePlanner.facing(entry, face)) expectedOpenings++;
      }
    }
    if (openings.length != expectedOpenings) throw "Missing or extra panel fixture access records";
    for (opening in openings) validatePanelSeal(p, opening);
    if (fixture.fixings.length == 0) {
      InsertFixturePlanner.validateMissingFixing(source,
        stock,
        face,
        p.document.recipe.hardware,
        p.validation,
        p.changeRequests);
    }
    final location = DatumFixtureLocation.onPanel(source, p.document.setup.sourceToMold, face, panel, fixture.fixings);
    if (ToolingCodec.canonical(location) != ToolingCodec.canonical(fixture.location))
      throw "Panel fixture location differs from source geometry: " + source.id;
    final expected = DatumFixtureLocation.validation(source.id, location);
    final checks = p.validation.filter(check -> check.rule == expected.rule);
    if (checks.length != 1 || ToolingCodec.canonical(checks[0]) != ToolingCodec.canonical(expected))
      throw "Panel fixture location validation differs from source geometry: " + source.id;
  }

  public static function validate(p:CastingMoldPlan):Void {
    for (f in p.fixtures) {
      if (f.support is OnPanel(_)) {
        validatePanel(p, f);
        continue;
      }
      if (MoldOpenings.records(p, f.insertId).length != 2 + f.fixings.length
        || MoldFixtures.datum(f).cuts.length < 2) {
        throw "Incomplete fixture locator/fixing records";
      }
      final ids = [for (c in MoldFixtures.datum(f).cuts) c.operation.id];
      if (!ids.contains(MoldFixtures.lateral(f).primaryId)
        || !ids.contains(MoldFixtures.lateral(f).secondaryId)) {
        throw "Fixture locator references unknown receiver";
      }
      for (pen in MoldOpenings.records(p, f.insertId)) {
        final panel = p.panels.members.filter(m -> m.panel.id == pen.panelId);
        final face = pen.sealingFace;
        if (panel.length != 1
          || pen.insertId != f.insertId || face == null) {
          throw "Invalid insert-sealed fixture penetration";
        }
        final operations = panel[0].panel.operations.filter(o -> o.id == pen.operationId);
        if (operations.length != 1) throw "Missing fixture penetration operation";
        final b = materia.casting.CastingProfileGeometry.bounds(operations[0].contour);
        final center = F.transformPoint(panel[0].pose,
          b.x + b.width / 2,
          b.y + b.height / 2,
          panel[0].panel.stock.measuredThickness);
        if (Math.abs(center.x - face.x) + Math.abs(center.y - face.y)
          > 1e-7) {
          throw "Fixture seal face misses penetration";
        }
        var covered = false;
        for (foot in MoldFixtures.datum(f).pieces) {
          if (Math.abs(foot.z - face.z) < 1e-7
            && center.x - b.width / 2 >= foot.x - 1e-7 && center.x + b.width / 2 <= foot.x + foot.width + 1e-7
            && center.y
            - b.height / 2 >= foot.y - 1e-7 && center.y + b.height / 2 <= foot.y + foot.depth + 1e-7) {
            covered = true;
          }
        }
        if (!covered) throw "Fixture sealing footprint does not cover bed penetration";
      }
      final source = p.document.input.inserts.filter(i -> i.id == f.insertId)[0];
      if (!InsertFixturePlanner.physicalEnd(source, p.document.setup.sourceToMold,
        f.mountingFace)) {
        throw "Datum fixture face differs from source planar ends: " + source.id;
      }
      final precastHoles = InsertFixturePlanner.availableHoles(source);
      final location = DatumFixtureLocation.plan(source,
        p.document.setup.sourceToMold,
        {mountingFace: f.mountingFace, datum: MoldFixtures.datum(f), fixings: f.fixings});
      if (ToolingCodec.canonical(location) != ToolingCodec.canonical(f.location))
        throw "Insert fixture location differs from source geometry: " + source.id;
      final locationCheck = DatumFixtureLocation.validation(source.id, location);
      final locationChecks = p.validation.filter(check -> check.rule == locationCheck.rule);
      if (locationChecks.length != 1
        || ToolingCodec.canonical(locationChecks[0]) != ToolingCodec.canonical(locationCheck)) {
        throw "Insert fixture location validation differs from source geometry: "
          + source.id;
      }
      if (f.fixings.length == 0) {
        final pose = F.compose(p.document.setup.sourceToMold, source.pose);
        final candidates = precastHoles.filter(hole -> InsertFixturePlanner.select(hole,
          pose,
          f.mountingFace,
          p.document.recipe.hardware) != null);
        if (candidates.length == 0) {
          InsertFixturePlanner.validateMissingFixing(source,
            pose,
            f.mountingFace,
            p.document.recipe.hardware,
            p.validation,
            p.changeRequests);
        }
        else if (p.validation.count(v -> v.rule == "tooling.fixture.clearance." + source.id)
          != 1) {
          throw "Fixture without clear source screw path needs a tooling clearance decision";
        }
      }
      if (f.boreMasks.length + f.fixings.length
        != precastHoles.length) {
        throw "Every pre-cast source hole needs a fixing screw or explicit release mask";
      }
      for (hole in precastHoles) {
        final fixings = f.fixings.filter(fixing -> fixing.sourceHoleId == hole.id);
        if (fixings.length > 0) {
          final thread = hole.thread;
          if (thread == null) continue;
          final fixing = fixings[0];
          final screws = p.hardware.filter(h -> h.id == fixing.hardwareId);
          final entry = F.compose(F.compose(p.document.setup.sourceToMold, source.pose), hole.frame);
          final selected = InsertFixturePlanner.select(hole,
            F.compose(p.document.setup.sourceToMold, source.pose),
            f.mountingFace,
            p.document.recipe.hardware);
          final penetrations = MoldOpenings.records(p,
            f.insertId).filter(pen -> pen.sourceHoleId == hole.id && pen.operationId == fixing.operationId);
          if (selected == null || penetrations.length != 1
            || ToolingCodec.canonical(penetrations[0].plug) != ToolingCodec.canonical(selected.plug)) {
            throw "Fixture fixing resin-side protection differs from source depth budget: " + hole.id;
          }
          if (selected.plug != null) {
            final plug = selected.plug;
            final hardware = p.hardware.filter(h -> h.id == ToolingIds.derive("resin-plug-",
              source.id + "-" + hole.id));
            if (hardware.length != 1 || hardware[0].kind != BorePlug
              || hardware[0].diameter != plug.diameter || hardware[0].length != plug.length
              || ToolingCodec.canonical(hardware[0].pose) != ToolingCodec.canonical(F.compose(entry,
              F.translation(0, 0, hole.depth - plug.length)))) {
              throw "Missing or inconsistent resin-side fixing plug hardware: " + hole.id;
            }
          }
          final receivers = MoldFixtures.datum(f).cuts.filter(cut -> cut.operation.id == fixing.operationId);
          final expected = PanelContours.circle(entry.x, entry.y, hole.clearanceDiameter / 2);
          if (receivers.length != 1 || receivers[0].operation.kind != Drill
            || !receivers[0].operation.through || ToolingCodec.canonical(receivers[0].operation.contour)
            != ToolingCodec.canonical(expected)) {
            throw "Datum fixing receiver must be a source-sized clearance bore";
          }
          if (fixings.length != 1 || hole.thread == null || screws.length != 1
            || screws[0].kind != InsertFixturePlanner.fixingKind(screws[0].length)
            || screws[0].diameter != thread.majorDiameter || Math.abs(screws[0].length - (entry.z
            - screws[0].pose.z + InsertFixturePlanner.minimumInsertion(hole))) > 1e-7 || Math.abs(screws[0].pose.x
            - entry.x) + Math.abs(screws[0].pose.y - entry.y) > 1e-7 || MoldOpenings.records(p,
            f.insertId).count(pen -> pen.sourceHoleId == hole.id && pen.operationId == fixing.operationId) != 1
            || fixing.engagement != materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement
            || fixing.threadSpec != thread.designation || ToolingCodec.canonical(fixing.entry)
            != ToolingCodec.canonical(entry) || f.boreMasks.any(mask -> mask.sourceHoleId
            == hole.id)) {
            throw "Fixture fixing differs from source thread: " + hole.id;
          }
          continue;
        }
        final protections = f.boreMasks.filter(mask -> mask.sourceHoleId == hole.id);
        if (protections.length != 1) throw "Source hole needs one unique release mask: " + hole.id;
        final protection = protections[0];
        final hardware = p.hardware.filter(h -> h.id == protection.hardwareId);
        final expectedProtection = InsertFixturePlanner.mask(hole,
          protection.hardwareId,
          p.document.recipe.hardware.plugDepth,
          maskWithdrawal(p, source, hole, MoldFixtures.withdrawal(f)));
        if (ToolingCodec.canonical(protection) != ToolingCodec.canonical(expectedProtection))
          throw "Source thread protection differs from its depth budget: " + hole.id;
        if (protection.farEndId != null) {
          final far = p.hardware.filter(h -> h.id == protection.farEndId);
          final entry = F.compose(F.compose(p.document.setup.sourceToMold, source.pose), hole.frame);
          if (far.length != 1 || far[0].kind != BorePlug || far[0].length != protection.plugLength
            || ToolingCodec.canonical(far[0].pose) != ToolingCodec.canonical(F.compose(entry,
            F.translation(0, 0, hole.depth - far[0].length)))) {
            throw "Missing resin-side thread mask: " + hole.id;
          }
        }
        final entry = F.compose(F.compose(p.document.setup.sourceToMold, source.pose), hole.frame);
        if (hardware.length != 1 || hardware[0].kind != BoreMask
          || hardware[0].diameter != (hole.thread?.majorDiameter ?? hole.diameter)
          || hardware[0].length != (protection.plugLength ?? hole.depth)
          || ToolingCodec.canonical(hardware[0].pose) != ToolingCodec.canonical(entry)
          || ToolingCodec.canonical(protection.withdrawal) != ToolingCodec.canonical(maskWithdrawal(p,
          source,
          hole,
          MoldFixtures.withdrawal(f)))) {
          throw "Bore mask differs from its source hole: " + hole.id;
        }
      }
    }
  }
}
