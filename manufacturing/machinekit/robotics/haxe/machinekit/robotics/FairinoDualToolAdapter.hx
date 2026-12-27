package machinekit.robotics;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Purchased complete adapter: connector bodies and leads are not separate BOM purchases.
    Photo-based layout envelopes, NOT supplier dimensional CAD or verified electrical mating.
    Standard is rigid; Expert includes illustrative straightened leads (not supplied lengths).
    No electrical bridges are asserted until supplier wiring/backfeed behavior is documented. */
class FairinoDualToolAdapter extends MachineComponent {
  public final variant:String;
  public final manufacturerPartNumber:String;
  public final supplierPartNumber:String;
  public final sourceUrl:String;
  public final externalPower:Bool;
  public final geometryVerified:Bool = false;
  public final pinoutVerified:Bool = false;
  public final currentRatingA:Null<Float> = null;
  public final geometryStatus:String =
    "Photo-based estimated layout; dimensions, mass, keying and lead lengths unverified";

  public function new(variant:String = "Standard") {
    if (variant != "Standard" && variant != "Expert") throw "Unknown Fairino adapter variant";
    var expert = variant == "Expert";
    super(expert ? "ICACX1500GSCEXP" : "ICACX1500GSCSTA",
      'Fairino 2-to-1 end-effector adapter $variant (purchased complete; provisional CAD)',
      "rubber");
    this.variant = variant;
    externalPower = expert;
    manufacturerPartNumber = designation;
    supplierPartNumber = expert ? "FA2-860952" : "FA2-606082";
    sourceUrl = "https://www.welectron.com/Fairino-End-Effector-2-to-1-Adapter-" + variant;
    addFacet(new machinekit.component.ProcurementIntent(Buy("Fairino", designation, null)));
    // Frame origin is estimated splitter centre, NOT a mounting hole or vendor datum.
    addConnector("layout", Mount, AssemblyFrames.identity());
    addConnector("robot",
      Mount,
      AssemblyFrames.alongY(0, expert ? -110 : -24, expert ? 34 : 10, 0, expert ? 0 : -1, expert ? 1 : 0));
    for (i in 1...3) {
      addConnector('tool$i',
        Mount,
        AssemblyFrames.alongY(i == 1 ? -12 : 12, expert ? 140 : 26, 10, 0, 1, 0));
    }
    if (expert) addConnector("externalPower", Mount, AssemblyFrames.alongY(24, 180, 10, 0, 1, 0));
    // Unqualified keys deliberately cannot silently mate with an OEM-qualified port.
    addPort({
      name: "robotSignal",
      kind: Signal,
      role: Consumer,
      iface: Plug("fairino-adapter-unverified-robot", 5),
      required: true,
      connector: "robot"
    });
    addPort({
      name: "powerIn",
      kind: ElectricalPower,
      role: Consumer,
      iface: Unspecified,
      required: true,
      connector: expert ? "externalPower" : "robot"
    });
    for (i in 1...3) {
      addPort({name: 'signal$i', kind: Signal, role: Supply, iface: Unspecified, required: false, connector: 'tool$i'});
      addPort({
        name: 'power$i',
        kind: ElectricalPower,
        role: Supply,
        iface: Unspecified,
        required: false,
        connector: 'tool$i'
      });
    }
  }
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.robotics.fairino-dual-tool-adapter",
      [ComponentRecipeSupport.choice("variant", ["Standard", "Expert"], "Standard")],
      v -> new FairinoDualToolAdapter(v.token("variant")),
      true,
      false,
      null,
      false));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setToken("variant", variant);
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // Every number below is a planning estimate; no connector pins/threads/key are invented.
    var pieces:Array<Feature> = [], bores:Array<Feature> = [];
    /** A tube along the harness (+Y) through (`x`, `z` = 10), from `y0` to `y1`. */
    function along(label:String, r:Float, x:Float, y0:Float, y1:Float):Feature
      return b.label(b.cylinderAlong(new Vector(x, 0, 10), Vector.Y(), r, y0, y1), label);
    function body(x:Float, y:Float):Feature return b.label(b.boxBetween(-x, x, -y, y, 0, 20), "Body");
    if (!externalPower) {
      pieces.push(body(21, 12));
      pieces.push(along("Cable gland", 7, 0, -24, -10));
      for (k => x in [-12.0, 12.0]) {
        pieces.push(along('Tool socket ${k + 1}', 8, x, 10, 26));
        bores.push(along('Tool socket ${k + 1} bore', 5.5, x, 20, 27));
      }
    } else {
      pieces.push(body(18, 22));
      // Short illustrative routes display the harness topology, not its full coiled stock length.
      pieces.push(along("Harness", 3, 0, -100, -20));
      pieces.push(along("Harness sleeve", 6, 0, -110, -94));
      pieces.push(b.label(b.cylinderZ(7, 10, 34, 0, -110), "Harness riser"));
      for (k => x in [-12.0, 12.0]) {
        pieces.push(along('Tool lead ${k + 1}', 3, x, 20, 125));
        pieces.push(along('Tool socket ${k + 1}', 8, x, 122, 140));
        bores.push(along('Tool socket ${k + 1} bore', 5.5, x, 134, 141));
      }
      pieces.push(b.label(b.cylinderAlong(new Vector(0, 0, 10), Vector.X(), 3, 12, 24), "Branch"));
      pieces.push(along("Power lead", 3, 24, 0, 170));
      for (k => x in [22.0, 26.0]) pieces.push(along('Power pin ${k + 1}', 0.8, x, 169, 180));
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Adapter"), bores), "Socket bores");
  }
}
