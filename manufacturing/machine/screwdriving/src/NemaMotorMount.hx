package materia.machine.screwdriving;

import materia.machine.assembly.MotorPlate;
import materia.machine.motion.NemaStepper;
import materia.machine.standard.SocketHeadCapScrew;

/** NEMA 17 workpiece with the same plate and screw sizing as MotorShaftBearings. */
class NemaMotorMount extends FastenedAssembly {
  public final motor:NemaStepper;
  public final plate:MotorPlate;
  public final screw:SocketHeadCapScrew;

  public function new() {
    super();
    motor = NemaStepper.frame(17);
    plate = MotorPlate(motor, 6);
    screw = plate.mountScrew();
    addComponent("motor", motor);
    addComponent("plate", plate);
    addMate("plate-mount", "fixed", "motor", "mountFace", "plate", "motor");
    for (index in 1...5) {
      final id = 'screw$index';
      addComponent(id, screw);
      addMate('$id-seat', "fixed", "plate", 'bolt$index', id, "head");
      declareFastening(id, MotorPlate.MINIMUM_ENGAGEMENT_DIAMETERS);
    }
  }
}
