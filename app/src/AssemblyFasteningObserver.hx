package app;

import haxe.Int64;
import machinekit.assembly.AssemblyFasteningCapture;
import processkit.screwdriving.ScrewStartBinding.ScrewStartObservation;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import robotkit.runtime.SimulationStepObserver;

/** Samples after the tool owner's physics observer, independently of mission
 * progress and display presentation. All callbacks read the existing owner.
 */
class AssemblyFasteningObserver implements SimulationStepObserver {
  public final capture:AssemblyFasteningCapture;
  final read:Void->Null<FasteningRetentionAcquisition>;
  final readStart:Void->Null<ScrewStartObservation>;
  final frame:Void->{sequence:String,timeSeconds:Float};
  final driveStarted:Void->Bool;
  var started:Bool = false;
  var closed:Bool = false;

  public function new(capture:AssemblyFasteningCapture,read:Void->Null<FasteningRetentionAcquisition>,
      readStart:Void->Null<ScrewStartObservation>,frame:Void->{sequence:String,timeSeconds:Float},driveStarted:Void->Bool) {
    if (capture==null || read==null || readStart==null || frame==null || driveStarted==null)
      throw "Assembly fastening observer needs a capture and owner-frame readers";
    this.capture=capture;this.read=read;this.readStart=readStart;this.frame=frame;this.driveStarted=driveStarted;
  }

  public function afterSimulationStep(_sourceTimestampNs:Int64):Void {
    if (closed || capture.phase==Complete || capture.phase==Failed) return;
    var sample:Null<FasteningRetentionAcquisition> = null;
    try {
      var active=driveStarted();
      if (!started && !active) return;
      if (started && !active) {capture.refuse("Started assembly fastening lost its owner cycle");return;}
      sample=read();
      if (sample==null) {
        capture.refuse("Started assembly fastening lost its owner acquisition");
        return;
      }
      var acquisition=sample.acquisition;
      if (acquisition==null || acquisition.observation==null) {capture.observe(sample);return;}
      if (acquisition.observation.fastenerId!=capture.fastenerId) {
        capture.refuse("Assembly fastening owner changed fastener before acceptance",sample);
        return;
      }
      var current=frame();
      if (current==null || acquisition.sequence!=current.sequence || acquisition.observation.timeSeconds!=current.timeSeconds) {
        capture.refuse("Assembly fastening acquisition differs from the current physics frame",sample);return;
      }
      var measuredStart=(!started && capture.requiresMeasuredStart) ? readStart() : null;
      capture.observe(sample,measuredStart);started=true;
    } catch (error:Dynamic) {
      // Evidence is passive: preserve a refusal while the existing owner
      // performs its bounded braking, rather than throwing out of its tick.
      capture.refuse('Assembly fastening acquisition failed: ${Std.string(error)}',sample);
    }
  }

  public function close(reason:String):Void {
    if (closed) return;
    closed=true;capture.refuse(reason);
  }
}
