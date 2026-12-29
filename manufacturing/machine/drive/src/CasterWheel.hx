package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Plate-mounted swivel caster: a square top plate, a swivel boss, a fork and a wheel on its axle.
 * It is one rigid part; the swivel is not a joint. CAD frame: the top of the plate is at z=0 with
 * the body hanging toward -Z, the swivel axis is the Z axis, the wheel trails it along -X by `trail`
 * and touches the floor at z = -height. Connectors: `mount` (top of the plate) and `swivel` (axis),
 * both with +Y along +Z, and `floor` (the contact point, +Y up).
 */
class CasterWheel extends MachineComponent {
  /** From the top of the plate to the floor. */
  public final height:Float;
  /** Horizontal distance from the swivel axis back to the wheel axle. */
  public final trail:Float;

  static inline final PLATE_THICKNESS:Float = 4;
  static inline final SWIVEL_HEIGHT:Float = 10;
  static inline final LEG_THICKNESS:Float = 3;
  static inline final LEG_GAP:Float = 2;

  public function new(public final wheelDiameter:Float, public final wheelWidth:Float, height:Float, trail:Float,
      public final plateSize:Float) {
    for (value in [wheelDiameter,
      wheelWidth, height, trail, plateSize]) {
      if (!Math.isFinite(value)) throw "Caster dimensions must be finite";
    }
    final forkWidth = wheelWidth + 2 * (LEG_GAP + LEG_THICKNESS);
    if (!(wheelDiameter > 0)
      || !(wheelWidth > 0) || !(trail >= 0) || !(plateSize >= forkWidth) || !(height - wheelDiameter >= PLATE_THICKNESS
      + SWIVEL_HEIGHT + 6)) {
      throw "Caster needs room above its wheel for the plate, swivel and fork crown";
    }
    final text = 'D${Dimension.format(wheelDiameter)}x${Dimension.format(wheelWidth)}-H${Dimension.format(height)}';
    super('CASTER-$text-T${Dimension.format(trail)}-P${Dimension.format(plateSize)}',
      'Swivel caster, ${Dimension.format(wheelDiameter)} mm wheel, ${Dimension.format(height)} mm high',
      "painted steel",
      true);
    this.height = height;
    this.trail = trail;
    if (isExactly(CasterWheel))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("swivel", Axis, AssemblyFrames.axial(0, 0, -PLATE_THICKNESS));
    addConnector("floor", Mount, AssemblyFrames.axial(-trail, 0, -height));
  }

  /** Height of the wheel axle above the floor. */
  public var axleHeight:Float {
    get return wheelDiameter / 2;
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.caster-wheel",
      [
        ComponentRecipeSupport.length("wheelDiameter", 75),
        ComponentRecipeSupport.length("wheelWidth", 25),
        ComponentRecipeSupport.length("height", 110),
        ComponentRecipeSupport.length("trail", 30),
        ComponentRecipeSupport.length("plateSize", 60)
      ],
      v -> CasterWheel(v.number("wheelDiameter"),
      v.number("wheelWidth"),
      v.number("height"),
      v.number("trail"),
      v.number("plateSize")),
      true).procured(_ -> Buy(null, null, null))
      .requiringInputs(["wheelDiameter", "wheelWidth", "height", "trail", "plateSize"]));
  }

  override public function componentType():Null<ComponentType> return isExactly(CasterWheel) ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues().setNumber("wheelDiameter",
    wheelDiameter).setNumber("wheelWidth",
    wheelWidth).setNumber("height",
    height).setNumber("trail",
    trail).setNumber("plateSize",
    plateSize).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  /** The top plate, swivel, crown and two legs, the wheel on its axle; the axle holds the wheel to the fork, so the envelope keeps it too. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final axleZ = wheelDiameter / 2 - height;
    final crownTop = -PLATE_THICKNESS - SWIVEL_HEIGHT;
    final crownBottom = crownTop - 4;
    final halfFork = wheelWidth / 2 + LEG_GAP + LEG_THICKNESS;
    final half = plateSize / 2;
    final pieces:Array<materia.cad.parametric.Feature> = [
      b.boxBetween(-half, half, -half, half, -PLATE_THICKNESS, 0),
      b.cylinderZ(plateSize * 0.3, crownTop, -PLATE_THICKNESS),
      b.boxBetween(8 - (trail + 16), 8, -halfFork, halfFork, crownBottom, crownBottom + 4),
      b.cylinderAlong(Vector(-trail, 0, axleZ), Vector.Y(), wheelDiameter / 2, -wheelWidth / 2, wheelWidth / 2),
      b.cylinderAlong(Vector(-trail, 0, axleZ), Vector.Y(), 4, -halfFork - 3, halfFork + 3)
    ];
    for (side in [-1, 1]) {
      final y = side * (halfFork - LEG_THICKNESS / 2);
      pieces.push(b.boxBetween(-trail - 8, -trail + 8, y - LEG_THICKNESS / 2, y + LEG_THICKNESS / 2, axleZ - 8,
        crownBottom));
    }
    return b.label(b.unionAll(pieces), "Caster");
  }
}
