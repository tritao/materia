package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.pneumatic.PneumaticCylinder;

/** A preset fixed jaw, guided moving jaw, parallels and end stop.
 * Jaw travel closes the opening; the 6 mm air stroke is separate from the screw preset.
 * The datum is the fixed jaw face, parallels' top and end stop face.
 */
class PneumaticVise extends MachineAssembly {
  public static inline final FIXED_JAW:String = "fixedJaw";
  public static inline final MOVING_JAW:String = "movingJaw";
  public static inline final PARALLEL_FIRST:String = "parallel0";
  public static inline final PARALLEL_SECOND:String = "parallel1";
  public static inline final END_STOP:String = "endStop";
  /** Actual members touching correctly seated and clamped stock. */
  public function stockContacts():Array<String> return [
    FIXED_JAW,
    MOVING_JAW,
    PARALLEL_FIRST,
    PARALLEL_SECOND,
    END_STOP
  ];
  public final jawWidth:Float = 100;
  public final stroke:Float = 6;
  public final body:MillPanel;
  public final fixedJaw:FixtureBlock;
  public final movingJaw:FixtureBlock;
  public final parallels:FixtureBlock;
  public final endStop:FixtureBlock;
  public final cylinder:PneumaticCylinder;
  public final datum:AssemblyFrame;
  /** Origin of the preset blank: centred in X/Y, with its bottom on the parallels. */
  public final seat:AssemblyFrame;
  /** Support the blank on its locating datums before opening the gripper; the moving jaw is still open. */
  public final load:AssemblyFrame;
  public final openGap:Float;
  /** Jaw travel at first contact with the preset blank, measured from fully open. */
  public var grippedPosition:Float {
    get return openGap - blankWidth;
  }

  public function new(public final blankWidth:Float = 40, public final blankLength:Float = 60,
      public final clearance:Float = 1.5) {
    super();
    if (!(blankWidth > stroke) || !(blankLength > 2 * clearance && blankLength < jawWidth)
      || !(clearance > 0 && 2 * clearance < stroke)) {
      throw "Vise preset needs room for the blank and air stroke";
    }
    openGap = blankWidth + 2 * clearance;
    cylinder = PneumaticCylinder("ISO15552", 32, stroke, 30);
    body = MillPanel(jawWidth, Math.max(100, openGap + 45), 25);
    fixedJaw = FixtureBlock(jawWidth, 15, 30);
    movingJaw = FixtureBlock(jawWidth, 15, 30);
    // Leave the same preset clearance at both end faces for closing fingers.
    parallels = FixtureBlock(blankLength - 2 * clearance, 5, 10);
    // A corner locator leaves the centre of the end face accessible to
    // replaceable gripper fingers. Its 6 mm square contact is assumed.
    final stopWidth = 6.0;
    endStop = FixtureBlock(stopWidth, stopWidth, 15);
    final fixedPose = AssemblyFrames.translation(0, -blankWidth / 2 - fixedJaw.depth / 2, body.height);
    final parallelPose = AssemblyFrames.translation(0, -(blankWidth / 2 - 1.5 * parallels.depth), body.height);
    final stopPose = AssemblyFrames.translation(
      -blankLength / 2 - endStop.width / 2,
      -(blankWidth - endStop.depth) / 2,
      body.height);
    datum = AssemblyFrames.translation(stopPose.x + endStop.width / 2,
      fixedPose.y + fixedJaw.depth / 2,
      parallelPose.z + parallels.height);
    seat = AssemblyFrames.compose(datum, AssemblyFrames.translation(blankLength / 2, blankWidth / 2, 0));
    load = seat;
    addComponent("body", body);
    fixed(FIXED_JAW, fixedJaw, fixedPose);
    final jawPose = AssemblyFrames.translation(0, -blankWidth / 2 + openGap + movingJaw.depth / 2, body.height);
    addComponent(MOVING_JAW, movingJaw, jawPose);
    addMemberConnector("body", "jawGuide", jawPose);
    addMemberConnector(MOVING_JAW, "guide", AssemblyFrames.identity());
    final jawDefault = grippedPosition;
    addMateOnAxis("jaw",
      "prismatic",
      "body",
      "jawGuide",
      MOVING_JAW,
      "guide",
      {
        axis: AssemblyVector(0, -1, 0),
        value: jawDefault,
        limits: {lower: 0, upper: stroke, velocity: null, effort: null, overtravel: cylinder.endStopCompliance}
      });
    // The piston rod is fixed to the moving jaw and reaches back into the cylinder body.
    final rodFrame:AssemblyFrame = AssemblyFrame(0, 0, 0, Math.sin(Math.PI / 4), 0, 0, Math.cos(Math.PI / 4));
    addComponent("clampRod", cylinder.movingRod(), AssemblyFrames.compose(jawPose, rodFrame));
    addMemberConnector(MOVING_JAW, "clampRodMount", rodFrame);
    addMate("clamp-rod-mount", "fixed", MOVING_JAW, "clampRodMount", "clampRod", "mount");
    // The cylinder body is part of the vise; only its air ports cross this assembly boundary.
    final cylinderPose:AssemblyFrame = AssemblyFrame(0, jawPose.y + cylinder.bodyLength + cylinder.stemLength
      - jawDefault, jawPose.z, rodFrame.qx, rodFrame.qy, rodFrame.qz, rodFrame.qw);
    fixed("cylinder", cylinder, cylinderPose);
    exposePort("airA", "cylinder", "A");
    exposePort("airB", "cylinder", "B");
    fixed(PARALLEL_FIRST, parallels, parallelPose);
    fixed(PARALLEL_SECOND, parallels, AssemblyFrames.translation(0, -parallelPose.y, parallelPose.z));
    fixed(END_STOP, endStop, stopPose);
    addMemberConnector("body", "datum", datum);
    exposeConnector("datum", "body", "datum");
    addMemberConnector("body", "seat", seat);
    exposeConnector("seat", "body", "seat");
    addMemberConnector("body", "load", load);
    exposeConnector("load", "body", "load");
    exposeConnector("mount", "body", "mount");
  }

  function fixed(id:String, part:MachineComponent, pose:AssemblyFrame):Void {
    addComponent(id, part, pose);
    addMemberConnector("body", '$id-seat', pose);
    addMemberConnector(id, "seat", AssemblyFrames.identity());
    addMate('$id-mount', "fixed", "body", '$id-seat', id, "seat");
  }
}
