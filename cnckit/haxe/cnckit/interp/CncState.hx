package cnckit.interp;

import toolpathkit.geometry.Point3;
import toolpathkit.path.Provenance;

/** Modal state. A block is committed only after its interpretation succeeds. */
class CncState {
  public final start:Point3;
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
  /** Last commanded A index, degrees. */
  public var rotary:Float = 0.0;
  public var ended:Bool = false;

  public function new(start:Point3) {
    this.start = start;
    position = [start.x, start.y, start.z];
  }

  public function copy():CncState {
    var result = new CncState(start);
    result.metric = metric;
    result.absolute = absolute;
    result.wcs = wcs;
    result.toolLength = toolLength;
    result.feedCommand = feedCommand;
    result.spindleSpeed = spindleSpeed;
    result.spindleDirection = spindleDirection;
    result.coolantMist = coolantMist;
    result.coolantFlood = coolantFlood;
    result.selectedTool = selectedTool;
    result.motionMode = motionMode;
    result.activeTool = activeTool;
    result.cutterSide = cutterSide;
    result.plane = plane;
    result.cycleCode = cycleCode;
    result.cycleDepth = cycleDepth;
    result.cycleR = cycleR;
    result.cycleQ = cycleQ;
    result.cycleP = cycleP;
    result.cycleInitialZ = cycleInitialZ;
    result.cycleSpan = cycleSpan;
    result.retractToInitial = retractToInitial;
    result.blendTolerance = blendTolerance;
    result.position = position.copy();
    result.rotary = rotary;
    result.ended = ended;
    return result;
  }
}
