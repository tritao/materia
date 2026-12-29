package materia.machine.motion.transmission;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import std.thread.Once;

/** Assumed catalogue-class hinged spring-preloaded pinion mount. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class PreloadedPinionMount extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.choice("layout", ["plate", "radial-fork"], "plate"),
    P.length("width", 100),
    P.length("length", 140),
    P.length("thickness", 15),
    P.length("leverArm", 100),
    P.length("springArm", 70),
    P.quantity("springForce", 700, "N"),
    P.quantity("springRate", 40, "N/mm"),
    P.length("stroke", 4),
    P.length("pinionAxialOffset", 0),
    P.length("shaftClearance", 20),
    P.length("hingeBore", 10)
  ];
  public function new(?v:ComponentValues) {
    super("preloaded-pinion-mount", "hinged spring-preloaded pinion mount", "steel", inputs(), v);
    positive([
      "width",
      "length",
      "thickness",
      "leverArm",
      "springArm",
      "springForce",
      "springRate",
      "stroke",
      "shaftClearance",
      "hingeBore"
    ]);
    require(n("leverArm") < n("length") && n("springArm") < n("length"), "lever arms must lie within plate");
    require(n("shaftClearance") < n("width") && n("hingeBore") < n("width"), "mount holes consume plate");
    addConnector("hinge", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("pinion",
      Axis,
      parameterToken("layout") == "radial-fork" ? AssemblyFrames.axial(n("leverArm"),
      0,
      n("thickness") + n("pinionAxialOffset")) : AssemblyFrames.axial(0,
      n("leverArm"),
      n("thickness")));
    addConnector("spring",
      Mount,
      parameterToken("layout") == "radial-fork" ? AssemblyFrames.axial(-n("springArm"), 0,
      n("thickness")) : AssemblyFrames.axial(0,
      n("springArm"),
      n("thickness")));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.transmission.preloaded-pinion-mount",
      inputs(),
      v -> PreloadedPinionMount(v))
      .numbered(v -> 'PIN-MOUNT-ASSUMED-${v.token("layout").toUpperCase()}-${Dimension.format(v.number("springForce"))}N')
      .procured(_ -> Buy(null, null, null)).requiringInputs([
        "layout",
        "hingeBore",
        "shaftClearance"
      ], [
        "springForce",
        "springRate",
        "stroke"
      ], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /**
   * A radial fork (a spine between the hinge eye and the pinion-shaft eye) or a hinged plate, bored for the hinge and with
   * clearance for the pinion shaft.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final depth = n("thickness");
    final arm = n("leverArm");
    function bore(name:String, diameter:Float, x:Float, y:Float):materia.cad.parametric.HoleSpec
      return {
        frame: AssemblyFrames.identity(),
        x: x,
        y: y,
        diameter: diameter,
        depth: depth,
        through: true,
        kind: Bore,
        name: name
      };
    if (parameterToken("layout") == "radial-fork") {
      final eye = n("shaftClearance") / 2 + 5;
      final fork = b.label(b.unionAll([
        b.boxBetween(0, arm, eye, eye + 12, 0, depth),
        b.boxBetween(-6, 6, 0, eye + 12, 0, depth),
        b.boxBetween(arm - 6, arm + 6, 0, eye + 12, 0, depth),
        b.cylinderZ(n("hingeBore") / 2 + 6, 0, depth),
        b.cylinderZ(eye, 0, depth, arm, 0)
      ]), "Fork");
      return b.label(b.holes(fork, [
        bore("hinge-bore", n("hingeBore"), 0, 0),
        bore("pinion-shaft-clearance", n("shaftClearance"), arm, 0)
      ]), "Bores");
    }
    final width = n("width");
    final plate = b.label(b.boxBetween(-width / 2, width / 2, 0, n("length"), 0, depth), "Hinged plate");
    return b.label(b.holes(plate, [
      bore("hinge-bore", n("hingeBore"), 0, 0),
      bore("pinion-shaft-clearance", n("shaftClearance"), 0, arm)
    ]), "Bores");
  }
  /** N at the pinion for spring extension measured in mm. */
  public function preload(extension:Float = 0):Float {
    require(Math.isFinite(extension) && extension >= 0 && extension <= n("stroke"), "spring extension outside stroke");
    return (n("springForce") + n("springRate") * extension) * n("springArm") / n("leverArm");
  }
  public function resists(separatingForce:Float):Bool {
    require(Math.isFinite(separatingForce) && separatingForce >= 0, "invalid separating force");
    return preload() >= separatingForce;
  }
}
