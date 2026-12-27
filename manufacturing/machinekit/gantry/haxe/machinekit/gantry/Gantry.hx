package machinekit.gantry;

import machinekit.assembly.AxisBuilder;
import machinekit.assembly.AxisBuilder.AxisSpec;
import machinekit.component.MachineComponent;
import machinekit.gantry.RotaryHead.CHead;
import machinekit.gantry.RotaryHead.CaHead;
import machinekit.motion.LinearRailBlock;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Three translational axes assembled from real guides, drives and a standard robot tool flange. */
@:allow(machinekit.gantry) class Gantry extends AxisBuilder {
  static inline final MOTOR_PLATE_THICKNESS:Float = 6;
  static inline final DRIVE_CLEARANCE:Float = 3;
  public final spec:GantrySpec;
  public final drawingNamespace:String;
  public final axes:Array<AxisSpec>;
  public private(set) var flangeZero:AssemblyFrame = AssemblyFrames.identity();
  public final railMargin:Float;
  public final head:Null<RotaryHead>;
  var headMountZero:Null<AssemblyFrame> = null;
  var driverIndex:Int = 0;

  public final rackMounts:Map<String, machinekit.assembly.RackMount> = [];

  public final cableChainBindings:Array<{
    axis:String,
    member:String,
    carrier:String,
    pose:AssemblyFrame,
    chain:machinekit.motion.CableChain,
    travel:Float,
    positionOffset:Float
  }> = [];

  public function new(spec:GantrySpec, drawingNamespace:String = "GANTRY") {
    super();
    this.spec = spec;
    this.drawingNamespace = drawingNamespace;
    head = switch spec.head {
      case None:
        null;
      case C:
        new CHead();
      case CA:
        new CaHead();
    };
    var headDepth = head?.flangeZero?.z ?? 0.0;
    var headRadius = head?.radialEnvelopeMm ?? 0.0;
    axes = [
      {id: "x", lower: 0.0, upper: spec.travelX, initial: 0.0},
      {id: "y", lower: 0.0, upper: spec.travelY, initial: 0.0, rackingTolerance: spec.dualY ? spec.racking : null},
      {id: "z", lower: 0.0, upper: spec.travelZ, initial: 0.0}
    ];
    var frame = spec.frameSection();
    var guide = LinearRailBlock.metric(spec.railProfile).spec;
    var guideY = spec.railProfileY == spec.railProfile ? guide : LinearRailBlock.metric(spec.railProfileY).spec;
    if (spec.yBlockSpacing > 0
      && spec.yBlockSpacing < guideY.blockLength + 3) {
      throw "Y guide blocks need physical separation";
    }
    railMargin = Math.max(Math.max(Math.max(80, Math.max(frame.size / 2 + 66, 89)),
      guide.railEndMargin + guide.blockLength / 2 + 20),
      guideY.railEndMargin + guideY.blockLength / 2 + spec.yBlockSpacing / 2 + 20);
    GantryLayout.buildStructure(this, headDepth, headRadius);
  }

  function drawing(role:String):String return drawingNamespace + "-" + role.toUpperCase();

  public function cableChainEnd(axis:String, position:Float):AssemblyFrame {
    for (binding in cableChainBindings) {
      if (binding.axis == axis) {
        var chain = binding.chain;
        return AssemblyFrames.compose(binding.pose, chain.movingFrame(position + binding.positionOffset));
      }
    }
    throw "No cable chain for axis " + axis;
  }

  public function cableChainGeometry(axis:String, position:Float):cadkit.modeling.Part {
    for (binding in cableChainBindings) {
      if (binding.axis
        == axis) {
        return binding.chain.geometryAt(position + binding.positionOffset);
      }
    }
    throw "No cable chain for axis " + axis;
  }

  public function rackMountFor(axis:AxisSpec, rack:MachineComponent, fixed:String):machinekit.assembly.RackMount {
    var mount = rackMounts.get(fixed);
    if (mount == null) throw 'Axis ${axis.id} has no built rack mount on $fixed';
    return mount;
  }
}
