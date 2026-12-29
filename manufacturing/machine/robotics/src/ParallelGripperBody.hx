package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import std.thread.Once;

/** Fixed housing and design interface for a two-jaw gripper. The complete
 * mechanism, moving jaws and pneumatic drive live in `ParallelGripper`. */
class ParallelGripperBody extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public function new(public final spec:ParallelGripperSpec) {
    if (spec == null) throw "Parallel gripper body needs its assumed size row";
    super('GRIPPER-${spec.size}-${spec.expectedPartWidth}',
      "Reference pneumatic parallel-gripper housing",
      "aluminium 6061");
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    final centre = spec.openJawCentre();
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("leftGuide",
      Axis,
      AssemblyFrames.alongY(-centre - spec.jawWidth / 2, 0, spec.cylinderAxisZ(), 1, 0, 0));
    addConnector("rightGuide",
      Axis,
      AssemblyFrames.alongY(centre - spec.jawWidth / 2, 0, spec.cylinderAxisZ(), 1, 0, 0));
    final cylinder = spec.cylinder();
    final cylinderAxis = AssemblyFrames.compose(AssemblyFrames.turnY(Math.PI / 2.0), cylinder.connector("mount").frame);
    addConnector("cylinderMount",
      Mount,
      AssemblyFrames.compose(AssemblyFrames.translation(spec.cylinderStartX(), 0, spec.cylinderAxisZ()), cylinderAxis));
    // Mount the valve flush on the outside -Y face, with its ports pointing away
    // from the housing. The former internal seat buried most of the valve in solid material.
    addConnector("valveSeat",
      Mount,
      AssemblyFrames.compose(AssemblyFrames.translation(spec.valveSeatX(), -spec.bodyDepth / 2, spec.bodyLength * 0.25),
      AssemblyFrames.compose(AssemblyFrame(0, 0, 0, Math.sin(Math.PI / 4), 0, 0, Math.cos(Math.PI / 4)),
      AssemblyFrames.axial(0, 0, 0))));
    // Grasp planning uses tool +X for jaw travel and +Z for finger insertion.
    // The mechanism's guide axes are already body +X, with fingers along +Z.
    addConnector("tcp", Face, AssemblyFrame(0, 0, spec.bodyLength + spec.fingerLength, 0, 0, 0, 1));
    addPort({name: "open", kind: Signal, role: Consumer, iface: Plug("24V-input", 2), required: false});
    addPort({name: "close", kind: Signal, role: Consumer, iface: Plug("24V-input", 2), required: false});
    addFacet(GripFacet(spec.totalJawTravel,
      spec.ratedGripForce,
      {openPort: "open", closePort: "close", graspSensor: "gripped", contactConnector: "tcp"},
      {
        minimumMm: spec.minimumPartWidth(),
        nominalMm: spec.expectedPartWidth,
        maximumMm: spec.maximumPartWidth()
      },
      {
        lengthMm: spec.fingerLength,
        padFrictionCoefficient: spec.fingerPadFrictionCoefficient,
        padTorsionalFrictionMm: spec.fingerPadTorsionalFrictionMm,
        padMembers: [ParallelGripper.FINGER_LEFT, ParallelGripper.FINGER_RIGHT],
        supportStep: spec.supportStep
      }));
    addFacet(CollisionHullFacet.fromBoxes(housingCollisionBoxes(spec)));
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.robotics.parallel-gripper-body",
      [
        ComponentRecipeSupport.count("size", 32),
        ComponentRecipeSupport.length("expectedPartWidth", 60),
        ComponentRecipeSupport.length("fingerLength", 60),
        ComponentRecipeSupport.length("openingTravel", 16),
        ComponentRecipeSupport.flag("supportStep", false),
        ComponentRecipeSupport.optionalLength("fingerDepth"),
        ComponentRecipeSupport.optionalLength("fingerWidth")
      ],
      v -> ParallelGripperBody(ParallelGripperSpec(v.integer("size"),
      v.number("expectedPartWidth"),
      v.number("fingerLength"),
      v.number("openingTravel"),
      {
        supportStep: v.boolean("supportStep"),
        fingerDepth: v.optionalNumber("fingerDepth"),
        fingerWidth: v.optionalNumber("fingerWidth")
      })),
      true));
  }

  override public function componentType():Null<ComponentType> return isExactly(ParallelGripperBody)
    ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues().setInteger("size",
    spec.size).setNumber("expectedPartWidth",
    spec.expectedPartWidth).setNumber("fingerLength",
    spec.fingerLength).setNumber("openingTravel",
    spec.openingTravel).setBoolean("supportStep",
    spec.supportStep).setNumber("fingerDepth",
    spec.fingerDepth).setNumber("fingerWidth",
    spec.fingerWidth).setToken("material",
    materialSpec());

  /** The two carriages slide through the front of the housing. Keep their full
   * swept envelope open in both the CAD solid and the collision pieces; one box
   * would fill those slots and report the designed jaw motion as a collision.
   */
  static function housingCollisionBoxes(spec:ParallelGripperSpec):Array<Array<Float>> {
    final clearance = ParallelGripperSpec.HOUSING_SIDE_CLEARANCE;
    final guideZ = spec.bodyLength - spec.jawHeight;
    final reliefZ = guideZ - ParallelGripperSpec.GUIDE_TONGUE_HEIGHT;
    final innerHalf = spec.openJawCentre() - spec.jawTravel() - spec.jawWidth / 2 - spec.guideTongueReach() - clearance;
    if (reliefZ <= 0 || innerHalf <= 0) throw "Gripper housing needs room for its swept jaw reliefs";
    return [
      [-spec.bodyWidth / 2, -spec.bodyDepth / 2, 0, spec.bodyWidth / 2, spec.bodyDepth / 2, reliefZ],
      [-innerHalf, -spec.bodyDepth / 2, reliefZ, innerHalf, spec.bodyDepth / 2, spec.bodyLength]
    ];
  }

  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final clearance = ParallelGripperSpec.HOUSING_SIDE_CLEARANCE;
    final guideZ = spec.bodyLength - spec.jawHeight;
    final reliefZ = guideZ - ParallelGripperSpec.GUIDE_TONGUE_HEIGHT;
    final innerHalf = spec.openJawCentre() - spec.jawTravel() - spec.jawWidth / 2 - spec.guideTongueReach() - clearance;
    if (reliefZ <= 0 || innerHalf <= 0) throw "Gripper housing needs room for its swept jaw reliefs";
    final x = spec.bodyWidth / 2;
    final y = spec.bodyDepth / 2;
    final top = spec.bodyLength + clearance;
    final outerHalf = spec.openJawCentre() + spec.jawWidth / 2 + spec.guideTongueReach() + clearance;
    function relief(x0:Float, x1:Float, label:String):Feature
      return b.label(b.boxBetween(x0, x1, -y - clearance, y + clearance, reliefZ, top), label);
    return b.label(b.cutAll(b.label(b.boxBetween(-x, x, -y, y, 0, spec.bodyLength), "Housing"), [
      relief(-outerHalf, -innerHalf, "Left jaw relief"),
      relief(innerHalf, outerHalf, "Right jaw relief")
    ]), "Relieved housing");
  }
}
