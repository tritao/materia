package materia.cnc.interp;

import materia.spatial.Vec3;
import materia.toolpath.path.Provenance;

/** Modal state. A block is committed only after its interpretation succeeds. */
class CncState {
  public var metric:Bool = true;
  public var absolute:Bool = true;
  public var wcs:Int = 54;
  public var toolLength:Float = 0.0;
  public var feedCommand:Float = Math.NaN;
  public var spindleSpeed:Float = 0.0;
  public var spindleDirection:Int = 0;
  public var coolantMist:Bool = false;
  public var coolantFlood:Bool = false;
  public var selectedTool:Int = -1;
  public var activeTool:Int = -1;
  public var cutterSide:Int = 0;
  public var motionMode:Int = -1;
  public var plane:Int = 17;
  public var cycleCode:Int = 0;
  public var cycleDepth:Float = Math.NaN;
  public var cycleR:Float = Math.NaN;
  public var cycleQ:Float = Math.NaN;
  public var cycleP:Float = Math.NaN;
  public var cycleInitialZ:Float = Math.NaN;
  public var cycleSpan:Null<Provenance> = null;
  public var retractToInitial:Bool = true;
  public var blendTolerance:Float = 0.0;
  public var position:Array<Float>;
  /** Last commanded A, B and C indexes, degrees. */
  public var rotary:Array<Float> = [0.0, 0.0, 0.0];
  public var ended:Bool = false;

  public function new(public final start:Vec3) {
    position = [start.x, start.y, start.z];
  }

  public function copy():CncState {
    final result = CncState(start) {
      metric,
      absolute,
      wcs,
      toolLength,
      feedCommand,
      spindleSpeed,
      spindleDirection,
      coolantMist,
      coolantFlood,
      selectedTool,
      motionMode,
      activeTool,
      cutterSide,
      plane,
      cycleCode,
      cycleDepth,
      cycleR,
      cycleQ,
      cycleP,
      cycleInitialZ,
      cycleSpan,
      retractToInitial,
      blendTolerance,
      position = position.copy(),
      rotary = rotary.copy(),
      ended
    };
    return result;
  }
}
