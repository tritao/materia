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

/** SFU1605 flange bracket, shaft +Z, up +Y. Optional top foot attaches under a table. */
class MillBallNutBracket extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public static function parameters():Array<ComponentParameter> return [P.flag("tableFoot", false)];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.ball-nut-bracket",
      parameters(),
      v -> MillBallNutBracket(v)).numbered(_ -> "MILL-BALL-NUT-BRACKET"));
  }

  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    super("MILL-BALL-NUT-BRACKET", "SFU1605 flange bracket", "steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final foot = values().boolean("tableFoot");
    final up = Vector.Z();
    function post(r:Float, z0:Float, z1:Float, x:Float = 0, y:Float = 0):materia.cad.parametric.Feature
      return b.cylinderAlong(Vector(x, y, 0), up, r, z0, z1);
    final pieces:Array<materia.cad.parametric.Feature> = [b.label(b.boxBetween(-42, 42, -30, 30, 0, 10), "Plate")];
    if (foot) pieces.push(b.label(b.boxBetween(-42, 42, 30, 48, 0, 40), "Foot"));
    final tools:Array<materia.cad.parametric.Feature> = [post(9, -1, 11)];
    final labels = ["shaft clearance"];
    for (k => p in BallNut().boltPattern()) {
      tools.push(post(2.75, -1, 11, p.x, p.y));
      labels.push('flange bolt ${k + 1}');
    }
    var anchor = 0;
    if (foot) {
      for (x in [-25.0, 25.0]) {
        tools.push(b.cylinderAlong(Vector(x, 0, 20), Vector.Y(), 2.5, 29, 49));
        labels.push('foot bolt ${++anchor}');
      }
    } else {
      for (x in [-35.0, 35.0]) {
        for (y in [-20.0, 20.0]) {
          tools.push(post(3.3, -1, 11, x, y));
          labels.push('anchor ${++anchor}');
        }
      }
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Bracket"), tools, labels), "Bores and bolts");
  }
}
