package materia.machine.enclosure;

import materia.cad.modeling.Vector;
import materia.machine.component.BomItem;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentFacet;
import materia.machine.component.ComponentRecipeSupport as R;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.panels.PanelCatalogue;
import std.collections.ReadonlyArray;
import std.thread.Once;

/** Geometry of one through opening in a cut panel: rectangular (`width`, `height`) or round (`diameter`), centred at (`x`, `z`), mm. */
typedef PanelOpening = {
  ?width:Float,
  ?height:Float,
  x:Float,
  z:Float,
  ?diameter:Float
}

/** One through opening in a panel blank: rectangular interface or round extraction port. */
class EnclosureCutPanel extends EnclosurePanel {
  public final openingWidth:Float;
  public final openingHeight:Float;
  public final openingX:Float;
  public final openingZ:Float;
  public final diameter:Float;
  static final cutRecipe = Once<ComponentType>();
  public function new(width:Float,
      height:Float,
      construction:String,
      opening:PanelOpening) {
    final ow = opening.width ?? 0.0;
    final oh = opening.height ?? 0.0;
    final ox = opening.x;
    final oz = opening.z;
    final diameter = opening.diameter ?? 0.0;
    if (!Math.isFinite(ow + oh + ox + oz + diameter) || diameter < 0 || (diameter == 0 && (!(ow > 0)
      || !(oh > 0))) || (diameter > 0 && (ow != 0 || oh != 0))) {
      throw "Panel opening needs one valid shape";
    }
    final w = diameter > 0 ? diameter : ow;
    final h = diameter > 0 ? diameter : oh;
    if (Math.abs(ox) + w / 2 >= width / 2
      || oz - h / 2 <= 0 || oz + h / 2 >= height) {
      throw "Panel opening must leave an edge ligament";
    }
    super(width, height, construction);
    openingWidth = ow;
    openingHeight = oh;
    openingX = ox;
    openingZ = oz;
    this.diameter = diameter;
    final removed = diameter > 0 ? Math.PI * diameter * diameter / 4 : ow * oh;
    final base = massProperties();
    final ratio = removed / (width * height);
    final mass = base.mass * (1 - ratio);
    declareMass(mass,
      Vector(-ox * ratio / (1 - ratio), base.centreOfMass.y, (height / 2 - oz * ratio) / (1 - ratio)));
  }
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final t = construction.thicknessMm();
    final tool:materia.cad.parametric.Feature = diameter > 0 ? b.cylinderAlong(Vector(openingX, 0,
      openingZ), Vector.Y(), diameter / 2, -t, t)
      : b.boxBetween(openingX - openingWidth / 2, openingX + openingWidth / 2, -t, t, openingZ - openingHeight / 2,
      openingZ + openingHeight / 2);
    final base = super.record(b, detail);
    if (base == null) return null;
    return b.label(b.cutAll(base, [tool], ["Opening"]), "Cut panel");
  }
  /** Exact rectangular opening proxy; a round port uses its circumscribed square, matching other plate proxies. */
  override public function facets():ReadonlyArray<ComponentFacet> {
    final result = [for (f in super.facets()) if (!(f is CollisionHullFacet)) f];
    final w = diameter > 0 ? diameter : openingWidth;
    final h = diameter > 0 ? diameter : openingHeight;
    final t = construction.thicknessMm() / 2;
    final x0 = openingX - w / 2;
    final x1 = openingX + w / 2;
    final z0 = openingZ - h / 2;
    final z1 = openingZ + h / 2;
    result.push(CollisionHullFacet.fromBoxes([
      [-width / 2, -t, 0, x0, t, height],
      [x1, -t, 0, width / 2, t, height],
      [x0, -t, 0, x1, t, z0],
      [x0, -t, z1, x1, t, height]
    ]));
    return result;
  }
  override function get_bom():BomItem {
    final item = super.get_bom();
    final data = item.properties;
    if (data == null) return item;
    final removed = diameter > 0 ? Math.PI * diameter * diameter / 4 : openingWidth * openingHeight;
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
        construction: data.construction,
        widthMm: data.widthMm,
        heightMm: data.heightMm,
        areaM2: (width * height - removed) * 1e-6,
        massKg: data.massKg
      },
      measure: item.measure,
      cuts: item.cuts
    };
  }
  public static function cutRecipeType():ComponentType {
    return cutRecipe.get(() -> ComponentType("machinekit.enclosure.cut-panel",
      [
        R.length("width", 600),
        R.length("height", 800),
        R.choice("construction", [for (p in PanelCatalogue.all()) p.id], "steel-2"),
        R.length("openingWidth", 100),
        R.length("openingHeight", 100),
        R.signedQuantity("openingX", 0, "mm"),
        R.length("openingZ", 400),
        R.length("diameter", 0)
      ],
      v -> EnclosureCutPanel(v.number("width"),
      v.number("height"),
      v.token("construction"), {
        width: v.number("openingWidth"),
        height: v.number("openingHeight"),
        x: v.number("openingX"),
        z: v.number("openingZ"),
        diameter: v.number("diameter")
      }),
      false, {materialEditable: false}).numbered(v -> {
        final opening = v.number("diameter") > 0 ? 'D${Dimension.format(v.number("diameter"))}'
          : 'R${Dimension.format(v.number("openingWidth"))}x${Dimension.format(v.number("openingHeight"))}';
        return '${EnclosurePanel.numberFor(v)}-$opening-X${Dimension.format(v.number("openingX"))}-Z${Dimension.format(v.number("openingZ"))}';
      }).procured(_ -> Make("panel cutting")));
  }
  override public function componentType():Null<ComponentType> return cutRecipeType();
  override public function values():ComponentValues return super.values().setNumber("openingWidth",
    openingWidth).setNumber("openingHeight",
    openingHeight).setNumber("openingX",
    openingX).setNumber("openingZ",
    openingZ).setNumber("diameter",
    diameter);
}
