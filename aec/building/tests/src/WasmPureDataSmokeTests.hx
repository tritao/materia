import geokit.SurveyFrame;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import materia.building.BuildingBudget;
import materia.building.BuildingCheck;
import materia.building.SiteBudget;
import materia.building.SiteDocument;
import materia.building.delivery.AecBuildingDefaults;
import materia.building.delivery.SitePackage;
import materia.cabinetry.CabinetModel;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.codes.pt.Submission;
import materia.codes.pt.SubmissionDetails;
import materia.framing.ConnectionAudit;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import materia.terrain.Earthworks;
import materia.terrain.Grading;
import materia.terrain.Terrain;
import materia.terrain.Terrain.SurveyPoint;
import std.test.Expect;
import std.time.DateTime;

@:test function pureDataAecPipelineRunsEndToEndInMemory():Void {
  // 1. SupplyCatalog in-memory loading.
  final catalog = SupplyCatalog.load(Embed.text("../../../../core/supply/examples/supplies.hxon"),
    path -> switch path {
      case "suppliers.hxon": Ok(Embed.text("../../../../core/supply/examples/suppliers.hxon"));
      case "materials.hxon": Ok(Embed.text("../../../../core/supply/examples/materials.hxon"));
      default: Err('Missing supply file $path');
    }).unwrap();
  Expect.that(catalog.input.part.length > 0 && catalog.input.supplier.length > 0);

  // 2. Terrain + Earthworks pure-data calculation.
  final terrain = Terrain.create("plot", SurveyFrame(0, 0, 0, 0), [
    SurveyPoint("p0", "SW", 0, 0, 0),
    SurveyPoint("p1", "SE", 20000, 0, 1000),
    SurveyPoint("p2", "NE", 20000, 15000, 1000),
    SurveyPoint("p3", "NW", 0, 15000, 0)
  ], 1000).unwrap();
  final earthworks = Earthworks.create(terrain, [], 500,
    Grading(true, 4000, 3000, 8000, 6000, 0, 0, "vertical", 1, 200, 0)).unwrap();
  Expect.that(earthworks.cutM3 > 0.0 || earthworks.fillM3 > 0.0);

  // 3. Cabinetry pure-data panel plan.
  final cabinet = CabinetModel.plan(CabinetModel.standardBaseSpec());
  Expect.that(cabinet.panelCount >= 6 && cabinet.boardAreaM2 > 0.0);

  // 4. Full house load (materia.arch + materia.framing.authoring) purely in memory via Embed.text.
  final kitSource = Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon");
  final t2PlanSource = Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon");
  final t2Source = Embed.text("../../../framing/examples/housing-t2.hxon");
  final plan = FramingPipeline.loadWithImports(t2Source, path -> switch path {
    case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
    case "kits/casa-patio-t2-plan.hxon": Ok(t2PlanSource);
    default: Err('Unexpected import $path');
  }, extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(plan.levels.length, 1);
  Expect.equal(plan.levels[0].spaces.length, 6);

  // 5. Structural framing + connection audit + MEP routing (0 errors, 0 clashes).
  final framing = ResolvedFraming(plan.building);
  Expect.equal(ConnectionAudit(framing).errors, 0);
  final routes = ServiceLayout.resolve(plan).unwrap();
  Expect.that(routes.length >= 30);
  Expect.equal(ServiceReview.clashes(plan, FramingPipeline.extension()).unwrap().length, 0);

  // 6. Portuguese code rules + submission drafts/checklist in memory (no host process).
  final rules = RuleResult.all(plan).unwrap();
  Expect.that(rules.length >= 25);
  Expect.that(!rules.exists(r -> r.status == RuleStatus.Fail));
  final submission = Submission.create(plan, SubmissionDetails.parse("local = Pataias").unwrap()).unwrap();
  Expect.that(submission.drafts().unwrap().length > 0);
  Expect.that(submission.checklist().unwrap().contains("Lista de verificação"));

  // 7. BuildingBudget + SupplyPlan + BuildingCheck purely in memory.
  final today = DateTime.parseIso("2026-12-24").unwrap();
  final budget = BuildingBudget.compute(plan, null, catalog, today, "R-WASM", AecBuildingDefaults.domains()).unwrap();
  Expect.that(budget.account.verifyComplete().isOk());
  Expect.equal(budget.account.unresolved().length, 0);
  Expect.that(budget.grandTotalIncVat > 40000.0);
  final supplyPlan = SupplyPlan.read(catalog, budget.supplies(plan).unwrap(), today).unwrap();
  Expect.that(supplyPlan.shoppingList().contains("Wall linings"));
  final check = BuildingCheck.read(plan, domains: AecBuildingDefaults.domains()).unwrap();
  Expect.equal(check.problems.length, 0);

  // 8. Multi-building SiteDocument + SiteBudget + SitePackage purely in memory.
  final siteDoc = SiteDocument.loadText(Embed.text("../../examples/plot-two-houses-warehouse.hxon"),
    path -> switch path {
      case "../../framing/examples/housing-t1.hxon" | "housing-t1.hxon":
        Ok(Embed.text("../../../framing/examples/housing-t1.hxon"));
      case "../../framing/examples/housing-t2.hxon" | "housing-t2.hxon": Ok(t2Source);
      case "../../framing/examples/kits/casa-patio-t2-plan.hxon" | "kits/casa-patio-t2-plan.hxon":
        Ok(t2PlanSource);
      case "../../arch/examples/kits/casa-patio-lgs.hxon": Ok(kitSource);
      case "warehouse-500.hxon": Ok(Embed.text("../../examples/warehouse-500.hxon"));
      default: Err('Unexpected site import $path');
    }, domains: AecBuildingDefaults.domains()).unwrap();
  final siteBudget = SiteBudget.compute(siteDoc, {option: "self", revision: "S-WASM"}).unwrap();
  Expect.equal(siteBudget.buildings.length, 3);
  Expect.that(siteBudget.account.verifyComplete().isOk());
  final sitePack = SitePackage.build(siteDoc, "self", "S-WASM").unwrap();
  Expect.equal(sitePack.totalProblems(), 0);
}
