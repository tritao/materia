package app.workbench;

import app.EditorApp;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import materia.human.ui.HumanLaunchContributor;
import materia.machine.ui.CncWorkbench;
import materia.machine.ui.ProcessJobCapabilities.CncJobCapability;
import materia.sim.blueprint.ui.AssemblyWorkbench;
import materia.sim.blueprint.ui.ProjectVariantModel;
import materia.sim.ui.MissionController;
import materia.sim.ui.SimulationWorkbench;

/** The domain launch actions that run against the editor. */
class EditorPanelHosts {
  /** Registers the hardware the machine panels can drive; the editor calls it before it builds anything. */
  public static function registerHardwareDrivers():Void CncWorkbench.registerHardwareDrivers();

  /** The mission monitor of one document. */
  public static function createMissionController(session:ProjectDocumentSession, simulation:ApplicationSimulation,
      invalidate:() -> Void, select:(String) -> Void):MissionController
    return MissionController(session.surfaces.machine, simulation, invalidate, select, CncJobCapability.of);

  /** Ends a joint drag in the machine panel, when the panel has one. */
  public static function commitMachineGesture(host:EditorApp):Void
    SimulationWorkbench.existingMachineControlPanel(host)?.commitGesture();

  public function new(final app:EditorApp) {}

  public var designVariantModel:ProjectVariantModel {
    get return AssemblyWorkbench.designVariantModel(app);
  }

  /** Shows an animated glTF character walking around the origin; it is not saved. */
  public function enableCharacterPreview(path:String, ?clipName:String, ?propPath:String,
      ?route:Array<Array<Float>>, ?reachTarget:Array<Float>, ?reachClip:String):Void
    HumanLaunchContributor.enableCharacterPreview(app, path, {
      clipName: clipName,
      propPath: propPath,
      route: route,
      reachTarget: reachTarget,
      reachClip: reachClip
    });

  public function hasCharacterPreview():Bool return HumanLaunchContributor.hasCharacterPreview(app);
}
