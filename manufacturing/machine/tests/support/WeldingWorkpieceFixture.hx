package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.structural.FrameAssembly;
import materia.machine.structural.RectTube;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.welding.WeldMetal;
import materia.machine.welding.Weldment;

/** One tube of a `FrameAssembly`, as a member of its own: the frame's geometry for that member, in the frame's own coordinates. */
class FrameMemberComponent extends MachineComponent {

  public function new(final frame:FrameAssembly, final memberName:String, final profile:RectTube) {
    super('FRAME-${memberName.toUpperCase()}-${profile.designation}-${Dimension.format(frame.cutLength(memberName))}',
      'Tube frame member $memberName, ${profile.description}, cut ${Dimension.format(frame.cutLength(memberName))}',
      "steel",
      true);
    addFacet(materia.machine.component.ProcurementIntent(NotSupplied));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("origin", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint([
      "FrameMember",
      materialSpec(),
      number(profile.width),
      number(profile.height),
      number(profile.wall),
      number(frame.length(memberName)),
      frame.cutRevisionKey(memberName)
    ].join("|"), 1);
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part return frame.geometry(memberName);
}

/**
 * The workpiece the welding cells weld: a base plate with an upright standing on it (a T-joint, two fillet seams), and
 * beside it a small tube frame, a beam on the table, a little wider than the posts, with two posts standing on it.
 */
class WeldingWorkpieceFixture extends MachineAssembly {
  public static inline final PLATE_LENGTH:Float = 180;
  public static inline final PLATE_WIDTH:Float = 150;
  public static inline final PLATE_THICKNESS:Float = 10;
  public static inline final UPRIGHT_THICKNESS:Float = 8;
  public static inline final UPRIGHT_HEIGHT:Float = 80;
  /** The frame's origin, on the table beside the plate, measured from the plate's centre. */
  public static inline final FRAME_OFFSET:Float = 290;
  public static inline final TUBE_WALL:Float = 3;
  /** How much wider than the posts the beam is. */
  public static inline final BEAM_EXTRA:Float = 20;
  public static inline final POST_HEIGHT:Float = 60;
  /** Distance from the beam's centre to each post's centre. */
  public static inline final POST_SPACING:Float = 80;
  public static inline final LEG_SIZE:Float = 5;

  public final frame = FrameAssembly();

  public function new(public final uprightLength:Float = PLATE_LENGTH, public final tubeSize:Float = 40) {
    super();
    group("Weldment");
    addComponent("basePlate", ArmBlock(PLATE_LENGTH, PLATE_WIDTH, PLATE_THICKNESS, "steel", "Base plate", true));
    addComponent("upright", ArmBlock(uprightLength, UPRIGHT_THICKNESS, UPRIGHT_HEIGHT, "steel", "Upright", true));
    addMate("upright-mate", "fixed", "basePlate", "top", "upright", "base");
    addComponent("weldMetal", WeldMetal());
    addMate("weld-metal-mate", "fixed", "basePlate", "base", "weldMetal", "base");

    final tube = RectTube(tubeSize, tubeSize, TUBE_WALL);
    final beamTube = RectTube(tubeSize + BEAM_EXTRA, tubeSize, TUBE_WALL);
    final beamHalf = POST_SPACING + tubeSize;
    frame.point("beamStart", -beamHalf, 0, tubeSize / 2);
    frame.point("beamEnd", beamHalf, 0, tubeSize / 2);
    frame.member("beam", "beamStart", "beamEnd", beamTube);
    for (side in [-1, 1]) {
      final name = side < 0 ? "postLeft" : "postRight";
      frame.point(name + "Foot", side * POST_SPACING, 0, tubeSize);
      frame.point(name + "Top", side * POST_SPACING, 0, tubeSize + POST_HEIGHT);
      frame.member(name, name + "Foot", name + "Top", tube);
    }
    addMemberConnector("basePlate", "frameSeat", AssemblyFrames.axial(FRAME_OFFSET, 0, 0));
    for (name in ["beam", "postLeft", "postRight"]) {
      addComponent(name, FrameMemberComponent(frame, name, name == "beam" ? beamTube : tube));
      addMate(name + "-mate", "fixed", "basePlate", "frameSeat", name, "origin");
    }
  }

  /** The welded joints: both sides of the upright to the plate, and each post to the beam. */
  public function weldment():Weldment return Weldment("basePlate",
    ["basePlate", "upright", "beam", "postLeft", "postRight"]).join("basePlate",
    "upright",
    LEG_SIZE,
    1).join("beam",
    "postLeft",
    LEG_SIZE,
    1).join("beam",
    "postRight",
    LEG_SIZE,
    1);
}
