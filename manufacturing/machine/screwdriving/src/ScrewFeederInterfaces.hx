package materia.machine.screwdriving;

import materia.machine.component.PortInterface;

/** Separate commissioned feeder control service, independent of tightening program signals. */
class ScrewFeederInterfaces {
  public static function control():PortInterface return Plug("screw-feeder-discrete-io", 8);
}
