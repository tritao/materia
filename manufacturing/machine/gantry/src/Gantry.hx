package materia.machine.gantry;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.component.MachineComponent;
import materia.machine.gantry.RotaryHead.CHead;
import materia.machine.gantry.RotaryHead.CaHead;
import materia.machine.motion.LinearRailBlock;

/** Three translational axes assembled from real guides, drives and a standard robot tool flange. */
class Gantry extends AxisBuilder {
  internal static inline final MOTOR_PLATE_THICKNESS:Float = 6;
  internal static inline final DRIVE_CLEARANCE:Float = 3;
  public final axes:Array<AxisSpec>;
  public private(set) var flangeZero:AssemblyFrame = AssemblyFrames.identity();
  public final railMargin:Float;
  public final head:Null<RotaryHead>;
  internal var headMountZero:Null<AssemblyFrame> = null;
  internal var driverIndex:Int = 0;

  public final rackMounts:Map<String, materia.machine.assembly.RackMount> = [];

  public final cableChainBindings:Array<{
    axis:String,
    member:String,
    carrier:String,
    pose:AssemblyFrame,
    chain:materia.machine.motion.CableChain,
    travel:Float,
    positionOffset:Float
  }> = [];

  public function new(public final spec:GantrySpec, public final drawingNamespace:String = "GANTRY") {
    super();
    head = switch spec.head {
      case None:
        null;
      case C:
        CHead();
      case CA:
        CaHead();
    };
    final headDepth = head?.flangeZero?.z ?? 0.0;
    final headRadius = head?.radialEnvelopeMm ?? 0.0;
    axes = [
      {id: "x", lower: 0.0, upper: spec.travelX, initial: 0.0},
      {id: "y", lower: 0.0, upper: spec.travelY, initial: 0.0, rackingTolerance: spec.dualY ? spec.racking : null},
      {id: "z", lower: 0.0, upper: spec.travelZ, initial: 0.0}
    ];
    final frame = spec.frameSection();
    final guide = LinearRailBlock.metric(spec.railProfile).spec;
    final guideY = spec.railProfileY == spec.railProfile ? guide : LinearRailBlock.metric(spec.railProfileY).spec;
    if (spec.yBlockSpacing > 0
      && spec.yBlockSpacing < guideY.blockLength + 3) {
      throw "Y guide blocks need physical separation";
    }
    railMargin = Math.max(Math.max(Math.max(80, Math.max(frame.size / 2 + 66, 89)),
      guide.railEndMargin + guide.blockLength / 2 + 20),
      guideY.railEndMargin + guideY.blockLength / 2 + spec.yBlockSpacing / 2 + 20);
    GantryLayout.buildStructure(this, headDepth, headRadius);
  }

  internal function setFlangeZero(frame:AssemblyFrame):Void flangeZero = frame;

  internal function drawing(role:String):String return drawingNamespace + "-" + role.toUpperCase();

  public function cableChainEnd(axis:String, position:Float):AssemblyFrame {
    for (binding in cableChainBindings) {
      if (binding.axis == axis) {
        final chain = binding.chain;
        return AssemblyFrames.compose(binding.pose, chain.movingFrame(position + binding.positionOffset));
      }
    }
    throw "No cable chain for axis " + axis;
  }

  public function cableChainGeometry(axis:String, position:Float):materia.cad.modeling.Part {
    for (binding in cableChainBindings) {
      if (binding.axis
        == axis) {
        return binding.chain.geometryAt(position + binding.positionOffset);
      }
    }
    throw "No cable chain for axis " + axis;
  }

  public function rackMountFor(axis:AxisSpec, rack:MachineComponent, fixed:String):materia.machine.assembly.RackMount {
    final mount = rackMounts.get(fixed);
    if (mount == null) throw 'Axis ${axis.id} has no built rack mount on $fixed';
    return mount;
  }
}
