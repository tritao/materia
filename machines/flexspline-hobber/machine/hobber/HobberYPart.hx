package hobber;

import materia.machine.hobbing.Bt30SpindleData;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.component.BoltedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.ManufacturingRoute;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.motion.ErobActuatorData;
import materia.machine.motion.ErobActuatorPart;
import materia.machine.motion.ScrewLinearModulePart;
import materia.machine.motion.ScrewLinearModuleSpec;
import materia.machine.structural.GroundStock;
import materia.assembly.AssemblyFrames as F;
import std.thread.Once;

/** Host stock and hole patterns; the mechanism and scale remain library
 * module features. The head face stays on its existing work-frame datum. */
class HobberYPart extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final role:String;
  public final spec:ScrewLinearModuleSpec;
  /** The layout this part is made for. */
  public final skeleton:HobberSkeleton;
  public static function parameters():Array<ComponentParameter> return [P.choice("role", ["base", "carriage"],
    "base")];
  public static function recipeType():ComponentType return recipe.get(() -> ComponentType("machinekit.hobbing.y-module-part",
    parameters(), v -> HobberYPart(HobberSkeleton.reference(), v), false,
    {materialEditable: false}).versioned(22).numbered(v -> "HOBBER-Y-MODULE-" + v.token("role").toUpperCase())
    .procured(v -> Make("ground plate, joint drilling")).requiring(v -> routeFor(HobberSkeleton.reference(),
    v.token("role")).requirements()));
  /** Ground stock for the role, inspected on receipt; small faces the supplier misses are finished. */
  static function routeFor(skeleton:HobberSkeleton, role:String):ManufacturingRoute {
    final spec = skeleton.moduleSpec();
    return ManufacturingRoute.groundStock(GroundStock.plate(role == "base"
      ? GroundStock.STEEL : GroundStock.ALUMINIUM, role == "base" ? spec.baseThickness : spec.carriageThickness),
      [{name: "inspect ground stock; supplier-finish failing small faces", tolerance: 0.01, roughnessRa: 0.8}]);
  }
  public function new(skeleton:HobberSkeleton, ?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    role = v.token("role");
    spec = skeleton.moduleSpec();
    this.skeleton = skeleton;
    super("HOBBER-Y-MODULE-" + role.toUpperCase(), "Y module " + role, role == "base" ? "steel" : "aluminium 6061",
      false, v);
    addFacet(routeFor(skeleton, role));
    addFacet(EngineeringMetadata.assumed("Bought ground stock acceptance and small-face finishing remain unqualified"));
    addConnector("mount", Mount, F.identity());
    addConnector("interface", Mount,
      F.translation(spec.carriageCentre, 0, spec.carriageBottom() + spec.carriageThickness));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function machinable():Bool return true;
  function body():MachineComponent return ScrewLinearModulePart(spec.values().setToken("role", role));
  public static function actuatorPoint(skeleton:HobberSkeleton):{x:Float, y:Float,
    z:Float} return F.transformPoint(F.inverse(skeleton.modulePose()), skeleton.swivelNativeX, 0,
    skeleton.nativeHobCentreZ);
  override public function fasteningFaces():Array<BoltedFace> {
    final out = body().fasteningFaces().filter(face -> face.id != "host");
    if (role == "base") {
      final at = actuatorPoint(skeleton);
      final bolt = materia.machine.standard.SocketHeadCapScrew.catalog().get("M4");
      final length = materia.machine.standard.SocketHeadCapScrew.standardLengthAtLeast(spec.baseThickness - at.z
        - bolt.headHeight + 1.25 * bolt.diameter);
      if (length == null) throw "No actuator screw";
      final grip = length - 1.25 * bolt.diameter;
      out.push(BoltedFace.clamped("actuator-output", ScrewLinearModulePart.plane(at.x, at.y, at.z, 1),
        [for (i in 0...ErobActuatorData.OUTPUT_BOLT_COUNT) {
          x: ErobActuatorPart.outputBolt(i).x,
          y: -ErobActuatorPart.outputBolt(i).y
        }], ErobActuatorData.OUTPUT_CLEARANCE_HOLE, grip, {
          size: "M4",
          recess: {
            diameter: bolt.counterboreDiameter,
            depth: spec.baseThickness - at.z - grip
          },
          drawn: false
        }));
    }
    if (role == "carriage") {
      for (face in HobberYPart.yHeadFaces()) {
        switch face.role {
          case Clamped(size, clearance, _, recess):
            final holes = face.holes;
            if (holes == null) throw "Head interface needs its pattern";
            out.push(BoltedFace.clamped(face.id, F.compose(skeleton.headInModule(), face.frame), holes, clearance,
              spec.carriageThickness, {size: size, recess: recess, drawn: false, washer: true}));
          case _: throw "Unexpected head interface";
        }
      }
    }
    return out;
  }
  override public function pinnedFaces():Array<PinnedFace> {
    final out:Array<PinnedFace>= body().pinnedFaces();
    if (role == "carriage") {
      for (face in HobberYPart.yHeadPins()) {
        out.push(PinnedFace(face.id,
          F.compose(skeleton.headInModule(), face.frame), face.holes, face.diameter,
          face.through ? spec.carriageThickness : face.depth, {through: face.through, fit: face.fit}));
      }
    }
    return out;
  }
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (role == "base") {
      // The rail and drive floor is the broad face of ONE ground blank; the actuator lobe overlaps it, no adapter.
      final at = actuatorPoint(skeleton);
      final half = spec.wallY(1) + spec.wallWidth / 2 + 16;
      final plate = b.label(b.boxBetween(spec.baseMin, spec.baseMax, -half, half, 0, spec.baseThickness),
        "Ground plate");
      final lobe = b.label(b.cylinderAlong(Vector(at.x, at.y, 0), Vector.Z(),
        ErobActuatorData.BODY_DIAMETER / 2, 0, spec.baseThickness), "Actuator lobe");
      final blank = b.label(b.unionAll([plate, lobe]), "Base plate");
      final recess = b.cylinderAlong(Vector(at.x, at.y, 0), Vector.Z(), ErobActuatorData.BODY_DIAMETER / 2, -1,
        at.z);
      final bore = b.cylinderAlong(Vector(at.x, at.y, 0), Vector.Z(),
        (ErobActuatorData.BORE_DIAMETER + 0.4) / 2, -1, spec.baseThickness + 1);
      final seated = b.label(b.cutAll(blank, [recess, bore], ["actuator recess", "actuator bore"]),
        "Actuator seat");
      return b.label(b.cutAll(seated, [sweptDeckRelief(b, skeleton)], ["swept deck"]), "Swept deck relief");
    }
    // The plain rectangle extends toward the head, rather than retaining unused stock above the upper guide or adding an adapter.
    final high = spec.carriageMaxY();
    final plate = b.label(b.boxBetween(spec.carriageCentre - spec.carriageLength / 2,
      spec.carriageCentre + spec.carriageLength / 2, high - spec.carriageWidth, high,
      spec.carriageBottom(), spec.carriageBottom() + spec.carriageThickness), "Ground plate");
    final head = skeleton.headInModule();
    final o = F.transformPoint(head, 0, -132, 0);
    final y = F.transformVector(head, 0, 1, 0);
    final flange = b.cylinderAlong(Vector(o.x, o.y, o.z), Vector(y.x, y.y, y.z),
      Bt30SpindleData.FLANGE_DIAMETER / 2 + 3, 0,
      skeleton.spindleNativeY - Bt30SpindleData.FLANGE_FROM + 134);
    return b.label(b.cutAll(plate, [flange], ["spindle flange"]), "Spindle flange relief");
  }

  /**
   * The X deck and its chip skirt swept through the Y module's whole relative Z passage and the swivel's +-range (13 positions),
   * in the module frame: what the base must clear. One keep-out body, placed at each swivel angle, fused.
   */
  function sweptDeckRelief(b:materia.cad.parametric.recording.DocumentBuilder,
      skeleton:HobberSkeleton):materia.cad.parametric.Feature {
    final drop = skeleton.zTravelMax - skeleton.zTravelMin + 2 * skeleton.overtravel;
    final gap = ScrewLinearModuleSpec.GAP;
    final skirt = HobberChipCover(skeleton, ComponentValues().setToken("role", "Xskirt")).geometry();
    final sb = PosedParts.boxOf(skirt);
    skirt.close();
    final low = skeleton.nativeHobCentreZ + skeleton.zTravelMin - skeleton.overtravel;
    final hw = HobberXCarriage.xCarriageHalfWidth(skeleton);
    final bottom = HobberXCarriage.xCarriageBottom(skeleton) - low;
    final top = HobberXCarriage.xCarriageTop(skeleton) - low;
    final deck = b.boxBetween(60 - gap, 386 + gap, -hw - gap, hw + gap, bottom - gap - drop, top + gap);
    final window = b.boxBetween(55 + gap, 140 - gap, -150 + gap, 150 - gap, bottom - gap - drop - 1, top + gap + 1);
    final skirtKeep = b.boxBetween(sb.minX - gap, sb.maxX + gap, sb.minY - gap, sb.maxY + gap,
      sb.minZ - gap - drop - low, sb.maxZ + gap - low);
    final keep = b.label(b.unionAll([b.cutAll(deck, [window], ["deck window"]), skirtKeep]),
      "Deck and skirt keep-out");
    final head = skeleton.headInModule();
    final copies:Array<materia.cad.parametric.Feature> = [];
    for (i in 0...13) {
      final angle = -skeleton.swivelRange + 2 * skeleton.swivelRange * i / 12;
      final c = Math.cos(angle);
      final s = Math.sin(angle);
      final pose = F.compose(head, F.fromRotationMatrix(0, 0, 0, [1.0, 0, 0, 0, c, -s, 0, s, c]));
      final o = F.transformPoint(pose, 0, 0, 0);
      final x = F.transformVector(pose, 1, 0, 0);
      final z = F.transformVector(pose, 0, 0, 1);
      copies.push(b.placeIn(keep, materia.cad.modeling.Plane(Vector(o.x, o.y, o.z), Vector(x.x, x.y, x.z),
        Vector(z.x, z.y, z.z))));
    }
    return b.label(b.unionAll(copies), "Swept deck");
  }

  /** A Y member must be one solid: a relief that splits it is a design error, not a shape to accept. */
  override public function geometry(detail:ComponentDetail = Preview):Part {
    final made = super.geometry(detail);
    if (made.solidCount() != 1) {
      final fragments = [];
      for (i in 0...made.solidCount()) {
        final piece = Part(made.shape.subshape(CadKit.ShapeKind.Solid, i));
        fragments.push({volume: piece.volume(), box: PosedParts.boxOf(piece)});
        piece.close();
      }
      made.close();
      throw "Disconnected made Y member: " + role + " " + materia.project.CanonicalJson.write(fragments);
    }
    return made;
  }

  public static function yHeadFaces():Array<BoltedFace> return [
    BoltedFace.clamped("outboard-carrier", HobberOutboardCarrier.outboardCarrierFrame(1),
      [for (y in [-8.0, 8.0]) for (z in [
        -45.0,
        45.0
      ]) {
        x: y,
        y: z
      }], 4.5, 12, {size: "M4", drawn: false, washer: true}),
    BoltedFace.clamped("seat", BoltedFace.frameOf({x: HobberSpindleSeat.SEAT_X1, y: 0.0, z: 0.0}, {
      x: 1.0,
      y: 0,
      z: 0
    }, {
      x: 0.0,
      y: 1,
      z: 0
    }), HobberSpindleSeat.seatBolts(), 9, 12, {
      size: "M8",
      drawn: false
    })
  ];
  public static function yHeadPins():Array<PinnedFace> return [
    HobberOutboardCarrier.outboardCarrierPins(1),
    PinnedFace.atPoints("seat-pins", BoltedFace.frameOf({x: HobberSpindleSeat.SEAT_X1, y: 0.0, z: 0.0}, {
      x: 1.0,
      y: 0,
      z: 0
    }, {
      x: 0.0,
      y: 1,
      z: 0
    }), [for (z in [
      -HobberSpindleSeat.SEAT_PIN_Z,
      HobberSpindleSeat.SEAT_PIN_Z
    ]) {
      x: HobberSpindleSeat.SEAT_X1 + 10,
      y: HobberSpindleSeat.SEAT_PIN_Y,
      z: z
    }], 4, 6, {through: true})
  ];

}
