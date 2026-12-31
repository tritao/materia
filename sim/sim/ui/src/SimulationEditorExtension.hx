package materia.sim.ui;

import app.core.ui.SceneSurface;
import app.core.ui.SimulatedSceneSurface;
import app.core.ui.SimulationViewSettings;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.settings.SettingDefinition.SettingOptions;
import haxeon.ui.settings.SettingsRegistry;
import materia.sim.runtime.SceneCollision.SceneCollisionSource;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** The `simulation` workbench, its settings, and the scene's simulation surface. */
class SimulationEditorExtension implements EditorExtension {
  public static inline final COLLISION_DETAILS:String = SimulationViewSettings.COLLISION_DETAILS;
  public static inline final SENSOR_MOUNTS:String = SimulationViewSettings.SENSOR_MOUNTS;
  public static inline final SENSOR_READINGS:String = SimulationViewSettings.SENSOR_READINGS;
  public static inline final LINK_FRAMES:String = SimulationViewSettings.LINK_FRAMES;
  public static inline final ANNOTATIONS_THROUGH_GEOMETRY:String = SimulationViewSettings.ANNOTATIONS_THROUGH_GEOMETRY;
  /** Master visibility of viewport inspection aids and live mission overlays. */
  public static inline final SIMULATION_OVERLAYS:String = SimulationViewSettings.SIMULATION_OVERLAYS;
  /** Whether the viewport tints and joins objects that collide or come near while editing (COLLISION.md CL8b). */
  public static inline final COLLISIONS_VISIBLE:String = SimulationViewSettings.COLLISIONS_VISIBLE;
  /** How close two objects count as near, in millimetres. */
  public static inline final COLLISION_NEAR:String = SimulationViewSettings.COLLISION_NEAR;

  public static function defineSettings(registry:SettingsRegistry):Void {
    final overlays = SettingOptions {
      label = "Show Viewport Overlays",
      tooltip = "Show enabled inspection annotations and live mission overlays."
    };
    registry.define(SIMULATION_OVERLAYS, PropertyType.Bool, PropertyValue.Bool(true), overlays);
    for (entry in [
      {
        path: COLLISION_DETAILS,
        label: "Collision details",
        tooltip: "Show closest-point markers for all collision and proximity pairs; selection reveals related pairs automatically."
      },
      {
        path: SENSOR_MOUNTS,
        label: "Sensors",
        tooltip: "Show all sensor mounts; the inspected sensor is shown automatically."
      },
      {path: SENSOR_READINGS, label: "Sensor readings", tooltip: "Show available sensor readings in the viewport."},
      {path: LINK_FRAMES, label: "Link frames", tooltip: "Show robot link origins and orientation axes."},
      {
        path: ANNOTATIONS_THROUGH_GEOMETRY,
        label: "Show annotations through geometry",
        tooltip: "Reveal inspection aids hidden behind machine geometry."
      }
    ]) {
      final option = SettingOptions {label = entry.label, tooltip = entry.tooltip};
      registry.define(entry.path, PropertyType.Bool, PropertyValue.Bool(false), option);
    }
    final collisions = SettingOptions {
      label = "Show Collisions",
      tooltip =
        "While editing, tint objects that collide red and objects nearer than the near distance amber, and join their closest points."
    };
    registry.define(COLLISIONS_VISIBLE, PropertyType.Bool, PropertyValue.Bool(true), collisions);
    final near = SettingOptions {
      label = "Near Distance",
      tooltip = "Objects closer than this are shown as near.",
      minimum = 0.0,
      maximum = 1000.0,
      step = 1.0,
      unit = "mm"
    };
    registry.define(COLLISION_NEAR, PropertyType.Float, PropertyValue.Float(10.0), near);
  }

  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.sim.ui", displayName: "Simulation");

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("simulation",
    contributed -> SimulationWorkbench.create(contributed))
    .withSettingsContributor(defineSettings);

  /** Lets the simulation and the collision checks read an authored scene. */
  public function onSceneInit(scene:SceneSurface):Void {
    final authored = scene as? SimulatedSceneSurface;
    if (authored == null) return;
    final simulated = EditorSceneSimulationHost(authored);
    scene.extensions.set<SimulationSceneHost>(SimulationHostServices.SCENE, simulated);
    scene.extensions.set<SceneCollisionSource>(SimulationHostServices.COLLISION, simulated);
  }

  /** Ensures the per-host simulation state that a runtime's extension drives. */
  public function onHostInit(host:WorkbenchHost):Void
    _ = host.extensions.getOrCreate(SimulationHostServices.STATE, () -> SimulationHostState());
}
