import hobber.HobberCoolantPort;
import hobber.HobberMotorCradle;
import hobber.HobberOutboardCarrier;
import hobber.HobberSkeleton;
import hobber.HobberSpindleSeat;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames as F;
import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.machine.component.ComponentValues;
import materia.machine.design.DesignRequirement;
import materia.machine.hobbing.Hob;
import materia.machine.hobbing.HobSpindle;
import materia.machine.hobbing.OutboardBearingPart;
import materia.machine.hobbing.OutboardSupport;
import materia.machine.motion.SpindleBearing;

class HobberBSpindle extends HobberUnit {
  public final spindle:HobSpindle;
  public final hob:Hob;
  public function new(skeleton:HobberSkeleton, spec:GearSpec, gashes:Int, detailedHob:Bool) {
    super("bSpindle", skeleton);
    final profile = spec.profile();
    final hobTool = Hob.fromDesign(HobDesign(ConjugateRack.of(profile),
      1, 32, gashes), spec, 40, 16, false, detailedHob);
    hob = Hob(hobTool.values().setNumber("faceKeyWidth", 5.2));
    final centre = 0.0;
    final e0 = layout.spindleRotation;
    spindle = HobSpindle();
    include("spindle", spindle, layout.alignedAt(-(layout.spindleNativeY), centre, heights.hobCentreZ, e0));
    // One milled split-clamp block holds the Ø80 cartridge (FRAME_PLAN R2): bore with a slit up the +z side, three clamp screws across it,
    // four M8 and two 4 mm drawing dowels into the plain Y carriage.
    externalPart("spindleSeat", HobberSpindleSeat(layout), layout.alignedAt(0, centre, heights.hobCentreZ),
      "yStage", "carriage",
      F.alongY(-105, centre + 45, heights.hobCentreZ, 0, 1, 0));
    fixedMembers("spindle-mount", "spindleSeat", "spindle/housing",
      F.alongY(-150, centre + 40, heights.hobCentreZ, 0, 1, 0));
    // The belt-drive servo stands above the cartridge on a milled cradle bolted to the top of the spindle seat block (the stiffest part
    // near it); its flange is on the cradle wall.
    fixedPart("motorCradle", HobberMotorCradle(layout), layout.alignedAt(0, centre, heights.hobCentreZ),
      "spindleSeat",
      F.alongY(-190, centre, heights.hobCentreZ + 58, 0, 0, 1));
    fixedMembers("motor-mount", "motorCradle", "spindle/motor",
      F.alongY(-(layout.spindleNativeY - HobSpindle.MOTOR_FACE_Z), centre - HobSpindle.MOTOR_OFFSET,
      layout.workDatumZ + (layout.nativeHobCentreZ + HobSpindle.motorHeight()), -1, 0, 0));
    fixedPart("hob", hob, layout.alignedAt(-20, centre, heights.hobCentreZ, e0), "spindle/arbor");
    group("Outboard support");
    externalPart("outboardCarrier", HobberOutboardCarrier(), layout.alignedAt(0, centre, heights.hobCentreZ),
      "yStage", "carriage",
      F.alongY(-30, centre + 45, heights.hobCentreZ, 0, 1, 0));
    final supportPose = F.compose(layout.alignedAt(0, centre, heights.hobCentreZ), layout.outboardDatum());
    fixedPart("outboard", OutboardSupport(), supportPose, "outboardCarrier",
      F.alongY(-(-100), centre + 30, heights.hobCentreZ, 0, 1, 0));
    for (role in ["sleeve", "gland", "cap"]) {
      fixedPart("outboard" + (if (role == "sleeve") "Sleeve" else if (role == "gland") "Gland" else "Cap"),
        OutboardBearingPart(ComponentValues().setToken("role", role)),
        supportPose, role == "gland" ? "outboardSleeve" : "outboard");
    }
    for (rear in [false, true]) {
      final id = rear ? "outboardBearingRear" : "outboardBearingFront";
      final pose = F.compose(supportPose,
        F.fromRotationMatrix(0, 0, rear ? OutboardSupport.PAIR_TO : OutboardSupport.PAIR_FROM,
        rear ? [1.0, 0, 0, 0, -1, 0, 0, 0, -1] : [1.0, 0, 0, 0, 1, 0, 0, 0, 1]));
      fixedPart(id, SpindleBearing(), pose, "outboardSleeve");
      mountContacts.push({parent: "spindle/arbor", child: id});
    }
    fixedPart("outboardInnerSpacer", OutboardBearingPart(ComponentValues().setToken("role", "innerSpacer")),
      supportPose, "spindle/arbor");
    fixedPart("outboardLocknut", materia.machine.standard.FinePitchNut(),
      F.compose(supportPose, F.translation(0, 0, OutboardSupport.PAIR_TO + OutboardSupport.SPACER_LENGTH)),
      "spindle/arbor");
    group("Ungrouped");
    externalPart("coolantPort",
      HobberCoolantPort(),
      F.compose(layout.alignedAt(0, centre, heights.hobCentreZ), HobberCoolantPort.frameFor()),
      "yStage", "carriage",
      F.alongY(-64.35, centre + 45, layout.workDatumZ + 435, 0, 1, 0));
    exposeConnector("hobCentre", "hob", "centre");

  }
  public static function outboardMembers():Array<String> return [
    "outboardCarrier",
    "outboard",
    "outboardSleeve",
    "outboardGland",
    "outboardCap",
    "outboardBearingFront",
    "outboardBearingRear"
  ];

}
