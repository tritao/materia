import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.MachineComponent;

/** Free stock for the tending cell, with a top datum for saved pick references. */
class TendingBlank extends MachineComponent {

  public function new(public final width:Float, public final depth:Float, public final height:Float) {
    if (!positive(width)
      || !positive(depth) || !positive(height)) {
      throw "Tending blank needs positive stock dimensions";
    }
    super('TENDING-BLANK-${width}x${depth}x${height}', "Aluminium bearing block blank", "aluminium 6061", true);
    addFacet(materia.machine.component.ProcurementIntent(NotSupplied));
    addConnector("grasp", Face, AssemblyFrames.alongY(0, 0, height, 0, 0, 1));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(width, depth,
    height);

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
}
