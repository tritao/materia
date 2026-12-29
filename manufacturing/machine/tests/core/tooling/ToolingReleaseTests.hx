import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.machine.component.PartRecordings;
import materia.machine.tooling.ToolingReleaseExport;
import materia.machine.tooling.ToolingReleaseExport.ReleaseGeometryPart;
import materia.assembly.AssemblyFrames as F;
import materia.tooling.ReleasePlan;
import materia.tooling.ReleaseSystem;

class ToolingReleaseTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function box(x:Float,
      y:Float, z:Float, width:Float, depth:Float,
      height:Float):Part return materia.machine.tooling.ToolingBlock.placedBox({
        x: x,
        y: y,
        z: z,
        width: width,
        depth: depth,
        height: height
      });
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-6,
    message + ": " + a + " vs " + b);
  public static function main():Void {
    final scope = Scope();
    {
      defer scope.close();
      final blank = scope.own(box(0, 0, 0, 10, 10, 10));
      final insert = scope.own(box(4, 4, -1, 2, 2, 5));
      final anchor = scope.own(PartRecordings.evaluate(b -> b.cylinderZ(0.5, 4, 8, 5, 5)));
      final eps = scope.own(box(1, 1, 4, 2, 2, 2));
      final resin = scope.own(blank.subtractAll([insert, anchor, eps]));
      final bedBlank = scope.own(box(0, 0, -2, 10, 10, 2));
      final bed = scope.own(bedBlank.subtractAll([insert]));
      final fixture = scope.own(box(0, 0, 10, 2, 2, 2));
      final stock = materia.tooling.panel.PanelJoints.stock(2);
      final parts:Array<ReleaseGeometryPart> = [
        {
          id: "bed",
          sourceIds: ["casting"],
          part: bed,
          substrate: Board,
          stock: {stock: stock, pose: F.translation(0, 0, -2)}
        },
        {id: "datum", sourceIds: ["source-insert"], part: fixture, substrate: ToolingMetal, stock: null},
        {id: "core", sourceIds: ["source-pocket"], part: eps, substrate: EPSCovering, stock: null},
        {id: "insert", sourceIds: ["source-insert"], part: insert, substrate: BondingSteel, stock: null},
        {
          id: "anchor",
          sourceIds: ["source-insert", "source-anchor"],
          part: anchor,
          substrate: BondingSteel,
          stock: null
        }
      ];
      final baseSystem = ReleaseSystems.unresolved(2, 5, 1, EPSCoveringKind.Tape);
      final system:ReleaseSystem = {
        sealer: baseSystem.sealer,
        agent: baseSystem.agent,
        pva: baseSystem.pva,
        epsCovering: baseSystem.epsCovering,
        epsSafety: EPSReleaseSafety.DeclaredSafe
      };
      final initialVolume = resin.volume();
      var plan = ToolingReleaseExport.fromGeometry("casting", system, 0.1, resin, parts);
      final checks = ReleasePlans.validate(plan);
      for (rule in ["coverage", "bonding", "assembly", "eps-safety"]) {
        check(checks.count(row -> row.rule == "fabrication.release." + rule && row.status == "pass") == 1,
          "Native release geometry passes " + rule);
      }
      final boardWet = plan.faces.filter(face -> face.partId == "bed" && face.wettedAreaMm2 > 0);
      check(boardWet.length == 1, "A pocketed board has one exact wetted face, not its full bounding face");
      near(boardWet[0].wettedAreaMm2, 96, "Steel contact is subtracted from the board's wetted area");
      check(!boardWet[0].needsSealing,
        "A preserved melamine stock face is released without being called a machined edge");
      check(plan.faces.any(face -> face.partId == "bed" && face.needsSealing),
        "The same board's actual cut edges and pocket surfaces are listed for sealing");
      final metalWet = plan.faces.filter(face -> face.partId == "datum" && face.wettedAreaMm2 > 0);
      check(metalWet.length == 1 && !metalWet[0].needsSealing,
        "A resin-contacting metal fixture gets release, without board sealer");
      near(metalWet[0].wettedAreaMm2, 4, "Fixture contact area comes from its exact face intersection");
      final epsFaces = plan.faces.filter(face -> face.partId == "core" && face.wettedAreaMm2 > 0);
      check(epsFaces.length == 6, "All six faces of an enclosed EPS void touch resin");
      var epsArea = 0.0;
      for (face in epsFaces) epsArea += face.wettedAreaMm2;
      near(epsArea, 24, "EPS release area is the exact cavity boundary");
      check(plan.faces.any(face -> face.partId == "insert" && face.adjacentCoatedFaceIds.length > 0),
        "Exact shared steel/board edges generate protective masks");
      for (face in plan.faces) {
        if (face.substrate == BondingSteel) {
          check(plan.mustNotCoatFaceIds.contains(face.id), "Every source steel face stays protected: " + face.id);
          check(!plan.coatedFaceIds.contains(face.id), "Neither insert nor anchor receives release: " + face.id);
        }
      }
      near(resin.volume(), initialVolume, "Surface extraction leaves borrowed resin geometry unchanged");
      check(bed.valid() && insert.valid() && anchor.valid(), "Borrowed component geometry survives extraction");
      final ps = plan.system;
      plan = {
        sourceId: plan.sourceId,
        system: {
          sealer: ps.sealer,
          agent: ps.agent,
          pva: ps.pva,
          epsCovering: ps.epsCovering,
          epsSafety: EPSReleaseSafety.Unsafe
        },
        coveringThicknessMm: plan.coveringThicknessMm,
        faces: plan.faces,
        coatedFaceIds: plan.coatedFaceIds,
        mustNotCoatFaceIds: plan.mustNotCoatFaceIds,
        steps: plan.steps,
        prepareBeforePartIds: plan.prepareBeforePartIds
      };
      final unsafe = ReleasePlans.validate(plan).filter(row -> row.rule == "fabrication.release.eps-safety")[0];
      check(unsafe.status == "fail" && unsafe.affectedIds.length == 6,
        "Unsafe agent fails against every actual EPS-contact face");
      for (face in epsFaces) {
        check(unsafe.affectedIds.contains(face.id),
          "Unsafe diagnostics identify the physical EPS face");
      }
    }
    final document = SinglePocketSetup.document();
    final mold = materia.tooling.casting.CastingMoldPlanner.planSinglePocket(document);
    final shop = materia.machine.tooling.FormerShopExport.build(mold);
    final release = ToolingReleaseExport.build(mold, shop);
    check(release.coatedFaceIds.length > 0, "The real single-pocket mold uses the same surface query");
    check(release.mustNotCoatFaceIds.length > 0, "Its real source insert has must-not-coat faces");
    final dryEPS = release.faces.filter(face -> face.substrate == EPSCovering && face.wettedAreaMm2 == 0);
    check(dryEPS.length > 0, "The fill-side carrier joint is a dry EPS face");
    for (face in dryEPS) {
      check(!release.steps.any(step -> step.action == CoverEPS && step.faceIds.contains(face.id)),
        "A real carrier bond face is not taped or released");
    }
    check(!ReleasePlans.validate(release).any(row -> row.status == "fail"),
      "Actual panel/fixture/hardware geometry yields a complete release plan");
    println('ToolingReleaseTests: $assertions assertions passed');
  }
}
