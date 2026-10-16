package processkit.simulation;

import processkit.screwdriving.*;

/** Keeps one runner/output contract across a physical pickup/entry and a
 * clocked process continuation. Physics advances only outside that process.
 */
class ProcessScrewdriverHandoff implements ScrewdriverOutputs implements ScrewdriverFeedback {
  final driver:SimulatedScrewdriver;
  final physical:ScrewdriverOutputs;
  final advancePhysics:Float->Void;
  var requestedStart=false;
  public var process(default,null):Null<ClockedTighteningProcess>;
  public function new(driver:SimulatedScrewdriver,physical:ScrewdriverOutputs,advancePhysics:Float->Void) {
    if (driver==null || physical==null || advancePhysics==null) throw "Process handoff needs one physical owner and its clock";
    this.driver=driver;this.physical=physical;this.advancePhysics=advancePhysics;
  }
  public function selectProgram(slot:Int):Void {
    if (process!=null) {
      if (process.reading().vacuum) throw "Release the outstanding process before selecting another screw";
      process=null;
    }
    requestedStart=false;physical.selectProgram(slot);
  }
  public function start(on:Bool):Void {
    requestedStart=on;
    if (process!=null) process.start(on);else physical.start(false);
  }
  public function reverse(on:Bool):Void {
    if (process!=null) process.reverse(on);
    else {if (on) throw "Planning handoff backout needs its recovery primitive";physical.reverse(false);}
  }
  public function vacuum(on:Bool):Void {
    if (process!=null) process.vacuum(on);else physical.vacuum(on);
  }
  public function update(dt:Float):Void {
    if (!Math.isFinite(dt) || dt<=0) throw "Process handoff needs positive finite elapsed time";
    // The modeled release/withdrawal remains in planning fidelity too. The
    // contact owner explicitly maps its tool configuration before the next slot.
    if (process!=null) process.update(dt);
    else {
      advancePhysics(dt);
      if (requestedStart && process==null) {
        process=driver.continueProcess();process.start(true);
      }
    }
  }
  public function reading():ScrewdriverReading return process==null ? driver.reading() : process.reading();
  public function driveRequested():Bool return requestedStart;
}
