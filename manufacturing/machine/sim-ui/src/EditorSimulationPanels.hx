package materia.machine.sim.ui;

import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import app.core.workbench.ForwardingWorkbenchHost;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.machine.sim.ui.MachineControlPanel.MachineControlHost;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.machine.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.machine.sim.ui.SensorPanel.SensorPanelHost;
import materia.machine.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.sim.SimulationFidelity;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;
import std.Observable;

/** A workbench host, with the host's simulation services, as the machine control panel sees it. */
class EditorMachineControlHost extends ForwardingWorkbenchHost implements MachineControlHost implements Observable {
  public function new(host:WorkbenchHost, final service:MachineSimulationHostService) {
    super(host);
  }

  public var machineSession:MachineDocumentSurface {
    get return service.machineDocument;
  }
  public var machineSimulation:MachineSimulationSurface {
    get return service.machineSimulation;
  }

  public function beginAssemblyJointEdit(jointId:String):JointEditHandle
    return service.machineDocument.beginAssemblyJointEdit(jointId);
}

/** A workbench host, with the host's simulation services, as the sensor panel sees it. */
class EditorSensorPanelHost extends ForwardingWorkbenchHost implements SensorPanelHost implements Observable {
  public function new(host:WorkbenchHost, final service:MachineSimulationHostService,
      final transport:SimulationTransportHost) {
    super(host);
  }

  public var machineSession:MachineDocumentSurface {
    get return service.machineDocument;
  }
  public var machineSimulation:MachineSimulationSurface {
    get return service.machineSimulation;
  }
  public var previewFidelity:SimulationFidelity {
    get return transport.previewFidelity;
    set(level) return transport.previewFidelity = level;
  }
  public var previewTransport:Null<GeometryPreviewTransport> {
    get return transport.previewTransport;
  }

  public function previewBlockFor(level:SimulationFidelity):Null<String> return transport.previewBlock(level);
  public function activeFidelityLabel():String return service.simulation.fidelityLabel();
  public function kinematicPreviewState():Null<FidelityPreviewCursorState> return service.previewCursor();
  public function kinematicPreviewStockTime():Float return service.previewStockTime();
  public function scriptOwnership():Null<ScriptOwnershipSurface> return service.scriptOwnership();
  public function isSimulationPending():Bool return transport.isSimulationPending();
  public function sensorPresentation():Null<SensorPresentationSnapshot> return service.sensorPresentation();
  public function simulatedCameraProblems():Array<String> return service.simulatedCameraProblems();
  public function simulatedCameraStatus(id:String):String return service.simulatedCameraStatus(id);
  public function reloadScript():Void service.reloadScript();
  public function refreshScriptMaterialization(message:String):Void service.refreshScriptMaterialization(message);
}
