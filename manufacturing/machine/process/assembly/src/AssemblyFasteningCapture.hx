package materia.machine.process.assembly;

import materia.machine.process.assembly.AssemblyRecipe.AssemblyCheck;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyEvidence;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyFasteningScope;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyRun;
import materia.process.screwdriving.ScrewStartBinding;
import materia.process.screwdriving.ScrewStartBinding.ScrewStartObservation;
import materia.robot.manipulation.FasteningEvidence;
import materia.robot.manipulation.FasteningEvidence.FasteningAcquisition;
import materia.robot.manipulation.FasteningPhase;
import materia.robot.manipulation.FasteningRetentionEvidence;
import materia.robot.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;

/**
 * Passive recipe-bound collection through drive stop and tool withdrawal.
 * The tool owner supplies every frame; this adapter never commands the tool,
 * changes acceptance limits or infers completion from mission success.
 */
class AssemblyFasteningCapture {
  final generation:Int;
  final check:AssemblyCheck;
  public final fastenerId:String;
  public final requiresMeasuredStart:Bool;
  var drive:Null<FasteningEvidence> = null;
  var retention:Null<FasteningRetentionEvidence> = null;
  var start:Null<ScrewStartObservation> = null;
  var refusal:Null<String> = null;
  var rejectingDrive:Null<FasteningAcquisition> = null;
  var rejectingWithdrawal:Null<FasteningRetentionAcquisition> = null;
  public var phase:FasteningPhase {
    get {
      if (failure != null) return Failed;
      final retained = retention;
      if (retained != null) return retained.phase;
      final acquired = drive;
      return acquired?.phase ?? Rundown;
    }
  }
  public var failure:Null<String> {
    get {
      if (refusal != null) return refusal;
      if (run.generation != generation) return "Assembly rework invalidated this fastening capture";
      final retained = retention;
      if (retained != null && retained.failure != null) return retained.failure;
      final acquired = drive;
      return acquired?.failure;
    }
  }

  public function new(final run:AssemblyRun, public final operationId:String, checkId:String) {
    if (run == null || run.mode == "walkthrough")
      throw "Acquired fastening needs a simulation or physical assembly run";
    generation = run.generation;
    final ready = [for (op in run.ready()) if (op.id == operationId) op];
    if (ready.length != 1) throw "Fastening capture needs a ready, incomplete assembly operation";
    final checks = [for (item in ready[0].checks) if (item.id == checkId) item];
    if (checks.length != 1) throw "Fastening capture needs an identified recipe check";
    check = checks[0];
    fastenerId = check.subject;
    requiresMeasuredStart = check.fasteningLeadInM != null;
    if (check.kind != "fastener" || check.fasteningPolicy == null || check.fasteningTorqueSource == null
      || (check.fasteningScope == Installed && check.fasteningRetention == null)) {
      throw "Fastening capture needs authored joint, torque and withdrawal qualifications";
    }
  }

  /**
   * Invalidates this capture without commanding its tool owner. Reset and
   * observation-transport faults cannot leave a reusable accepted capture.
   */
  public function refuse(reason:String, ?sample:FasteningRetentionAcquisition):FasteningPhase {
    if (failure != null) return Failed;
    if (reason == null || reason.trim() == "") throw "Capture refusal needs a reason";
    if (sample != null && sample.acquisition != null && sample.acquisition.observation != null) {
      final acquired = drive;
      if (acquired != null && acquired.phase == Complete && sample.withdrawal != null)
        rejectingWithdrawal = FasteningRetentionEvidence.copy(sample);
      else rejectingDrive = FasteningEvidence.copy(sample.acquisition);
    }
    refusal = reason;
    return Failed;
  }

  /**
   * Call once for each new owner acquisition, starting at the first drive
   * frame. Supply measured start geometry only with that first frame when the
   * recipe requires it. Never skip the interval between stopping and retreat.
   */
  public function observe(sample:Null<FasteningRetentionAcquisition>,
      ?measuredStart:ScrewStartObservation):FasteningPhase {
    if (phase == Failed || phase == Complete) return phase;
    if (sample == null || sample.acquisition == null) {
      refusal = "Fastening acquisition unavailable";
      return Failed;
    }
    if (drive == null) {
      try {
        final policy = AssemblyRecipe.boundFasteningPolicy(check, measuredStart, sample.acquisition);
        final torqueSource = check.fasteningTorqueSource;
        if (torqueSource == null) throw "Fastening capture lost its torque source";
        start = measuredStart == null ? null : ScrewStartBinding.copy(measuredStart);
        drive = FasteningEvidence(policy, check.subject, torqueSource, run.mode);
      } catch (error:Exception) {
        if (sample.acquisition.observation != null) rejectingDrive = FasteningEvidence.copy(sample.acquisition);
        refusal = '$error';
        return Failed;
      }
    } else if (measuredStart != null) {
      refusal = "Measured fastening start may only bind the first acquisition";
      return Failed;
    }
    final acquired = drive;
    if (acquired == null) throw "Fastening capture lost its drive gate";
    if (acquired.phase != Complete) {
      if (acquired.observe(sample.acquisition) == Failed) {
        if (sample.acquisition.observation != null) rejectingDrive = FasteningEvidence.copy(sample.acquisition);
        return Failed;
      }
      if (acquired.phase == Complete && check.fasteningScope == Installed) {
        final policy = check.fasteningRetention;
        if (policy == null) throw "Installed fastening lost its withdrawal qualification";
        retention = FasteningRetentionEvidence(acquired, policy.toolId, policy.minimumClearanceM);
      }
    } else {
      final retained = retention;
      if (retained == null) throw "Installed fastening lost its continuous withdrawal gate";
      if (retained.observe(sample) == Failed) {
        if (sample.withdrawal != null && sample.acquisition.observation != null)
          rejectingWithdrawal = FasteningRetentionEvidence.copy(sample);
      }
    }
    return phase;
  }

  public function driveAcquisitions():Array<FasteningAcquisition> {
    final acquired = drive;
    return acquired?.snapshot() ?? [];
  }

  public function withdrawalAcquisitions():Array<FasteningRetentionAcquisition> {
    final retained = retention;
    return retained?.snapshot() ?? [];
  }

  public function rejectedDriveAcquisition():Null<FasteningAcquisition>
    return rejectingDrive == null ? null : FasteningEvidence.copy(rejectingDrive);

  public function rejectedWithdrawalAcquisition():Null<FasteningRetentionAcquisition>
    return rejectingWithdrawal == null ? null : FasteningRetentionEvidence.copy(rejectingWithdrawal);

  public function evidence():AssemblyEvidence {
    if (phase != Complete) throw 'Fastening capture is not accepted: $failure';
    return {
      checkId: check.id,
      passed: true,
      fasteningStart: start == null ? null : ScrewStartBinding.copy(start),
      fasteningAcquisitions: driveAcquisitions(),
      fasteningRetentionAcquisitions: check.fasteningScope == Installed ? withdrawalAcquisitions() : null
    };
  }

  /**
   * Other operation checks remain mandatory; completion replays every trace
   * against the run's immutable recipe before recording the whole operation.
   */
  public function complete(?otherChecks:Array<AssemblyEvidence>):Void {
    final records = otherChecks?.copy() ?? [];
    records.push(evidence());
    run.complete(operationId, run.mode, records);
  }
}
