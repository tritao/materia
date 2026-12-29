package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.SfsDrawingScrew;
import materia.machine.motion.SfsNut;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.VallderSupportSeats;
import materia.machine.standard.SocketHeadCapScrew;

/** A Z drive on separate supports: an SFS ground screw (`SfsDrawingScrew`) in Vallder BK25/BF25 units (pinned CAD,
 * audited seats), a braked Leadshine servo on a fabricated chair (`MillZMotorChair`) and a clamp coupling. The servo's
 * shaft sets the coupling: it starts `COUPLING_GAP` below the motor face and runs past the shaft's end by `SCREW_GRIP`
 * of the screw. Every other height follows from the support datums.
 */
class MillSupportedScrewDrive implements MillZDrive {
  public static inline final COUPLING_GAP:Float = 5;
  /** Length of the screw's coupling end the coupling grips. */
  public static inline final SCREW_GRIP:Float = 30;
  /** Fixed-support bolts: counterbore floor below the support's top, assumed (catalogue-typical M10). */
  public static inline final BOLT_COUNTERBORE:Float = 11;
  public static inline final BOLT:String = "M10";

  public final fixed:ScrewSupportUnit;
  public final floating:ScrewSupportUnit;
  public final coupling:ShaftCoupling;
  /** Motor face to the coupling's top, and to the screw's top. */
  public final couplingTop:Float;
  public final screwTop:Float;
  /** Motor face to the fixed support's origin and to its bearing-pair centre. */
  public final fixedOrigin:Float;
  public final fixedCentre:Float;
  final reference:SfsDrawingScrew;

  public function new(public final screwModel:String, public final motor:LeadshineServo) {
    fixed = ScrewSupportUnit.model("BK25", "vallder");
    floating = ScrewSupportUnit.model("BF25", "vallder");
    reference = SfsDrawingScrew(screwModel);
    // The screw's top stops just short of the servo shaft's end; the coupling grips the shaft below the gap and
    // `SCREW_GRIP` of the screw's coupling end.
    final shaft = motor.rating.shaftLength;
    final length = Math.ceil((shaft - COUPLING_GAP + 1 + SCREW_GRIP) / 5) * 5;
    if (length - (shaft + 1 - COUPLING_GAP) > SfsDrawingScrew.COUPLING_LENGTH)
      throw "The screw's coupling end is shorter than its grip";
    coupling = ShaftCoupling(motor.rating.shaftDiameter, SfsDrawingScrew.COUPLING_DIAMETER, null, length,
      [{z: (shaft - COUPLING_GAP) / 2, angle: Math.PI / 2}, {z: length - SCREW_GRIP / 2, angle: Math.PI / 2}]);
    couplingTop = COUPLING_GAP;
    screwTop = shaft + 1;
    fixedOrigin = screwTop + reference.fixedEnd + VallderSupportSeats.datum("BK25", "raceShoulder");
    fixedCentre = fixedOrigin
      - (VallderSupportSeats.datum("BK25", "bearingRear") + VallderSupportSeats.datum("BK25", "bearingFront")) / 2;
  }

  /** The drill-tap's X and Y (DT3): SFS 31 × 32 with ELM2H-0850 and ELM2H-1300 servos. */
  public static function sfs3232X():MillSupportedScrewDrive
    return MillSupportedScrewDrive("BSC-AAM-SFSR-032-32", LeadshineServo.model("ELM2H-0850LD130F-HD"));

  public static function sfs3232Y():MillSupportedScrewDrive
    return MillSupportedScrewDrive("BSC-AAM-SFSR-032-32", LeadshineServo.model("ELM2H-1300LD130F-HD"));

  /** Drill-tap Z (DT3): SFS 31 × 32 and the braked ELM2H-0850 servo. */
  public static function sfs3232():MillSupportedScrewDrive
    return MillSupportedScrewDrive("BSC-AAM-SFSR-032-32", LeadshineServo.model("ELM2H-0850LD130E-HD"));

  public function servo():LeadshineServo return motor;

  public function shaftCoupling():ShaftCoupling return coupling;

  public function axisHeight():Float return fixed.spec.shaftHeight;

  public function mountWidth():Float return fixed.spec.width;

  public function fixedBearingDrop():Float return fixedCentre;

  public function screwTopDrop():Float return screwTop;

  public function floatingBearingRise():Float return reference.floatingBearing;

  public function screw(length:Float):LeadScrew return SfsDrawingScrew(screwModel, length);

  public function raceStart():Float return reference.fixedEnd;

  public function raceEndReserve():Float return reference.floatingEnd;

  public function floatingBoltOffsetX():Float return floating.spec.pitch / 2;

  public function floatingBoltOffsetZ():Float return 0;

  public function floatingBoltSeatY():Float return floating.spec.height - BOLT_COUNTERBORE;

  public function defaultNut():LeadScrewNut return SfsNut(screwModel);

  public function stationary():Array<String> return [
    "fixedMount",
    "fixedBearing",
    "floatingMount",
    "floatingBearing",
    "motor"
  ];

  public function fixedSupport():MachineComponent return fixed;

  public function floatingSupport():MachineComponent return floating;

  /** The chair with the fixed support and servo, the lower bearing plate with the floating support, the screw and the
   * coupling. Support frames keep +Z up the column, so the BK25's retaining-nut side faces the servo. */
  public function install(axis:MillZAxis):Void {
    if (!motor.spec.brake) throw "A Z servo must hold the head with its brake";
    final l = axis.layout;
    final f = l.frame;
    final width = f.zRailSpacing + f.seatWidth;
    final t = l.mountThickness;
    final origin = l.motorFace - fixedOrigin;
    final columnTop = f.columnMountPlane + f.columnHeight;
    final mounting = motor.mounting();
    if (mounting == null) throw "Z motor needs catalogue mounting data";
    final supportBottom = origin - fixed.spec.length / 2;
    final axisY = fixed.spec.shaftHeight;
    final chair = MillZMotorChair(ComponentValues().setNumber("width", width).setNumber("spacing",
      f.zRailSpacing).setNumber("thickness", t)
      .setNumber("stemDown", l.upperBottom - supportBottom + 5).setNumber("height", l.motorFace - l.upperBottom)
      .setNumber("columnTop", columnTop - l.upperBottom).setNumber("axis", axisY).setNumber("shelfDepth",
      axisY + mounting.face / 2 + 5)
      .setNumber("shelfWidth", 2 * (l.channelWidth / 2 + 45)).setNumber("footSpacing", l.channelWidth + 50)
      .setNumber("supportPitch", fixed.spec.pitch).setNumber("supportZ", origin - l.upperBottom)
      .setNumber("supportRowPitch", fixed.spec.longitudinalPitch).setNumber("supportHole", 8.5).setNumber("pilot",
      mounting.pilotDiameter)
      .setNumber("motorPitch", Math.abs(mounting.holes[0].x) * 2).setNumber("motorHole", 8.5));
    axis.place("fixedMount", chair, F.translation(0, f.columnFront, l.upperBottom));
    final lower = MillZBearingPlate(ComponentValues().setNumber("bearingPitch",
      floating.spec.pitch).setNumber("bearingHole", 8.5)
      .setNumber("bearingTapDepth", 18).setNumber("width", width).setNumber("height",
      l.lowerHeight).setNumber("thickness", t)
      .setBoolean("guideRelief", l.crossDriveZ != null).setNumber("guideSpacing",
      f.yRailSpacing).setNumber("guideWidth", l.block.spec.railWidth)
      .setNumber("crossShaftZ", l.crossDriveZ == null ? 0 : l.crossDriveZ - f.columnMountPlane)
      .setNumber("bearingZ", l.lowerHeight / 2).setNumber("anchorZ", 10).setNumber("anchorSpacing", f.zRailSpacing));
    axis.attach("floatingMount", lower, F.translation(0, f.columnFront - t / 2, f.columnMountPlane), "fixedMount");
    axis.attach("fixedBearing", fixed, F.translation(0, l.screwY, origin), "fixedMount");
    axis.attach("floatingBearing", floating, F.translation(0, l.screwY, l.floatingZ), "floatingMount");
    // Support bolts from their counterbores into the plates in front of the pads.
    final down = [1.0, 0, 0, 0, 0, 1, 0, -1, 0];
    for (x in [-1, 1]) {
      for (z in [-1, 1]) {
        axis.attach('fixedBolt$x$z',
          SocketHeadCapScrew.metric(BOLT, boltLength(fixed, t)),
          F.fromRotationMatrix(x * fixed.spec.pitch / 2, f.columnFront + fixed.spec.height - BOLT_COUNTERBORE,
          origin + z * fixed.spec.longitudinalPitch / 2, down), "fixedBearing");
      }
    }
    for (x in [-1, 1]) {
      axis.attach('floatingBolt$x', SocketHeadCapScrew.metric(BOLT, boltLength(floating, t)),
        F.fromRotationMatrix(x * floating.spec.pitch / 2, f.columnFront + floatingBoltSeatY(), l.floatingZ, down),
        "floatingBearing");
    }
    axis.attach("motor", motor, MillZAxis.down(0, l.screwY, l.motorFace), "fixedMount");
    for (p in mounting.holes) {
      axis.attach('motorBolt${p.x}-${p.y}', SocketHeadCapScrew.metric("M8", 30),
        F.translation(-p.x, l.screwY + p.y, l.motorFace + mounting.flangeThickness), "fixedMount");
    }
    axis.place("screw", l.screw, MillZAxis.down(0, l.screwY, l.screwTop));
    axis.connect("fixedBearing", "screw");
    axis.addMateOnAxis("screw-turn", "continuous", "fixedBearing", "to-screw", "screw", "attach-screw",
      {axis: AssemblyVector(0, 0, -1)});
    axis.attach("motorShaft", motor.shaft(), MillZAxis.down(0, l.screwY, l.motorFace), "screw");
    axis.attach("coupling", coupling, MillZAxis.down(0, l.screwY, l.motorFace - couplingTop), "screw");
  }

  /** Through the support's foot from its counterbore floor, plus 1.5 diameters into the plate (5 mm short of its depth). */
  static function boltLength(support:ScrewSupportUnit, plate:Float):Float {
    final grip = support.spec.height - BOLT_COUNTERBORE;
    final thread = Math.min(15, plate - 5);
    return Math.ceil((grip + thread) / 5) * 5;
  }
}
