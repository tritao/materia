package materia.machine.hmi;

import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.standard.FastenerThreads;

/**
 * A heat-set brass insert, pressed into a printed hole with a soldering iron. Frame: the top (the face the screw enters)
 * at z = 0, the insert below it. It is modelled at its installed envelope, the pilot hole's diameter, because melted
 * plastic flows round the knurls; the bore is the screw's nominal diameter, since threads are semantic. A design
 * derives its pilot hole from `pilotDiameter` and `pilotDepth` so hole and insert cannot disagree.
 */
class ThreadedInsert extends MachineComponent {
  public final thread:ThreadSpec;

  /** Printed hole the insert goes into. */
  public final pilotDiameter:Float;

  public function new(public final name:String,
      pitch:Float, pilotDiameter:Float, public final pilotDepth:Float, public final length:Float,
      public final boreDiameter:Float) {
    super('HEATSET-$name-$length', 'heat-set insert $name x $length', "brass");
    this.thread = FastenerThreads.metric(boreDiameter, pitch).mating();
    this.pilotDiameter = pilotDiameter;
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
  }

  /** M3 x 5.7 (4.6 mm knurled body) in a 4.2 x 7.5 hole. */
  public static function m3():ThreadedInsert return ThreadedInsert("M3", 0.5, 4.2, 7.5, 5.7, 3.0);

  /** M2.5 x 4 (3.6 mm knurled body) in a 3.4 x 6 hole. */
  public static function m2_5():ThreadedInsert return ThreadedInsert("M2.5", 0.45, 3.4, 6.0, 4.0, 2.5);

  /** M2.5 x 3 (3.6 mm knurled body) in a 3.4 x 4.4 hole, for where there is little material behind it. */
  public static function m2_5Short():ThreadedInsert return ThreadedInsert("M2.5", 0.45, 3.4, 4.4, 3.0, 2.5);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // A tube of the installed envelope with a chamfered foot and three retention grooves; its bore carries the thread texture.
    final r = pilotDiameter / 2;
    final section = Outline(0, 0).line(r, 0);
    for (i in 1...4) {
      final z = -length * i / 4.0;
      section.line(r, z + 0.3).line(r - 0.3, z + 0.15).line(r - 0.3, z - 0.15).line(r, z - 0.3);
    }
    section.line(r, -length + 0.3).line(r - 0.3, -length).line(0, -length).close();
    final bore = b.label(b.cylinderZ(boreDiameter / 2, -length - 0.1, 0.1), "Bore");
    return b.label(b.cutAll(b.label(section.turned(b), "Body"),
      [b.thread(bore, "cyl.side", thread, AxisMaximum, length)]), "Tapped insert");
  }
}
