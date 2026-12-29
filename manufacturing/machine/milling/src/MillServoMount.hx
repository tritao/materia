package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Horizontal direct-drive cage. +Z goes from pedestal toward motor; +Y is up.
 * Low anchor holes run through the legs and meet the pedestal's front tapped holes.
 * Motor receiving pattern follows the 60 mm Leadshine catalog interface.
 */
class MillServoMount extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public static function parameters():Array<ComponentParameter> return [
    P.length("width", 100),
    P.length("shaftHeight", 68),
    P.length("pedestalHeight", 43)
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.servo-mount",
      parameters(),
      v -> MillServoMount(v)).numbered(_ -> "MILL-SERVO-MOUNT"));
  }

  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("width") < 84
      || v.number("shaftHeight") < 40 || v.number("pedestalHeight") < 15) {
      throw "Motor mount cannot fit drive";
    }
    super("MILL-SERVO-MOUNT", "Two plate direct servo mount", "steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final w = parameterNumber("width");
    final s = parameterNumber("shaftHeight");
    final d = s + 33;
    final cy = (33 - s) / 2;
    final up = Vector.Z();
    function post(r:Float, z0:Float, z1:Float, x:Float = 0, y:Float = 0):materia.cad.parametric.Feature
      return b.cylinderAlong(Vector(x, y, 0), up, r, z0, z1);
    function slab(x0:Float, x1:Float, z0:Float, z1:Float):materia.cad.parametric.Feature return b.boxBetween(x0, x1,
      cy - d / 2, cy + d / 2, z0, z1);
    final pieces:Array<materia.cad.parametric.Feature> = [
      b.label(slab(-w / 2, w / 2, 0, 8), "Lower plate"),
      b.label(slab(-w / 2, w / 2, 47, 55), "Motor plate")
    ];
    for (k => side in [-1, 1]) {
      final x = side * (w / 2 - 6);
      pieces.push(b.label(slab(x - 6, x + 6, 8, 47), 'Leg ${k + 1}'));
    }
    final mounting = materia.machine.motion.LeadshineServo.model("ELM2H-0400LA60F").mounting();
    if (mounting == null) throw "Servo cage needs catalog mounting data";
    final tools = [
      post(14.1, -1, 9),
      post(8.5, 46, 56),
      post((mounting.pilotDiameter + 0.2) / 2, 55 - mounting.pilotHeight - 0.2, 56)
    ];
    final labels = ["lower bore", "shaft clearance", "pilot"];
    for (k => p in mounting.holes) {
      tools.push(post(mounting.holeDiameter / 2, 46, 56, p.x, p.y));
      labels.push('motor bolt ${k + 1}');
    }
    for (k => side in [-1, 1]) {
      tools.push(post(3.3, -1, 56, side * (w / 2 - 8), parameterNumber("pedestalHeight") / 2 - s));
      labels.push('anchor ${k + 1}');
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Cage"), tools, labels), "Bores and bolts");
  }
}
