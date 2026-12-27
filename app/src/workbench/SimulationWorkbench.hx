package app.workbench;

import app.Main.ReferenceEditorApp;
import app.editor.commands.SimulationCommands;
import app.editor.machine.HumanWorkerKind;
import app.editor.machine.SensorPanel;
import app.simulation.LaserProfileSessionProvider;
import app.simulation.WorkforceSessionProvider;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.text.Text;
import processkit.session.MissionSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SimulatedToolsSessionProvider;

/** Built-in Simulation workbench: robots, tools, missions, laser profiles, and workforce orchestration. */
class SimulationWorkbench {
  public static function create():Workbench {
    return new DeclaredWorkbench(new WorkbenchDescriptor("simulation", "Simulation", Simulation,
      "Run the scene's machines, robots and workers", true, [
        "sim.play",
        "sim.preview",
        "sim.pause",
        "sim.toggle",
        "sim.step",
        "sim.stop",
        "sim.reset",
        "sim.rebuild",
        "sim.retry-mission",
        "sim.emergency-stop",
        "scene.create-worker",
        "scene.worker-add-step",
        "scene.worker-remove-step",
        "scene.worker-step-up",
        "scene.worker-step-down"
      ], [
        Cad,
        Assembly
      ]), SimulationCommands.register, [new HumanWorkerKind()], [
        new RobotMotionSessionProvider(),
        new SimulatedToolsSessionProvider(),
        new MissionSessionProvider(),
        new LaserProfileSessionProvider(),
        new WorkforceSessionProvider()
      ], [
        new DockPanelDescriptor("inspection-camera", "Inspection camera", true, true, IconName.Inspect),
        new DockPanelDescriptor("sensors", "Sensors", false, true, IconName.Radar),
        new DockPanelDescriptor("telemetry", "Telemetry", true, true, IconName.Activity),
        new DockPanelDescriptor("mission", "Mission", true, true, IconName.Activity)
      ], (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("inspection-camera", _ -> host.inspectionCamera.build(host)));
          contents.push(DockPanelContent.observing("sensors",
            context -> host.scene.part == null ? SensorPanel.build(host, context)
            : new Text("Sensor editing is available in scene documents.")));
          contents.push(DockPanelContent.observing("telemetry",
            _ -> host.telemetry.build(host.currentFramePresentation,
            host.appearance.theme.tokens.surface,
            host.appearance.theme.tokens.textSecondary,
            host.simulation)));
          contents.push(DockPanelContent.observing("mission",
            _ -> host.missionPanel.build(host.missionController, host.appearance.theme.tokens, () -> {
              host.workspace.open("cnc", "inspector");
              host.workspace.activate("cnc");
              host.invalidateView();
            })));
        }
      });
  }
}
