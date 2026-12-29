package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.motion.HzMotionDrawingScrew;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.SfuNut;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.SupportedScrewDrive;
import materia.machine.standard.SocketHeadCapScrew;

/** A `SupportedScrewDrive` installed on a mill's Z column (`MillZDrive`). */
class MillScrewDrive implements MillZDrive {

  public function new(public final drive:SupportedScrewDrive) {
    if (drive == null) throw "Mill Z screw drive needs a SupportedScrewDrive";
  }

  public static function of(drive:SupportedScrewDrive):MillScrewDrive return MillScrewDrive(drive);

  /** Mill Z: M80E-BK15-C / BF15, braked ELM2H-0750 servo, 48 mm coupling. */
  public static function m80eBk15():MillScrewDrive return MillScrewDrive(SupportedScrewDrive.m80eBk15());

  public function servo():LeadshineServo return drive.motor;

  public function shaftCoupling():ShaftCoupling return drive.coupling;

  public function axisHeight():Float return drive.fixed.spec.shaftHeight;

  public function mountWidth():Float return drive.fixed.spec.width;

  public function fixedBearingDrop():Float return drive.bearingDrop;

  public function screwTopDrop():Float {
    final shoulder = drive.fixed.spec.shoulderZ;
    if (shoulder == null) throw "HZMotion Z mount needs a screw shoulder datum";
    return shoulder - drive.fixedEnd;
  }

  public function floatingBearingRise():Float return drive.floatingEnd;

  public function screw(length:Float):LeadScrew return HzMotionDrawingScrew(length, drive.endProfile);

  public function raceStart():Float return HzMotionDrawingScrew.fixedEndFor(drive.endProfile);

  public function raceEndReserve():Float return HzMotionDrawingScrew.floatingEndFor(drive.endProfile);

  public function floatingBoltOffsetX():Float return drive.floatingBoltX;

  public function floatingBoltOffsetZ():Float return drive.floatingBoltZ;

  public function floatingBoltSeatY():Float return drive.floatingBoltSeat;

  public function defaultNut():LeadScrewNut return SfuNut("SFU2005", 16);

  public function stationary():Array<String> return [
    "fixedMount",
    "floatingMount",
    "motorMount",
    "floatingBearing",
    "motor"
  ];

  public function fixedSupport():MachineComponent return drive.fixed;

  public function floatingSupport():MachineComponent return drive.floating;

  /** The flat T adapter carrying the integrated motor mount, the lower bearing plate, both supports, the motor, the
   * screw and the coupling. */
  public function install(axis:MillZAxis):Void {
    final l = axis.layout;
    final f = l.frame;
    final width = f.zRailSpacing + f.seatWidth;
    final upper = MillZDriveAdapter(ComponentValues().setNumber("motorOffset",
      l.motorFace - l.upperBottom).setNumber("stemHeight",
      Math.max(60, 114 - (l.motorFace - l.upperBottom))).setNumber("width",
      width).setNumber("spacing",
      f.zRailSpacing).setNumber("thickness",
      l.mountThickness));
    axis.place("fixedMount", upper, F.translation(0, f.columnFront - l.mountThickness / 2, l.upperBottom));
    final lower = MillZBearingPlate(ComponentValues().setNumber("bearingPitch",
      2 * drive.floatingBoltX).setNumber("bearingHole",
      5).setNumber("bearingTapDepth",
      15).setNumber("width",
      width).setNumber("height",
      l.lowerHeight).setNumber("thickness",
      l.mountThickness).setBoolean("guideRelief",
      l.crossDriveZ != null).setNumber("guideSpacing",
      f.yRailSpacing).setNumber("guideWidth",
      l.block.spec.railWidth).setNumber("crossShaftZ",
      l.crossDriveZ == null ? 0 : l.crossDriveZ - f.columnMountPlane).setNumber("bearingZ",
      l.lowerHeight / 2).setNumber("anchorZ",
      10).setNumber("anchorSpacing",
      f.zRailSpacing));
    axis.attach("floatingMount",
      lower,
      F.translation(0, f.columnFront - l.mountThickness / 2, f.columnMountPlane),
      "fixedMount");
    axis.attach("motorMount", drive.fixed, MillZAxis.down(0, f.columnFront, l.motorFace), "fixedMount");
    // Its foot sits where the drawing's foot frame would; the ring holds the bearing on the journal.
    final floatingPose = F.compose(MillZAxis.down(0, f.columnFront, l.floatingZ + drive.floatingBoltZ),
      drive.floating.supportInFootFrame());
    axis.attach("floatingBearing", drive.floating, floatingPose, "floatingMount");
    axis.attach("floatingRing",
      drive.ring,
      F.compose(floatingPose, F.translation(0, 0, drive.ringSeatZ)),
      "floatingBearing");
    for (side in [-1, 1]) {
      axis.attach('floatingBolt$side',
        SocketHeadCapScrew.metric("M6", 45),
        F.fromRotationMatrix(side * drive.floatingBoltX,
        f.columnFront + drive.floatingBoltSeat,
        l.floatingZ,
        [1, 0, 0, 0, 0, 1, 0, -1, 0]),
        "floatingMount");
    }
    final mounting = drive.motor.mounting();
    if (mounting == null) throw "Z motor needs catalog mounting data";
    axis.attach("motor", drive.motor, MillZAxis.down(0, l.screwY, l.motorFace), "motorMount");
    for (i => p in mounting.holes) {
      axis.attach('motorBolt${i + 1}',
        SocketHeadCapScrew.metric("M6", 16),
        F.translation(-p.x, l.screwY + p.y, l.motorFace + mounting.flangeThickness),
        "motorMount");
    }
    for (i in 0...drive.fixed.spec.baseHoles.length) {
      final h = drive.fixed.spec.baseHoles[i];
      axis.attach('mountBolt$i',
        SocketHeadCapScrew.metric("M6", 45),
        F.fromRotationMatrix(
        -h.x,
        f.columnFront + drive.fixedBoltSeat,
        l.motorFace - h.z,
        [1, 0, 0, 0, 0, 1, 0, -1, 0]),
        "motorMount");
    }
    axis.place("screw", l.screw, MillZAxis.down(0, l.screwY, l.screwTop));
    axis.connect("motorMount", "screw");
    axis.addMateOnAxis("screw-turn",
      "continuous",
      "motorMount",
      "to-screw",
      "screw",
      "attach-screw",
      {axis: AssemblyVector(0, 0, -1)});
    axis.attach("motorShaft", drive.motor.shaft(), MillZAxis.down(0, l.screwY, l.motorFace), "screw");
    axis.attach("coupling", drive.coupling, MillZAxis.down(0, l.screwY, l.motorFace - drive.couplingSeat), "screw");
  }
}
