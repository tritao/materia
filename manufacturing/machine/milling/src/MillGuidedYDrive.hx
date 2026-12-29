package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.component.ComponentValues;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.SfsDrawingScrew;
import materia.machine.motion.SfsNut;
import materia.machine.motion.VallderSupportSeats;

/** Rail plane, base and travel datums needed to place the guided Y screw drive (stage frame, mm). */
typedef MillGuidedYEnvelope = {
  railPlane:Float,
  baseTop:Float,
  centreY:Float,
  halfTravel:Float,
  overtravel:Float,
  frontY:Float
}

/** Where the guided cross-slide's Y drive sits (stage frame, mm), derived from the drive, the rails and the travel. */
typedef MillGuidedYPlace = {
  var axisZ:Float;
  /** Fixed (BK25) and floating (BF25) support origins, along Y. */
  var fixedY:Float;
  var floatingY:Float;
  /** Screw top (coupling end) and motor face, along Y. */
  var topY:Float;
  var faceY:Float;
  var screwLength:Float;
  /** The base trough the supports stand in. */
  var trough:{width:Float, depth:Float, rearY:Float};
}

/** The guided cross-slide's Y drive (DRILL_TAP_PLAN.md DT3b): a supported screw drive (`MillSupportedScrewDrive`'s screw,
 * BK25/BF25, servo and coupling) in a trough down the base's centre, the servo outside the base's front face on a
 * bracket, and the nut on a bracket under the saddle's centre. The screw axis lies the nut flange's radius plus
 * `CLEARANCE` below the saddle; the supports stand in the trough so it does.
 */
class MillGuidedYDrive {
  public static inline final CLEARANCE:Float = 10;
  public static inline final BRACKET:Float = 20;
  /** BK25 body behind the base's front face, and trough beyond the BF25. */
  public static inline final FRONT_WALL:Float = 15;
  public static inline final TROUGH_MARGIN:Float = 12;

  public static function place(drive:MillSupportedScrewDrive, block:LinearRailBlock,
      envelope:MillGuidedYEnvelope):MillGuidedYPlace {
    final nut = SfsNut(drive.screwModel);
    final reference = SfsDrawingScrew(drive.screwModel);
    final fixed = drive.fixed;
    final floating = drive.floating;
    final axisZ = envelope.railPlane + block.spec.blockHeight - nut.flangeDiameter / 2 - CLEARANCE;
    final fixedY = envelope.frontY + FRONT_WALL + fixed.spec.length / 2;
    // The BK25's retaining-nut side faces the servo (-Y); the screw runs +Y from its coupling end.
    final topY = fixedY - VallderSupportSeats.datum("BK25", "raceShoulder") - reference.fixedEnd;
    final faceY = topY - drive.screwTop;
    final floatingY = envelope.centreY + envelope.halfTravel + envelope.overtravel + nut.overallLength + CLEARANCE
      + floating.spec.length / 2;
    final nutFront = envelope.centreY - envelope.halfTravel - envelope.overtravel - BRACKET;
    if (fixedY + fixed.spec.length / 2 + CLEARANCE > nutFront) throw "Y nut bracket reaches the BK25 at its front stop";
    return {
      axisZ: axisZ,
      fixedY: fixedY,
      floatingY: floatingY,
      topY: topY,
      faceY: faceY,
      screwLength: floatingY - topY + reference.floatingBearing,
      trough: {
        width: fixed.spec.width + 2 * TROUGH_MARGIN,
        depth: envelope.baseTop - (axisZ - fixed.spec.shaftHeight),
        rearY: floatingY + floating.spec.length / 2 + CLEARANCE
      }
    };
  }

  public static function install(stage:MillGuidedXYStage, drive:MillSupportedScrewDrive, frontY:Float,
      baseTop:Float):Void {
    final l = stage.guidedLayout;
    final mounting = drive.motor.mounting();
    if (mounting == null) throw "Y servo needs catalogue mounting data";
    final p = place(drive, l.block, {
      railPlane: l.yRailPlane,
      baseTop: baseTop,
      centreY: l.centreY,
      halfTravel: l.yHalfTravel,
      overtravel: l.yOvertravel,
      frontY: frontY
    });
    final saddleBottom = l.yRailPlane + l.block.spec.blockHeight;
    final nut = SfsNut(drive.screwModel);
    final screw = SfsDrawingScrew(drive.screwModel, p.screwLength);
    function along(y:Float, sign:Float):AssemblyFrame return AxisBuilder.orient(0, y, p.axisZ, [0, 0, 1], [0, sign, 0]);
    // Brackets keep their own +X towards the servo, here -Y.
    function toward(y:Float):AssemblyFrame return AxisBuilder.axes(0, y, p.axisZ, [0, -1, 0], [0, 0, 1]);
    stage.attach("fixedBearingY", drive.fixed, along(p.fixedY, -1), "railYLeft");
    stage.attach("floatingBearingY", drive.floating, along(p.floatingY, -1), "railYLeft");
    stage.attach("motorBracketY",
      MillXDriveBracket(ComponentValues().setToken("role", "motor").setNumber("thickness", BRACKET)
      .setNumber("width", mounting.face + 30).setNumber("rise", mounting.face / 2 + 2).setNumber("drop",
      mounting.face / 2 + 10)
      .setNumber("reach", frontY - p.faceY).setNumber("pilot", mounting.pilotDiameter).setNumber("pitch",
      Math.abs(mounting.holes[0].x) * 2)),
      toward(p.faceY), "railYLeft");
    stage.attach("motorY", drive.motor, along(p.faceY, 1), "motorBracketY");
    stage.place("screwY", screw, along(p.topY, 1));
    stage.connect("fixedBearingY", "screwY");
    // The stage's connectors are world-aligned, so the screw turns about its own axis given in world terms: +Y.
    stage.addMateOnAxis("screwY-turn", "continuous", "fixedBearingY", "to-screwY", "screwY", "attach-screwY",
      {axis: AssemblyVector(0, 1, 0)});
    stage.attach("motorShaftY", drive.motor.shaft(), along(p.faceY, 1), "screwY");
    stage.attach("couplingY", drive.coupling, along(p.faceY + drive.couplingTop, 1), "screwY");
    stage.attach("nutBracketY",
      MillXDriveBracket(ComponentValues().setToken("role", "nut").setNumber("thickness", BRACKET)
      .setNumber("width", nut.flangeDiameter + 20).setNumber("rise", saddleBottom - p.axisZ).setNumber("drop",
      nut.flangeDiameter / 2 + 5)
      .setNumber("bore", nut.thread.screwDiameter + 4).setNumber("pitch", nut.boltCircleDiameter).setNumber("hole", 9)),
      toward(l.centreY), "saddle");
    stage.attach("nutY", nut, along(l.centreY, 1), "nutBracketY");
    // Positive Y moves the saddle, and the nut, along -Y: up the screw towards its coupling end, against the screw's +Y.
    // As `LeadScrew.relation`, 2π × alignment / signed lead; a plain coupling as for X.
    stage.addCoupling("y-lead", "y", "screwY-turn", -2 * Math.PI / screw.thread.signedLead());
  }

  /** Stage members that run on the Y screw and down the base trough with the saddle. */
  public static function riders():Array<String> return ["nutY", "nutBracketY"];
}
