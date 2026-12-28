package machinekit.robotics;

import machinekit.component.CollisionHullFacet;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Assumed replaceable contact pad sized for the bearing-block blank. */
class ParallelGripperFinger extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  public function new(public final spec:ParallelGripperSpec, public final side:Int = -1) {
    if (spec == null || (side != -1 && side != 1)) throw "Gripper finger needs its size row and side";
    super('GRIPPER-${spec.size}-PAD-${spec.fingerWidth}x${spec.fingerDepth}x${spec.fingerLength}-SIDE-${side}',
      "Assumed soft parallel-gripper contact finger",
      "rubber");
    addFacet(machinekit.component.ProcurementIntent(Make("moulding")));
    // Part.box starts at local z=0, so the mount is the wrist-side end and
    // +Z reaches the finger tip at the gripper TCP plane.
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    if (spec.supportStep) {
      final halfWidth = spec.fingerWidth / 2.0;
      final overlap = ParallelGripperSpec.FINGER_SUPPORT_STEP_ROOT_OVERLAP;
      final projection = ParallelGripperSpec.FINGER_SUPPORT_STEP_PROJECTION;
      final xMin = side < 0 ? halfWidth - overlap : -halfWidth - projection;
      final xMax = side < 0 ? halfWidth + projection : -halfWidth + overlap;
      final zMin = spec.fingerLength;
      final zMax = spec.fingerLength + projection;
      addFacet(CollisionHullFacet.fromBoxes([
        [-halfWidth, -spec.fingerDepth / 2.0, 0, halfWidth, spec.fingerDepth / 2.0, spec.fingerLength],
        [xMin, -spec.fingerDepth / 2.0, zMin, xMax, spec.fingerDepth / 2.0, zMax]
      ]));
    }
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.robotics.parallel-gripper-finger",
      [
        ComponentRecipeSupport.count("size", 32),
        ComponentRecipeSupport.length("expectedPartWidth", 60),
        ComponentRecipeSupport.length("fingerLength", 60),
        ComponentRecipeSupport.length("openingTravel", 16),
        ComponentRecipeSupport.choice("side", ["left", "right"], "left"),
        ComponentRecipeSupport.flag("supportStep", false),
        ComponentRecipeSupport.optionalLength("fingerDepth"),
        ComponentRecipeSupport.optionalLength("fingerWidth")
      ],
      v -> ParallelGripperFinger(ParallelGripperSpec(v.integer("size"),
      v.number("expectedPartWidth"),
      v.number("fingerLength"),
      v.number("openingTravel"),
      {
        supportStep: v.boolean("supportStep"),
        fingerDepth: v.optionalNumber("fingerDepth"),
        fingerWidth: v.optionalNumber("fingerWidth")
      }),
      v.token("side") == "left" ? -1 : 1),
      true));
  }

  override public function componentType():Null<ComponentType> return isExactly(ParallelGripperFinger)
    ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues().setInteger("size",
    spec.size).setNumber("expectedPartWidth",
    spec.expectedPartWidth).setNumber("fingerLength",
    spec.fingerLength).setNumber("openingTravel",
    spec.openingTravel).setToken("side",
    side < 0 ? "left" : "right").setBoolean("supportStep",
    spec.supportStep).setNumber("fingerDepth",
    spec.fingerDepth).setNumber("fingerWidth",
    spec.fingerWidth).setToken("material",
    materialSpec());

  /** Explicit pad response override when non-default compliance is authored. */
  override public function simulationContact():Null<materia.project.SceneContactSurface> {
    if (spec.fingerPadContactTimeConstantSec == ParallelGripperSpec.FINGER_PAD_CONTACT_TIME_CONSTANT_SEC
      && spec.fingerPadContactDampingRatio == 1.0) {
      return null;
    }
    return {
      friction: [spec.fingerPadFrictionCoefficient, spec.fingerPadTorsionalFrictionMm / 1000, 0],
      frictionDimensions: 4,
      contactTimeConstant: spec.fingerPadContactTimeConstantSec,
      contactDampingRatio: spec.fingerPadContactDampingRatio,
      filter: materia.project.SceneContactFilter.Layers
    };
  }

  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final w = spec.fingerWidth / 2;
    final d = spec.fingerDepth / 2;
    final finger = b.label(b.boxBetween(-w, w, -d, d, 0, spec.fingerLength), "Finger");
    if (!spec.supportStep) return finger;
    final overlap = ParallelGripperSpec.FINGER_SUPPORT_STEP_ROOT_OVERLAP;
    final toeWidth = ParallelGripperSpec.FINGER_SUPPORT_STEP_PROJECTION + overlap;
    final toeLength = ParallelGripperSpec.FINGER_SUPPORT_STEP_PROJECTION;
    final toeCentreX =
      -side * (spec.fingerWidth / 2.0 + (ParallelGripperSpec.FINGER_SUPPORT_STEP_PROJECTION - overlap) / 2.0);
    final toe = b.label(b.boxBetween(toeCentreX - toeWidth / 2, toeCentreX + toeWidth / 2, -d, d, spec.fingerLength,
      spec.fingerLength + toeLength),
      "Support step");
    return b.label(b.unionAll([finger, toe]), "Stepped finger");
  }
}
