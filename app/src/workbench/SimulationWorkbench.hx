package app.workbench;

import app.Main.ReferenceEditorApp;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import app.editor.HierarchyPanel;
import app.editor.commands.SimulationCommands;
import app.workbench.WorkbenchCapabilities.SessionProviderCapability;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import humankit.sim.WorkforceSessionProvider;
import humankit.ui.HumanWorkerKind;
import machinekit.process.perception.LaserProfileSessionProvider;
import machinekit.ui.MachineControlPanel;
import machinekit.ui.MissionPanel;
import machinekit.ui.SensorPanel;
import machinekit.ui.TelemetryPanel;
import processkit.session.MissionSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SimulatedToolsSessionProvider;

/** Built-in Simulation workbench: robots, tools, missions, laser profiles, and workforce orchestration. */
class SimulationWorkbench {
  static final workerKind = HumanWorkerKind();

  /** Returns the per-host `MachineControlPanel`, creating and attaching its machine extensions on first access. */
  public static function machineControlPanel(host:WorkbenchHost):MachineControlPanel {
    return host.extensions.getOrCreate(MachineControlPanel.HOST_KEY, () -> {
      final panel = MachineControlPanel();
      panel.attachExtension(CncWorkbench.hobberCupControls());
      return panel;
    });
  }

  /** Returns the per-host `MachineControlPanel` if it has already been created, without allocating one. */
  public static function existingMachineControlPanel(host:WorkbenchHost):Null<MachineControlPanel>
    return host.extensions.get(MachineControlPanel.HOST_KEY);

  public static function create():Workbench {
    var telemetry:Null<TelemetryPanel> = null;
    final sensorPanel = SensorPanel();
    return DeclaredWorkbench(WorkbenchDescriptor("simulation", "Simulation", Simulation,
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
      ]), SimulationCommands.register, {kinds: [workerKind],
      capabilities: [
        SessionProviderCapability([
          RobotMotionSessionProvider(),
          SimulatedToolsSessionProvider(),
          MissionSessionProvider(),
          LaserProfileSessionProvider(),
          WorkforceSessionProvider()
        ])
      ],
      panels: [
        DockPanelDescriptor("machine-control", "Machine", true, true, IconName.Settings),
        DockPanelDescriptor("inspection-camera", "Inspection camera", true, true, IconName.Inspect),
        DockPanelDescriptor("sensors", "Sensors", false, true, IconName.Radar),
        DockPanelDescriptor("telemetry", "Telemetry", true, true, IconName.Activity),
        DockPanelDescriptor("mission", "Mission", true, true, IconName.Activity)
      ],
      registerPanels: (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("machine-control",
            context -> host.kinematicPreview != null ? machinePreviewLock(host, context)
            : machineControlPanel(host).build(host, context)));
          contents.push(DockPanelContent.observing("inspection-camera", _ -> host.inspectionCamera.build(host)));
          contents.push(DockPanelContent.observing("sensors",
            context -> host.scene.part == null ? sensorPanel.build(host, context)
            : Text("Sensor editing is available in scene documents.")));
          contents.push(DockPanelContent.observing("telemetry", _ -> {
            var active = telemetry;
            if (active == null) {
              active = TelemetryPanel(host.session.demoContent);
              telemetry = active;
            }
            return active.build(host.currentFramePresentation,
              host.appearance.theme.tokens.surface,
              host.appearance.theme.tokens.textSecondary,
              host.simulation);
          }));
          contents.push(DockPanelContent.observing("mission",
            _ -> MissionPanel.of(host).build(host.missionController, host.appearance.theme.tokens, () -> {
              host.workspace.open("cnc", "inspector");
              host.workspace.activate("cnc");
              host.invalidateView();
            })));
        }
      },
        viewportHudLayers: (host, availableWidth) -> {
      if (host is ReferenceEditorApp && host.mode == EditorMode.Simulate && host.inspectionCamera.overlay) {
        final cameraWidth = Math.min(480.0, Math.max(260.0, availableWidth > 0 ? availableWidth * 0.4 : 360));
        final cameraLayer = EditorStyles.fillStyle();
        cameraLayer.padding = Insets(0, 54, 0, 10);
        final passThrough = RootModifier();
        passThrough.hitTestSelf = false;
        return [
          StackChild("inspection-camera-overlay",
            passThrough.modify(Column([
              Keyed("camera",
                SizedBox(host.inspectionCamera.build(host, true), LayoutAxis.grow(), LayoutAxis.grow(0, 320)))
            ], cameraLayer)),
            Math.max(10, (availableWidth > 0 ? availableWidth : 400) - cameraWidth - 10),
            0,
            3,
            LayoutAxis.fixed(cameraWidth),
            LayoutAxis.grow())
        ];
      }
      return [];
    },
      onDocumentChanged: host -> {
      existingMachineControlPanel(host)?.cancelGesture();
    },
      onFrameUpdate: host -> {
      if (host is ReferenceEditorApp) {
        final machineOpen = host.workspace.isOpen("machine-control");
        if (machineOpen) machineControlPanel(host).update(host);
        else existingMachineControlPanel(host)?.cancelGesture();
        existingMachineControlPanel(host)?.updateLive(host, machineOpen);
        if (host.workspace.isOpen("mission")) MissionPanel.of(host).update(host.missionController);
        if (host.workspace.isOpen("inspection-camera") || host.inspectionCamera.overlay) {
          host.inspectionCamera.update(host);
        }
      }
    },
      onPresentationTick: (host, deltaSeconds) -> {
      if (host is ReferenceEditorApp
        && (host.workspace.isOpen("inspection-camera") || host.inspectionCamera.overlay)) {
        if (host.inspectionCamera.advancePresentation(deltaSeconds)) host.invalidateView();
        host.inspectionCamera.preparePresentationFrame();
        if (!host.inspectionCamera.requestPaintPatch()) host.invalidateView();
      }
    },
      onDispose: host -> {
      if (host is ReferenceEditorApp) host.inspectionCamera.dispose();
    }
    });
  }

  static function machinePreviewLock(app:ReferenceEditorApp, context:BuildContext):View {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8.0,
      padding = Insets(12.0, 12.0, 12.0, 12.0)
    };
    return Column([
      Keyed("heading", EditorStyles.sectionHeading("MACHINE CONTROL", app.appearance.theme.tokens)),
      Keyed("reason", Text("Axis controls are locked during a geometry preview.")),
      Keyed("lock", HierarchyPanel.simulationLockHint(app, context))
    ], style);
  }
}
