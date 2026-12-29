package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.motion.BallNut;
import std.thread.Once;

/** Removable front saddle adapter. Native +Z faces forward, +Y is up.
 * Nut body and flange enter the saddle's underside tunnel. Nominal M5 nut
 * and M6 saddle interfaces; no tall bridge between screw and saddle.
 */
class MillYNutMount extends MachineComponent {
  public static inline final THICKNESS:Float = 12;
  public static inline final FLANGE_BOLT_LENGTH:Float = 16;
  public static inline final NUT_THREAD_DEPTH:Float = 8;
  public static inline final NUT_DRILL_DEPTH:Float = 10; // includes conservative drill-point envelope
  public static inline final SERVICE_WIDTH:Float = 14;
  public static inline final SERVICE_BOTTOM:Float = 24;
  public static inline final ANCHOR_SEAT:Float = 6;
  public static inline final ANCHOR_LENGTH:Float = 25;
  public static inline final BOSS_WIDTH:Float = 116;
  public static inline final BOSS_DEPTH:Float = 28;
  public static function anchors():Array<{x:Float, y:Float}> return [for (x in [-40.0, 40.0]) for (y in [14.0, 48.0]) {
    x: x, y: y
  }];
  public static function pilots():Array<{x:Float, y:Float}> return [{x: -32, y: 32}, {x: 32, y: 32}];
  public static function parameters():Array<ComponentParameter> return [
    P.flag("reinforced", false),
    P.flag("serviceAccess", false)
  ];
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.y-nut-mount",
      parameters(),
      v -> MillYNutMount(v)).numbered(_ -> "MILL-Y-NUT-MOUNT"));
  }
  public function new(?v:ComponentValues) {
    v = P.resolve(parameters(), v);
    if (v.boolean("serviceAccess") && !v.boolean("reinforced")) throw "Nut service slot requires reinforced adapter";
    super("MILL-Y-NUT-MOUNT",
      v.boolean("reinforced") ? "Registered Y nut saddle adapter" : "Compact Y nut saddle mounting plate",
      "steel",
      false,
      v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    if (v.boolean("serviceAccess")) addFacet(makeInterfaces());
  }
  function makeInterfaces():materia.machine.design.DesignInterfaces {
    final holes:Array<materia.machine.design.DesignInterfaces.HoleInterface> = [];
    var i = 0;
    for (p in BallNut().boltPattern()) {
      holes.push({
        id: 'flange${i++}',
        frame: AssemblyFrames.translation(p.x, p.y, 0),
        radius: 2.1,
        depth: NUT_DRILL_DEPTH,
        minWall: 3,
        minClearance: 0.3,
        counterbore: null,
        thread: {
          spec: materia.machine.standard.FastenerThreads.coarse(5).mating(),
          tapDrill: 4.2,
          usableDepth: NUT_THREAD_DEPTH,
          cylindricalDepth: 8.5,
          point: 1.5,
          stock: THICKNESS,
          minEngagement: 5,
          minTipGap: 1,
          minBack: 2
        },
        approach: {radius: 3, length: 40}
      });
    }
    for (p in anchors()) {
      holes.push({
        id: 'anchor${p.x}-${p.y}',
        frame: AssemblyFrames.fromRotationMatrix(p.x, p.y, THICKNESS, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        radius: 3.3,
        depth: THICKNESS,
        minWall: 4,
        minClearance: 0.4,
        counterbore: {radius: 5.5, depth: THICKNESS - ANCHOR_SEAT, bearingDepth: 1},
        thread: null,
        approach: null
      });
    }
    final datums:Array<materia.machine.design.DesignInterfaces.DesignDatum> = [{
      id: "mount",
      frame: AssemblyFrames.identity(),
      kind: AssemblyDatum
    }];
    for (p in pilots()) {
      datums.push({
        id: 'pilot${p.x}',
        frame: AssemblyFrames.translation(p.x, p.y, 0),
        kind: LocatingRegister
      });
    }
    return materia.machine.design.DesignInterfaces(holes, datums, []);
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final up = Vector.Z();
    function post(r:Float, z0:Float, z1:Float, x:Float = 0, y:Float = 0):materia.cad.parametric.Feature
      return b.cylinderAlong(Vector(x, y, 0), up, r, z0, z1);
    final nut = BallNut();
    final service = values().boolean("serviceAccess");
    if (!values().boolean("reinforced")) {
      final tools:Array<materia.cad.parametric.Feature> = [post(9, -1, 13)];
      final labels = ["shaft clearance"];
      for (k => p in nut.boltPattern()) {
        tools.push(post(2.75, -1, 13, p.x, p.y));
        labels.push('flange bolt ${k + 1}');
      }
      for (k => x in [-32.0, 32.0]) {
        tools.push(post(3.3, -1, 13, x, 12));
        labels.push('anchor ${k + 1}');
      }
      return b.label(b.cutAll(b.label(b.boxBetween(-42, 42, -27, 27, 0, 12), "Plate"), tools, labels), "Bored plate");
    }
    // Shallow rear lip locates the nut flange without moving its axial seat.
    final gap = service ? SERVICE_WIDTH : 10;
    final register = b.label(b.cutAll(post(nut.flangeDiameter / 2 + 3.5, -1.5, 1), [
      post(nut.flangeDiameter / 2 + 0.05, -2, 2),
      b.boxBetween(-gap / 2, gap / 2, 22, 34, -2, 1)
    ], [
      "register bore",
      "register gap"
    ]), "Flange register");
    final pieces:Array<materia.cad.parametric.Feature> = [
      b.label(b.boxBetween(-50, 50, -28, 64, 0, THICKNESS), "Plate"),
      register
    ];
    for (k => p in pilots()) pieces.push(b.label(post(3, -8, 1, p.x, p.y), 'Pilot ${k + 1}'));
    var tools:Array<materia.cad.parametric.Feature> = [post((nut.screwDiameter + 2) / 2, -1, THICKNESS + 1)];
    var labels = ["shaft clearance"];
    if (service) {
      // Open, end-milled service slot, not a drilled hole tangent to an edge.
      final root = SERVICE_BOTTOM + SERVICE_WIDTH / 2;
      tools.push(post(SERVICE_WIDTH / 2, -2, THICKNESS + 1, 0, root));
      labels.push("service slot root");
      tools.push(b.boxBetween(-SERVICE_WIDTH / 2, SERVICE_WIDTH / 2, root, root + 40, -2, THICKNESS + 1));
      labels.push("service slot");
      final interfaces = materia.machine.design.DesignInterfaces.of(this);
      if (interfaces == null) throw "Missing design interfaces on MillYNutMount";
      final drilling = interfaces.recordDrilling(b);
      tools = tools.concat(drilling.tools);
      labels = labels.concat(drilling.labels);
    } else {
      for (k => p in nut.boltPattern()) {
        tools.push(post(2.1, -1, 10, p.x, p.y));
        labels.push('flange tap ${k + 1}');
      }
      for (k => p in anchors()) {
        tools.push(post(3.3, -1, THICKNESS + 1, p.x, p.y));
        labels.push('anchor ${k + 1}');
        tools.push(post(5.5, ANCHOR_SEAT, THICKNESS + 1, p.x, p.y));
        labels.push('anchor seat ${k + 1}');
      }
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Plate, register and pilots"), tools, labels),
      "Bores, slot and anchors");
  }
}
