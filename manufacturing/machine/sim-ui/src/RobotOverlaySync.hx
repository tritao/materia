package materia.machine.sim.ui;

import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.machine.sim.ui.RobotViewportOverlayLayer.RobotAnnotationVisibility;
import materia.machine.sim.ui.ViewportRobotAnnotations.ViewportRobotAnnotation;

/** Inputs describing the robot link/sensor overlay state to synchronize onto a scene. */
typedef RobotOverlaySyncOptions = {
  final doc:MachineDocumentSurface;
  final sensors:SensorConfiguration;
  final visualRevision:Int;
  final active:Bool;
  final frame:Null<ApplicationPresentationSnapshot>;
  final requested:Bool;
  final annotations:RobotAnnotationVisibility;
  final annotationKey:String;
}

/** One host's synchronization of robot link and sensor annotations onto its scene. */
class RobotOverlaySync {
  static final HOST_KEY = ExtensionKey<RobotOverlaySync>("machine.simulation.robot-overlay",
    raw -> raw as? RobotOverlaySync);

  var previewedKey:String = "";
  var preview:Array<ViewportRobotAnnotation> = [];

  public function new() {}

  public static function of(host:WorkbenchHost):RobotOverlaySync
    return host.extensions.getOrCreate(HOST_KEY, () -> RobotOverlaySync());

  /** Synchronizes the scene's `RobotViewportOverlayLayer`. Returns true if its key changed. */
  public function sync(scene:SceneSurface, options:RobotOverlaySyncOptions):Bool {
    if (!options.requested) {
      final existing = RobotViewportOverlayLayer.existing(scene);
      if (existing == null) return false;
      final previousKey = existing.key();
      existing.sync(false, [], null, "");
      return existing.key() != previousKey;
    }
    final doc = options.doc;
    final sensors = options.sensors;
    final active = options.active;
    final frame = options.frame;
    final previewKey = doc.generation + ":" + sensors.document.revision + ":" + options.visualRevision;
    if (previewedKey != previewKey) {
      preview = ViewportRobotAnnotations.authored(sensors,
        doc.liveAssemblyState,
        doc.assemblyUnitMetres());
      previewedKey = previewKey;
    }
    var annotationRevision = previewKey;
    if (active && frame != null) {
      annotationRevision += ":" + frame.revision;
      for (robot in frame.robots) {
        for (sensor in robot.sensors)
          annotationRevision += ":" + robot.id + ":" + sensor.sensorId + ":" + sensor.sequence;
      }
    }
    final layer = RobotViewportOverlayLayer.forScene(scene);
    final previousKey = layer.key();
    final robots = active && frame != null
      ? ViewportRobotAnnotations.measured(frame.robots, preview) : preview;
    layer.sync(true, robots, options.annotations, annotationRevision + ":" + options.annotationKey);
    return layer.key() != previousKey;
  }
}
