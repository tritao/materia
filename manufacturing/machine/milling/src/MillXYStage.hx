package materia.machine.milling;

import materia.machine.assembly.Transmission;
import materia.machine.component.ComponentValues;
import materia.machine.motion.BallScrew;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.motion.transmission.TimingPulley;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.assembly.Sense;
import materia.machine.design.DesignRequirement;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;

private typedef ScrewDriveMounts = {
  final fixedAt:Float;
  final floatingAt:Float;
  final width:Float;
  final shaftHeight:Float;
}

/** Supported nested Y saddle / X table. Each real prismatic joint drives its screw;
 * motors and bearing housings stay on their carrying structure, rotors follow the screws.
 */
class MillXYStage extends MillGuidedXYStage {

  public function new(public final layout:MillXYStageLayout) {
    super(requireGuides(layout));
    group("Y axis/Drive");
    final l = layout;
    final y = materia.machine.assembly.AxisBuilder.orient(0, l.yScrewStart, l.yScrewZ, [0, 0, 1], [0, -1, 0]);
    if (l.supplierY) supplierYDrive(y);
    else drive("Y", y, l.yScrew,
      {fixedAt: l.yScrewStart - l.yFixedY, floatingAt: l.yScrewStart - l.yFloatingY, width: 100, shaftHeight: 40},
      "railYLeft");
    final yFace = l.centreY - l.saddleDepth / 2;
    final nutMountPose = F.compose(y, F.translation(0, 0, l.yScrewStart - yFace));
    attach("nutBracketY",
      MillYNutMount(ComponentValues().setBoolean("reinforced", true).setBoolean("serviceAccess", true)),
      nutMountPose,
      "saddle");
    for (p in MillYNutMount.anchors()) {
      attach('nutBracketYBolt${p.x}-${p.y}',
        SocketHeadCapScrew.metric("M6", MillYNutMount.ANCHOR_LENGTH),
        F.compose(nutMountPose, F.translation(p.x, p.y, MillYNutMount.ANCHOR_SEAT)),
        "nutBracketY");
    }
    var nutBolt = 0;
    for (p in l.nut.boltPattern()) {
      attach('nutYBolt${nutBolt++}',
        SocketHeadCapScrew.metric(l.nut.mountScrew, MillYNutMount.FLANGE_BOLT_LENGTH),
        F.compose(nutMountPose, F.fromRotationMatrix(p.x, p.y, -l.nut.flangeThickness, [1, 0, 0, 0, -1, 0, 0, 0, -1])),
        "nutBracketY");
    }
    attach("nutY",
      l.nut,
      F.compose(y, F.translation(0, 0, l.yScrewStart - yFace - l.nut.bodyLength - l.nut.flangeThickness)),
      "nutBracketY");
    group("X axis/Drive");
    final x = materia.machine.assembly.AxisBuilder.orient(l.xScrewStart, l.centreY, l.xScrewZ, [0, 0, 1], [1, 0, 0]);
    foldedXDrive(x);
    movingNut("X", x, -l.xScrewStart, "table", true);
    for (a in ["X", "Y"]) {
      final id = a.toLowerCase();
      final along = a == "X" ? [1.0, 0.0, 0.0] : [0.0, -1.0, 0.0];
      if (a == "Y" && l.supplierY) {
        // HZMotion publishes load capacity but no axial rigidity. Keep CAD kinematics
        // explicit rather than borrowing the generic BK12 stiffness for this unit.
        addCoupling("y-lead", "y", "screwY-turn", 2 * Math.PI / l.yDriveScrew.thread.signedLead());
      } else {
        addTransmission('$id-lead',
          id,
          'screw$a-turn',
          Transmission.LeadScrew('screw$a', 'nut$a'),
          screwSense(id, along));
        supportScrew('$id-lead', l.fixed.support, l.floating.support);
      }
    }
    // Nominal bearing bolts: 43 mm housing + 12 mm pedestal engagement.
    for (a in ["X", "Y"]) {
      if (a != "Y" || !l.supplierY) {
        for (end in ["fixed", "floating"]) {
          for (side in [-1, 1]) {
            group(a + " axis/Drive");
            final bearing = zeroPose('${end}Bearing$a');
            final centre = F.transformPoint(bearing, side * 23, 18, 0);
            attach('bearingBolt$a$end$side',
              SocketHeadCapScrew.metric("M5", 55),
              F.translation(centre.x, centre.y, centre.z),
              '${end}Bearing$a');
          }
        }
      }
    }
    group("X axis/Drive");
    for (side in [-1, 1]) {
      for (height in [10, 70]) {
        attach('motorPlateBoltX$side$height',
          SocketHeadCapScrew.metric("M6", 25),
          materia.machine.assembly.AxisBuilder.orient(MillXYStageLayout.X_MOTOR_FACE - 12,
          l.centreY + side * 32, l.saddleBottom + height, [0, 0, 1], [-1, 0, 0]),
          "motorMountX");
      }
    }
    group("Y axis/Protection");
    attach("motorCoverY",
      MillDriveHatch(ComponentValues().setNumber("lowerZ", l.yHatchLowerZ).setNumber("upperZ", l.yHatchUpperZ)),
      F.translation(0, l.yServiceRear + 2, 0),
      "fixedPedestalY");
    for (side in [-1, 1]) {
      for (row in [{name: "Lower", z: l.yHatchLowerZ}, {name: "Upper", z: l.yHatchUpperZ}]) {
        attach('rearCoverBoltY$side${row.name}',
          SocketHeadCapScrew.metric("M4", 10),
          materia.machine.assembly.AxisBuilder.orient(side * 75, l.yServiceRear + 4, row.z, [0, 0, 1], [0, 1, 0]),
          "motorCoverY");
      }
    }
    group("X axis/Protection");
    attach("motorCoverX",
      MillMotorCover(ComponentValues().setNumber("width", 90).setNumber("depth", 38).setNumber("height", 142)),
      F.fromRotationMatrix(MillXYStageLayout.X_BELT_PLANE - 1, l.centreY, l.saddleBottom, [0, 1, 0, -1, 0, 0, 0, 0, 1]),
      "motorMountX");
    exposeConnector("mount", "fixedPedestalY", "mount");
    MillYNutDesignChecks.declare(this);
    declareServices();
  }

  /**
   * The service removals the stage declares, each swept against the whole mill by `AssemblyIntegrity.service`:
   *
   * - `yMotorWithdrawal`: the rear hatch and the motor's four screws off, then the motor and its shaft back along +Y far enough to free the shaft.
   * - `xMotorWithdrawal`: the end hood, the belt and the motor's nuts off, then the motor with its mounting plate (its four plate screws come
   *   away with it) out of the saddle along -X, until the motor is clear of the saddle's end.
   * - `xScrewWithdrawal`: the hood, the belt and both bearings off, then the screw with its nut, pulley and retainer out along -X.
   * - `yScrewWithdrawal`: the motor and its mount, the coupling, the front bearing and the nut's bracket off, then the screw with its nut out of
   *   the front along -Y until its rear end is past the base's front (the rear way is closed: the nut's flange cannot pass the 24 mm crossing
   *   bore in the Z axis' lower plate, `MillServiceChecks`).
   */
  function declareServices():Void {
    final l = layout;
    final ids = [for (m in components()) m.id];
    function named(prefix:String):Array<String> return [for (id in ids) if (id.startsWith(prefix)) id];
    // Y motor: out of the back.
    final shaft = (l.supplierY ? l.yMotor.rating : l.motor.rating).shaftLength;
    final withdrawal = l.yServiceRear - l.yMotorFace + shaft + l.clearance;
    final movers = ["motorY"];
    if (ids.contains("motorShaftY")) movers.push("motorShaftY");
    addDesignRequirement(ServiceRemoval("yMotorWithdrawal", movers,
      [{direction: [0.0, 1.0, 0.0], distance: withdrawal}],
      ["motorCoverY"].concat(named("motorYBolt")), []));
    // X motor: the hood, the belt and the nuts behind the flange off; the plate screws, with the plate, come away with the motor.
    final bodyEnd = MillXYStageLayout.X_MOTOR_FACE + l.motor.rating.bodyLength;
    addDesignRequirement(ServiceRemoval("xMotorWithdrawal", ["motorMountX", "motorX", "motorShaftX", "motorPulleyX"],
      [{direction: [-1.0, 0.0, 0.0], distance: bodyEnd + l.guided().saddleWidth / 2 + l.clearance}],
      ["motorCoverX", "beltX"].concat(named("motorNutX")), []));
    // X screw: its bearings (and their screws) and the belt off, then out along -X with everything that turns with it.
    addDesignRequirement(ServiceRemoval("xScrewWithdrawal", ["screwX", "nutX", "screwPulleyX", "screwRetainerX"],
      [{direction: [-1.0, 0.0, 0.0], distance: l.xScrew.totalLength + l.clearance}],
      ["motorCoverX", "beltX", "fixedBearingX", "floatingBearingX"], []));
    // Y screw: the motor end is off the screw (motor, its shaft and mount, the coupling), the front bearing and the nut's bracket with it.
    if (l.supplierY) {
      addDesignRequirement(ServiceRemoval("yScrewWithdrawal", ["screwY", "nutY"],
        [{direction: [0.0, -1.0, 0.0], distance: l.yScrewStart - l.frame.front + l.clearance}],
        [
          "motorY",
          "motorShaftY",
          "motorCoverY",
          "motorMountY",
          "couplingY",
          "floatingBearingY",
          "floatingRingY",
          "nutBracketY"
        ]
        .concat(named("motorYBolt")).concat(named("nutYBolt")), []));
    }
  }

  static function requireGuides(layout:MillXYStageLayout):MillGuidedXYStage.MillGuidedXYLayout {
    if (layout == null) throw "XY stage needs a layout";
    return layout.guided();
  }

  /** HZMotion-supported Y drive; the X return drive retains its own layout. */
  function supplierYDrive(shaft:AssemblyFrame):Void {
    final l = layout;
    final d = l.yDrive;
    if (d == null) throw "Supplier Y assembly needs a Y screw drive";
    final mount = d.fixed;
    final support = d.floating;
    attach("fixedPedestalY", MillYDriveSeat(false), F.translation(0, l.yFixedY, l.yMountPlane), "railYLeft");
    attach("floatingPedestalY",
      MillYDriveSeat(true),
      F.translation(0, l.yFloatingY, l.yMountPlane),
      "fixedPedestalY");
    final mountPose = materia.machine.assembly.AxisBuilder.orient(0, l.yMotorFace, l.yScrewZ - mount.spec.shaftHeight, [
      0,
      0,
      1
    ], [
      0,
      -1,
      0
    ]);
    attach("motorMountY", mount, mountPose, "fixedPedestalY");
    final motorPose = materia.machine.assembly.AxisBuilder.orient(0, l.yMotorFace, l.yScrewZ, [0, 0, 1], [0, -1, 0]);
    attach("motorY", l.yMotor, motorPose, "motorMountY");
    hang("screwY", l.yDriveScrew, shaft, "motorMountY");
    addMateOnAxis("screwY-turn",
      "continuous",
      "motorMountY",
      "to-screwY",
      "screwY",
      "attach-screwY",
      {axis: AssemblyVector(0, -1, 0)});
    attach("motorShaftY", l.yMotor.shaft(), motorPose, "screwY");
    attach("couplingY", d.coupling, F.compose(motorPose, F.translation(0, 0, d.couplingSeat)), "screwY");
    final floatingPose = F.compose(materia.machine.assembly.AxisBuilder.orient(0, l.yFloatingY + d.floatingBoltZ,
      l.yScrewZ - support.spec.shaftHeight, [
        0,
        0,
        1
      ], [
        0,
        -1,
        0
      ]),
      support.supportInFootFrame());
    attach("floatingBearingY", support, floatingPose, "floatingPedestalY");
    attach("floatingRingY", d.ring, F.compose(floatingPose, F.translation(0, 0, d.ringSeatZ)), "floatingBearingY");
    for (floating in [false, true]) {
      for (x in [-42.0, 42]) {
        attach('seatYAnchor${floating}$x',
          SocketHeadCapScrew.metric("M6", 25),
          F.translation(x, (floating ? l.yFloatingY : l.yFixedY) + (floating ? 0 : -10), l.yMountPlane + 15),
          floating ? "floatingPedestalY" : "fixedPedestalY");
      }
    }
    var i = 0;
    for (hole in mount.spec.baseHoles) {
      attach('mountYBolt${++i}',
        SocketHeadCapScrew.metric("M6", 35),
        F.translation(hole.x, l.yMotorFace - hole.z, l.yScrewZ + (d.fixedBoltSeat - mount.spec.shaftHeight)),
        "motorMountY");
    }
    for (x in [-d.floatingBoltX, d.floatingBoltX]) {
      attach('bearingBoltYfloating$x',
        SocketHeadCapScrew.metric("M6", 40),
        F.translation(x, l.yFloatingY, l.yScrewZ + (d.floatingBoltSeat - support.spec.shaftHeight)),
        "floatingBearingY");
    }
    i = 0;
    final mounting = l.yMotor.mounting();
    if (mounting == null) throw "Y motor has no mounting flange";
    for (hole in mounting.holes) {
      attach('motorYBolt${++i}',
        SocketHeadCapScrew.metric("M5", 12),
        F.compose(motorPose,
        F.fromRotationMatrix(hole.x, hole.y, -mounting.flangeThickness, [1, 0, 0, 0, -1, 0, 0, 0, -1])),
        "motorMountY");
    }
  }

  /** Return the X motor into the saddle instead of widening the entire base for a direct-drive motor. */
  function foldedXDrive(shaft:AssemblyFrame):Void {
    final l = layout;
    for (end in ["fixed", "floating"]) {
      final fixed = end == "fixed";
      final bearing = fixed ? l.fixed : l.floating;
      final x = fixed ? l.xFixedX : l.xFloatingX;
      attach('${end}PedestalX',
        MillScrewPedestal(ComponentValues().setNumber("width", 84).setNumber("depth",
        bearing.length).setNumber("height",
        15).setBoolean("motorAnchors",
        false)),
        F.fromRotationMatrix(x, l.centreY, l.xRailPlane, [0, -1, 0, 1, 0, 0, 0, 0, 1]),
        "saddle");
      attach('${end}BearingX', bearing,
        materia.machine.assembly.AxisBuilder.orient(x, l.centreY, l.xScrewZ, [0, 0, 1], [
          1,
          0,
          0
        ]), '${end}PedestalX');
    }
    attach("motorMountX",
      MillBeltMotorPlate(l.motor.rating.designation),
      F.fromRotationMatrix(MillXYStageLayout.X_MOTOR_FACE - 6, l.centreY, l.saddleBottom, [0, -1, 0, 1, 0, 0, 0, 0, 1]),
      "saddle");
    final motor = materia.machine.assembly.AxisBuilder.orient(MillXYStageLayout.X_MOTOR_FACE, l.centreY, l.xMotorZ, [
      0,
      -1,
      0
    ],
      [
        -1,
        0,
        0
      ]);
    attach("motorX", l.motor, motor, "motorMountX");
    final mounting = l.motor.mounting();
    if (mounting == null) throw "X motor needs mounting data";
    for (i => p in mounting.holes) {
      attach('motorBoltX${i + 1}',
        SocketHeadCapScrew.metric("M5", 25),
        materia.machine.assembly.AxisBuilder.orient(MillXYStageLayout.X_MOTOR_FACE - 12, l.centreY + p.x,
        l.xMotorZ + p.y, [
          0,
          0,
          1
        ], [
          -1,
          0,
          0
        ]),
        "motorMountX");
      attach('motorNutX${i + 1}',
        materia.machine.standard.HexNut.metric("M5"),
        materia.machine.assembly.AxisBuilder.orient(MillXYStageLayout.X_MOTOR_FACE + mounting.flangeThickness,
        l.centreY + p.x,
        l.xMotorZ + p.y,
        [0, 0, 1],
        [1, 0, 0]),
        "motorX");
    }
    hang("screwX", l.xScrew, shaft, "fixedBearingX");
    attach("screwRetainerX",
      l.xScrew.retainer(),
      F.compose(shaft, F.translation(0, 0, materia.machine.motion.BallScrewRetainer.STATION)),
      "screwX");
    addMateOnAxis("screwX-turn",
      "continuous",
      "fixedBearingX",
      "to-screwX",
      "screwX",
      "attach-screwX",
      {axis: AssemblyVector(1, 0, 0)});
    final screwPulley = TimingPulley(HTD5M, 20, 12, 15);
    final motorPulley = TimingPulley(HTD5M, 20, 14, 15);
    attach("screwPulleyX",
      screwPulley,
      materia.machine.assembly.AxisBuilder.orient(MillXYStageLayout.X_BELT_PLANE, l.centreY, l.xScrewZ, [0, 0, 1],
      [1, 0, 0]),
      "screwX");
    hang("motorPulleyX",
      motorPulley,
      materia.machine.assembly.AxisBuilder.orient(MillXYStageLayout.X_BELT_PLANE, l.centreY, l.xMotorZ, [0, 0, 1],
      [1, 0, 0]),
      "motorX");
    addMateOnAxis("motorX-turn",
      "continuous",
      "motorX",
      "to-motorPulleyX",
      "motorPulleyX",
      "attach-motorPulleyX",
      {axis: AssemblyVector(-1, 0, 0)});
    attach("motorShaftX", l.motor.shaft(), motor, "motorPulleyX");
    final belt = TimingBelt.twoPulley(HTD5M, 20, 20, l.xScrewZ - l.xMotorZ, 15, 5000);
    attach("beltX",
      belt,
      F.fromRotationMatrix(MillXYStageLayout.X_BELT_PLANE, l.centreY, l.xMotorZ, [0, 0, 1, 0, -1, 0, 1, 0, 0]),
      "saddle");
    addBeltPath({
      belt: "beltX",
      wraps: [
        {instanceId: "motorPulleyX", connectorName: "front"},
        {instanceId: "screwPulleyX", connectorName: "front"}
      ]
    });
    addTransmission("x-return-belt",
      "screwX-turn",
      "motorX-turn",
      Transmission.BeltReduction("beltX", "screwPulleyX", "motorPulleyX"),
      Same);
  }

  function movingNut(a:String, axis:AssemblyFrame, face:Float, parent:String, foot:Bool):Void {
    attach('nutBracket$a',
      MillBallNutBracket(ComponentValues().setBoolean("tableFoot", foot)),
      F.compose(axis, F.translation(0, 0, face)),
      parent);
    attach('nut$a',
      layout.nut,
      F.compose(axis, F.translation(0, 0, face - layout.nut.bodyLength - layout.nut.flangeThickness)),
      'nutBracket$a');
  }

  function drive(a:String,
      axis:AssemblyFrame,
      screw:BallScrew,
      mounts:ScrewDriveMounts,
      parent:Null<String>):Void {
    final l = layout;
    final h = mounts.shaftHeight - 25;
    final pedestalRotation = F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, 1, 0, -1, 0]);
    for (end in ["fixed", "floating"]) {
      final fixed = end == "fixed";
      final station = fixed ? mounts.fixedAt : mounts.floatingAt;
      final bearing = fixed ? l.fixed : l.floating;
      final part = MillScrewPedestal(ComponentValues().setNumber("width", mounts.width).setNumber("depth",
        bearing.length).setNumber("height",
        h).setBoolean("motorAnchors",
        fixed));
      final pose = F.compose(axis, F.compose(F.translation(0, -mounts.shaftHeight, station), pedestalRotation));
      if (parent == null && fixed) place('fixedPedestal$a', part, pose);
      else attach('${end}Pedestal$a', part, pose, parent ?? 'fixedPedestal$a');
      attach('${end}Bearing$a', bearing, F.compose(axis, F.translation(0, 0, station)), '${end}Pedestal$a');
    }
    final mountRotation = F.fromRotationMatrix(0, 0, 0, [-1, 0, 0, 0, 1, 0, 0, 0, -1]);
    attach('motorMount$a',
      MillServoMount(ComponentValues().setNumber("width",
      mounts.width).setNumber("shaftHeight", mounts.shaftHeight).setNumber("pedestalHeight",
      h)),
      F.compose(axis, F.compose(F.translation(0, 0, mounts.fixedAt - l.fixed.length / 2), mountRotation)),
      'fixedPedestal$a');
    attach('motor$a', l.motor, F.compose(axis, F.translation(0, 0, -l.motor.rating.shaftLength)), 'motorMount$a');
    hang('screw$a', screw, axis, 'fixedBearing$a');
    final along = F.transformVector(axis, 0, 0, 1);
    addMateOnAxis('screw$a-turn', "continuous", 'fixedBearing$a', 'to-screw$a', 'screw$a', 'attach-screw$a',
      {axis: AssemblyVector.of(along)});
    attach('motorShaft$a',
      l.motor.shaft(),
      F.compose(axis, F.translation(0, 0, -l.motor.rating.shaftLength)),
      'screw$a');
    attach('screwRetainer$a',
      screw.retainer(),
      F.compose(axis, F.translation(0, 0, materia.machine.motion.BallScrewRetainer.STATION)),
      'screw$a');
    attach('coupling$a', l.coupling, F.compose(axis, F.translation(0, 0, -l.coupling.length / 2)), 'screw$a');
  }
}
