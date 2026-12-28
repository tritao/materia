package hobber;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ManufacturingRoute;

/**
 * The welded electrical panel standing on the floor beside the bed: an upright plate on a floor base, tied by two triangular
 * webs. Recorded in its own frame (the layout places it there): the upright's foot, centred along it.
 */
class HobberElectricalPanel extends HobberMadePart {
  public static inline final ELECTRICAL_HEIGHT = MineralCastBed.PLINTH_HEIGHT - machinekit.enclosure.TraySeat.DEPTH
    - 6;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final panelRecipe = machinekit.cache.Once<ComponentType>();

  public static function panelType():ComponentType return panelRecipe.get(() -> ComponentType("machinekit.hobbing.electrical-panel",
    [],
    _ -> HobberElectricalPanel(), false,
    {materialEditable: false}).versioned(1).numbered(_ -> "HOBBER-ELECTRICAL-PANEL")
    .procured(_ -> Make("cut plate, welded")).requiring(_ -> ManufacturingRoute.cutPlate().requirements()));

  public function new() {
    super("electrical-panel", ComponentValues());
    finish(false);
  }
  override public function componentType():Null<ComponentType> return panelType();
  override public function machinable():Bool return false;
  /** Cut plate, welded: the upright, the base and the webs. */
  override public function manufacturingRoute():Null<ManufacturingRoute> return ManufacturingRoute.cutPlate();

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final height = b.length("panel.height",
      ELECTRICAL_HEIGHT).derivedBy("bed plinth height less the tray seat depth and 6 mm");
    final upright = b.label(b.boxBetween(-210, 210, -10, 0, 0, height), "Upright");
    final base = b.label(b.boxBetween(-230, 230, -150, 50, 0, 20), "Floor base");
    // Two welded triangular webs tie the upright to its floor base.
    final parts:Array<cadkit.parametric.Feature> = [upright, base];
    for (x in [-190.0, 190.0]) {
      parts.push(b.label(b.extrude(b.polygon([
        Vector(0, 20, 0),
        Vector(-130, 20, 0),
        Vector(0, 200, 0)
      ],
        Plane(Vector(x, 0, 0), Vector(0, 1, 0), Vector(1, 0, 0))), 6, null, false, true), "Web"));
    }
    return b.label(b.unionAll(parts), "Welded panel");
  }
}
