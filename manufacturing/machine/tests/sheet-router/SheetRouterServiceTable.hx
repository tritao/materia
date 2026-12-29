import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentValues;

/** Same plenum envelope; bottom service ports offset from the supporting crossmembers. */
class SheetRouterServiceTable extends materia.machine.milling.routing.VacuumTable {
  public static inline final portOffsetY:Float = 120;
  static var serviceRecipe:Null<materia.machine.component.ComponentType>;
  public function new(values:ComponentValues) {
    super(values);
  }
  override public function componentType():Null<materia.machine.component.ComponentType> {
    if (serviceRecipe == null) {
      serviceRecipe = materia.machine.component.ComponentType("sheet-router-service-table",
        materia.machine.milling.routing.VacuumTable.recipeType().parameters(),
        v -> SheetRouterServiceTable(v)).numbered(_ -> "SHEET-ROUTER-SERVICE-TABLE")
        .procured(_ -> Buy(null, null, null))
        .requiringInputs(["width", "length", "height", "columns", "rows", "zonePortDiameter"], [], []);
    }
    return serviceRecipe;
  }
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final original = super.record(b, detail);
    if (original == null) return null;
    final plugs:Array<Feature> = [];
    final tools:Array<Feature> = [];
    for (i in 0...zoneCount()) {
      final p = zoneFrame(i);
      plugs.push(b.cylinderZ(n("zonePortDiameter") / 2, 0, n("wall"), p.x, p.y));
      tools.push(b.cylinderZ(n("zonePortDiameter") / 2, -1, n("wall") + 1, p.x, p.y + portOffsetY));
    }
    final filled = b.label(b.unionAll([original].concat(plugs)), "Plugged table");
    return b.label(b.cutAll(filled, tools), "Offset ports");
  }
}
