import materia.arch.Plan;
import materia.building.delivery.HousingTakeoff;
import materia.framing.ManufacturingAudit;
import materia.framing.PieceIdentity;
import materia.framing.ResolvedFraming;
import materia.framing.WallSheathing.SheathingPiece;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function loadVariant(entry:String):Plan return HouseFiles.load(entry);

function boardSignature(p:SheathingPiece):String {
  final c = p.component;
  return [
    p.face,
    p.source?.id ?? "",
    p.material,
    PieceIdentity.coord(c.along),
    PieceIdentity.coord(c.base),
    PieceIdentity.coord(c.width),
    PieceIdentity.coord(c.height),
    PieceIdentity.coord(c.depth),
    PieceIdentity.coord(c.offset),
    PieceIdentity.coord(p.rise)
  ].join("|");
}

@:test function everyCanonicalSteelMemberHasAUniquePhysicalPieceIdWhilePreservingMarks():Void {
  for (plan in [
    HouseFiles.load("housing-t2.hxon"),
    loadVariant("housing-t2-panels.hxon"),
    loadVariant("housing-t2-z-roof.hxon")
  ]) {
    final frame = ResolvedFraming(plan.building);
    final audit = ManufacturingAudit.resolve(frame);
    final ids = audit.pieceIds();
    Expect.equal(ids.length, audit.totalMembers());
    // Every piece ID is deterministic and unique across the whole building, including bought-in Z-purlin steel.
    final seen:Map<String, Bool> = [];
    final marks:Map<String, Bool> = [];
    for (id in ids) {
      Expect.that(!seen.exists(id));
      seen.set(id, true);
      Expect.that(!PieceIdentity.segment(id).contains("/"));
    }
    for (f in audit.families) {
      for (p in f.parts) {
        final m = p.entry.member;
        Expect.equal(p.pieceId(), m.pieceId(p.storey, p.host));
        Expect.that(seen.exists(p.pieceId()));
        marks.set(m.mark(), true);
      }
    }
    for (b in audit.roofParts) {
      Expect.equal(b.pieceId(), b.part.pieceId(b.storey, b.host));
      Expect.that(seen.exists(b.pieceId()));
    }
    // Drawing marks intentionally repeat across hosts while physical piece IDs stay globally unique.
    final uniqueMarks = [for (k in marks.keys()) k].length;
    Expect.that(uniqueMarks < audit.members);
  }
}

@:test function splittingAWallIntoPanelsPreservesUnchangedBoardIdentities():Void {
  final wholeSource =
    'Building "Board Identity" #1 {
    assembly "Exterior" #e1 { steelAssembly = "ExteriorWithEPS60" }
    level "Ground" #10 {
      elevation = 0mm height = 2800mm
      partition "Long wall" #a1 {
        assembly = "e1"
        startX = 0mm startY = 0mm endX = 6000mm endY = 0mm
        window "Window" #w1 { along = 600mm width = 1200mm height = 1200mm sill = 900mm }
      }
    }
  }';
  final splitSource =
    wholeSource.replace('window "Window" #w1 { along = 600mm width = 1200mm height = 1200mm sill = 900mm }',
    'window "Window" #w1 { along = 600mm width = 1200mm height = 1200mm sill = 900mm }\n        panelBreak "Split" #p1 { along = 3600mm }');
  final before = ResolvedFraming(FramingPipeline.load(wholeSource,
    extensions: MepAuthoring.extensions()).unwrap().building).walls[0];
  final after = ResolvedFraming(FramingPipeline.load(splitSource,
    extensions: MepAuthoring.extensions()).unwrap().building).walls[0];

  final beforeById:Map<String, String> = [];
  final beforeByGeom:Map<String, String> = [];
  for (p in before.sheathing) {
    final id = p.pieceId(before.storey.id, before.wall.id);
    Expect.that(!beforeById.exists(id));
    final sig = boardSignature(p);
    beforeById.set(id, sig);
    beforeByGeom.set(sig, id);
  }

  final afterSeen:Map<String, Bool> = [];
  var preserved = 0;
  for (p in after.sheathing) {
    final id = p.pieceId(after.storey.id, after.wall.id);
    Expect.that(!afterSeen.exists(id));
    afterSeen.set(id, true);
    final sig = boardSignature(p);
    // No board may ever reuse an old ID for a different physical position or cut size.
    final oldSig = beforeById.get(id);
    if (oldSig != null) Expect.equal(oldSig, sig);
    // Every physically unchanged board must keep its exact piece ID across the panel split.
    final oldId = beforeByGeom.get(sig);
    if (oldId != null) {
      Expect.equal(id, oldId);
      preserved++;
    }
  }
  Expect.that(preserved >= 10);
}

@:test function canonicalPanelSplitPreservesEveryUnchangedBoardWithoutStaleIdReuse():Void {
  final before = ResolvedFraming(HouseFiles.load("housing-t2.hxon").building);
  final after = ResolvedFraming(loadVariant("housing-t2-panels.hxon").building);

  final beforeById:Map<String, String> = [];
  final beforeByGeom:Map<String, String> = [];
  for (run in before.walls) {
    for (p in run.sheathing) {
      final id = p.pieceId(run.storey.id, run.wall.id);
      Expect.that(!beforeById.exists(id));
      final sig = run.storey.id + "/" + run.wall.id + "/" + boardSignature(p);
      beforeById.set(id, sig);
      beforeByGeom.set(sig, id);
    }
  }

  final afterSeen:Map<String, Bool> = [];
  var preserved = 0;
  var staleReuse = 0;
  for (run in after.walls) {
    for (p in run.sheathing) {
      final id = p.pieceId(run.storey.id, run.wall.id);
      Expect.that(!afterSeen.exists(id));
      afterSeen.set(id, true);
      final sig = run.storey.id + "/" + run.wall.id + "/" + boardSignature(p);
      final oldSig = beforeById.get(id);
      if (oldSig != null && oldSig != sig) staleReuse++;
      final oldId = beforeByGeom.get(sig);
      if (oldId != null) {
        Expect.equal(id, oldId);
        preserved++;
      }
    }
  }
  Expect.equal(staleReuse, 0);
  Expect.that(preserved > 300);
}

@:test function zPurlinSteelReconcilesDirectlyInManufacturingAudit():Void {
  final plan = loadVariant("housing-t2-z-roof.hxon");
  final frame = ResolvedFraming(plan.building);
  final audit = ManufacturingAudit.resolve(frame);
  final measures = HousingTakeoff.read(plan).unwrap();

  Expect.equal(audit.roofMembers, 28);
  Expect.equal(audit.roofParts.length, 28);
  Expect.that(Math.abs(audit.roofKg - 578.55) < 0.01);
  Expect.equal(audit.totalMembers(), audit.members + 28);
  Expect.that(Math.abs(audit.totalKg() - (audit.kg + audit.roofKg)) < 1e-6);

  final recon = audit.reconciliation();
  Expect.equal(recon.pieces(), audit.totalMembers());
  Expect.that(Math.abs(recon.kg() - audit.totalKg()) < 1e-6);
  Expect.that(Math.abs(audit.kg - measures.get("steel_kg")) < 1e-6);
  final purlinAndBeamKg = measures.get("purlin_kg") + measures.get("roof_beam_kg");
  Expect.that(audit.roofKg > purlinAndBeamKg);
  Expect.equal(audit.pieceIds().length, audit.totalMembers());
}
