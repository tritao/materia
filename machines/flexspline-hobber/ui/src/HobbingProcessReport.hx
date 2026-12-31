package hobber.ui;

import haxeon.ui.core.View;
import hobber.session.HobbingProgramPlayer;
import hobber.session.HobbingSessionProvider;
import materia.machine.sim.ui.MachineSimulationSurface.MachineProcessReport;
import materia.sim.runtime.SessionMembers;

/** `MachineProcessReport` presenting live gear-hobbing telemetry and inspection metrics inside `CncPanel`. */
class HobbingProcessReport implements MachineProcessReport {
  final report = HobbingReportData();
  final nextReport = HobbingReportData();

  public function new() {}

  public function update(members:SessionMembers):Bool {
    final player = HobbingSessionProvider.player(members);
    if (player == null) return false;
    populate(player, nextReport);
    final mask = std.Diff.mask(report.telemetry, nextReport.telemetry);
    if (report.measurement != nextReport.measurement) report.measurement = nextReport.measurement;
    if (mask != 0) report.telemetry = nextReport.telemetry;
    return true;
  }

  public function build():View return HobbingGearReport(report);

  static function populate(player:HobbingProgramPlayer, data:HobbingReportData):Void {
    final stock = player.stock;
    final telemetry = data.telemetry;
    telemetry.complete = player.completed;
    telemetry.failure = player.failure;
    telemetry.status = if (player.failure != null) "Stopped" else if (player.handling != null) player.handling.phase
      else if (player.completed) "Cycle complete" else "Cutting";
    telemetry.seconds = player.elapsed;
    telemetry.syncArcsec = player.syncError * 648000 / Math.PI;
    telemetry.contacts = stock.collisions;
    telemetry.windows = stock.stream.passes;
    telemetry.poses = stock.stream.poses;
    telemetry.buffered = stock.stream.peakFrames;
    telemetry.stockKiB = Math.round(stock.maxBytes / 1024);
    telemetry.cutting = stock.forces.maxTangential;
    telemetry.radial = stock.forces.maxRadial;
    telemetry.power = stock.forces.maxPower;
    telemetry.hobTorque = stock.forces.maxHobTorque;
    telemetry.tableTorque = stock.forces.maxTableTorqueBound;
    telemetry.materialBasis = stock.forces.material.basis;
    data.measurement = stock.measurement;
    telemetry.inspectionFailure = stock.measurementFailure;
    data.telemetry = telemetry;
  }
}
