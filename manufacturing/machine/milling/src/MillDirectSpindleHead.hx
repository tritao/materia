package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.ComponentValues;
import materia.machine.standard.SocketHeadCapScrew;

/** Installed direct-drive BT30 head (`MillDirectSpindle`). The coupling and motor turn with the rotor on one joint;
 * the drawbar and piston release joints are inspection motions, as in `MillSpindleHead`.
 */
class MillDirectSpindleHead extends MillSpindlePayload {
  public final gauge:AssemblyFrame;

  public function new(l:MillZAxisLayout, spindle:MillDirectSpindle) {
    super();
    gauge = F.translation(0, l.spindleY, l.headBottom - Bt30Cartridge.SEAT);
    final z = gauge.z;
    final y = l.spindleY;
    final down = [1.0, 0, 0, 0, -1, 0, 0, 0, -1];
    function part(role:String):MillDirectSpindlePart return MillDirectSpindlePart(ComponentValues()
      .setToken("role", role));
    addComponent("spindle", Bt30Cartridge(), gauge);
    rotating("rotor", MillPowerDrawbarPart(ComponentValues().setToken("role", "rotor")), gauge, "spindle",
      "rotor-turn",
      spindle.motor.rating.maxSpeed);
    for (role in ["springs", "pullStud", "holder"])
      fixed(role, MillPowerDrawbarPart(ComponentValues().setToken("role", role)), gauge, "rotor");
    moving("drawbar", part("drawbar"), gauge, "rotor", MillDirectSpindle.DRAWBAR_STROKE);
    fixed("gripper", MillPowerDrawbarPart(ComponentValues().setToken("role", "gripper")), gauge, "drawbar");
    fixed("coupling", part("coupling"), gauge, "rotor");
    for (i in 0...6) {
      final a = i * Math.PI / 3;
      fixed('collarBolt$i', SocketHeadCapScrew.metric("M6", 30),
        F.fromRotationMatrix(53.5 * Math.cos(a), y + 53.5 * Math.sin(a), z + 40, down),
        "spindle");
    }
    fixed("adapter", part("adapter"), gauge, "spindle");
    for (p in [[-37.5, 0.0], [37.5, 0.0], [0.0, -37.5], [0.0, 37.5]]) {
      fixed('adapterBolt${p[0]}-${p[1]}', SocketHeadCapScrew.metric("M5", 12),
        F.translation(p[0], y + p[1], z + MillDirectSpindle.ADAPTER_FLANGE),
        "adapter");
    }
    // Shaft down into the coupling, connectors to the side: the motor body stands above its face.
    final motor = spindle.motor;
    fixed("motor", motor, F.fromRotationMatrix(0, y, z + MillDirectSpindle.FACE, down), "adapter");
    var i = 0;
    final motorMounting = motor.mounting();
    if (motorMounting == null) throw "Spindle motor has no mounting flange";
    for (p in motorMounting.holes) {
      fixed('motorBolt${i++}', SocketHeadCapScrew.metric("M12", 30),
        F.translation(p.x, y - p.y, z + MillDirectSpindle.FACE + MillSpindleServo.FLANGE), "motor");
    }
    fixed("cylinder", part("cylinder"), gauge, "motor");
    moving("pistonRod", part("piston"), gauge, "cylinder", MillDrawbarLayout.RELEASE_STROKE);
    fixed("union", part("union"), gauge, "cylinder");
    exposePort("releaseAir", "cylinder", "releaseAir");
    exposePort("coolant", "union", "coolant");
    exposeConnector("mount", "spindle", "mount");
  }
}
