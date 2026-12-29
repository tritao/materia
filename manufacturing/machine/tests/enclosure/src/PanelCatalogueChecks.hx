import materia.machine.panels.LaminatedPanel;
import materia.machine.panels.PanelCatalogue;
import materia.material.MaterialLibrary;

class PanelCatalogueChecks {
  static var checks = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  static function rejected(build:() -> Void, fragment:String):Void {
    var message = "";
    try build() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected rejection containing "$fragment", got "$message"');
  }
  public static function main():Void {
    EnclosureRuleChecks.run();
    final seen = Map<String, Bool>();
    for (panel in PanelCatalogue.all()) {
      panel.validate();
      check(!seen.exists(panel.id), "Duplicate construction");
      seen.set(panel.id, true);
      check(panel.thicknessMm() > 0 && panel.arealMassKgM2() > 0, "Invalid planning dimensions/mass");
      check(panel.qualifications.impactRecord == null && panel.qualifications.coolantRecord == null
        && panel.qualifications.heatLimitC == null && panel.qualifications.fireClass == null,
        "Unqualified catalogue entry gained a protective rating");
      final bom = panel.bomProperties();
      check(bom.constructionId == panel.id && bom.layers.length == panel.layers.length, "BOM lost construction layers");
    }
    final composite = PanelCatalogue.require("stainless-faced-acm");
    check(Math.abs(composite.thicknessMm() - 4.7) < 1e-9, "Composite thickness omitted adhesive/facing");
    check(Math.abs(composite.arealMassKgM2() - (7.2 + 0.24 + 3.95)) < 1e-9,
      "Composite mass must include core, adhesive and facing in kg/m2");
    check(MaterialLibrary.require("fr-acm").physical.propertiesAssumed == true, "Planning density lost provenance");
    rejected(() -> {
      LaminatedPanel("bad-coat",
        [{materialId: "fr-acm", thicknessMm: 4}],
        RouterCut,
        "trim",
        PowderCoat);
    }, "bad-coat");
    rejected(() -> {
      LaminatedPanel("bad-layer", [{materialId: "pp", thicknessMm: -1}], RouterCut, "trim");
    }, "thickness");
    rejected(() -> {
      LaminatedPanel("no-layers", [], RouterCut, "trim");
    }, "layers");
    rejected(() -> {
      LaminatedPanel("bad-fire",
        [{materialId: "pp", thicknessMm: 6}],
        RouterCut,
        "trim",
        None, {
          qualifications: {
            coolantRecord: null,
            heatLimitC: null,
            fireClass: "claimed",
            fireRecord: null,
            impactRecord: null
          }
        });
    }, "source record");
    rejected(() -> {
      LaminatedPanel("bad-property",
        [{materialId: "pp", thicknessMm: 6}],
        RouterCut,
        "trim",
        None,
        {stiffnessPa: {value: 1e9, basis: materia.material.ValueBasis.Measured, source: ""}});
    }, "missing source");
    rejected(() -> {
      PanelCatalogue.require("missing");
    }, "Unknown panel");
    println('Panel catalogue: $checks checks passed');
  }
}
