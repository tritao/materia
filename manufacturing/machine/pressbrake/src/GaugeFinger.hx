package materia.machine.pressbrake;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.project.SceneContactFilter;
import materia.project.SceneContactSurface;
import std.thread.Once;

/**
 * Assumed gravity-return contact finger. Its stock datum is z=0, its hinge is
 * 50 mm behind the front face and 20 mm below the datum. The top projects 1 mm
 * above the datum so thin stock can engage it after the finger drops.
 * Frictionless stock registration and contact compliance are explicit simulation
 * assumptions, not material ratings.
 */
class GaugeFinger extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public static inline final WIDTH_MM = 20.0;
  public static inline final DEPTH_MM = 60.0;
  public static inline final HEIGHT_MM = 21.0;
  public static inline final DATUM_HEIGHT_MM = 20.0;
  public static inline final PIVOT_DEPTH_MM = 50.0;
  /** Assumed nominal hinge travel and observed-position fault margin, radians. */
  public static final DROP_ANGLE = Math.PI / 360;
  public static inline final OVERTRAVEL = 0.001;
  public static inline final SWITCH_WINDOW = 0.001;
  public static inline final SWITCH_HYSTERESIS = 0.0001;

  /** A pressed finger stays registered through its existing elastic upper-stop compression. */
  public static function contactWindow():materia.assembly.AssemblyDefinition.AssemblyJointLimits
    return {lower: -SWITCH_WINDOW, upper: OVERTRAVEL, velocity: null, effort: null};

  public function new() {
    super("PRESS-GAUGE-FINGER", "Assumed gravity-return backgauge contact finger", "steel", true);
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    // Keep the raised nose as a separate convex envelope; the hinge bore belongs to the parent joint interface.
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes([
      [-WIDTH_MM / 2, 31, -DATUM_HEIGHT_MM, WIDTH_MM / 2, DEPTH_MM, 1],
      [-WIDTH_MM / 2, 0, 0.6, WIDTH_MM / 2, 31, 1]
    ]));
    addConnector("mount", Mount, AssemblyFrames.axial(0, PIVOT_DEPTH_MM, -DATUM_HEIGHT_MM));
    addConnector("contact", Face, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "contact", kind: Signal, role: Supply, iface: Plug("generic", 3), required: false});
  }

  override public function hasGeometry():Bool return true;

  /** Raised nose clears the die shoulder at X=0, including the gravity-drop angle. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final body = b.unionAll([
      b.label(b.boxBetween(-WIDTH_MM / 2, WIDTH_MM / 2, 31, DEPTH_MM, -DATUM_HEIGHT_MM, HEIGHT_MM - DATUM_HEIGHT_MM),
        "Rear body"),
      b.label(b.boxBetween(-WIDTH_MM / 2, WIDTH_MM / 2, 0, 31, 0.6, 1.0), "Contact nose")
    ]);
    final bore = b.label(b.cylinderAlong(Vector(0, PIVOT_DEPTH_MM, -DATUM_HEIGHT_MM),
      Vector.X(),
      3,
      -WIDTH_MM / 2 - 1,
      WIDTH_MM / 2 + 1), "Hinge bore");
    return b.label(b.cutAll(body, [bore]), "Finger");
  }

  override public function simulationContact():Null<SceneContactSurface> // Zero selects backend defaults; one explicitly disables tangential friction.
    return {
      friction: [0, 0, 0],
      frictionDimensions: 1,
      contactTimeConstant: stopResponse().timeConstantSec,
      contactDampingRatio: 1,
      filter: SceneContactFilter.PairsAndEnvironment
    };

  /** Assumed elastic contact absorbs the complete gravity-drop energy within the declared compression. */
  public static function stopResponse():materia.assembly.AssemblyJointStop {
    final properties = GaugeFinger().massProperties();
    final inertia = properties.inertia;
    if (inertia == null || properties.mass <= 0) throw "Gauge finger needs geometric mass and inertia";
    final y = (properties.centreOfMass.y - PIVOT_DEPTH_MM) * 0.001;
    final z = (properties.centreOfMass.z + DATUM_HEIGHT_MM) * 0.001;
    final inertiaPerMass = inertia.xx * 1e-6 / properties.mass + y * y + z * z;
    final energyPerMass = 9.80665 * (z - (y * Math.sin(DROP_ANGLE) + z * Math.cos(DROP_ANGLE)));
    final stiffnessPerMass = 2 * energyPerMass / (OVERTRAVEL * OVERTRAVEL);
    return {timeConstantSec: Math.sqrt(inertiaPerMass / stiffnessPerMass), dampingRatio: 1};
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pressbrake.gauge-finger", [], _ -> GaugeFinger())
      .numbered(_ -> "PRESS-GAUGE-FINGER-ASSUMED").procured(_ -> Make("CNC machining")).requiring(_ -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, WIDTH_MM),
        materia.machine.component.Procurement.ProcurementCodec.requirement("depth", "mm", null, null, DEPTH_MM),
        materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, HEIGHT_MM)
      ]));
  }

  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("material", materialSpec());
}
