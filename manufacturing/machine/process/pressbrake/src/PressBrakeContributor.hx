package materia.machine.process.pressbrake;

import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeAxis;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeBend;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeJob;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeSheet;
import materia.machine.process.pressbrake.MissionBending.MissionBendingContributor;
import materia.machine.sim.runtime.RuntimeSessionProviders;
import materia.machine.sim.runtime.SimulationProcessContributor;
import materia.process.session.MissionProcessSkill.MissionProcessSkills;
import materia.process.session.ProcessSessionOrder;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.scene.SceneObjectData;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SimulationDomainContributor.BodyFactory;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;

class PressBrakeContributor implements SimulationProcessContributor {
  public function new() {}

  public function blocksPreview(project:SimulationProjectHost):Bool
    return materializeLimits(project) || SheetBendingArtifact.sheets(project.artifactExtensions).length > 0;

  public function materializeLimits(project:SimulationProjectHost):Bool return project.machineMotion?.pressBrake
    != null;

  public function mountedStep(step:SceneArtifactMissionStep):Bool return step.kind == "bend";

  public function needsToolFrame(step:SceneArtifactMissionStep):Bool
    return SheetBendingArtifact.regrip(step)?.approach != null
      || SheetBendingArtifact.bend(step)?.clampApproach != null;

  public function body(project:SimulationProjectHost, object:SceneObjectData):Null<BodyFactory> {
    final records = [for (stock in SheetBendingArtifact.sheets(project.artifactExtensions))
      if (object.id == project.assemblySceneId(stock.occurrence)) stock];
    if (records.length == 0) return null;
    if (records.length != 1) throw "Physical sheet stock has duplicate scene records";
    return build -> {
      final context = build.context ?? throw "Missing sheet build context";
      final stock = SimulatedSheetStock(records[0], object, context, build.session, build.geometry);
      // Register immediately so a later factory failure retires this stock with the other candidate members.
      build.add(SheetStockSessionProvider.ID, stock, ProcessSessionOrder.SHEETS);
      return stock.sheet.root;
    };
  }

  public function prepare(build:SessionBuild, scene:SimulationSceneHost, document:Null<SimulationProjectHost>):Void {
    MissionProcessSkills.register(build, MissionBendingContributor());
    if (document == null) return;
    final pressAtt = RuntimeSessionProviders.attachment(document, cap -> cap as? PressBrakeJobAttachment);
    if (pressAtt != null) {
      build.put(PressBrakeSessionProvider.DECLARATIVE_JOB, toPressBrakeJob(pressAtt));
    }
  }

  public static function toPressBrakeJob(attachment:PressBrakeJobAttachment):DeclarativePressBrakeJob {
    return DeclarativePressBrakeJob(attachment.label, [
      for (a in attachment.axes) DeclarativePressBrakeAxis(a.name, a.joint, a.stage)
    ], DeclarativePressBrakeSheet(attachment.sheet.label, attachment.sheet.material, attachment.sheet.thicknessMm,
      attachment.sheet.widthMm, attachment.sheet.lengthMm, attachment.sheet.tensileMpa), [
        for (b in attachment.bends) DeclarativePressBrakeBend(b.id, b.label, b.angleDeg, b.bendLengthMm,
          b.vDieOpeningMm, b.punchRadiusMm, b.backgaugeXMm, b.backgaugeRMm, b.ramStrokeMm, b.bendSpeedMmS,
          b.dwellS, b.requiredTonnageT)
      ]);
  }
}
