package materia.machine.hobbing;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

import materia.machine.component.BoltedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.ManufacturingRoute;
import std.thread.Once;

/** Made coaxial support parts in the housing datum. The sleeve carries both
 * outer races; its gland closes their matched ground faces. The inner spacer
 * lets a standard-sized retaining nut clear the fixed gland. */
class OutboardBearingPart extends MachineComponent {

  public static function capHoles():Array<materia.machine.component.BoltedFace.BoltHole> return [
    for (x in [-23.0, 23.0]) for (y in [-12.0, 12.0]) {x: x, y: y}
  ];
  public static function capFrame(into:Float):AssemblyFrame return BoltedFace.frameOf({
    x: 0.0,
    y: 0.0,
    z: OutboardSupport.BODY_LENGTH
  },
    {x: 0, y: 0, z: into}, {x: 1, y: 0, z: 0});

  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [P.choice("role", [
    "sleeve",
    "gland",
    "cap",
    "innerSpacer"
  ], "sleeve")];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.outboard-bearing-part", parameters(),
      v -> OutboardBearingPart(v), false, {materialEditable: false})
      .numbered(v -> "HOB-OUTBOARD-" + v.token("role").toUpperCase())
      .procured(v -> Make(v.token("role") == "cap" ? "CNC milling" : "turning and grinding"))
      .requiring(v -> routeFor(v.token("role")).requirements()));
  }
  /** The cap is milled; the sleeve, gland and inner spacer are turned and ground to their working faces. */
  static function routeFor(role:String):ManufacturingRoute {
    final faces:Array<materia.machine.component.ManufacturingRoute.MachinedFace> = switch role {
      case "sleeve": [
        {
          name: "bearing bore D32; D40 g5 sliding register, coaxial; front D21 labyrinth",
          tolerance: 0.002,
          roughnessRa: 0.4
        },
        {name: "outer-ring shoulder and M36x1 gland seat", tolerance: 0.002, roughnessRa: 0.4}
      ];
      case "gland": [{name: "outer-ring clamping face, square to M36x1", tolerance: 0.002, roughnessRa: 0.4}];
      case "innerSpacer": [{name: "inner-ring spacer ends, parallel", tolerance: 0.002, roughnessRa: 0.4}];
      case "cap": [{name: "axial float stop face and D40 register", tolerance: 0.01, roughnessRa: 1.6}];
      default: throw "unknown outboard bearing part";
    };
    return role == "cap" ? ManufacturingRoute.milled(2, "fine", faces, 60) : ManufacturingRoute.turned(2, "tight",
      faces);
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    final role = v.token("role");
    super("HOB-OUTBOARD-" + role.toUpperCase(), "Outboard bearing " + role, "steel", false, v);
    addFacet(routeFor(role));
    addFacet(materia.machine.component.EngineeringMetadata
      .assumed("Turned and ground to the stated faces; sizes from the DB7002 bearing, fits assumed"));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function machinable():Bool return values().token("role") == "cap";
  override public function fastensByForm():Bool return (switch values().token("role") {
    case "gland" | "innerSpacer": true;
    default: false;
  });
  override public function fasteningFaces():Array<BoltedFace> return values().token("role") == "cap" ? [
    BoltedFace.clamped("housing", OutboardBearingPart.capFrame(1), OutboardBearingPart.capHoles(), 4.5,
      OutboardSupport.CAP_THICKNESS, {size: "M4", drawn: false})
  ] : [];
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    function cut(body:materia.cad.parametric.Feature, tools:Array<materia.cad.parametric.Feature>, labels:Array<String>,
        name:String)
      return b.label(b.cutAll(body, tools, labels), name);
    return switch values().token("role") {
      case "sleeve": cut(b.label(b.cylinderZ(20, OutboardSupport.SLEEVE_FROM, OutboardSupport.SLEEVE_TO), "Sleeve"), [
        b.cylinderZ(10.5, OutboardSupport.SLEEVE_FROM - 1, OutboardSupport.PAIR_FROM),
        b.cylinderZ(16, OutboardSupport.PAIR_FROM, OutboardSupport.PAIR_TO),
        b.cylinderZ(18, OutboardSupport.GLAND_FROM, OutboardSupport.GLAND_TO + 1)
      ], [
        "Shaft bore",
        "Pair seat",
        "Gland seat"
      ], "Bored sleeve");
      case "gland":
        // Blind pin-spanner holes, not fastener holes. M36x1 represented nominally.
        cut(b.label(b.cylinderZ(18, OutboardSupport.GLAND_FROM, OutboardSupport.GLAND_TO), "Gland"), [
          b.cylinderZ(14, OutboardSupport.GLAND_FROM - 1, OutboardSupport.GLAND_TO + 1),
          b.cylinderZ(1, OutboardSupport.GLAND_TO - 2, OutboardSupport.GLAND_TO + 0.1, -16, 0),
          b.cylinderZ(1, OutboardSupport.GLAND_TO - 2, OutboardSupport.GLAND_TO + 0.1, 16, 0)
        ], [
          "Bore",
          "Spanner hole 1",
          "Spanner hole 2"
        ], "Bored gland");
      case "innerSpacer": cut(b.label(b.cylinderZ(OutboardSupport.SPACER_DIAMETER / 2, OutboardSupport.PAIR_TO,
        OutboardSupport.PAIR_TO + OutboardSupport.SPACER_LENGTH), "Spacer"),
        [b.cylinderZ(7.5, OutboardSupport.PAIR_TO - 1, OutboardSupport.PAIR_TO + OutboardSupport.SPACER_LENGTH + 1)],
        ["Bore"], "Bored spacer");
      case "cap": cut(b.label(b.unionAll([
        b.label(b.boxBetween(-30, 30, -30, 30, OutboardSupport.BODY_LENGTH,
          OutboardSupport.BODY_LENGTH + OutboardSupport.CAP_THICKNESS), "Cap"),
        b.label(b.cylinderZ(20, OutboardSupport.REAR_STOP, OutboardSupport.BODY_LENGTH), "Spigot")
      ]), "Cap and spigot"),
        [b.cylinderZ(OutboardSupport.CAP_BORE / 2, OutboardSupport.REAR_STOP - 1,
        OutboardSupport.BODY_LENGTH + OutboardSupport.CAP_THICKNESS + 1)], ["Bore"], "Bored cap");
      default: throw "unknown outboard bearing part";
    };
  }
}
