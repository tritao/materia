package materia.machine.hmi;

import materia.machine.component.MachineComponent;

/**
 * A bought fastener, insert or printed fixing placed in a panel: its member id, the component, and where its origin sits in
 * panel coordinates. `flipped` turns it over (about x) so its top faces -z, for a screw entering from behind the panel.
 */
class PanelHardware {

  public function new(public final id:String, public final component:MachineComponent, public final x:Float,
      public final y:Float, public final z:Float, public final flipped:Bool = false) {}

  /** The same hardware moved by (dx, dy, dz) and renamed, as a part's hardware lands in its panel. */
  public function placed(newId:String, dx:Float, dy:Float, dz:Float):PanelHardware return PanelHardware(newId,
    component,
    x + dx,
    y + dy,
    z + dz,
    flipped);
}
