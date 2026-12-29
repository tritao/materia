package materia.machine.milling.routing;

import materia.assembly.AssemblyFrames as F;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineIo;
import std.thread.Once;

/** Assumed catalogue-class zoned vacuum plenum table. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class VacuumTable extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("width", 1600),
    P.length("length", 2600),
    P.length("height", 50),
    P.length("wall", 15),
    P.count("columns", 2),
    P.count("rows", 3),
    P.length("gridPitch", 50),
    P.length("grooveWidth", 6),
    P.length("grooveDepth", 5),
    P.length("zonePortDiameter", 50)
  ];
  public function new(?v:ComponentValues) {
    super("vacuum-table", "zoned vacuum plenum table", "aluminium 6061", inputs(), v);
    positive(["width", "length", "height", "wall", "gridPitch", "grooveWidth", "grooveDepth", "zonePortDiameter"]);
    require(parameterCount("columns") > 0 && parameterCount("rows") > 0, "vacuum table needs zones");
    require(n("height") > 2 * n("wall") && n("wall") > n("grooveDepth") && n("grooveWidth") < n("gridPitch"),
      "invalid table wall/grooves");
    require(n("width") / parameterCount("columns") > 2 * n("wall")
      && n("length") / parameterCount("rows") > 2 * n("wall"),
      "zone walls consume plenum");
    require(n("zonePortDiameter") < Math.min(n("width") / parameterCount("columns") - 2 * n("wall"),
      n("length") / parameterCount("rows") - 2 * n("wall")),
      "vacuum port crosses zone walls");
    zoneValve(0);
    addConnector("mount", Mount, F.translation(0, 0, 0));
    addConnector("top", Face, F.translation(0, 0, n("height")));
    for (i in 0...zoneCount()) {
      addConnector("zone" + (i + 1), Mount, zoneFrame(i));
      addPort({
        name: "zone" + (i + 1),
        kind: Vacuum,
        role: Consumer,
        iface: Thread("G2"),
        required: true,
        connector: "zone" + (i + 1)
      });
    }
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.vacuum-table",
      inputs(), v -> VacuumTable(v)).numbered(_ -> "ROUTER-VACUUM-TABLE").procured(_ -> Buy(null, null,
      null)).requiringInputs([
        "width",
        "length",
        "height",
        "columns",
        "rows",
        "zonePortDiameter"
      ], [], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /**
   * A block with a sealed plenum under each zone, a through-port from each plenum, and (in the preview) each zone's grid of
   * grooves in the top: one pocket over the grooved area less the islands between the grooves, so the grid's floor is one
   * connected face.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final width = n("width");
    final length = n("length");
    final height = n("height");
    final wall = n("wall");
    final w = width / parameterCount("columns");
    final l = length / parameterCount("rows");
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (i in 0...zoneCount()) {
      final f = zoneFrame(i);
      tools.push(b.boxBetween(f.x - w / 2 + wall, f.x + w / 2 - wall, f.y - l / 2 + wall, f.y + l / 2 - wall, wall,
        height - wall));
      labels.push('plenum ${i + 1}');
    }
    if (detail == Preview) {
      for (i in 0...zoneCount()) {
        final f = zoneFrame(i);
        final gw = n("grooveWidth");
        final pitch = n("gridPitch");
        final floor = height - n("grooveDepth");
        final hx = w / 2 - wall;
        final hy = l / 2 - wall;
        final nx = ((w - 2 * wall) / pitch).toInt();
        final ny = ((l - 2 * wall) / pitch).toInt();
        if (nx + ny > 0) {
          final islands:Array<materia.cad.parametric.Feature> =
            [for (x in between(f.x - hx, f.x + hx, [for (k in 0...nx) f.x + (k - (nx - 1) / 2) * pitch], gw))
            for (y in between(f.y - hy, f.y + hy, [for (k in 0...ny) f.y + (k - (ny - 1) / 2) * pitch], gw))
            b.boxBetween(x.from, x.to, y.from, y.to, floor - 1,
            height + 2)];
          final pocket = b.boxBetween(f.x - hx, f.x + hx, f.y - hy, f.y + hy, floor, height + 1);
          tools.push(b.label(islands.length == 0 ? pocket : b.cutAll(pocket, islands,
            [for (k in 0...islands.length) 'island ${k + 1}']),
            'Groove grid ${i + 1}'));
          labels.push('groove grid ${i + 1}');
        }
        // A nominal through-port ties each zone's top grid to its plenum.
        tools.push(b.cylinderAlong(materia.cad.modeling.Vector(f.x, f.y, 0), materia.cad.modeling.Vector.Z(),
          n("zonePortDiameter") / 2, -1, height + 1));
        labels.push('port ${i + 1}');
      }
    }
    final table = b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, height), "Table");
    return b.label(b.cutAll(table, tools, labels), "Plenums, grooves and ports");
  }

  /**
   * The intervals of `from`..`to` left between grooves `width` wide centred at `centres`: the islands' extent along one axis.
   * An island at either end reaches 1 mm past the pocket, so no face of it lies on the pocket's.
   */
  static function between(from:Float, to:Float, centres:Array<Float>, width:Float):Array<{from:Float, to:Float}> {
    var result:Array<{from:Float, to:Float}> = [], start = from - 1;
    for (c in centres) {
      if (c - width / 2 > start + 1e-6) result.push({from: start, to: c - width / 2});
      start = c + width / 2;
    }
    if (to + 1 > start + 1e-6) result.push({from: start, to: to + 1});
    return result;
  }

  /** Separate catalogue parts so the machine's BOM includes every valve. */
  public function zoneValve(index:Int):VacuumZoneValve {
    zoneFrame(index);
    return VacuumZoneValve(ComponentValues().setNumber("bore", n("zonePortDiameter")));
  }
  public function zoneCount():Int return parameterCount("columns") * parameterCount("rows");
  public function zoneFrame(index:Int):materia.assembly.AssemblyRecord.AssemblyFrame {
    require(index >= 0 && index < zoneCount(), "zone index outside table");
    final c = index % parameterCount("columns");
    final r = (index / parameterCount("columns")).toInt();
    return F.axial((c + 0.5) * n("width") / parameterCount("columns") - n("width") / 2,
      (r + 0.5) * n("length") / parameterCount("rows") - n("length") / 2,
      n("height"));
  }
  override public function io():MachineIo return {
    inputs: [for (i in 0...zoneCount()) "zone" + (i + 1) + "_pressure_ok"],
    outputs: [],
    analogOutputs: []
  };

}
