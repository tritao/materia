import materia.machine.panels.EnclosureRules;
import materia.machine.panels.LaminatedPanel;
import materia.machine.panels.PanelCatalogue;
import materia.material.ValueBasis;

class EnclosureRuleChecks {
  public static function run():Void {
    function withNeeds(n:EnclosureRequirements, ?process:EnclosureProcess, ?maximumTemperatureC:Float,
        ?oilMist:Bool, ?extractionProvided:Bool, ?drainageProvided:Bool, ?chamberControlProvided:Bool,
        ?boundaryGuardProvided:Bool):EnclosureRequirements return {
          process: process ?? n.process,
          maximumTemperatureC: maximumTemperatureC ?? n.maximumTemperatureC,
          oilMist: oilMist ?? n.oilMist,
          extractionProvided: extractionProvided ?? n.extractionProvided,
          drainageProvided: drainageProvided ?? n.drainageProvided,
          chamberControlProvided: chamberControlProvided ?? n.chamberControlProvided,
          boundaryGuardProvided: boundaryGuardProvided ?? n.boundaryGuardProvided
        };
    function withUse(u:PanelUse, ?construction:LaminatedPanel, ?zones:Array<EnclosureZone>, ?edgesSealed:Bool,
        ?seamsSealed:Bool):PanelUse return {
          panelId: u.panelId,
          construction: construction ?? u.construction,
          zones: zones ?? u.zones,
          edgesSealed: edgesSealed ?? u.edgesSealed,
          seamsSealed: seamsSealed ?? u.seamsSealed
        };
    final needs:EnclosureRequirements = {
      process: WetMachining,
      maximumTemperatureC: 60,
      oilMist: false,
      extractionProvided: true,
      drainageProvided: true,
      chamberControlProvided: false,
      boundaryGuardProvided: false
    };
    final use:PanelUse = {
      panelId: "door",
      construction: PanelCatalogue.require("fr-acm-4"),
      zones: [Splash, Impact],
      edgesSealed: false,
      seamsSealed: false
    };
    final failures = EnclosureRules.check([use], needs);
    for (rule in [
      "heat-qualification",
      "coolant-qualification",
      "sealed-seams",
      "sealed-acm-edges",
      "acm-facing",
      "impact-qualification"
    ]) {
      var found = false;
      for (failure in failures) {
        if (failure.rule == rule && failure.panelId == "door") found = true;
      }
      if (!found) throw 'Missing named rule $rule';
    }
    var blocked = false;
    for (failure in EnclosureRules.check([withUse(use, null, [WetChip])],
      needs)) {
      if (failure.rule == "acm-zone" && failure.zone == "WetChip") blocked = true;
    }
    if (!blocked) throw "Plain ACM admitted to direct chips";
    final polyUse = withUse(use, PanelCatalogue.require("polycarbonate-6"), [Window]);
    blocked = false;
    for (failure in EnclosureRules.check([polyUse], needs)) {
      if (failure.rule == "window-qualification") blocked = true;
    }
    if (!blocked) throw "Unrated polycarbonate admitted as protective window";
    blocked = false;
    for (failure in EnclosureRules.check([polyUse],
      withNeeds(needs, null, null, true))) {
      if (failure.rule == "fire-qualification") blocked = true;
    }
    if (!blocked) throw "Oil mist admitted without a fire record";
    // Explicit test fixture: the records below are synthetic, not catalogue qualifications.
    final qualified = LaminatedPanel("qualified-fixture",
      [{materialId: "stainless-sheet", thicknessMm: 2}],
      PressBrakeFold,
      "welded",
      None, {
        qualifications: {
          coolantRecord: "fixture: coolant-A",
          impactRecord: "fixture: demand-A/mount-A",
          heatLimitC: {value: 80, basis: Catalog, source: "fixture"},
          fireClass: "fixture",
          fireRecord: "fixture"
        }
      });
    final qualifiedUse = withUse(use, qualified, [Splash, Impact], true, true);
    if (EnclosureRules.check([qualifiedUse],
      needs).length != 0) {
      throw "Qualified fixture should satisfy declared wet/impact rules";
    }
    if (EnclosureRules.check([qualifiedUse], withNeeds(needs, null, 100))[0].rule != "heat-limit")
      throw "Heat demand was ignored";
    final windowFailures = EnclosureRules.check([withUse(qualifiedUse, null, [Window])], needs);
    if (windowFailures.length != 1 || windowFailures[0].rule != "window-material") throw "Steel is not viewing glazing";
    if (EnclosureRules.check([withUse(qualifiedUse, null, [])], needs)[0].rule != "zone-required")
      throw "Unassigned panel accepted";
    if (EnclosureRules.check([], withNeeds(needs, DryDust, null, null, false))[0].rule != "dust-extraction")
      throw "Dust extraction omitted";
    if (EnclosureRules.check([], withNeeds(needs, WetMachining, null, null, false)).length != 1)
      throw "Mist extraction omitted";
    if (EnclosureRules.check([], withNeeds(needs, WetMachining, null, null, false, false)).length != 2)
      throw "Drainage omitted";
    if (EnclosureRules.check([], withNeeds(needs, HeatedChamber, null, null, null, null, false))[0].rule
      != "chamber-control") {
      throw "Chamber control omitted";
    }
    if (EnclosureRules.check([], withNeeds(needs, Press, null, null, null, null, null, false))[0].rule
      != "boundary-guard") {
      throw "Press boundary guard omitted";
    }
    println("Enclosure zone/process rules passed");
  }
}
