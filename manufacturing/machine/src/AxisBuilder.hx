package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.Sense.SenseTools;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.AxisMotor;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.ScrewSupport;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.transmission.PreloadedPinionMount;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.RackGeometry;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBelt.BeltWrap;
import materia.machine.motion.transmission.TimingPulley;
import std.collections.ReadonlyArray;

/**
 * The speed (units/s) and acceleration (units/s²) an axis's controller is set to: the duty its drive was sized for,
 * below what the motors could give. Without one the planner takes the motors' and drives' own limits.
 */
typedef AxisMotion = {velocity:Float, acceleration:Float};

/** Travel and initial coordinate of a linear joint, in assembly units. */
typedef AxisSpec = {
  id:String,
  lower:Float,
  upper:Float,
  initial:Float,
  @:optional rackingTolerance:Null<Float>,
  @:optional motion:Null<AxisMotion>
};

/** One linear leader contributing to a belt pulley's shaft angle. */
typedef BeltAxisMotion = {id:String, leader:String, initial:Float, rotation:Int, idler:Bool};

/** A belt drive's mechanical layout. The machine supplies its idler mounting hardware. */
typedef TwoPulleyAxis = {
  axis:AxisSpec,
  beltId:String,
  belt:TimingBelt,
  beltPose:AssemblyFrame,
  beltParent:Null<String>,
  motorId:String,
  pulleyId:String,
  pulley:TimingPulley,
  idlerId:String,
  idler:TimingPulley,
  idlerPose:AssemblyFrame,
  about:Array<Float>,
  strand:Int,
  travelX:Float,
  travelY:Float,
  mountIdler:() -> String,
  driverForMotor:(String) -> String
};

/** Optional multi-block poses and extra overtravel reserve for `AxisBuilder.slide`. */
typedef AxisSlideOptions = {
  ?additionalBlockPoses:Array<AssemblyFrame>,
  ?overtravelLimit:Float
}

/** Specification for driving a linear axis through a motor-coupled lead screw (`AxisBuilder.driveScrew`). */
typedef ScrewDriveSpec = {
  axis:AxisSpec,
  id:String,
  motor:String,
  screw:LeadScrew,
  pose:AssemblyFrame,
  along:Array<Float>,
  flangedNut:Bool,
  driverForMotor:(String) -> String,
  ?coupling:ShaftCoupling,
  ?reducer:MachineComponent
}

/** CoreXY pulley placement and initial carriage coordinates (`AxisBuilder.turnCoreXyPulley`). */
typedef CoreXyPulleySpec = {
  id:String,
  parent:String,
  beltId:String,
  belt:TimingBelt,
  wrap:BeltWrap,
  onFrame:Bool,
  driving:Bool,
  ?initialX:Float,
  ?initialY:Float
}

/** Specification for driving a linear axis through a rack and pinion (`AxisBuilder.driveRack`). */
typedef RackDriveSpec = {
  axis:AxisSpec,
  id:String,
  motor:String,
  pinion:MachineComponent,
  pose:AssemblyFrame,
  rackMount:RackMount,
  rackId:String,
  rack:MachineComponent,
  driverForMotor:(String) -> String,
  ?reducer:MachineComponent,
  ?preload:PreloadedPinionMount
}

/** Geometry, mounting, and registration options for an axis home or limit switch. */
typedef AxisSwitchSpec = {
  drawingNamespace:String,
  axis:AxisSpec,
  suffix:String,
  fixed:String,
  moving:String,
  point:Array<Float>,
  size:Array<Float>,
  direction:Array<Float>,
  side:Int,
  transverse:Array<Float>,
  ?inductive:Bool,
  ?shaft:String,
  ?seed:Int,
  ?host:{min:Array<Float>, max:Array<Float>}
}

/** Geometry and mounting specification for an axis cable chain (`AxisBuilder.addCableChain`). */
typedef CableChainSpec = {
  axis:AxisSpec,
  id:String,
  chain:materia.machine.motion.CableChain,
  start:Array<Float>,
  bend:Array<Float>,
  length:Float,
  fixedAt:Float,
  moving:String,
  bracket:Array<{min:Array<Float>, max:Array<Float>}>,
  ?host:String,
  ?margin:Float
}

/** Shared member placement and rail travel for assemblies built from linear axes. */
class AxisBuilder extends MachineAssembly implements materia.machine.contracts.AxisDriveBuilder {
  /** Poses with all axes at zero; these determine the mate connectors. */
  public final zeroPoses = Map<String, AssemblyFrame>();
  /** Room beyond travel before each guide block reaches its rail's end. */
  public final overtravel = Map<String, Float>();
  /** The world direction each axis made by `slide` moves its block, a unit vector. */
  final axisDirections = Map<String, Array<Float>>();

  public function new() {
    super();
  }

  /** The world direction axis `id` moves its block as its coordinate grows (see `slide`). */
  public function axisDirection(id:String):ReadonlyArray<Float> {
    final direction = axisDirections.get(id);
    if (direction == null) throw 'Axis "$id" does not slide on a rail of this assembly';
    return direction;
  }

  /** Room past the travel of axis `id` before its rail blocks reach the rail ends, in millimetres. */
  public function axisOvertravel(id:String):Float {
    final room = overtravel.get(id);
    if (room == null) throw 'Axis assembly has no axis "$id"';
    return room;
  }

  /** Frame whose local +Y points along `up` and local +Z along `along`: perpendicular unit vectors (a parallel pair is refused). */
  public static function orient(x:Float, y:Float, z:Float, up:ReadonlyArray<Float>, along:Array<Float>):AssemblyFrame
    return materia.machine.component.FrameMath.orient(x, y, z, up, along);

  /** A fixed root member at its world pose. */
  public function place(id:String, component:MachineComponent, pose:AssemblyFrame):Void {
    addComponent(id, component, pose);
    zeroPoses.set(id, pose);
  }

  /** A member fixed to `parent`, at its world pose with every axis at zero. */
  public function attach(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void {
    addComponent(id, component);
    zeroPoses.set(id, pose);
    connect(parent, id);
    addMate('$id-mount', "fixed", parent, 'to-$id', id, 'attach-$id');
  }

  /** Adds `component` at `pose` as a child of `parent` without a mate: the caller adds the joint. */
  public function hang(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void {
    addComponent(id, component);
    zeroPoses.set(id, pose);
    connect(parent, id);
  }

  /**
   * Declares seat `name` on member `parent` at `frame`, in that member's own frame: a place the design puts a part on it,
   * for a part that does not declare its own seats (a rail, a tube). Plates declare theirs (`SeatedPlate`).
   */
  public function seat(parent:String, name:String, frame:AssemblyFrame):Void addMemberConnector(parent, name, frame);

  /** Declares seat `name` on member `parent` at `world`, a frame in assembly coordinates with every axis at zero. */
  public function seatAt(parent:String, name:String, world:AssemblyFrame):Void seat(parent,
    name,
    localFrame(zeroPose(parent), world));

  /**
   * Mounts `component` as `id` by its connector `connector` on a seat of `parent` that the design puts where that connector
   * lies with the component at `pose`: the part sits on its real interface. The seat, `seat-<id>`, carries the mounted
   * member's id, so members that share one definition (a left and a right column) keep their seats apart.
   */
  public function mountAt(id:String,
      component:MachineComponent, connector:String, parent:String, pose:AssemblyFrame):Void {
    final seat = 'seat-$id';
    seatAt(parent, seat, AssemblyFrames.compose(pose, component.connector(connector).frame));
    mount(id, component, connector, parent, seat);
  }

  /** `world` (a frame in assembly coordinates) in the frame of something at `pose`: how a part's seat is written in its own coordinates. */
  public static function localFrame(pose:AssemblyFrame,
      world:AssemblyFrame):AssemblyFrame return AssemblyFrames.compose(AssemblyFrames.inverse(pose),
    world);

  /** A frame at (x, y, z) whose local +X and +Z point along `xAxis` and `zAxis` (square to each other); +Y is Z x X. */
  public static function axes(x:Float, y:Float, z:Float, xAxis:Array<Float>, zAxis:Array<Float>):AssemblyFrame {
    final yAxis = cross(zAxis, xAxis);
    return AssemblyFrames.fromRotationMatrix(x,
      y,
      z,
      [xAxis[0], yAxis[0], zAxis[0], xAxis[1], yAxis[1], zAxis[1], xAxis[2], yAxis[2], zAxis[2]]);
  }

  /**
   * Mounts `component` as `id` on `parent`'s seat `seat` by the component's own connector `connector`: the member sits
   * where the seat puts it, its connector's frame on the seat's. Seats belong to the carrying part (or were declared with
   * `seat`), so a member is never placed first and its carrier's connector invented where it landed.
   */
  public function mount(id:String, component:MachineComponent, connector:String, parent:String, seat:String):Void {
    final seatFrame = connectorFrame(parent, seat);
    if (seatFrame == null) throw '$parent has no seat "$seat" for $id';
    addComponent(id, component);
    zeroPoses.set(id,
      AssemblyFrames.compose(AssemblyFrames.compose(zeroPose(parent), seatFrame),
      AssemblyFrames.inverse(component.connector(connector).frame)));
    addMate('$id-mount', "fixed", parent, seat, id, connector);
  }

  /**
   * Block `id` slides on rail `rail`: at coordinate zero it sits `at` millimetres along the rail from its start, and a
   * growing coordinate moves it towards the rail's far end (`sense` 1) or its start (-1). Its pose, the joint's axis and
   * the axis's travel direction all come from the rail; the axis's overtravel is the room its block has left on the rail
   * at either end of travel, where the rail's end stops are.
   */
  public function slideOn(spec:AxisSpec, rail:String, id:String, block:LinearRailBlock, at:Float, sense:Int = 1):Void {
    final guide = component(rail);
    final linearGuide = guide as? LinearRail ?? throw Exception('Axis ${spec.id} must slide on a rail');
    if (sense != 1 && sense != -1) throw 'Axis ${spec.id} slides towards one end of its rail or the other';
    final length = linearGuide.length;
    final railSpec = linearGuide.spec;
    final reach = railSpec.railEndMargin + railSpec.blockLength / 2;
    final first = at + sense * spec.lower;
    final last = at + sense * spec.upper;
    final room = Math.min(Math.min(first, last) - reach, length - reach - Math.max(first, last));
    if (room < 0) throw 'Axis ${spec.id} runs its block off its rail by ${Dimension.format(-room)} mm';
    overtravel.set(spec.id, room);
    final direction = AssemblyFrames.transformVector(zeroPose(rail), 0, 0, sense);
    axisDirections.set(spec.id, [direction.x, direction.y, direction.z]);
    // The seat is the rail's axis connector moved `at` along the rail; a connector's +Y is its axis, here the rail's length.
    final seatName = 'block-$id';
    final seatFrame = AssemblyFrames.compose(AssemblyFrames.translation(0, 0, at), guide.connector("axis").frame);
    seat(rail, seatName, seatFrame);
    addComponent(id, block);
    zeroPoses.set(id,
      AssemblyFrames.compose(AssemblyFrames.compose(zeroPose(rail), seatFrame),
      AssemblyFrames.inverse(block.connector("rail").frame)));
    addMateOnAxis(spec.id,
      "prismatic",
      rail,
      seatName,
      id,
      "rail",
      {
        axis: AssemblyVector(0, sense, 0),
        value: spec.initial,
        limits: {
          lower: spec.lower,
          upper: spec.upper,
          velocity: (spec.motion?.velocity),
          acceleration: (spec.motion?.acceleration),
          effort: null,
          overtravel: room,
          rackingTolerance: spec.rackingTolerance,
          assumptions: spec.rackingTolerance == null ? null : [{
            quantity: "racking tolerance",
            label: "stated axis design assumption"
          }]
        }
      });
  }

  public function hasMember(id:String):Bool {
    for (entry in components()) {
      if (entry.id == id) return true;
    }
    return false;
  }

  public function component(id:String):MachineComponent {
    for (entry in components()) {
      if (entry.id == id) return entry.component;
    }
    throw 'Axis assembly has no member "$id" yet';
  }

  /**
   * A rail block sliding on its rail (`parent`) along a world axis; `pose` is where it sits at
   * coordinate zero. The axis's overtravel is the room its block has left on the rail at either end
   * of travel, where the rail's end stops are. Additional block poses let a
   * rigid multi-block carriage use the most restrictive block at either end.
   * An optional overtravelLimit further restricts reserve for bearings or other hardware.
   */
  public function slide(spec:AxisSpec,
      parent:String,
      id:String,
      component:MachineComponent,
      pose:AssemblyFrame,
      axis:{x:Float, y:Float, z:Float},
      ?options:AxisSlideOptions):Void {
    final additionalBlockPoses = options?.additionalBlockPoses;
    final overtravelLimit = options?.overtravelLimit;
    final rail = [for (entry in components()) if (entry.id == parent) entry.component][0];
    final guide = rail as? LinearRail ?? throw Exception('Axis ${spec.id} must slide on a rail');
    final railFrame = AssemblyFrames.inverse(zeroPose(parent));
    function alongRail(coordinate:Float):Float return AssemblyFrames.transformPoint(railFrame,
      pose.x + axis.x * coordinate,
      pose.y + axis.y * coordinate,
      pose.z + axis.z * coordinate).z;
    final reach = guide.spec.railEndMargin + guide.spec.blockLength / 2;
    final first = alongRail(spec.lower), last = alongRail(spec.upper);
    var room = Math.min(Math.min(first, last) - reach, guide.length - reach - Math.max(first, last));
    if (additionalBlockPoses != null) {
      for (blockPose in additionalBlockPoses) {
        final low = AssemblyFrames.transformPoint(railFrame,
          blockPose.x + axis.x * spec.lower,
          blockPose.y + axis.y * spec.lower,
          blockPose.z + axis.z * spec.lower).z;
        final high = AssemblyFrames.transformPoint(railFrame,
          blockPose.x + axis.x * spec.upper,
          blockPose.y + axis.y * spec.upper,
          blockPose.z + axis.z * spec.upper).z;
        room = Math.min(room, Math.min(Math.min(low, high) - reach, guide.length - reach - Math.max(low, high)));
      }
    }
    if (room < 0) throw 'Axis ${spec.id} runs its block off its rail by ${Dimension.format(-room)} mm';
    if (overtravelLimit != null) {
      if (!Math.isFinite(overtravelLimit)
        || overtravelLimit < 0) {
        throw "Axis overtravel limit must be finite and nonnegative";
      }
      room = Math.min(room, overtravelLimit);
    }
    overtravel.set(spec.id, room);
    final length = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (!(length > 0)) throw 'Axis ${spec.id} needs a direction';
    axisDirections.set(spec.id, [axis.x / length, axis.y / length, axis.z / length]);
    addComponent(id, component);
    zeroPoses.set(id, pose);
    connect(parent, id);
    addMateOnAxis(spec.id,
      "prismatic",
      parent,
      'to-$id',
      id,
      'attach-$id',
      {
        axis: AssemblyVector.of(axis),
        value: spec.initial,
        limits: {
          lower: spec.lower,
          upper: spec.upper,
          velocity: (spec.motion?.velocity),
          acceleration: (spec.motion?.acceleration),
          effort: null,
          overtravel: room,
          rackingTolerance: spec.rackingTolerance,
          assumptions: spec.rackingTolerance == null ? null : [{
            quantity: "racking tolerance",
            label: "stated axis design assumption"
          }]
        }
      });
  }

  /** Moving rail on stationary blocks. Travel is checked at both ends for every block. */
  public function slideRail(spec:AxisSpec,
      parent:String,
      id:String,
      rail:LinearRail,
      pose:AssemblyFrame,
      axis:{x:Float, y:Float, z:Float},
      blockPoses:Array<AssemblyFrame>):Void {
    if (blockPoses.length == 0) throw "A moving rail needs fixed block positions";
    final norm = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    final local = AssemblyFrames.transformVector(AssemblyFrames.inverse(pose), axis.x, axis.y, axis.z);
    if (!Math.isFinite(norm) || Math.abs(norm - 1) > 1e-8
      || Math.abs(local.x) + Math.abs(local.y) > 1e-8) {
      throw "Moving rail axis must be a unit vector along its rail";
    }
    final inverse = AssemblyFrames.inverse(pose), reach = rail.spec.railEndMargin + rail.spec.blockLength / 2;
    var room = Math.POSITIVE_INFINITY;
    for (block in blockPoses) {
      for (q in [spec.lower, spec.upper]) {
        final at = AssemblyFrames.transformPoint(inverse,
          block.x - axis.x * q, block.y - axis.y * q, block.z - axis.z * q).z;
        room = Math.min(room, Math.min(at - reach, rail.length - reach - at));
      }
    }
    if (room < 0) throw 'Axis ${spec.id} runs a moving rail off its fixed blocks by $room mm';
    overtravel.set(spec.id, room);
    axisDirections.set(spec.id, [axis.x, axis.y, axis.z]);
    hang(id, rail, pose, parent);
    addMateOnAxis(spec.id,
      "prismatic",
      parent,
      'to-$id',
      id,
      'attach-$id',
      {
        axis: AssemblyVector.of(axis),
        value: spec.initial,
        limits: {
          lower: spec.lower,
          upper: spec.upper,
          velocity: (spec.motion?.velocity),
          acceleration: (spec.motion?.acceleration),
          effort: null,
          overtravel: room,
          rackingTolerance: null
        }
      });
  }

  /**
   * Connectors meeting at the child's origin with world-aligned axes, so joint axes are world
   * directions. Names carry the member ids, so members that share geometry can share one
   * definition holding all of their connectors.
   */
  public function connect(parent:String, child:String):Void {
    final childPose = zeroPose(child);
    final meeting = AssemblyFrames.translation(childPose.x, childPose.y, childPose.z);
    addMemberConnector(parent, 'to-$child', AssemblyFrames.compose(AssemblyFrames.inverse(zeroPose(parent)), meeting));
    addMemberConnector(child, 'attach-$child', AssemblyFrames.compose(AssemblyFrames.inverse(childPose), meeting));
  }

  public function zeroPose(id:String):AssemblyFrame {
    final pose = zeroPoses.get(id);
    if (pose == null) throw 'Axis assembly has no member "$id" yet';
    return pose;
  }

  /**
   * Motor `motor` turns lead screw `id` (at `pose`, its input end on the shaft tip, pointing
   * along world direction `along`) through a shaft coupling. Coupling and screw turn together on
   * a continuous joint `id-turn`, which coupling `id-lead` ties to `axis` by the screw's lead; the
   * sense follows from the thread and from the direction the axis slides (`slide` comes first).
   * The coupling is centred on the shaft tip and turns inside the mount's pilot bore.
   */
  public function driveScrew(drive:ScrewDriveSpec):Void {
    final axis = drive.axis;
    final id = drive.id;
    final motor = drive.motor;
    final screw = drive.screw;
    final pose = drive.pose;
    final along = drive.along;
    final flangedNut = drive.flangedNut;
    final driverForMotor = drive.driverForMotor;
    var coupling = drive.coupling;
    final reducer = drive.reducer;
    final mount = AxisMotor.of(component(motor));
    final stage = mountReducer(id, motor, pose, reducer);
    final gearing = reducer?.reducerSpec();
    final shaft = gearing?.bore ?? mount.shaftDiameter;
    if (coupling == null) coupling = ShaftCoupling(shaft, screw.inputDiameter());
    if (coupling.boreA != shaft
      || coupling.boreB != screw.inputDiameter()) {
      throw "Screw coupling bores must fit the motor and screw shaft";
    }
    final grip = coupling.length / 2;
    final couplingId = id + "Coupling";
    addComponent(couplingId, coupling);
    zeroPoses.set(couplingId,
      AssemblyFrame(pose.x - along[0] * grip, pose.y - along[1] * grip, pose.z - along[2] * grip, pose.qx, pose.qy,
      pose.qz, pose.qw));
    connect(stage.parent, couplingId);
    attach(id, screw, pose, couplingId);
    // The screw's thread sets the ratio; the joint starts where the axis puts it.
    final nut = LeadScrewNut(screw.thread,
      4,
      flangedNut,
      screw.thread.family == materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.Ball
      ? materia.machine.motion.LeadScrewNutKind.BallNut : materia.machine.motion.LeadScrewNutKind.AntiBacklash);
    if (screw.thread.family == materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.Ball)
      nut.setMaterial("steel");
    addComponent(id + "Nut", nut);
    final ratio = addTransmission('$id-lead',
      axis.id,
      '$id-turn',
      Transmission.LeadScrew(id, id + "Nut"),
      screwSense(axis.id, along));
    addMateOnAxis('$id-turn',
      "continuous",
      stage.parent,
      'to-$couplingId',
      couplingId,
      'attach-$couplingId',
      {axis: AssemblyVector(along[0], along[1], along[2]), value: ratio * axis.initial});
    // The input is fixed and the far end free; the moving nut is no bending support. Use the whole
    // shaft as a conservative unsupported length. Ball-screw layouts must also place the physical
    // fixed bearing whose axial load path is resolved by ScrewStretch.
    supportScrew('$id-lead', Fixed, Free);
    addMotor(motor, '$id-turn', motor, driverForMotor(motor), 0.5, {gearbox: stage.id});
    mountOutputShaft(id, couplingId, pose, stage.id, mount);
  }

  function mountReducer(id:String, motor:String, tip:AssemblyFrame, reducer:Null<MachineComponent>):{
    id:Null<String>,
    parent:String
  } {
    if (reducer == null) return {id: null, parent: motor};
    final shaft = AxisMotor.of(component(motor)), spec = reducer.reducerSpec();
    if (spec == null
      || Math.abs(spec.bore - shaft.shaftDiameter) > 1e-9) {
      throw "Reducer input bore does not match axis motor shaft";
    }
    final stageId = id + "Reducer";
    attach(stageId,
      reducer,
      AssemblyFrames.compose(tip, AssemblyFrames.translation(0, 0, -shaft.shaftLength - spec.length)),
      motor);
    return {id: stageId, parent: stageId};
  }
  function mountOutputShaft(id:String, parent:String, tip:AssemblyFrame, stage:Null<String>, motor:AxisMotor):Void {
    final drive = motor.part.motorDrive();
    if (stage == null && (drive == null || drive.electricalRating() == null)) return;
    attach(id + "OutputShaft",
      materia.machine.motion.SteppedShaft([{diameter: motor.shaftDiameter, length: motor.shaftLength}]),
      AssemblyFrames.compose(tip, AssemblyFrames.translation(0, 0, -motor.shaftLength)),
      parent);
  }

  /** Attach the source nut to its carriage once the bracket exists. */
  public function mountNut(screw:String, parent:String, face:AssemblyFrame):Void {
    final id = screw + "Nut";
    final nut = component(id) as? LeadScrewNut ?? throw Exception('Expected LeadScrewNut component "$id"');
    zeroPoses.set(id,
      AssemblyFrames.compose(face, AssemblyFrames.translation(0, 0, -nut.bodyLength - nut.flangeThickness)));
    connect(parent, id);
    addMate('$id-mount', "fixed", parent, 'to-$id', id, 'attach-$id');
  }

  /** A pulley follows one linear axis, or several for a CoreXY belt. */
  public function turnWithBelt(id:String,
      parent:String,
      about:Array<Float>,
      beltId:String,
      motions:Array<BeltAxisMotion>,
      defaultAngle:Null<Float>):Void {
    if (motions.length == 0) throw "A driven belt pulley needs a linear leader";
    var angle = 0.0;
    for (index in 0...motions.length) {
      final motion = motions[index];
      final ratio = addTransmission(motion.id,
        motion.leader,
        '$id-turn',
        motion.idler ? Transmission.BeltIdler(beltId, id) : Transmission.TimingBelt(beltId, id),
        SenseTools.fromAlignment(motion.rotation));
      final term = ratio * motion.initial;
      angle = index == 0 ? term : angle + term;
    }
    addMateOnAxis('$id-turn',
      "continuous",
      parent,
      'to-$id',
      id,
      'attach-$id',
      {axis: AssemblyVector(about[0], about[1], about[2]), value: defaultAngle ?? angle});
  }

  /**
   * A pulley on a CoreXY belt. Its signed contribution from each leader comes from the belt's strand geometry
   * (`TimingBelt.strands()`) and the side of the belt it wraps (`BeltWrap.side`): the gantry strand, which the
   * carriage clamps, moves with `x`, and the strand between the frame pulleys moves with `y`. A pulley on the
   * gantry sees only the carriage moving, so follows `x` alone; a pulley on the frame follows both. `driving` is
   * the motor's own pulley, which carries torque; every other pulley is an idler.
   */
  public function turnCoreXyPulley(spec:CoreXyPulleySpec):Void {
    final id = spec.id;
    final parent = spec.parent;
    final beltId = spec.beltId;
    final belt = spec.belt;
    final wrap = spec.wrap;
    final onFrame = spec.onFrame;
    final driving = spec.driving;
    final initialX = spec.initialX ?? 0.0;
    final initialY = spec.initialY ?? 0.0;
    final strands = belt.strands();
    final signs = [coreXySign(strands[0].dx)];
    if (onFrame) signs.push(coreXySign(strands[1].dy));
    final axes = ["x", "y"];
    final initials = [initialX, initialY];
    final motions:Array<BeltAxisMotion> = [];
    for (index in 0...signs.length) {
      if (signs[index] != 0) {
        motions.push({
          id: '$id-${axes[index]}',
          leader: axes[index],
          initial: initials[index],
          rotation: wrap.side * signs[index],
          idler: !driving
        });
      }
    }
    turnWithBelt(id, parent, [0.0, 0, 1], beltId, motions, null);
  }

  static function coreXySign(value:Float):Int return if (value > 1e-9) 1 else if (value < -1e-9) -1 else 0;

  /** Build the belt, driving pulley, idler and motor relationship from their actual parts. */
  public function twoPulleyAxis(layout:TwoPulleyAxis):Void {
    if (layout.beltParent == null) place(layout.beltId, layout.belt, layout.beltPose);
    else attach(layout.beltId, layout.belt, layout.beltPose, layout.beltParent);
    hang(layout.pulleyId, layout.pulley, layout.beltPose, layout.motorId);
    turnWithBelt(layout.pulleyId,
      layout.motorId,
      layout.about,
      layout.beltId,
      [{
        id: layout.pulleyId + "-belt",
        leader: layout.axis.id,
        initial: layout.axis.initial,
        rotation: layout.belt.rotation(0, layout.strand, layout.travelX, layout.travelY),
        idler: false
      }],
      null);
    final parent = layout.mountIdler();
    hang(layout.idlerId, layout.idler, layout.idlerPose, parent);
    turnWithBelt(layout.idlerId,
      parent,
      layout.about,
      layout.beltId,
      [{
        id: layout.idlerId + "-belt",
        leader: layout.axis.id,
        initial: layout.axis.initial,
        rotation: layout.belt.rotation(1, layout.strand, layout.travelX, layout.travelY),
        idler: true
      }],
      null);
    addMotor(layout.motorId, layout.pulleyId + "-turn", layout.motorId, layout.driverForMotor(layout.motorId));
  }

  /**
   * A moving motor's pinion rolls along a rack on its required physical mount. The pinion sits at `pose` with the axis at
   * coordinate zero (its axis along the pose's +Z, its face from z = 0 to its face width), and the rack lies on
   * side declared by the mount face. The rack's pose comes from `rackPlacement`, and the coupling's sense from the pinion rolling
   * on it as the axis slides (`slide` comes first).
   */
  public function driveRack(drive:RackDriveSpec):Void {
    final axis = drive.axis;
    final id = drive.id;
    final motor = drive.motor;
    final pinion = drive.pinion;
    final pose = drive.pose;
    final rackMount = drive.rackMount;
    final rackId = drive.rackId;
    final rack = drive.rack;
    final driverForMotor = drive.driverForMotor;
    final reducer = drive.reducer;
    final preload = drive.preload;
    final placement = rackPlacement(axis, pinion, pose, rackMount, rack);
    final mount = AxisMotor.of(component(motor));
    final wheel = RackGeometry.pinion(pinion);
    RackGeometry.relation(pinion, rack, 1);
    final tip = AssemblyFrames.compose(pose, AssemblyFrames.translation(0, 0, wheel.width));
    final stage = mountReducer(id, motor, tip, reducer);
    attach(rackId, rack, placement.pose, rackMount.attachment);
    hang(id, pinion, pose, stage.parent);
    final ratio = addTransmission('$id-rack',
      axis.id,
      '$id-turn',
      Transmission.RackAndPinion(id, rackId),
      placement.sense);
    final about = AssemblyFrames.transformVector(pose, 0, 0, 1);
    addMateOnAxis('$id-turn', "continuous", stage.parent, 'to-$id', id, 'attach-$id',
      {axis: AssemblyVector.of(about), value: ratio * axis.initial});
    addMotor(motor, '$id-turn', motor, driverForMotor(motor), 0.5, {gearbox: stage.id});
    mountOutputShaft(id, id, tip, stage.id, mount);
    if (preload != null) {
      if (preload.n("shaftClearance") < mount.shaftDiameter + 0.5) throw "Preloaded mount does not clear pinion shaft";
      if (preload.parameterToken("layout") == "radial-fork") {
        final bound = component(id + "Preload");
        final carrier = bound as? materia.machine.motion.transmission.RadialPinionCarrier
          ?? throw Exception("Radial preload must carry the actual motor on a pivot");
        if (carrier.motor != component(motor)) throw "Preload carrier belongs to a different motor";
        final actual = AssemblyFrames.compose(zeroPose(id + "Preload"), carrier.connector("pinion").frame);
        final expected = AssemblyFrames.compose(pose, AssemblyFrames.translation(0, 0, wheel.width / 2));
        if (Math.abs(actual.x - expected.x) + Math.abs(actual.y - expected.y) + Math.abs(actual.z - expected.z)
          > 1e-6) {
          throw "Preload pinion datum is not at the axial centre";
        }
      } else {
        final target = AssemblyFrames.compose(pose, AssemblyFrames.axial(0, 0, 0));
        final location = AssemblyFrames.compose(target, AssemblyFrames.inverse(preload.connector("pinion").frame));
        attach(id + "Preload", preload, location, motor);
      }
    }
    if ((pinion is materia.machine.motion.transmission.HelicalPinion)
      && (preload != null || (reducer is materia.machine.motion.PlanetaryReducer))) {
      setRackDriveParts(id + "-rack",
        stage.id,
        preload == null ? null : id + "Preload");
    }
  }

  /** Mesh placement from the required physical mount's back plane. Its normal
   * fixes the side even for mirrored motors. Reject plane/tangent disagreement
   * and broken native contact paths before installing the drive. */
  public function rackPlacement(axis:AxisSpec,
      pinion:MachineComponent,
      pose:AssemblyFrame,
      rackMount:RackMount,
      rack:MachineComponent):{
        pose:AssemblyFrame,
        sense:Sense
      } {
    if (rackMount == null) throw 'Rack of axis ${axis.id} requires a physical mount';
    final datum = AssemblyFrames.compose(zeroPose(rackMount.host), rackMount.datum);
    final room = axisOvertravel(axis.id);
    final required:AxisSpec = {id: axis.id, lower: axis.lower - room, upper: axis.upper + room, initial: axis.initial};
    final result = RackMesh.layout(required, axisDirection(axis.id), pinion, pose, datum, rack,
      rackMount.phaseOffsetMm);
    rackMount.validate(this, rack, result.pose);
    return result;
  }

  /**
   * The coupling sense of a lead screw pointing along world `along` (its +Z) that drives axis `axisId`: a screw turning by
   * an angle against its nut moves the nut by its signed lead per turn along +Z (`LeadScrewThread.signedLead`), and
   * `LeadScrew.relation` gives the turn per unit of travel as alignment * 2 pi / signed lead.
   */
  public function screwSense(axisId:String, along:Array<Float>):Sense {
    final alignment = dot(axisDirection(axisId), along);
    if (Math.abs(Math.abs(alignment) - 1) > 1e-9) throw 'Screw of axis $axisId must run along the travel';
    return SenseTools.fromAlignment(alignment > 0 ? 1 : -1);
  }

  /**
   * A home switch for axis `axis` at the end `side` (-1 lower, 1 upper) of its travel: a flag on `moving` (`size` big, its
   * base centre at `point` with the axis at zero) presses a switch held on `fixed` as the axis comes into that end. The
   * switch trips a quarter of the axis's overtravel beyond its travel, where its uncertainty still fits before the end
   * stop; `direction` is the axis's travel direction (along a world axis) and `transverse` the switch's up. The switch is
   * held by a bracket (`switchBracket`): a plate on its back and, when `fixed` is not right behind it, one leg beside it to
   * the nearest face of `fixed` (that member's geometry box). An inductive switch senses the flag across its sensing
   * distance, so its flag is steel; a roller switch
   * trips at its roller. `seed` numbers switches that share an axis. `host` is the box (assembly coordinates, axes at
   * zero) of the part of `fixed` the mount is bolted to, when that is not the whole member (one tube of a welded frame).
   * Returns the switch's member id, `home<suffix>`.
   */
  public function addHomeSwitch(spec:AxisSwitchSpec):String {
    final drawingNamespace = spec.drawingNamespace;
    final axis = spec.axis;
    final suffix = spec.suffix;
    final fixed = spec.fixed;
    final moving = spec.moving;
    final point = spec.point;
    final size = spec.size;
    final direction = spec.direction;
    final side = spec.side;
    final transverse = spec.transverse;
    final inductive = spec.inductive ?? false;
    final shaft = spec.shaft;
    final seed = spec.seed ?? 1;
    var host = spec.host;
    final room = axisOvertravel(axis.id);
    var sensor:MachineComponent;
    var repeatability:Float;
    var tripLocal:{x:Float, z:Float};
    if (inductive) {
      final prox = materia.machine.motion.ProximitySwitch();
      sensor = prox;
      repeatability = prox.switchRepeatability();
      tripLocal = {x: 0.0, z: prox.spec.length + prox.spec.sensingDistance};
    } else {
      final limit = materia.machine.motion.LimitSwitch();
      sensor = limit;
      repeatability = limit.switchRepeatability();
      tripLocal = {x: limit.spec.width * 0.4, z: limit.spec.depth + limit.spec.rollerDiameter - limit.spec.pretravel};
    }
    if (!Math.isFinite(room) || room <= 4 * repeatability)
      throw 'Home switch of axis ${axis.id}: its uncertainty does not fit the guide overtravel';
    final trigger = "homeTrigger" + suffix;
    final flag = materia.machine.component.MachinedPlate(drawingNamespace + "-HOME-" + suffix.toUpperCase(),
      "Home flag " + suffix, size[0], size[1], size[2]);
    if (inductive) flag.setMaterial("steel");
    attach(trigger, flag, AssemblyFrames.translation(point[0], point[1], point[2] - size[2] / 2), moving);
    var half = 0.0;
    for (i in 0...3) half += Math.abs(direction[i]) * size[i] / 2;
    addMemberConnector(trigger,
      "trip",
      AssemblyFrames.translation(direction[0] * side * half,
      direction[1] * side * half,
      size[2] / 2 + direction[2] * side * half));
    final travel = (side < 0 ? axis.lower : axis.upper) + side * room * 0.25;
    final normal = [for (value in direction) -side * value];
    final face = [for (i in 0...3) point[i] + direction[i] * (travel + side * half)];
    // orient(up = transverse, along = normal): local x is up x along.
    final localX = cross(transverse, normal);
    final origin = [for (i in 0...3) face[i] - localX[i] * tripLocal.x - normal[i] * tripLocal.z];
    final pose = orient(origin[0], origin[1], origin[2], transverse, normal);
    if (host == null) host = memberBounds(fixed);
    final switchBox = posedBounds(sensor, pose);
    final blocks = switchBracket(switchBox, normal, host);
    final corner = blocks[0].min;
    final id = "home" + suffix;
    final mount = id + "Mount";
    attach(mount, materia.machine.component.BlockBracket("Home switch bracket " + axis.id, [for (block in blocks) {
      min: [for (i in 0...3) block.min[i] - corner[i]], max: [for (i in 0...3) block.max[i] - corner[i]]
    }]), AssemblyFrames.translation(corner[0], corner[1], corner[2]), fixed);
    attach(id, sensor, pose, mount);
    addTripSwitch(id, axis.id, id, {instanceId: trigger, connectorName: "trip"}, side, {
      role: "home",
      seed: seed,
      driveJoint: shaft
    });
    return id;
  }

  /**
   * A trip switch for axis `axis` at the end `side` (-1 lower, 1 upper) of its travel: a flag on `moving` (`size` big,
   * its base centre at `point` with the axis at zero) presses a switch held on `fixed` as the axis comes into that end.
   * Its `role` says what the switch is: a home trips a quarter of the axis's overtravel beyond its travel, where its
   * uncertainty still fits before the end stop, and as `HomeAndLimit` it is that end's limit too once the axis is
   * referenced (one input for both, as a Mach3-style machine wires it); a `Limit` trips three quarters of the way, after
   * a home at the same end would and before the end stop; `direction` is the axis's travel direction (along a world axis)
   * and `transverse` the switch's up. The switch is held by a bracket (`switchBracket`). Returns `home<suffix>` or
   * `limit<suffix>`.
   */
  public function addAxisSwitch(role:AxisSwitchRole, spec:AxisSwitchSpec):String {
    final drawingNamespace = spec.drawingNamespace;
    final axis = spec.axis;
    final suffix = spec.suffix;
    final fixed = spec.fixed;
    final moving = spec.moving;
    final point = spec.point;
    final size = spec.size;
    final direction = spec.direction;
    final side = spec.side;
    final transverse = spec.transverse;
    final inductive = spec.inductive ?? false;
    final shaft = spec.shaft;
    final seed = spec.seed ?? 1;
    var host = spec.host;
    final room = axisOvertravel(axis.id);
    var sensor:MachineComponent;
    var repeatability:Float;
    var tripLocal:{x:Float, z:Float};
    if (inductive) {
      final prox = materia.machine.motion.ProximitySwitch();
      sensor = prox;
      repeatability = prox.switchRepeatability();
      tripLocal = {x: 0.0, z: prox.spec.length + prox.spec.sensingDistance};
    } else {
      final limit = materia.machine.motion.LimitSwitch();
      sensor = limit;
      repeatability = limit.switchRepeatability();
      tripLocal = {x: limit.spec.width * 0.4, z: limit.spec.depth + limit.spec.rollerDiameter - limit.spec.pretravel};
    }
    if (!Math.isFinite(room) || room <= 4 * repeatability)
      throw 'Switch of axis ${axis.id}: its uncertainty does not fit the guide overtravel';
    final home = role != Limit;
    final kind = home ? "home" : "limit";
    // One flag per axis side (`suffix`) trips the switches at both ends of its travel, each with its own face, the way a
    // machine's cam does: the first switch makes it, the next reuses it with the same size and place.
    final trigger = "switchFlag" + suffix;
    final tripFace = side < 0 ? "tripLow" : "tripHigh";
    final flagPose = AssemblyFrames.translation(point[0], point[1], point[2] - size[2] / 2);
    if (!hasMember(trigger)) {
      final flag = materia.machine.component.MachinedPlate(drawingNamespace + "-SW-" + suffix.toUpperCase(),
        "Switch flag " + suffix, size[0], size[1], size[2]);
      if (inductive) flag.setMaterial("steel");
      attach(trigger, flag, flagPose, moving);
    } else {
      final placed = zeroPose(trigger);
      if (!(component(trigger) is materia.machine.component.MachinedPlate)
        || Math.abs(placed.x - flagPose.x) + Math.abs(placed.y - flagPose.y) + Math.abs(placed.z - flagPose.z) > 1e-9) {
        throw 'Switch flag $trigger is already placed elsewhere: switches sharing a flag give its same place and size';
      }
    }
    if (hasMemberConnector(trigger, tripFace)) throw 'Axis side $suffix already has a switch at that end';
    var half = 0.0;
    for (i in 0...3) half += Math.abs(direction[i]) * size[i] / 2;
    addMemberConnector(trigger,
      tripFace,
      AssemblyFrames.translation(direction[0] * side * half,
      direction[1] * side * half,
      size[2] / 2 + direction[2] * side * half));
    final travel = (side < 0 ? axis.lower : axis.upper) + side * room * (home ? 0.25 : 0.75);
    final normal = [for (value in direction) -side * value];
    final face = [for (i in 0...3) point[i] + direction[i] * (travel + side * half)];
    final localX = cross(transverse, normal);
    final origin = [for (i in 0...3) face[i] - localX[i] * tripLocal.x - normal[i] * tripLocal.z];
    final pose = orient(origin[0], origin[1], origin[2], transverse, normal);
    if (host == null) host = memberBounds(fixed);
    final switchBox = posedBounds(sensor, pose);
    final blocks = switchBracket(switchBox, normal, host);
    final corner = blocks[0].min;
    final id = kind + suffix;
    final mount = id + "Mount";
    attach(mount, materia.machine.component.BlockBracket((home ? "Home" : "Limit") + " switch bracket " + axis.id,
      [for (block in blocks) {
        min: [for (i in 0...3) block.min[i] - corner[i]],
        max: [for (i in 0...3) block.max[i] - corner[i]]
      }]), AssemblyFrames.translation(corner[0], corner[1], corner[2]), fixed);
    attach(id, sensor, pose, mount);
    addTripSwitch(id, axis.id, id, {instanceId: trigger, connectorName: tripFace}, side, {
      role: kind,
      seed: seed,
      driveJoint: shaft,
      limitOnceReferenced: role == HomeAndLimit
    });
    return id;
  }

  /**
   * A cable chain carrying axis `axis`'s cables. Its trough lies along the axis's travel from `start` (world, under the
   * trough's start, axes at zero) for `length`, its floor square to `bend` (the world direction from the lower run to the
   * upper); it is mounted on `host`, or stands on the ground when `host` is null. The chain's fixed end is `fixedAt`
   * along the trough. Its moving end is held by a bracket of `bracket` blocks (world coordinates with the axes at zero)
   * on `moving`, where the blocks' middle is along the trough. The chain is as long as its moving end's farthest
   * reach from the fixed end plus `margin`, so the fold (a member on its own joint, coupled to the axis at one half, as a
   * chain's fold goes half as far as its end) always stays ahead of the bracket. The runs are not members: their lengths
   * change, and the trough's walls keep them. Returns the fold's joint.
   */
  public function addCableChain(spec:CableChainSpec):String {
    final axis = spec.axis;
    final id = spec.id;
    final chain = spec.chain;
    final start = spec.start;
    final bend = spec.bend;
    final length = spec.length;
    final fixedAt = spec.fixedAt;
    final moving = spec.moving;
    final bracket = spec.bracket;
    final host = spec.host;
    final margin = spec.margin ?? 50;
    final along = axisDirection(axis.id);
    if (Math.abs(dot(along, bend)) > 1e-9) throw 'Cable chain $id must bend square to its travel';
    final across = cross(bend, along);
    final troughPose = AssemblyFrames.fromRotationMatrix(start[0], start[1], start[2],
      [along[0], across[0], bend[0], along[1], across[1], bend[1], along[2], across[2], bend[2]]);
    final trough = materia.machine.motion.CableChainTrough(length, chain);
    final troughId = id + "Trough";
    if (host == null) place(troughId, trough, troughPose);
    else mountAt(troughId, trough, "base", host, troughPose);
    // Along the trough: the moving end reaches movingAt + lower .. movingAt + upper; the straight length is the farthest
    // that end goes from the fixed end, with room for the bracket and the fold's margin.
    if (bracket.length == 0) throw 'Cable chain $id needs a bracket';
    final low = bracket[0].min.copy();
    final high = bracket[0].max.copy();
    for (block in bracket) {
      for (i in 0...3) {
        low[i] = Math.min(low[i], block.min[i]);
        high[i] = Math.max(high[i], block.max[i]);
      }
    }
    var bracketHalf = 0.0;
    var movingAt = 0.0;
    for (i in 0...3) {
      bracketHalf += Math.abs(along[i]) * (high[i] - low[i]) / 2;
      movingAt += along[i] * ((low[i] + high[i]) / 2 - start[i]);
    }
    final nearest = movingAt + axis.lower;
    final farthest = movingAt + axis.upper;
    final straight = Math.max(Math.abs(farthest - fixedAt), Math.abs(nearest - fixedAt)) + bracketHalf + margin;
    // The fold's centre lies halfway between the two ends, pushed on by the straight length.
    function foldAt(q:Float):Float return (fixedAt + movingAt + q + straight) / 2;
    final reach = chain.bendRadius() + chain.linkHeight();
    final room = axisOvertravel(axis.id);
    if (movingAt + axis.lower - room - bracketHalf < 0 || foldAt(axis.upper + room) + reach > length
      || foldAt(axis.lower - room) - reach < 0) {
      throw 'Cable chain $id: trough must cover travel and $room mm overtravel, from '
        + '${movingAt + axis.lower - room - bracketHalf} to ${foldAt(axis.upper + room) + reach}';
    }
    final centreZ = materia.machine.motion.CableChainTrough.SHEET + chain.linkHeight() + chain.bendRadius();
    final foldSeat = AssemblyFrames.fromRotationMatrix(foldAt(axis.initial), 0, centreZ,
      [0.0, 1, 0, -1, 0, 0, 0, 0, 1]);
    final seatName = 'fold-$id';
    seat(troughId, seatName, foldSeat);
    final foldId = id + "Fold";
    final fold = materia.machine.motion.CableChainFold(chain);
    addComponent(foldId, fold);
    zeroPoses.set(foldId, AssemblyFrames.compose(AssemblyFrames.compose(zeroPose(troughId), foldSeat),
      AssemblyFrames.inverse(fold.connector("center").frame)));
    final jointId = id + "FoldTravel";
    // Its own coordinate counts from where it is with the axis at its initial value.
    addMateOnAxis(jointId, "prismatic", troughId, seatName, foldId, "center", {
      axis: AssemblyVector(0, 1, 0),
      value: 0,
      limits: {
        lower: (axis.lower - axis.initial) / 2,
        upper: (axis.upper - axis.initial) / 2,
        velocity: null,
        effort: null,
        overtravel: room / 2
      }
    });
    addCoupling(id + "FoldCoupling", axis.id, jointId, 0.5, {offset: -axis.initial / 2});
    attach(id + "Bracket", materia.machine.component.BlockBracket("Cable chain bracket " + axis.id,
      [for (block in bracket) {
        min: [for (i in 0...3) block.min[i] - low[i]],
        max: [for (i in 0...3) block.max[i] - low[i]]
      }]), AssemblyFrames.translation(low[0], low[1], low[2]), moving);
    return jointId;
  }

  /**
   * The blocks (assembly coordinates) of a bracket that holds a part whose box is `part`, sensing along `normal` (a world
   * axis), on a member whose box is `host`: a plate on the part's back (the side away from `normal`) and, unless the plate
   * already meets the host, one leg to the host. The leg runs straight back from the plate when the host is right behind
   * it; otherwise it runs beside the part (beyond its face in a sideways axis) to the host's face, so it never passes
   * through the part. Across the leg's other axes it overlaps the host's face by up to `contact`, a face contact rather
   * than an edge, while stopping at the face in its own axis, so it never enters the host.
   */
  public static function switchBracket(part:{min:Array<Float>, max:Array<Float>},
      normal:Array<Float>,
      host:{min:Array<Float>, max:Array<Float>},
      thickness:Float = 5,
      contact:Float = 20):Array<{
        min:Array<Float>,
        max:Array<Float>
      }> {
    var axis = 0;
    for (i in 1...3) {
      if (Math.abs(normal[i]) > Math.abs(normal[axis])) axis = i;
    }
    if (Math.abs(Math.abs(normal[axis]) - 1)
      > 1e-9) {
      throw "A switch bracket needs the switch to sense along a world axis";
    }
    final plate = {min: part.min.copy(), max: part.max.copy()};
    if (normal[axis] > 0) {
      plate.max[axis] = part.min[axis];
      plate.min[axis] = part.min[axis] - thickness;
    } else {
      plate.min[axis] = part.max[axis];
      plate.max[axis] = part.max[axis] + thickness;
    }
    function above(i:Int):Bool return host.min[i] >= plate.max[i];
    function below(i:Int):Bool return host.max[i] <= plate.min[i];
    function gap(i:Int):Float return if (above(i)) host.min[i] - plate.max[i] else if (below(i)) plate.min[i]
      - host.max[i] else 0;
    final sideways = [for (i in 0...3) if (i != axis) i];
    final behind = normal[axis] > 0 ? below(axis) : above(axis);
    // Right behind the plate (no sideways gap): a straight standoff; otherwise a leg beside the part.
    final leg = if (behind && gap(sideways[0]) == 0
      && gap(sideways[1]) == 0) axis else if (gap(sideways[1]) > gap(sideways[0])) sideways[1] else sideways[0];
    if (gap(0) == 0 && gap(1) == 0 && gap(2) == 0) {
      for (i in 0...3) {
        if (above(i) || below(i)) return [plate];
      }
      throw "The switch's bracket would sit inside the member it is mounted on";
    }
    final block = {min: plate.min.copy(), max: plate.max.copy()};
    // The leg overlaps the host's face across its other axes only when it stops at a face of the host in its own axis;
    // a side plate (the host spans the leg's axis) stops at the host's face in the axis that parts them instead.
    final overlap = gap(leg) > 0 ? contact : 0.0;
    for (i in 0...3) {
      if (i == leg) {
        if (above(i) && host.min[i] > plate.max[i]) {
          block.min[i] = plate.max[i];
          block.max[i] = host.min[i];
        } else if (below(i) && host.max[i] < plate.min[i]) {
          block.min[i] = host.max[i];
          block.max[i] = plate.min[i];
        } else {
          // The host spans this axis: a side plate just beyond the part's face.
          block.min[i] = plate.max[i];
          block.max[i] = plate.max[i] + thickness;
        }
      } else if (above(i)) block.max[i] = host.min[i] + Math.min(overlap, host.max[i] - host.min[i]);
      else if (below(i)) block.min[i] = host.max[i] - Math.min(overlap, host.max[i] - host.min[i]);
    }
    return [plate, block];
  }

  /** World bounds of `component` at `pose`, from its geometry. */
  static function posedBounds(component:MachineComponent, pose:AssemblyFrame):{min:Array<Float>, max:Array<Float>} {
    final posed = PosedParts();
    defer posed.close();
    final part = posed.posed(component, pose);
    final box = PosedParts.boxOf(part);
    part.close();
    return {min: [box.minX, box.minY, box.minZ], max: [box.maxX, box.maxY, box.maxZ]};
  }

  /** World bounds of member `id` at the zero pose, from its geometry. */
  public function memberBounds(id:String):{min:Array<Float>, max:Array<Float>} {
    final posed = PosedParts();
    defer posed.close();
    final part = posed.posed(component(id), zeroPose(id));
    final box = PosedParts.boxOf(part);
    part.close();
    return {min: [box.minX, box.minY, box.minZ], max: [box.maxX, box.maxY, box.maxZ]};
  }

  static function dot(a:ReadonlyArray<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function cross(a:Array<Float>, b:ReadonlyArray<Float>):Array<Float> return [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0]
  ];
}

/** What an axis's trip switch is (`AxisBuilder.addAxisSwitch`). */
enum AxisSwitchRole {
  /** The home the homing cycle seeks. */
  Home;
  /** A home that is also its end's limit once the axis is referenced (one input for both). */
  HomeAndLimit;
  /** A limit only: past it the machine stops. */
  Limit;
}
