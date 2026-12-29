package materia.machine.hmi;

import materia.cad.modeling.Part;
import materia.machine.component.ComponentPort;
import materia.machine.hmi.PanelSolid.PanelRecording;

/**
 * One body of a bought device, as it is made and finished: an id, a label, the material it shows and the recorded steps of its
 * solid, in the device's frame (threads, knurling and displays are recorded face details).
 */
class DeviceBodySpec {
  /** A material specification of the MaterialLibrary, such as "ABS black". */
  public final material:String;
  /** Ports that belong to this body (the contacts in a switch block), not to the device as a whole. */
  public final ports:Array<ComponentPort>;

  public function new(public final id:String, public final label:String, material:String,
      public final record:PanelRecording, ?ports:Array<ComponentPort>) {
    this.material = material;
    this.ports = ports?.copy() ?? [];
  }

  /** A new solid of the body; the caller closes it. */
  public function solid():Part {
    final builder = materia.cad.parametric.recording.DocumentBuilder();
    try {
      builder.output(record(builder));
      return materia.machine.component.PartRecordings.solid(builder.finish());
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }
}
