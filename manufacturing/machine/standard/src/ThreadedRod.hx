package materia.machine.standard;

import materia.assembly.AssemblyFrames as F;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/**
 * A length cut from DIN 976-1 threaded bar: a stud, where a grip is longer than the standard screws reach. Nominal
 * dimensions, no helical collision solid. The frame is at one end and the threaded body runs to z = -length, like a
 * screw's shank. The cut length is not a catalogue size, so any positive length is accepted.
 */
class ThreadedRod extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final thread:ThreadSpec;
  public final length:Float;

  static function parameters():Array<ComponentParameter> return [
    P.length("diameter", 6),
    P.length("pitch", 1),
    P.length("length", 100)
  ];

  static function partNumber(thread:ThreadSpec, length:Float):String
    return 'DIN976-${thread.designation}x${Dimension.format(length)}';

  public static function recipeType():ComponentType return recipe.get(() -> ComponentType("machinekit.standard.threaded-rod",
    parameters(),
    v -> ThreadedRod(v),
    false, {materialEditable: false})
    .numbered(v -> partNumber(FastenerThreads.metric(v.number("diameter"), v.number("pitch")), v.number("length")))
    .procured(_ -> Buy(null, null, "DIN 976-1")));

  /** A rod with the coarse thread of `diameter`. */
  public static function metric(diameter:Float, length:Float):ThreadedRod return ThreadedRod(ComponentValues()
    .setNumber("diameter", diameter)
    .setNumber("pitch", FastenerThreads.coarse(diameter).pitch)
    .setNumber("length", length));

  public function new(?input:ComponentValues) {
    final values = P.resolve(parameters(), input);
    thread = FastenerThreads.metric(values.number("diameter"), values.number("pitch"));
    length = values.number("length");
    if (!Math.isFinite(length) || length <= thread.pitch) throw "Threaded rod must be longer than one thread pitch";
    super(partNumber(thread, length), "Threaded rod cut to length", "steel", false, values);
    addConnector("end", Face, F.axial(0, 0, 0));
    addConnector("tip", Face, F.axial(0, 0, -length));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    // The envelope is the thread root, which is what clears a tapped hole once the rod is unscrewed.
    final radius = (detail == Envelope ? thread.externalMinorDiameter() : thread.majorDiameter) / 2;
    return b.label(b.thread(b.cylinderZ(radius, -length, 0), "cyl.side", thread, AxisMinimum, length), "Threaded rod");
  }
}
