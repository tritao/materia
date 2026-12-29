package hobber;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ManufacturingRoute;
import materia.machine.motion.ErobActuatorPart;
import std.thread.Once;

/** GE-Z-saddle; owns its stock, interfaces and manufacturing route. */
class HobberZSaddle extends HobberMadePart {
  public static function zSaddleOriginZ(skeleton:HobberSkeleton):Float return skeleton.nativeHobCentreZ;
  /** The Z saddle plate's front face and back (block) face, x. */
  public static inline final SWIVEL_PLATE_FRONT = 135.0;
  public static inline final SWIVEL_PLATE_BACK = 148.0;
  /** The swivel plate's back face, where the adapter ring ends. */
  public static inline final SWIVEL_PLATE_X = 100.0;
  /** Adapter ring: outside and inside diameter, mm. The inside leaves the output flange more than half its footprint to bear on. */
  public static inline final SWIVEL_RING_OUTSIDE = 110.0;
  public static inline final SWIVEL_RING_INSIDE = 40.0;
  /**
   * Adapter-to-plate screws: four M6 on this pitch circle, in the ring's plate end, at 45 deg to the plate's axes. They have to stand in the strip |z| 24..40 of the
   * plate's front: the Y scale's housing lies on it along y at z 0, and the Y guide blocks (z 43 to 77, on the rails at +-60) run over everything beyond z 40.
   * Four M6 12.9 clamp the ring (70 % of proof, ~390 N m of friction at mu 0.15 on this radius), which holds the eRob's 204 N m peak but not its 369 N m momentary
   * torque with the 1.2 the slip check wants (1.05); the ring was first drawn with eight M5, whose heads fell under the scale and the guide blocks. The torque is
   * therefore taken by two dowels (`RING_PIN_*`) and the friction is the reserve (`JointSlip`: pins carry, friction not counted).
   */
  public static inline final SWIVEL_PLATE_PCD = 95.0;
  public static inline final SWIVEL_PLATE_SCREWS = 4;
  public static inline final SWIVEL_PLATE_PHASE:Float = Math.PI / 4;
  /**
   * The two dowels between the adapter ring and the swivel plate, on opposite sides of the axis: Ø6 (ISO 8734) on this radius, 15 deg off the output flange's
   * screw at 0 deg so the ring's sunk heads (Ø7.5 on r 38.5) keep 2.5 mm from them, each hole `RING_PIN_DEPTH` deep from the joint plane into the ring and into
   * the plate (blind: the plate's front, where the Y scale lies, stays whole). Two Ø6 pins bearing 6 mm in aluminium take ~740 N m (the check says).
   */
  public static inline final SWIVEL_RING_PIN_DIAMETER = 6.0;
  public static inline final SWIVEL_RING_PIN_RADIUS = 43.0;
  public static inline final SWIVEL_RING_PIN_PHASE:Float = Math.PI / 12;
  public static inline final SWIVEL_RING_PIN_DEPTH = 10.0;
  /** How far the output face stands in front of the saddle plate's front face (its bore is 2.2 mm wider in radius than the pilot). */
  public static function swivelRunningGap(skeleton:HobberSkeleton):Float return HobberZSaddle.SWIVEL_PLATE_FRONT
    - skeleton.swivelNativeX;
  /** Depth of the pocket from the plate's back face to the housing's front face. */
  public static function swivelPocketDepth(skeleton:HobberSkeleton):Float return HobberZSaddle.SWIVEL_PLATE_BACK
    - (skeleton.swivelNativeX - ErobActuatorPart.SEAT_Z);
  /** Where the eRob housing sits in the saddle's frame: on the swivel axis at its seat, axis along the work frame's -x. */
  public static function actuatorPose(skeleton:HobberSkeleton):AssemblyFrame return F.fromRotationMatrix(skeleton.swivelNativeX,
    0, 0, skeleton.swivelRotation);
  public static inline final PLATE_BLOCK_SOLE = 6.0;
  // ---- A axis and spindle seat (FRAME_PLAN R1, R2) ------------------------------------------------------------------------------
  public static function platePositions():Array<{y:Float, z:Float}> {
    final r = HobberZSaddle.SWIVEL_PLATE_PCD / 2, n = HobberZSaddle.SWIVEL_PLATE_SCREWS;
    return [for (i in 0...n) {
      y: r * Math.cos(2 * Math.PI * i / n + HobberZSaddle.SWIVEL_PLATE_PHASE),
      z: r * Math.sin(2 * Math.PI * i / n + HobberZSaddle.SWIVEL_PLATE_PHASE)
    }];
  }
  /** The Z saddle's eRob output bore (the housing's screws and the pocket are derived or cut from the actuator's mounting cut-out), in the saddle's frame. */
  public static function erobPilotBore(skeleton:HobberSkeleton):Array<materia.machine.component.ManufacturingRoute.RouteHole> {
    final web = skeleton.swivelNativeX - ErobActuatorPart.SEAT_Z - HobberZSaddle.SWIVEL_PLATE_FRONT;
    final d = materia.machine.motion.ErobActuatorData.OUTPUT_PILOT_DIAMETER
      + ErobActuatorPart.PILOT_BORE_CLEARANCE;
    return [{
      id: "P1",
      kind: "bore",
      thread: null,
      diameter: d,
      nominal: d,
      fit: null,
      depth: web,
      position: [HobberZSaddle.SWIVEL_PLATE_FRONT, 0, 0],
      direction: [1.0, 0, 0]
    }];
  }
  /** The ring's end screws into the output flange are heads sunk this deep (the head is 4: flush with the plate end, 0.2 over). */
  public static inline final RING_HEAD_RECESS = 4.2;
  static final saddleRecipe = Once<ComponentType>();

  public static function saddleType():ComponentType return saddleRecipe.get(() -> ComponentType("machinekit.hobbing.z-saddle",
    [],
    _ -> HobberZSaddle(HobberSkeleton.reference()), false,
    {materialEditable: false}).versioned(1).numbered(_ -> "HOBBER-GE-Z-SADDLE")
    .procured(_ -> Make("steel fabrication and machining")).requiring(_ -> route().requirements()));

  /** The layout this saddle is made for. */
  public final skeleton:HobberSkeleton;
  public function new(skeleton:HobberSkeleton) {
    super("GE-Z-saddle", ComponentValues());
    this.skeleton = skeleton;
    finish(true);
  }
  override public function componentType():Null<ComponentType> return saddleType();

  /**
   * One milled plate between the swivel seat (x 135) and the guide-block faces (x 148), in the saddle's frame (the hob centre on
   * the A axis): the eRob's pocket opens in the back face, the web in front of the housing carries its 16 screws and the output
   * bore. Datums for the four block lands and the eRob's front face place those bolted faces.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final plate = b.label(b.boxBetween(135, 148, -175, 175, -65, 170), "Plate");
    final tools = ErobActuatorPart().recordMountingCutout(b, actuatorPose(skeleton), swivelPocketDepth(skeleton),
      swivelRunningGap(skeleton), 0.4, 0, ErobActuatorPart.PILOT_BORE_CLEARANCE);
    final seat = b.label(b.cutAll(plate, tools, [for (t in tools) t.label]), "eRob seat");
    for (side in [-1, 1]) {
      for (row in [0.0, skeleton.zBlockSpacing]) {
        HobberRecording.datum(b, blockId(side, row), BoltedFace.frameOf({x: 148.0, y: side * 145.0, z: row}, {
          x: -1.0,
          y: 0,
          z: 0
        }, {
          x: 0.0,
          y: 1,
          z: 0
        }));
      }
    }
    HobberRecording.datum(b, "erob", erobFrame(skeleton));
    // Where the other parts mate with it: the Z nut block (and its dowels) and the Z bellows' moving ends.
    for (face in matingFaces(skeleton)) HobberRecording.datum(b, "face:" + face.id, face.frame);
    HobberRecording.datum(b, "pins:nut-block", nutPins(skeleton).frame);
    return seat;
  }

  static function blockId(side:Int,
      row:Float):String return "block" + (side < 0 ? "L" : "R") + (row == 0 ? "1" : "2");
  static function erobFrame(skeleton:HobberSkeleton):AssemblyFrame return BoltedFace.frameOf({
    x: skeleton.swivelNativeX - ErobActuatorPart.SEAT_Z,
    y: 0.0,
    z: 0.0
  },
    {x: -1, y: 0, z: 0}, {x: 0, y: 1, z: 0});
  override public function machinable():Bool return true;
  override public function pinnedFaces():Array<PinnedFace> return {[nutPins(skeleton)
    .at(recordedDatum("pins:nut-block"))];
  };
  override public function holes():Array<materia.machine.component.ManufacturingRoute.RouteHole> return {derivedRouteHoles()
    .concat(erobPilotBore(skeleton));
  };
  override public function manufacturingRoute():Null<ManufacturingRoute> return route();

  static function route():ManufacturingRoute return {ManufacturingRoute.milled(2, "fine", [
    {name: "block faces, back", tolerance: 0.02, roughnessRa: 1.6},
    {name: "eRob seat: output bore, front face web and pocket", tolerance: 0.05, roughnessRa: 1.6}
  ], 350);
  };
  static function nutPins(skeleton:HobberSkeleton):PinnedFace return HobberDriveBar.nutBlockPins(HobberDrives.z(skeleton),
    [
      0.0,
      0,
      zSaddleOriginZ(skeleton)
    ]);

  /** The Z nut block's base face; flush heads keep the fixed Z chip shield clear throughout saddle travel. */
  static function nutFace(skeleton:HobberSkeleton):BoltedFace return HobberDriveBar.nutBlockFace(HobberDrives.z(skeleton),
    6.5, [
      0.0,
      0,
      zSaddleOriginZ(skeleton)
    ], {
      diameter: 12.0,
      depth: 6.5
    });

  /** The faces other parts bolt to the saddle (the Z bellows' moving ends, then the Z nut block), in its frame. */
  static function matingFaces(skeleton:HobberSkeleton):Array<BoltedFace> return skeleton.zBellowsSaddleReceivers()
    .concat([nutFace(skeleton)]);

  override public function fasteningFaces():Array<BoltedFace> {
    final faces:Array<BoltedFace>=
      [for (face in skeleton.zBellowsSaddleReceivers()) face.at(recordedDatum("face:" + face.id))];
    final block = materia.machine.motion.LinearRailBlock.metric("HGH15CA",
      materia.machine.motion.LinearRailBlock.SUPPLIER);
    for (side in [-1, 1]) {
      for (row in [0.0, skeleton.zBlockSpacing]) {
        faces.push(HobberPartGeometry.blockFaceAt(blockId(side, row), recordedDatum(blockId(side, row)), block, 13,
          PLATE_BLOCK_SOLE));
      }
    }
    faces.push(nutFace(skeleton).at(recordedDatum("face:" + nutFace(skeleton).id)));
    // The eRob housing's 16 M4 into its front face, passed through the 5 mm web from the front (x 135): the plane is the housing's front face.
    faces.push(BoltedFace.clamped("erob", recordedDatum("erob"),
      [for (i in 0...materia.machine.motion.ErobActuatorData.FIXED_BOLT_COUNT) {
        final b = ErobActuatorPart.fixedBolt(i);
        {
          x: b.x, y: b.y
        };
      }], materia.machine.standard.SocketHeadCapScrew.catalog().get("M4").clearanceMedium,
        skeleton.swivelNativeX - ErobActuatorPart.SEAT_Z - HobberZSaddle.SWIVEL_PLATE_FRONT, {
          size: "M4",
          drawn: false
        }));
    return faces;
  }
}
