package materia.process.screwdriving.simulation;

import materia.process.screwdriving.ScrewdriverReading;

struct ScrewdriverControlState {
  public final start:Bool;
  public final reverse:Bool;
  public final vacuum:Bool;
  public final program:Float;
}
struct ScrewdriverJointState {
  public final feedPosition:Float;
  public final spindlePosition:Float;
  public final spindleSpeed:Float;
}

/** Hardware-in-loop boundary: executed controls, physical encoders and acquired process frames. */
interface SimulationScrewdriverSupply {
  function controls():ScrewdriverControlState;
  function joints():ScrewdriverJointState;
  function publish(reading:ScrewdriverReading):Void;
  function reading():ScrewdriverReading;
  function reset():Void;
  function safe():Void;
}
