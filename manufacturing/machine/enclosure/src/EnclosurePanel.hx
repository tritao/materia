package materia.machine.enclosure;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.BomItem;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.panels.LaminatedPanel;
import materia.machine.panels.PanelCatalogue;
import materia.material.MaterialLibrary;
import std.thread.Once;

/** Rectangular panel: width along X, layer stack along Y, height from Z=0. */
class EnclosurePanel extends MachineComponent {
  public final construction:LaminatedPanel;
  static final recipe = Once<ComponentType>();

  public function new(public final width:Float, public final height:Float, constructionId:String = "fr-acm-4") {
    if (!(width > 0)
      || !(height > 0) || !Math.isFinite(width + height)) {
      throw "Enclosure panel needs finite positive dimensions";
    }
    final panel = PanelCatalogue.require(constructionId);
    super(numberFor(ComponentValues().setToken("construction", constructionId)
      .setNumber("width", width).setNumber("height", height)),
      "Enclosure infill panel",
      MaterialLibrary.require(panel.layers[0].materialId).physical.spec);
    construction = panel;
    final thickness = panel.thicknessMm();
    var cursor = -thickness / 2;
    var moment = 0.0;
    for (layer in panel.layers) {
      final mass = MaterialLibrary.require(layer.materialId).physical.density * layer.thicknessMm / 1000;
      moment += mass * (cursor + layer.thicknessMm / 2);
      cursor += layer.thicknessMm;
    }
    declareMass(width * height * 1e-6 * panel.arealMassKgM2(),
      Vector(0, moment / panel.arealMassKgM2(), height / 2));
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes([[
      -width / 2,
      -thickness / 2,
      0,
      width / 2,
      thickness / 2,
      height
    ]]));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Face, AssemblyFrames.axial(0, 0, height));
  }

  override public function setMaterial(spec:String):Void {
    if (spec != materialSpec()) throw "Select a panel construction to change its material stack";
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final t = construction.thicknessMm() / 2;
    return b.label(b.boxBetween(-width / 2, width / 2, -t, t, 0, height), "Panel");
  }

  override function get_bom():BomItem {
    final item = super.get_bom();
    return {
      partNumber: item.partNumber,
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: item.typeId,
      valuesKey: item.valuesKey,
      fingerprint: item.fingerprint,
      procurement: item.procurement,
      maturity: item.maturity,
      requirements: item.requirements,
      properties: {
        construction: construction.bomProperties(),
        widthMm: width,
        heightMm: height,
        areaM2: width * height * 1e-6,
        massKg: massProperties().mass
      },
      measure: item.measure,
      cuts: item.cuts
    };
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.enclosure.panel",
      [
        ComponentRecipeSupport.length("width", 600),
        ComponentRecipeSupport.length("height", 800),
        ComponentRecipeSupport.choice("construction", [for (panel in PanelCatalogue.all()) panel.id], "fr-acm-4")
      ],
      v -> EnclosurePanel(v.number("width"), v.number("height"), v.token("construction")),
      false, {materialEditable: false}).numbered(numberFor).procured(_ -> Make("panel cutting")));
  }
  public static function numberFor(v:ComponentValues):String {
    final width = v.number("width");
    final height = v.number("height");
    final formattedWidth = Dimension.format(width);
    final formattedHeight = Dimension.format(height);
    final readable = 'P-${v.token("construction").toUpperCase()}-${formattedWidth}x${formattedHeight}';
    if (readable.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH
      && Float.parse(formattedWidth.trim()).unwrapOr(Float.NaN) == width
      && Float.parse(formattedHeight.trim()).unwrapOr(Float.NaN) == height) {
      return readable;
    }
    final key = v.token("construction") + ":" + materia.machine.component.ComponentNumberKey.encode(width)
      + ":" + materia.machine.component.ComponentNumberKey.encode(height);
    return materia.machine.component.PartNumbers.geometry("P", v.token("construction"), key);
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("width",
    width).setNumber("height",
    height).setToken("construction",
    construction.id);
}
