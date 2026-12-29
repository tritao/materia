package materia.machine.tooling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.machine.structural.InsertAnchorGeometry;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.CastingMoldPlan.MoldOpenings;
import materia.tooling.casting.MoldCores;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentValues;
import materia.machine.tooling.SweptRemoval.RemovalMember;
import materia.machine.tooling.SweptRemoval.RemovalReport;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CoreSupport.SupportHardwareKind;

enum abstract DemoldingStepKind(String) to String {
  var ReleaseHardware = "release-hardware";
  var Withdraw = "withdraw";
  var FlipToService = "flip-to-service";
  var BreakoutEPS = "breakout-eps";
  var ReleaseEPSBonds = "release-eps-bonds";
}

typedef MoldDemoldingStep = {
  var id:String;
  var kind:DemoldingStepKind;
  var memberIds:Array<String>;
  var dependsOn:Array<String>;
  var status:materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
}
typedef CastingMoldAssessment = {
  var diagnostics:materia.machine.assembly.Diagnostics;
  var geometry:Null<CastingMoldReview>;
}

typedef CastingMoldReview = {
  var fingerprint:String;
  var handling:HandlingPlan;
  var demoldingSteps:Array<MoldDemoldingStep>;
  var assemblyPlan:materia.tooling.casting.MoldAssemblyPlanner.MoldAssemblyPlan;
  var symmetricDifferenceMm3:Float;
  var sourceVolumeMm3:Float;
  var reconstructedVolumeMm3:Float;
  var assembly:RemovalReport;
  var demolding:RemovalReport;
  var permanentGroups:Array<{id:String, members:Array<String>}>;
  var assemblyGroups:Array<{id:String, members:Array<String>}>;
  var validation:Array<materia.tooling.ToolingValidation>;
  var fabrication:materia.tooling.ToolingValidation.FabricationReadiness;
  var assemblyMotions:Array<{id:String, x:Float, y:Float, z:Float}>;
  var demoldingMotions:Array<{id:String, x:Float, y:Float, z:Float}>;
}

/** CAD bridge for neutral multi-core box plans. Frames and exact operations remain authoritative. */
class CastingMoldCad {
  /** Native planning entry point; pure ManufacturingKit callers can retain
   * the exact box algebra or supply a different exact kernel explicitly.
   */
  public static function plan(document:materia.tooling.ToolingDocument, options:CastingMoldOptions):CastingMoldPlan {
    enableGeometry();
    return CastingMoldPlanner.plan(document, options);
  }

  static function enableGeometry():Void {
    if (CastingMoldPlanner.geometry == null) CastingMoldPlanner.setGeometry(NativeCastingMoldKernel());
  }

  static function box(b:MoldBox):Part return ToolingBlock.placedBox(b);

  /** Real source resin, including the exact standard anchor occupancy. */
  public static function source(p:CastingMoldPlan):Part {
    final cache = PosedParts();
    defer cache.close();
    return cache.posed(ToolingSourceCasting.fromInput(p.document.input), p.document.setup.sourceToMold);
  }

  public static function anchorComponents(p:CastingMoldPlan, ?owner:String):Array<{
    id:String,
    insertId:String,
    anchorId:String,
    part:materia.machine.component.MachineComponent,
    pose:materia.assembly.AssemblyRecord.AssemblyFrame
  }> {
    final result = [];
    for (insert in p.document.input.inserts) {
      if (owner != null && owner != insert.id) continue;
      final spec:materia.casting.InsertSpec = {
        body: insert.body,
        holes: insert.holes,
        origin: insert.origin,
        interfaces: insert.interfaces,
        anchorage: insert.anchorage
      };
      for (hardware in InsertAnchorGeometry.components(spec)) {
        result.push({
          id: insert.id + "-" + hardware.role,
          insertId: insert.id,
          anchorId: hardware.anchorId,
          part: hardware.part,
          pose: F.compose(p.document.setup.sourceToMold, F.compose(insert.pose, hardware.pose))
        });
      }
    }
    return result;
  }

  static function anchorParts(p:CastingMoldPlan, ?owner:String):Array<Part> {
    final result:Array<Part> = [];
    final cache = PosedParts();
    defer cache.close();
    try for (hardware in anchorComponents(p, owner)) {
      final placed = cache.posed(hardware.part, hardware.pose);
      // Owned motion/occupancy geometry, not a screw machining interface.
      placed.shape.setThreadedFaces([]);
      result.push(placed);
    } catch (error:Exception) {
      for (part in result) part.close();
      throw error;
    }
    return result;
  }

  /** Merge coplanar patches left by access tooling touching the casting boundary.
   * Finalize before STEP, mesh and review derive their surface identities.
   */
  public static function reconstructed(p:CastingMoldPlan):Part {
    final raw = unrefinedReconstruction(p);
    defer raw.close();
    final finished = raw.refined();
    return finished;
  }

  static function unrefinedReconstruction(p:CastingMoldPlan):Part {
    if (p.construction == SinglePocket) return BoxMoldCad.reconstructed(p);
    final cavity = box(p.cavity);
    final tools:Array<Part> = [];
    defer {
      cavity.close();
      for (tool in tools) tool.close();
    }
    for (c in p.cores) tools.push(materia.machine.structural.CastingRegionCad.part(MoldCores.occupied(c)));
    for (f in p.formers) tools.push(ToolingVolume.geometryOf(f.volume));
    for (seal in p.seals) tools.push(ToolingVolume.geometryOf(seal.volume));
    // Fixture receivers are enclosed by the bed and sealed insert faces.
    // They remain real clearance holes in the tooling, but are not pour
    // space. The planner validates these full occupied volumes against resin.
    for (volume in MoldFixtures.allVolumes(p)) {
      for (piece in volume.pieces) tools.push(box(piece));
    }
    // Full envelopes include bores protected during pouring. Their actual
    // masks are separate members in the assembly and demolding graphs.
    for (i in p.document
      .input.inserts) {
      tools.push(materia.machine.structural.CastingRegionCad.part(materia.tooling.casting.MoldRegions.insert(p.document,
        i.id)));
    }
    for (part in anchorParts(p)) tools.push(part);
    return tools.length == 0 ? Part(cavity.shape.cloneShape()) : cavity.subtractAll(tools);
  }

  public static function steel(p:CastingMoldPlan, id:String):Part {
    final i = p.document.input.inserts.filter(i -> i.id == id)[0];
    final component = ToolingInsertCad.component(i);
    final cache = PosedParts();
    defer cache.close();
    final out = cache.posed(component, F.compose(p.document.setup.sourceToMold, i.pose));
    var anchors:Array<Part> = [];
    try {
      anchors = anchorParts(p, id);
      if (anchors.length == 0) return out;
      // Keep semantic threads on the separate real source components. Their
      // fused motion solid has intentionally consumed the engaged interfaces.
      out.shape.setThreadedFaces([]);
      final fused = Part.fuseAll([out].concat(anchors));
      out.close();
      for (anchor in anchors) anchor.close();
      return fused;
    } catch (e:Exception) {
      if (!out.shape.isClosed()) out.close();
      for (anchor in anchors) {
        if (!anchor.shape.isClosed()) anchor.close();
      }
      throw e;
    }
  }

  public static function assess(p:CastingMoldPlan):CastingMoldAssessment {
    CastingMoldPlanner.validate(p);
    final diagnostics = ToolingDiagnostics.fromValidation(p.validation);
    if (p.features.any(f -> f.kind == UnsupportedFeature)
      || p.validation.any(v -> v.rule.startsWith("tooling.fixture.hole-protection.")
      && v.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported)) {
      return {
        diagnostics: diagnostics,
        geometry: null
      };
    }
    return {diagnostics: diagnostics, geometry: review(p)};
  }

  public static function threadedMask(p:CastingMoldPlan,
      h:materia.tooling.casting.CoreSupport.SupportHardware):Bool return h.kind == SupportHardwareKind.BoreMask
    && boreMaskRecord(p,
    h.id).hole.thread != null;

  public static function looseHardware(p:CastingMoldPlan,
      h:materia.tooling.casting.CoreSupport.SupportHardware):Bool return h.kind != SupportHardwareKind.FixturePin
    && (h.kind != SupportHardwareKind.BoreMask || threadedMask(p,
    h));

  public static function steps(p:CastingMoldPlan, order:Array<String>):Array<MoldDemoldingStep> {
    final result:Array<MoldDemoldingStep> = [{
      id: "release-loose-tooling",
      kind: ReleaseHardware,
      memberIds: [for (h in p.hardware) if (looseHardware(p,
        h) && h.kind != SupportHardwareKind.BorePlug && !threadedMask(p,
        h)) h.id],
      dependsOn: [],
      status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
    }];
    var previous = "release-loose-tooling";
    final entryMasks = [for (h in p.hardware) if (threadedMask(p, h)) h.id];
    if (entryMasks.length > 0) {
      result.push({
        id: "release-entry-thread-masks",
        kind: ReleaseHardware,
        memberIds: entryMasks,
        dependsOn: [previous],
        status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
      });
      previous = "release-entry-thread-masks";
    }
    final farPlugs = [for (h in p.hardware) if (h.kind == SupportHardwareKind.BorePlug) h.id];
    if (farPlugs.length > 0) {
      result.push({
        id: "release-far-end-thread-plugs",
        kind: ReleaseHardware,
        memberIds: farPlugs,
        dependsOn: [previous],
        status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
      });
      previous = "release-far-end-thread-plugs";
    }
    final bonds:Array<String> = [];
    for (core in p.cores) {
      if (core.support.breakoutAfterLift) {
        final id = if (core.support.foot != null) materia.tooling.ToolingIds.derive("", core.id,
          "-foot") else if (core.support.kind
          == materia.tooling.casting.CoreSupport.CoreSupportKind.Bridge) MoldCores.carrierId(core) else null;
        if (id != null && !bonds.contains(id)) bonds.push(id);
      }
    }
    if (bonds.length > 0) {
      result.push({
        id: "release-eps-bonds",
        kind: ReleaseEPSBonds,
        memberIds: bonds,
        dependsOn: [previous],
        status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
      });
      previous = "release-eps-bonds";
    }
    for (id in order) {
      final stepId = materia.tooling.ToolingIds.derive("withdraw-", id);
      result.push({
        id: stepId,
        kind: Withdraw,
        memberIds: [id],
        dependsOn: [previous],
        status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass
      });
      previous = stepId;
    }
    if (p.handling.requiresFlip) {
      result.push({
        id: "flip-to-service",
        kind: FlipToService,
        memberIds: ["cured-casting"],
        dependsOn: [previous],
        status: materia.tooling.casting.CastHandling.qualified(p.document,
          p.options, p.handling) ? materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass
          : materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
      });
    }
    var dependency = result[result.length - 1].id;
    for (core in p.cores) {
      if (core.support.breakoutAfterLift) {
        final id = materia.tooling.ToolingIds.derive("breakout-", core.id);
        result.push({
          id: id,
          kind: BreakoutEPS,
          memberIds: MoldCores.assemblyMembers(core),
          dependsOn: [dependency],
          status: materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
        });
        dependency = id;
      }
    }
    return result;
  }

  /** A plain through mask above a bed datum can enter from the still-open
   * cavity before casting. After cure it leaves at the entry once the datum
   * and bed have been removed. Blind/stepped masks have no such far-end route. */
  static function maskAssemblyDirection(hole:materia.casting.InsertHole,
      mask:BoreMaskProtection,
      support:MoldFixtureSupport):Vector {
    final v = mask.withdrawal;
    if (hole.thread == null
      && hole.extent == materia.casting.InsertHole.HoleExtent.Through && hole.counterbore == null) {
      switch support {
        case OnDatum(_, withdrawal, _) if (withdrawal.z < -0.9 && v.z < -0.9):
          return Vector(-v.x, -v.y, -v.z);
        default:
      }
    }
    return Vector(v.x, v.y, v.z);
  }

  static function boreMaskRecord(p:CastingMoldPlan, id:String):{
    protection:BoreMaskProtection,
    hole:materia.casting.InsertHole,
    fixture:MoldInsertFixture
  } {
    for (fixture in p.fixtures) {
      for (protection in fixture.boreMasks) {
        if (protection.hardwareId == id) {
          final insert = p.document.input.inserts.filter(source -> source.id == fixture.insertId)[0];
          final holes = materia.tooling.casting.InsertFixturePlanner.holes(insert).filter(hole -> hole.id
            == protection.sourceHoleId);
          if (holes.length != 1) throw "Bore mask has no unique source hole: " + id;
          return {protection: protection, hole: holes[0], fixture: fixture};
        }
      }
    }
    throw "Unknown bore mask: " + id;
  }

  static function panelWorld(m:materia.tooling.panel.PanelAssemblyPlan.PanelPlacement):Part {
    final cache = PosedParts();
    defer cache.close();
    return cache.posed(ToolingPanel.fromPlan(m.panel), m.pose);
  }

  public static function presentation(p:CastingMoldPlan,
      definition:materia.assembly.AssemblyDefinition):materia.presentation.AssemblyPresentation {
    if (p.construction == SinglePocket) return BoxMoldCad.presentation(p, definition);
    final b = p.cavity;
    final offsets = Map<String, AssemblyVector>();
    for (m in p.panels.members) {
      offsets.set(m.panel.id, switch m.panel.id {
        case "bed":
          AssemblyVector(0.0, 0.0, -b.height * 0.7);
        case "east":
          AssemblyVector(b.width, 0.0, 0.0);
        case "west":
          AssemblyVector(-b.width, 0.0, 0.0);
        case "north":
          AssemblyVector(0.0, b.depth * 0.4, 0.0);
        case "south":
          AssemblyVector(0.0, -b.depth * 0.4, 0.0);
        case _:
          AssemblyVector(0.0, 0.0, 0.0);
      });
    }
    for (i in 0...p.supportPanels.length) {
      offsets.set(p.supportPanels[i].panel.id,
        AssemblyVector(0, 0, b.height * (0.5 + i * 0.15)));
    }
    for (i in 0...p.cores.length) {
      for (id in MoldCores.assemblyMembers(p.cores[i])) {
        offsets.set(id,
          AssemblyVector(0, 0, b.height * (0.8 + i * 0.12)));
      }
    }
    for (seal in p.seals) {
      final panelOffset = offsets.get(seal.panelId);
      if (panelOffset != null) offsets.set(seal.volume.id, panelOffset);
    }
    for (f in p.formers) {
      offsets.set(f.volume.id,
        AssemblyVector(f.withdrawal.x * b.width * 0.7, f.withdrawal.y * b.depth * 0.4,
        f.withdrawal.z * b.height * 0.7));
    }
    for (f in p.fixtures) {
      for (volume in MoldFixtures.volumes(f)) {
        offsets.set(volume.id,
          AssemblyVector(MoldFixtures.withdrawal(f).x * b.width, 0, MoldFixtures.withdrawal(f).z * b.height * 1.4));
      }
    }
    for (i in p.document.input.inserts) {
      offsets.set(materia.tooling.ToolingIds.derive("insert-", i.id),
        AssemblyVector(b.width * 1.8, 0, 0));
    }
    for (hardware in anchorComponents(p)) {
      final insertOffset = offsets.get(materia.tooling.ToolingIds.derive("insert-", hardware.insertId));
      if (insertOffset != null) offsets.set(hardware.id, insertOffset);
    }
    return ToolingExplode.presentation(definition, "casting-mold", offsets);
  }

  public static function assembly(p:CastingMoldPlan):MachineAssembly {
    if (p.construction == SinglePocket) return BoxMoldCad.assembly(p);
    enableGeometry();
    CastingMoldPlanner.validate(p);
    final a = PanelKit.assembly(p.panels, "coated particleboard");
    for (i in 0...p.supportPanels.length) {
      final m = p.supportPanels[i];
      final pose = F.compose(F.identity(), m.pose);
      a.addComponent(m.panel.id, ToolingPanel.fromPlan(m.panel), pose);
    }
    for (i in 0...p.cores.length) {
      final c = p.cores[i];
      final pose = F.identity();
      if (c.support.assemblyByLayer) {
        for (index in 0...c.layers.length) {
          a.addComponent(MoldCores.assemblyLayerId(c, index),
            ToolingVolume.fromCoreCutting(MoldCores.layerId(c, index), c.layers[index]),
            c.layers[index].stockToMold);
        }
        final foot = c.support.foot;
        if (foot != null) {
          final id = materia.tooling.ToolingIds.derive("", c.id, "-foot");
          a.addComponent(id, ToolingVolume.fromCoreCutting(id, foot.cutting), foot.cutting.stockToMold);
        }
        continue;
      }
      a.addComponent(c.id,
        ToolingVolume.fromVolume({
          id: c.id,
          material: EPSStock,
          cuts: [],
          regions: [MoldCores.physical(c)],
          profiles: [],
          pieces: []
        }),
        pose);
    }
    for (f in p.formers) {
      final pose = F.identity();
      a.addComponent(f.volume.id, ToolingVolume.fromVolume(f.volume), pose);
    }
    for (seal in p.seals) {
      a.addComponent(seal.volume.id, ToolingVolume.fromVolume(seal.volume, seal.materialSpec), F.identity());
    }
    for (volume in MoldFixtures.allVolumes(p)) {
      final pose = F.identity();
      a.addComponent(volume.id, ToolingVolume.fromVolume(volume), pose);
    }
    for (i in p.document.input.inserts) {
      final pose = F.compose(p.document.setup.sourceToMold, i.pose);
      final part = ToolingInsertCad.component(i);
      a.addComponent(materia.tooling.ToolingIds.derive("insert-", i.id), part, pose);
    }
    for (hardware in anchorComponents(p)) a.addComponent(hardware.id, hardware.part, hardware.pose);
    for (h in p.hardware) {
      if (h.kind == SupportHardwareKind.BoreMask) {
        final mask = ToolingPin.boreMask(boreMaskRecord(p, h.id).hole, boreMaskRecord(p, h.id).protection.plugLength);
        a.addComponent(h.id, mask, F.compose(h.pose, ToolingPin.boreSeat(mask)));
      } else if (h.kind == SupportHardwareKind.BorePlug) {
        final protections = [for (fixture in p.fixtures) for (pen in MoldOpenings.records(p,
          fixture.insertId)) if (pen.sourceHoleId != null && materia.tooling.ToolingIds.derive("resin-plug-",
          fixture.insertId + "-" + pen.sourceHoleId) == h.id) {
            insertId: fixture.insertId, holeId: pen.sourceHoleId
          }];
        for (fixture in p.fixtures) {
          for (mask in fixture.boreMasks) {
            if (mask.farEndId == h.id) {
              protections.push({
                insertId: fixture.insertId,
                holeId: mask.sourceHoleId
              });
            }
          }
        }
        if (protections.length != 1) throw "Resin-side plug has no unique source hole: " + h.id;
        final source = p.document.input.inserts.filter(i -> i.id == protections[0].insertId)[0];
        final hole = materia.tooling.casting.InsertFixturePlanner.holes(source).filter(hole -> hole.id
          == protections[0].holeId)[0];
        final holeThread = hole.thread;
        if (holeThread == null) throw "Resin-side plug source hole has no thread: " + h.id;
        a.addComponent(h.id,
          materia.machine.standard.SocketSetScrew
          .forThread(materia.machine.structural.InsertHoles.threadSpec(holeThread).mating(),
          h.length),
          F.compose(h.pose, materia.machine.standard.SocketSetScrew.boreSeat()));
      } else if (h.kind == SupportHardwareKind.LocatingPin
        || h.kind == SupportHardwareKind.FixturePin) {
        a.addComponent(h.id,
          ToolingPin(ComponentValues().setNumber("diameter", h.diameter).setNumber("length", h.length)),
          h.pose);
      }
      else if (h.kind == SupportHardwareKind.FixtureScrew || h.kind == SupportHardwareKind.FixtureStud) {
        final fixings = [for (fixture in p.fixtures) for (fixing in fixture.fixings) if (fixing.hardwareId == h.id) {
          sourceId: fixture.insertId, fixing: fixing
        }];
        if (fixings.length != 1) throw "Fixture screw has no unique source thread: " + h.id;
        final source = p.document.input.inserts.filter(insert -> insert.id == fixings[0].sourceId)[0];
        final fixing = fixings[0].fixing;
        final hole = materia.tooling.casting.InsertFixturePlanner.holes(source).filter(hole -> hole.id
          == fixing.sourceHoleId)[0];
        if (h.kind == SupportHardwareKind.FixtureStud) {
          ToolingHardwareCad.fixtureStud(a,
            h.id,
            hole,
            h.length,
            h.pose,
            fixing.entry);
        }
        else {
          ToolingHardwareCad.fixtureScrew(a,
            h.id,
            hole,
            ToolingHardwareCad.purchasableFixtureLength(hole, h.length),
            h.pose,
            fixing.entry);
        }
      } else {
        ToolingHardwareCad.throughBolt(a, h.id, h.diameter, h.length, h.pose);
      }
    }
    final poses = a.solvedPoses();
    final bedPose = poses.get("bed");
    if (bedPose == null) throw 'Missing solved pose for "bed"';
    final inverse = F.inverse(bedPose);
    a.addMemberConnector("bed", "tooling-origin", F.identity());
    for (row in a.components()) {
      if (!p.panels.members.any(m -> m.panel.id == row.id)) {
        final rowPose = poses.get(row.id);
        if (rowPose == null) throw 'Missing solved pose for "${row.id}"';
        a.addMemberConnector(row.id, "tooling-datum", F.inverse(F.compose(inverse, rowPose)));
        a.addMate(materia.tooling.ToolingIds.derive("", row.id, "-positioned"),
          "fixed",
          "bed",
          "tooling-origin",
          row.id,
          "tooling-datum");
      }
    }
    return a;
  }

  static function coverage(p:CastingMoldPlan, tooling:Array<Part>, casting:Part):Void {
    final b = p.cavity;
    final s = 0.1;
    final faces:Array<MoldBox> = [
      {x: b.x - s, y: b.y, z: b.z, width: s, depth: b.depth, height: b.height},
      {x: b.x + b.width, y: b.y, z: b.z, width: s, depth: b.depth, height: b.height},
      {x: b.x, y: b.y - s, z: b.z, width: b.width, depth: s, height: b.height},
      {x: b.x, y: b.y + b.depth, z: b.z, width: b.width, depth: s, height: b.height},
      {x: b.x, y: b.y, z: b.z - s, width: b.width, depth: b.depth, height: s}
    ];
    final directions = [
      Vector(-s, 0, 0),
      Vector(s, 0, 0),
      Vector(0, -s, 0),
      Vector(0, s, 0),
      Vector(0, 0, -s)
    ];
    for (index in 0...faces.length) {
      final slab = box(faces[index]);
      final owned:Array<Part> = [slab];
      try {
        // Check actual resin contact on the closed outer face. A former's
        // shoulder can seal on the face without filling a positive-depth
        // slab behind it. Voids are not resin contact surfaces.
        final translated = casting.translated(directions[index]);
        owned.push(translated);
        final contact = slab.intersect(translated);
        owned.push(contact);
        final uncovered = contact.subtractAll(tooling);
        owned.push(uncovered);
        final volume = uncovered.volume();
        if (volume > 1e-3) {
          throw "Uncovered mold boundary "
            + index + ": " + volume + " mm3 at "
            + materia.project.CanonicalJson.write(PosedParts.boxOf(uncovered));
        }
        for (part in owned) part.close();
      } catch (e:Exception) {
        for (part in owned) {
          if (!part.shape.isClosed()) part.close();
        }
        throw e;
      }
    }
  }

  /** Check the delivered foam, including its neck and external flange, against
   * the actual machined receiver. Bounds and contour endpoints cannot prove a
   * fit: a router-relief arc can extend beyond every stored endpoint.
   */
  public static function corePanelFit(p:CastingMoldPlan):Array<materia.tooling.ToolingValidation> {
    final checks:Array<materia.tooling.ToolingValidation> = [];
    for (core in p.cores) {
      if (core.support.kind != materia.tooling.casting.CoreSupport.CoreSupportKind.RegisteredFlange) continue;
      final panelId = MoldCores.receiverId(core);
      final receivers = p.panels.members.filter(member -> member.panel.id == panelId);
      if (receivers.length != 1) throw "Unknown EPS access receiver: " + core.id + "/" + panelId;
      final scope = materia.cad.modeling.Scope();
      defer scope.close();
      final panel = scope.own(panelWorld(receivers[0]));
      final foam = scope.own(materia.machine.structural.CastingRegionCad.part(MoldCores.physical(core)));
      final sealed = scope.own(materia.machine.structural.CastingRegionCad.part(MoldCores.occupied(core)));
      for (solid in [foam, sealed]) {
        final overlap = scope.own(solid.intersect(panel));
        if (overlap.volume() > 1e-4) throw "EPS access intersects receiver: " + core.id + "/" + panelId;
      }
      checks.push(materia.tooling.export.ToolingLoads.check("tooling.cad.core-panel-fit." + core.id,
        [core.id, core.featureId, panelId],
        materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass,
        "Finished EPS and its sealed neck clear the machined receiver; the external flange remains outside.",
        [CastingMoldPlanner.fingerprint(p)]));
    }
    return checks;
  }

  public static function review(p:CastingMoldPlan):CastingMoldReview {
    if (p.construction == SinglePocket) return BoxMoldCad.commonReview(p);
    enableGeometry();
    CastingMoldPlanner.validate(p);
    final coreFits = corePanelFit(p);
    var references:Array<Part> = [];
    var difference = 0.0;
    var ov = 0.0;
    var rv = 0.0;
    try {
      final original = source(p);
      references.push(original);
      final rebuilt = reconstructed(p);
      references.push(rebuilt);
      final missing = original.subtractAll([rebuilt]);
      references.push(missing);
      final excess = rebuilt.subtractAll([original]);
      references.push(excess);
      difference = missing.volume() + excess.volume();
      ov = original.volume();
      final physical = original.massProperties();
      var mass = physical.volume * p.document.recipe.mixDensityKgM3 * 1e-9;
      var mx = mass * physical.centerOfMass.x;
      var my = mass * physical.centerOfMass.y;
      var mz = mass * physical.centerOfMass.z;
      for (i in p.document.input.inserts) {
        final shape = steel(p, i.id);
        references.push(shape);
        final properties = shape.massProperties();
        final kg = properties.volume * p.document.recipe.steelDensityKgM3 * 1e-9;
        mass += kg;
        mx += kg * properties.centerOfMass.x;
        my += kg * properties.centerOfMass.y;
        mz += kg * properties.centerOfMass.z;
      }
      final center = p.handling.centerOfMassMoldMm;
      if (Math.abs(mass - p.handling.castingMassKg) > 1e-5
        || Math.abs(mx / mass - center.x) + Math.abs(my / mass - center.y) + Math.abs(mz / mass - center.z)
        > 1e-5) {
        throw "Casting mass/CoM differs from exact CAD with steel bores: CAD "
          + mass + " kg at " + materia.project.CanonicalJson.write({
            x: mx / mass,
            y: my / mass,
            z: mz / mass
          }) + ", plan " + p.handling.castingMassKg + " kg at " + materia.project.CanonicalJson.write(center);
      }
      rv = rebuilt.volume();
      if (difference > 1e-3) throw "Casting reconstruction differs by " + difference + " mm3";
      for (part in references) part.close();
      references = [];
    } catch (e:Exception) {
      for (part in references) {
        if (!part.shape.isClosed()) part.close();
      }
      throw e;
    }
    final parts:Array<Part> = [];
    var members:Array<RemovalMember> = [];
    final permanent:Array<{id:String, members:Array<String>}> = [];
    final groups:Array<{
      id:String,
      members:Array<String>
    }> = [];
    try {
      for (m in p.panels.members) {
        final shape = panelWorld(m);
        parts.push(shape);
        members.push({
          id: m.panel.id,
          part: shape,
          direction: Vector(m.withdrawal.x, m.withdrawal.y, m.withdrawal.z)
        });
      }
      for (panel in p.panels.members) {
        final seals = p.seals.filter(seal -> seal.panelId == panel.panel.id);
        if (seals.length == 0) continue;
        var memberIndex = -1;
        for (mi in 0...members.length) {
          if (members[mi].id == panel.panel.id) {
            memberIndex = mi;
            break;
          }
        }
        final member = members[memberIndex];
        final sealParts = [for (seal in seals) ToolingVolume.geometryOf(seal.volume)];
        var shape:Part;
        {
          defer {
            for (s in sealParts) s.close();
          }
          shape = Part.fuseAll([member.part].concat(sealParts));
        }
        parts.push(shape);
        final sealedId = materia.tooling.ToolingIds.derive("", panel.panel.id, "-sealed");
        members[memberIndex] = {id: sealedId, part: shape, direction: member.direction};
        permanent.push({id: sealedId, members: [panel.panel.id].concat([for (seal in seals) seal.volume.id])});
      }
      final rowIds:Array<String> = [];
      final bridgeCores = p.cores.filter(core -> core.support.kind
        == materia.tooling.casting.CoreSupport.CoreSupportKind.Bridge);
      for (c in bridgeCores) {
        if (!rowIds.contains(MoldCores.bridgeId(c))) rowIds.push(MoldCores.bridgeId(c));
      }
      for (id in rowIds) {
        final panelIds = [id];
        for (core in bridgeCores) {
          if (MoldCores.bridgeId(core)
            == id) {
            for (member in core.support.bondedPanelIds) {
              if (!panelIds.contains(member)) panelIds.push(member);
            }
          }
        }
        final bridgePanels = [for (m in p.supportPanels) if (panelIds.contains(m.panel.id)) panelWorld(m)];
        var shape:Part;
        {
          defer {
            for (bp in bridgePanels) bp.close();
          }
          shape = Part.fuseAll(bridgePanels);
        }
        parts.push(shape);
        members.push({
          id: materia.tooling.ToolingIds.derive("", id, "-fixture"),
          part: shape,
          direction: Vector(0, 0, 1)
        });
        permanent.push({id: materia.tooling.ToolingIds.derive("", id, "-fixture"), members: panelIds});
      }
      for (m in p.supportPanels) {
        if (!rowIds.contains(m.panel.id)
          && !bridgeCores.any(c -> c.support.bondedPanelIds.contains(m.panel.id))) {
          final shape = panelWorld(m);
          parts.push(shape);
          members.push({id: m.panel.id, part: shape, direction: Vector(0, 0, 1)});
        }
      }
      for (f in p.formers) {
        final shape = ToolingVolume.geometryOf(f.volume);
        parts.push(shape);
        members.push({
          id: f.volume.id,
          part: shape,
          direction: Vector(f.withdrawal.x, f.withdrawal.y, f.withdrawal.z)
        });
      }
      for (f in p.fixtures) {
        for (volume in MoldFixtures.volumes(f)) {
          final shape = ToolingVolume.geometryOf(volume);
          parts.push(shape);
          members.push({
            id: volume.id,
            part: shape,
            direction: Vector(MoldFixtures.withdrawal(f).x,
              MoldFixtures.withdrawal(f).y,
              MoldFixtures.withdrawal(f).z)
          });
        }
      }
      final coreShapes = Map<String, Part>();
      for (c in p.cores) {
        final shape = materia.machine.structural.CastingRegionCad.part(MoldCores.occupied(c));
        parts.push(shape);
        coreShapes.set(c.id, shape);
        if (!c.support.breakoutAfterLift) {
          final direction = MoldCores.withdrawal(c, p.panels.members.concat(p.supportPanels));
          members.push({id: c.id, part: shape, direction: Vector(direction.x, direction.y, direction.z)});
        }
      }
      for (h in p.hardware) {
        if (h.kind == SupportHardwareKind.FixturePin
          || (h.kind == SupportHardwareKind.BoreMask && !threadedMask(p,
          h))) {
          final component = h.kind == SupportHardwareKind.BoreMask ? ToolingPin.boreMask(boreMaskRecord(p, h.id).hole,
            boreMaskRecord(p, h.id).protection.plugLength) : ToolingPin(ComponentValues().setNumber("diameter",
            h.diameter).setNumber("length",
            h.length));
          final hardwareCache = PosedParts();
          var shape:Part;
          {
            defer hardwareCache.close();
            shape = hardwareCache.posed(component, h.pose, materia.machine.component.ComponentDetail.Envelope);
          }
          parts.push(shape);
          var direction = Vector(0, 0, -1);
          if (h.kind == SupportHardwareKind.BoreMask) {
            final v = boreMaskRecord(p, h.id).protection.withdrawal;
            direction = Vector(v.x, v.y, v.z);
          }
          members.push({id: h.id, part: shape, direction: direction});
        }
      }
      final castingSource = source(p);
      parts.push(castingSource);
      coverage(p, parts.slice(0, parts.length - 1), castingSource);
      final liftedEPS = p.cores.filter(core -> core.support.breakoutAfterLift);
      final castingPieces = [castingSource];
      for (core in liftedEPS) {
        final shape = coreShapes.get(core.id);
        if (shape == null) throw "Missing lifted EPS solid: " + core.id;
        castingPieces.push(shape);
      }
      if (liftedEPS.length > 0) {
        permanent.push({
          id: "cured-casting",
          members: [for (core in liftedEPS) for (id in MoldCores.assemblyMembers(core)) id]
        });
      }
      final steelParts = [for (i in p.document.input.inserts) steel(p, i.id)];
      var cured:Part;
      {
        defer {
          for (sp in steelParts) sp.close();
        }
        cured = Part.fuseAll(castingPieces.concat(steelParts));
      }
      parts.push(cured);
      members.push({id: "cured-casting", part: cured, direction: Vector(0, 0, 1)});
      println("Checking full demolding sweeps for " + members.length + " members");
      final demoldingMotions = [for (m in members) {
        id: m.id, x: m.direction.x, y: m.direction.y, z: m.direction.z
      }];
      final demolding = SweptRemoval.analyze(members, 1e-4);
      members.pop();
      // These are actual wire-cut stock pieces before bonding. Check their
      // individual installation, including placing inserts between EPS bands.
      for (core in p.cores) {
        if (core.support.breakoutAfterLift) {
          if (core.support.assemblyByLayer) {
            for (index in 0...core.layers.length) {
              final shape = materia.machine.structural.CastingRegionCad.part(MoldCores.layerRegion(core.layers[index]));
              parts.push(shape);
              members.push({id: MoldCores.assemblyLayerId(core, index), part: shape, direction: Vector(0, 0, 1)});
            }
            final foot = core.support.foot;
            if (foot != null) {
              final id = materia.tooling.ToolingIds.derive("", core.id, "-foot");
              final shape = materia.machine.structural.CastingRegionCad.part(MoldCores.layerRegion(foot.cutting));
              parts.push(shape);
              members.push({id: id, part: shape, direction: Vector(0, 0, 1)});
              final ids = MoldCores.baseAssemblyMembers(core).concat([id]);
              final selected = members.filter(member -> ids.contains(member.id));
              final bonded = Part.fuseAll([for (member in selected) member.part]);
              for (member in selected) members.remove(member);
              final loaded = materia.tooling.ToolingIds.derive("", core.id, "-base-loaded");
              parts.push(bonded);
              members.push({id: loaded, part: bonded, direction: Vector(0, 0, 1)});
              groups.push({id: loaded, members: ids});
            }
          } else {
            final shape = coreShapes.get(core.id);
            if (shape == null) throw "Missing EPS assembly solid: " + core.id;
            members.push({id: core.id, part: shape, direction: Vector(0, 0, 1)});
          }
        }
      }
      for (id in rowIds) {
        final ids = [materia.tooling.ToolingIds.derive("",
          id, "-fixture")].concat([for (c in bridgeCores) if (c.support.kind
          == materia.tooling.casting.CoreSupport.CoreSupportKind.Bridge && MoldCores.bridgeId(c)
          == id) for (member in MoldCores.bridgeAssemblyMembers(c)) member]);
        final pieces:Array<Part> = [];
        var n = members.length - 1;
        while (n >= 0) {
          if (ids.contains(members[n].id)) {
            pieces.push(members[n].part);
            members.splice(n, 1);
          }
          n--;
        }
        final shape = Part.fuseAll(pieces);
        parts.push(shape);
        members.push({
          id: materia.tooling.ToolingIds.derive("", id, "-loaded"),
          part: shape,
          direction: Vector(0, 0, 1)
        });
        groups.push({id: materia.tooling.ToolingIds.derive("", id, "-loaded"), members: ids});
      }
      // Side receivers release normally after cure, but their wall tabs
      // enter the bed vertically before the source steel is installed.
      for (panel in p.panels.members) {
        if (Math.abs(panel.withdrawal.z) < 1e-8
          && p.seals.any(seal -> seal.panelId == panel.panel.id)) {
          final id = materia.tooling.ToolingIds.derive("", panel.panel.id, "-sealed");
          for (mi in 0...members.length) {
            if (members[mi].id == id)
              members[mi] = {id: members[mi].id, part: members[mi].part, direction: Vector(0, 0, 1)};
          }
        }
      }
      for (i in p.document.input.inserts) {
        final shape = steel(p, i.id);
        parts.push(shape);
        final insertId = materia.tooling.ToolingIds.derive("insert-", i.id);
        final attached = [for (hardware in anchorComponents(p, i.id)) hardware.id];
        final motionId = attached.length == 0 ? insertId : materia.tooling.ToolingIds.derive("", insertId, "-anchored");
        if (attached.length > 0) groups.push({id: motionId, members: [insertId].concat(attached)});
        var direction = Vector(0, 0, 1);
        if (p.seals.any(seal -> seal.insertId == i.id)) {
          final fixture = p.fixtures.filter(fixture -> fixture.insertId == i.id);
          if (fixture.length == 1) {
            final normal = F.transformVector(fixture[0].mountingFace, 0, 0, 1);
            direction = Vector(-normal.x, -normal.y, -normal.z);
          }
        }
        members.push({id: motionId, part: shape, direction: direction});
      }
      // Source screws permit a real preassembly: mount the steel on its
      // receiver before installing that panel. Demolding above still treats
      // the unbolted panel and the cured steel as separate members.
      final lookup = groups.concat(permanent);
      function includes(id:String, target:String):Bool {
        if (id == target) return true;
        final rows = lookup.filter(group -> group.id == id);
        return rows.length == 1 && rows[0].members.any(child -> includes(child, target));
      }
      final loads = Map<String, Array<String>>();
      for (fixture in p.fixtures) {
        if (fixture.fixings.length > 0) {
          if (fixture.support is OnPanel(panelId)) {
            final receivers = p.panels.members.filter(panel -> panel.panel.id == panelId);
            if (receivers.length != 1) throw "Unknown panel insert receiver: " + panelId;
            final normal = F.transformVector(receivers[0].pose, 0, 0, 1);
            // Bed-mounted inserts install independently along the open pour axis.
            // Only side receivers need steel loaded before their vertical entry.
            if (Math.abs(normal.z) > 1 - 1e-8) continue;
            final panels = members.filter(member -> includes(member.id, panelId));
            final steelId = materia.tooling.ToolingIds.derive("insert-", fixture.insertId);
            final steel = members.filter(member -> includes(member.id, steelId));
            if (panels.length != 1
              || steel.length != 1) {
              throw "Panel insert preassembly has no unique members: " + fixture.insertId;
            }
            final id = panels[0].id;
            var items = loads.get(id);
            if (items == null) {
              items = [];
              loads.set(id, items);
            }
            if (!items.contains(steel[0].id)) items.push(steel[0].id);
          }
        }
      }
      final roots = [for (id in loads.keys()) id];
      std.Comparison.sort(roots);
      for (root in roots) {
        final steel = loads.get(root);
        std.Comparison.sort(steel);
        final ids = [root].concat(steel);
        final selected = members.filter(member -> ids.contains(member.id));
        final panel = selected.filter(member -> member.id == root)[0];
        final shape = Part.fuseAll([for (member in selected) member.part]);
        parts.push(shape);
        final id = materia.tooling.ToolingIds.derive("", root, "-insert-loaded");
        final group = {id: id, members: ids};
        groups.push(group);
        lookup.push(group);
        members = members.filter(member -> !ids.contains(member.id));
        members.push({id: id, part: shape, direction: panel.direction});
      }
      var bedIndex = -1;
      var bedCount = 0;
      for (mi in 0...members.length) {
        if (includes(members[mi].id, "bed")) {
          bedIndex = mi;
          bedCount++;
        }
      }
      if (bedCount != 1) throw "Assembly needs one physical bed unit";
      members[bedIndex] = {id: members[bedIndex].id, part: members[bedIndex].part, direction: Vector(0, 0, 1)};
      for (mi in 0...members.length) {
        final member = members[mi];
        var dir = member.direction;
        final fixtures = p.fixtures.filter(f -> MoldFixtures.volumes(f).count(volume -> volume.id
          == member.id) == 1);
        if (fixtures.length == 1) {
          final v = fixtures[0].assemblyClearance;
          dir = Vector(v.x, v.y, v.z);
        }
        if (p.hardware.count(h -> h.id == member.id
          && h.kind == SupportHardwareKind.FixturePin) == 1) {
          dir = Vector(0,
            0,
            -1);
        }
        if (p.hardware.count(h -> h.id == member.id && h.kind == SupportHardwareKind.BoreMask && !threadedMask(p,
          h)) == 1) {
          final record = boreMaskRecord(p, member.id);
          dir = maskAssemblyDirection(record.hole, record.protection, record.fixture.support);
        }
        // Before casting, bed-facing tooling can approach downward from the open
        // fill side. After cure those same pieces leave below the released bed.
        if (dir.z < -0.9
          && !p.hardware.any(h -> h.id == member.id && (h.kind == SupportHardwareKind.FixturePin
          || h.kind == SupportHardwareKind.BoreMask))) {
          dir = Vector(0, 0, 1);
        }
        if (dir != member.direction) members[mi] = {id: member.id, part: member.part, direction: dir};
      }
      final assemblyMotions = [for (m in members) {
        id: m.id, x: m.direction.x, y: m.direction.y, z: m.direction.z
      }];
      println("Checking full assembly sweeps for " + members.length + " members");
      final assembly = SweptRemoval.analyze(members, 1e-4);
      final assemblyPlan = materia.tooling.casting.MoldAssemblyPlanner.build(p,
        assembly,
        assemblyMotions,
        groups.concat(permanent));
      for (part in parts) {
        if (!part.shape.isClosed()) part.close();
      }
      final validation = p.validation.concat(coreFits).concat([for (name in [
        "reconstruction",
        "coverage",
        "assembly-graph",
        "demolding-graph"
      ]) materia.tooling.export.ToolingLoads.check("tooling.cad." + name,
        [p.document.input.id],
        materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass,
        "Exact CAD " + name + " check passed.",
        [CastingMoldPlanner.fingerprint(p)])])
        .concat(ReplicationContactCad.review(p.document.input,
        p.options.replicationJigs)).concat(FoundationJointCad.review(p.document
        .input)).concat(InsertAnchorReview.review(p.document.input)).concat(InsertAnchorReview.reviewMold(p));
      return {
        fingerprint: CastingMoldPlanner.fingerprint(p),
        handling: p.handling,
        demoldingSteps: steps(p, demolding.removalOrder),
        symmetricDifferenceMm3: difference,
        sourceVolumeMm3: ov,
        reconstructedVolumeMm3: rv,
        assembly: assembly,
        assemblyPlan: assemblyPlan,
        demolding: demolding,
        permanentGroups: permanent,
        assemblyGroups: groups,
        validation: validation,
        fabrication: materia.tooling.ToolingValidation.ToolingReadiness.evaluate(validation),
        assemblyMotions: assemblyMotions,
        demoldingMotions: demoldingMotions
      };
    } catch (e:Exception) {
      for (part in parts) {
        if (!part.shape.isClosed()) part.close();
      }
      throw e;
    }
  }
}
