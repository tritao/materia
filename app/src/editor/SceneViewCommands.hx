package app.editor;

import app.AppSettings;
import app.Main.ReferenceEditorApp;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.properties.PropertyValue;

/**
 * Viewport, lighting, grid, and nudge command registrations. Grid and lighting
 * commands change the saved settings; the editor applies them from there.
 */
class SceneViewCommands {
  public static function install(app:ReferenceEditorApp):Void {
    app.commands.register(new Command("scene.frame-selected", "Frame selected", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.frameSelected();
      app.log("Framed " + app.scene.selectedId);
    }, new Shortcut(UiKey.F), () -> !app.documents.blocked() && app.scene.items().length > 0));
    app.commands.register(new Command("scene.fit-all", "Fit all", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.fitAll();
    }, new Shortcut(UiKey.Home), () -> !app.documents.blocked() && app.perspectiveViewport != null));
    app.commands.register(new Command("scene.reset-perspective", "Reset perspective view", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.resetView();
      app.log("Perspective view reset");
    }, null, () -> !app.documents.blocked() && app.perspectiveViewport != null));
    for (view in [
      {id: "scene.view-iso", label: "View: Isometric", target: ViewportOrientationCube.ISO},
      {id: "scene.view-top", label: "View: Top", target: ViewportOrientationCube.TOP},
      {id: "scene.view-bottom", label: "View: Bottom", target: ViewportOrientationCube.BOTTOM},
      {id: "scene.view-front", label: "View: Front", target: ViewportOrientationCube.FRONT},
      {id: "scene.view-back", label: "View: Back", target: ViewportOrientationCube.BACK},
      {id: "scene.view-right", label: "View: Right", target: ViewportOrientationCube.RIGHT},
      {id: "scene.view-left", label: "View: Left", target: ViewportOrientationCube.LEFT}
    ]) {
      final preset = view.target;
      app.commands.register(new Command(view.id, view.label, () -> {
        if (app.perspectiveViewport != null) app.perspectiveViewport.applyOrientationTarget(preset);
      }, null, () -> !app.documents.blocked() && app.perspectiveViewport != null));
    }
    app.commands.register(new Command("scene.toggle-orthographic", "Toggle orthographic view", () -> {
      var viewport = app.perspectiveViewport;
      if (viewport == null) return;
      viewport.toggleOrthographic();
      app.log(viewport.isOrthographic() ? "Orthographic view" : "Perspective view");
    }, null, () -> !app.documents.blocked() && app.perspectiveViewport != null,
      () -> {
      var viewport = app.perspectiveViewport;
      return viewport != null && viewport.isOrthographic();
    }));
    app.commands.register(new Command("scene.copy-view-state", "Copy view state", () -> {
      var viewport = app.perspectiveViewport;
      if (viewport == null) return;
      // Replay with app/tests/performance/haxeon.toml -- --depth-capture --state=FILE to inspect this view's depth.
      var state = viewport.viewState(), session = app.session;
      if (session.projectReference != null)
        state = ViewportState.ViewportStates.withSource(state, session.projectReference, session.projectVariant, null);
      else if (session.path != null)
        state = ViewportState.ViewportStates.withSource(state, null, null, session.path);
      app.ui.clipboard.writeText(ViewportState.ViewportStates.encode(state));
      app.log("View state copied");
    }, null, () -> !app.documents.blocked() && app.perspectiveViewport != null));
    app.commands.register(new Command("scene.toggle-cosmetic-threads", "Cosmetic Threads", () -> {
      app.preferences.store.set(AppSettings.COSMETIC_THREADS, PropertyValue.Bool(!app.cosmeticThreadsVisible));
    }, null, null, () -> app.cosmeticThreadsVisible));
    app.commands.register(new Command("scene.toggle-services", "Pipes and cables", () -> {
      app.session.architecture?.toggleServices();
      app.invalidateView();
    }, null, () -> !app.documents.blocked() && app.session.architecture?.hasServices() == true,
      () -> app.session.architecture?.servicesVisible == true));
    registerLightingPreset(app, "scene.lighting-studio", "Lighting: Studio", 0);
    registerLightingPreset(app, "scene.lighting-soft", "Lighting: Soft", 1);
    registerLightingPreset(app, "scene.lighting-contrast", "Lighting: Contrast", 2);
    registerAntialiasing(app, "scene.antialiasing-off", "Anti-aliasing: Off", 1);
    registerAntialiasing(app, "scene.antialiasing-2x", "Anti-aliasing: 2x", 2);
    registerAntialiasing(app, "scene.antialiasing-4x", "Anti-aliasing: 4x", 4);
    app.commands.register(new Command("scene.toggle-grid", "Toggle grid", () -> {
      app.preferences.store.set(AppSettings.GRID_VISIBLE, PropertyValue.Bool(!app.gridVisible));
      app.log(app.gridVisible ? "Grid enabled" : "Grid disabled");
    }, null, null, () -> app.gridVisible));
    app.commands.register(new Command("scene.toggle-simulation-overlays", "Viewport overlays", () -> {
      app.preferences.store.set(AppSettings.SIMULATION_OVERLAYS, PropertyValue.Bool(!app.simulationOverlaysVisible));
      app.log(app.simulationOverlaysVisible ? "Viewport overlays shown" : "Viewport overlays hidden");
    }, null, null, () -> app.simulationOverlaysVisible));
    for (entry in [
      {id: "scene.toggle-collision-details", label: "Collision details", setting: AppSettings.COLLISION_DETAILS},
      {id: "scene.toggle-sensors", label: "Sensors", setting: AppSettings.SENSOR_MOUNTS},
      {id: "scene.toggle-sensor-readings", label: "Sensor readings", setting: AppSettings.SENSOR_READINGS},
      {id: "scene.toggle-link-frames", label: "Link frames", setting: AppSettings.LINK_FRAMES},
      {
        id: "scene.toggle-annotations-through-geometry",
        label: "Show annotations through geometry",
        setting: AppSettings.ANNOTATIONS_THROUGH_GEOMETRY
      }
    ]) {
      var setting = entry.setting;
      app.commands.register(new Command(entry.id, entry.label, () -> {
        app.preferences.store.set(setting, PropertyValue.Bool(!app.preferences.store.getBool(setting)));
      }, null, null, () -> app.preferences.store.getBool(setting)));
    }
    app.commands.register(new Command("scene.toggle-collisions", "Toggle collisions", () -> {
      app.preferences.store.set(AppSettings.COLLISIONS_VISIBLE, PropertyValue.Bool(!app.collisionsVisible));
      app.log(app.collisionsVisible ? "Collisions shown" : "Collisions hidden");
    }, null, null, () -> app.collisionsVisible));
    app.commands.register(new Command("scene.toggle-grid-snap", "Toggle grid snapping", () -> {
      app.preferences.store.set(AppSettings.GRID_SNAP, PropertyValue.Bool(!app.gridSnapEnabled));
      app.log(app.gridSnapEnabled ? "Grid snapping enabled" : "Grid snapping disabled");
    }, null, null, () -> app.gridSnapEnabled));
    registerGridSpacing(app, "scene.grid-spacing-0.1", "Grid spacing: 0.1 m", 0.1);
    registerGridSpacing(app, "scene.grid-spacing-0.2", "Grid spacing: 0.2 m", 0.2);
    registerGridSpacing(app, "scene.grid-spacing-0.5", "Grid spacing: 0.5 m", 0.5);
    registerNudgeCommand(app, "scene.nudge-left", "Nudge left", UiKey.Left, UiModifier.empty(), -0.1, 0.0);
    registerNudgeCommand(app, "scene.nudge-right", "Nudge right", UiKey.Right, UiModifier.empty(), 0.1, 0.0);
    registerNudgeCommand(app, "scene.nudge-up", "Nudge up", UiKey.Up, UiModifier.empty(), 0.0, 0.1);
    registerNudgeCommand(app, "scene.nudge-down", "Nudge down", UiKey.Down, UiModifier.empty(), 0.0, -0.1);
    registerNudgeCommand(app, "scene.nudge-left-large", "Nudge left (large)", UiKey.Left, UiModifier.Shift, -1.0, 0.0);
    registerNudgeCommand(app,
      "scene.nudge-right-large", "Nudge right (large)", UiKey.Right, UiModifier.Shift, 1.0, 0.0);
    registerNudgeCommand(app, "scene.nudge-up-large", "Nudge up (large)", UiKey.Up, UiModifier.Shift, 0.0, 1.0);
    registerNudgeCommand(app, "scene.nudge-down-large", "Nudge down (large)", UiKey.Down, UiModifier.Shift, 0.0, -1.0);
    app.commands.register(new Command("scene.cancel-drag", "Cancel object drag", () -> {
      app.cancelActiveDrag();

    }, new Shortcut(UiKey.Escape), () -> (app.perspectiveViewport != null
      && app.perspectiveViewport.dragging()) || app.extrusionBrowser.picking || app.scene.hasActiveSketchEdit()));
  }

  static function registerGridSpacing(app:ReferenceEditorApp, id:String, label:String, spacing:Float):Void {
    app.commands.register(new Command(id, label, () -> {
      app.preferences.store.set(AppSettings.GRID_SPACING, PropertyValue.Float(spacing));
      app.log("Grid spacing set to " + spacing + " m");
    }, null, null, () -> app.gridSpacing == spacing));
  }

  static function registerLightingPreset(app:ReferenceEditorApp, id:String, label:String, preset:Int):Void {
    app.commands.register(new Command(id, label, () -> {
      app.preferences.store.set(AppSettings.LIGHTING, PropertyValue.Enum(AppSettings.LIGHTING_PRESETS[preset]));
      app.log(label);
    }, null, () -> !app.documents.blocked() && app.perspectiveViewport != null,
      () -> app.lightingPreset == preset));
  }

  static function registerAntialiasing(app:ReferenceEditorApp, id:String, label:String, samples:Int):Void {
    app.commands.register(new Command(id, label, () -> {
      app.setAntialiasing(samples);
      app.log(label);

    }, null, () -> !app.documents.blocked() && app.perspectiveViewport != null
      && app.perspectiveViewport.supportsSamples(samples), () -> app.antialiasing == samples));
  }

  static function registerNudgeCommand(app:ReferenceEditorApp,
      id:String,
      label:String,
      key:UiKey,
      modifiers:UiModifier,
      deltaX:Float,
      deltaY:Float):Void {
    app.commands.register(new Command(id, label, () -> {
      app.scene.nudgeSelected(deltaX, deltaY);

    }, new Shortcut(key,
      modifiers), () -> app.canEditObjects() && app.scene.object(app.scene.selectedId) != null));
  }

}
