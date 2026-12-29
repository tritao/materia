package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.Sense;
import materia.machine.assembly.Transmission;
import materia.machine.component.ComponentValues;
import materia.machine.component.Same;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.motion.transmission.TimingBelt;

/** ATC-ready BT30 spindle packaging: cartridge, power drawbar and release cylinder, and the belt drive the carrier holds.
 * Both release joints are inspection motions, not a pneumatic control system.
 * Supplier release force/stroke, spring sizing and orientation feedback are pending. */
class MillSpindleHead extends MillSpindlePayload {
  public final gauge:AssemblyFrame;
  public function new(l:MillZAxisLayout, adjustment:Float, drive:MillSpindleDrivePart) {
    super();
    if (!Math.isFinite(adjustment)
      || Math.abs(adjustment) > MillSpindleMotorLayout.ADJUSTMENT) {
      throw "Spindle belt adjustment exceeds its slots";
    }
    gauge = F.translation(0, l.spindleY, l.headBottom - Bt30Cartridge.SEAT);
    addComponent("spindle", Bt30Cartridge(), gauge);
    rotating("rotor",
      MillPowerDrawbarPart(ComponentValues().setToken("role", "rotor")),
      gauge,
      "spindle",
      "rotor-turn",
      MillBeltSpindle.MAXIMUM_RPM * 2 * Math.PI / 60);
    for (role in ["springs", "pullStud", "holder", "reactionFrame", "cylinder"]) {
      fixed(role,
        MillPowerDrawbarPart(ComponentValues().setToken("role", role)),
        gauge,
        (role == "reactionFrame" || role == "cylinder") ? "spindle" : "rotor");
    }
    moving("drawbar", MillPowerDrawbarPart(ComponentValues().setToken("role", "drawbar")), gauge, "rotor", 4.5);
    fixed("gripper", MillPowerDrawbarPart(ComponentValues().setToken("role", "gripper")), gauge, "drawbar");
    moving("pistonRod",
      MillPowerDrawbarPart(ComponentValues().setToken("role", "pistonRod")),
      gauge,
      "cylinder",
      MillDrawbarLayout.RELEASE_STROKE);
    fixed("piston",
      MillPowerDrawbarPart(ComponentValues().setToken("role", "piston")),
      gauge,
      "pistonRod");
    for (i in 0...6) {
      final a = i * Math.PI / 3;
      fixed('collarBolt$i',
        SocketHeadCapScrew.metric("M6", 30),
        F.fromRotationMatrix(53.5 * Math.cos(a),
        l.spindleY + 53.5 * Math.sin(a),
        gauge.z + 40,
        [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        "spindle");
    }
    for (i => p in [[-37.5, 0.0], [37.5, 0.0], [0.0, -37.5], [0.0, 37.5]]) {
      fixed('reactionBolt${i + 1}',
        SocketHeadCapScrew.metric("M5", 12),
        F.translation(p[0], l.spindleY + p[1], gauge.z + 244.6),
        "reactionFrame");
    }
    for (x in [-MillDrawbarLayout.MOUNT_X, MillDrawbarLayout.MOUNT_X]) {
      for (y in [
        -MillDrawbarLayout.MOUNT_Y,
        MillDrawbarLayout.MOUNT_Y
      ]) {
        fixed('cylinderBolt$x-$y',
          SocketHeadCapScrew.metric("M6", 16),
          F.fromRotationMatrix(x, l.spindleY + y, gauge.z + MillDrawbarLayout.BRIDGE_BOTTOM, [
            1,
            0,
            0,
            0,
            -1,
            0,
            0,
            0,
            -1
          ]),
          "reactionFrame");
      }
    }
    final motor = drive.motor();
    final face = gauge.z + drive.face();
    final mountBottom = l.headBottom + l.headHeight;
    final centres = drive.centres() + adjustment;
    fixed("motorCarrier", drive, gauge, "spindle");
    // Route catalog power/feedback connectors sideways, clear of the Z screw stack.
    final motorPose = F.fromRotationMatrix(0,
      l.spindleY + centres,
      face,
      [0, 1, 0, 1, 0, 0, 0, 0, -1]);
    fixed("motor", motor, motorPose, "motorCarrier");
    rotating("motorShaft", motor.shaft(), motorPose, "motor", "motor-turn", motor.rating.maxSpeed);
    fixed("spindlePulley", drive.spindlePulley(), F.translation(0, l.spindleY, gauge.z + 251), "rotor");
    fixed("motorPulley",
      drive.motorPulley(),
      F.translation(0, l.spindleY + centres, gauge.z + 251),
      "motorShaft");
    fixed("beltGuard", MillSpindleDrivePart(drive.values().setToken("role", "guard")), gauge, "motorCarrier");
    final guardX = drive.guardBoltX();
    for (x in [-guardX, guardX]) {
      fixed('guardBolt$x',
        SocketHeadCapScrew.metric("M4", 10),
        F.fromRotationMatrix(x,
        l.spindleY + drive.guardBoltY(),
        face - 14,
        [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        "beltGuard");
    }
    fixed("belt",
      TimingBelt.twoPulley(HTD5M,
      drive.spindleTeeth(),
      drive.motorTeeth(),
      centres,
      15,
      5000),
      F.fromRotationMatrix(0, l.spindleY, gauge.z + 252.5, [0, -1, 0, 1, 0, 0, 0, 0, 1]),
      "spindle");
    for (x in [-MillSpindleMotorLayout.FOOT_BOLT_X, MillSpindleMotorLayout.FOOT_BOLT_X]) {
      for (y in [
        MillSpindleMotorLayout.FOOT_BOLT_FRONT,
        MillSpindleMotorLayout.FOOT_BOLT_REAR
      ]) {
        fixed('carrierBolt$x-$y',
          SocketHeadCapScrew.metric("M6", 20),
          F.translation(x, l.spindleY + y, mountBottom + 10),
          "motorCarrier");
      }
    }
    var i = 0;
    final size = drive.screwSize();
    final nut = materia.machine.standard.HexNut.metric(size);
    final length = 5 * Math.ceil((12 + drive.flangeThickness() + nut.height + 2) / 5);
    for (p in drive.mountingHoles()) {
      fixed('motorBolt${i}',
        SocketHeadCapScrew.metric(size, length),
        F.fromRotationMatrix(-p.x, l.spindleY + centres + p.y, face - 12, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        "motorCarrier");
      fixed('motorNut${i++}',
        materia.machine.standard.HexNut.metric(size),
        F.translation(-p.x, l.spindleY + centres + p.y, face + drive.flangeThickness()),
        "motor");
    }
    addMemberConnector("spindlePulley", "beltPlane", F.axial(0, 0, 1.5));
    addMemberConnector("motorPulley", "beltPlane", F.axial(0, 0, 1.5));
    addBeltPath({
      belt: "belt",
      wraps: [
        {instanceId: "spindlePulley", connectorName: "beltPlane"},
        {instanceId: "motorPulley", connectorName: "beltPlane"}
      ]
    });
    addTransmission("spindle-belt",
      "rotor-turn",
      "motor-turn",
      Transmission.BeltReduction("belt", "spindlePulley", "motorPulley"),
      Same);
    exposeConnector("mount", "spindle", "mount");
  }
}
