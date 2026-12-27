package app.editor.machine;

import app.Main.ReferenceEditorApp;
import app.project.ScriptOwnership;
import app.simulation.ApplicationPresentationSnapshot;
import app.simulation.ApplicationSimulation;
import app.simulation.LaserProfileSessionProvider;
import app.simulation.SensorConfiguration;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.component.LiveText;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import processkit.session.AssemblyRobot;
import robotkit.core.SensorFrame;
import std.Int64;

/** Sensor dock panel and its script-owned controls. */
class SensorPanel {
  static function actionRowStyle():LayoutStyle {
    final rowStyle = ReferenceEditorApp.actionRowStyle();
    rowStyle.childGap = 6.0;
    rowStyle.rowGap = 6.0;
    return rowStyle;
  }

  static function actionColumnStyle():LayoutStyle {
    final columnStyle = ReferenceEditorApp.actionColumnStyle();
    columnStyle.childGap = 8.0;
    return columnStyle;
  }

  static function listStyle():LayoutStyle {
    return new LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
  }

  // A section heading needs air above it to read as the start of a new group.
  static function spacedHeading(app:ReferenceEditorApp, label:String):View {
    final headingStyle = new LayoutStyle {padding = new Insets(0.0, 12.0, 0.0, 0.0)};
    return app.sectionHeading(label, headingStyle);
  }

  static function buildRobotRows(app:ReferenceEditorApp, assembly:Null<materia.assembly.AssemblyDefinition>,
      ownership:Null<ScriptOwnership>, machineIds:Array<String>):Array<Keyed> {
    final sensors = app.sensors;
    final robotRows:Array<Keyed> = [];
    final worldIds = app.world.robotIds().copy();
    final configuredIds = sensors.configuredRobotIds();
    for (id in configuredIds.concat(machineIds)) {
      if (!worldIds.contains(id)) worldIds.push(id);
    }
    std.Comparison.sort(worldIds);
    for (id in worldIds) {
      final configured = configuredIds.contains(id);
      if (!configured && machineIds.contains(id)) {
        robotRows.push(new Keyed("robot:" + id, new Text(id + " · defined in the project")));
        continue;
      }
      final robotButton = new Button(id, null, () -> {
        sensors.showRobot(id);
        app.invalidateView();
      }, configured, null, configured && id == sensors.robotId);
      robotRows.push(new Keyed("robot:" + id, robotButton));
    }
    if (robotRows.length == 0) robotRows.push(new Keyed("robot-id", new Text("Robot: " + sensors.robotId)));
    if (assembly == null) {
      robotRows.push(new Keyed("add-robot",
        new Button("Add robot", null, () -> {
          sensors.addRobotConfiguration(worldIds);
          app.invalidateView();
        }, ownership == null, null, null, null, IconName.Plus, accessibilityLabel: "Add robot configuration")));
    }
    return robotRows;
  }

  static function buildDeviceRows(app:ReferenceEditorApp, assembly:Null<materia.assembly.AssemblyDefinition>,
      machineNote:String):Array<Keyed> {
    final sensors = app.sensors;
    final tokens = app.appearance.theme.tokens;
    final rows:Array<Keyed> = [];
    if (assembly != null) {
      rows.push(new Keyed("machine-sensors", new Text(machineNote, null,
        tokens.textSecondary, TextStyleOverride.text(Length.px(12.0)))));
    }
    // A reading changes with every presented frame, so each has a text of its own and the panel is not built again.
    function live(key:String, read:() -> String):Keyed {
      return new Keyed("live:" + key, new LiveText("live", () -> read(), null, tokens.textSecondary,
        TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final simulating = app.simulation.isActive();
    if (assembly != null) {
      for (declared in app.session.robotSensors) {
        rows.push(new Keyed("declared:" + declared.id,
          new Text(declared.id + " · " + declared.kind + " · defined in the project")));
        if (simulating) {
          rows.push(live("declared:" + declared.id,
            () -> declaredReading(app, declared.id, declared.kind)));
        }
      }
    }
    for (index in 0...sensors.model.sensors.length) {
      final sensor = sensors.model.sensors[index];
      // A narrow dock has no room for the kind as well, and only cameras are mount only.
      final mountOnly = SensorConfiguration.isMountOnly(sensor);
      final fullLabel = sensor.name + " · " + sensor.kind + (mountOnly ? " (mount only)" : "");
      final button = new Button(mountOnly ? sensor.name + " · mount" : fullLabel, null, () -> {
        sensors.select(index);
        app.invalidateView();
      }, null, null, index == sensors.selectedIndex, accessibilityLabel: fullLabel);
      rows.push(new Keyed("sensor:" + sensor.id, button));
      final robotId = sensors.robotId;
      if (simulating && !SensorConfiguration.isMountOnly(sensor)) {
        rows.push(live(robotId + "/" + sensor.id,
          () -> SensorReadings.latest(app.currentFramePresentation(), robotId, sensor.id, sensor.maxRange)));
      }
    }
    return rows;
  }

  static function buildDeviceActions(app:ReferenceEditorApp, assembly:Null<materia.assembly.AssemblyDefinition>,
      ownership:Null<ScriptOwnership>, editableSensors:Bool, machineNote:String):View {
    final sensors = app.sensors;
    final canAdd = ownership == null && assembly == null && editableSensors;
    function addHelp(help:String):String return assembly != null ? machineNote
      : ownership != null ? "Sensors of this scene are defined by its script"
      : !editableSensors ? "Remote robot configuration is read-only" : help;
    function addButton(key:String, label:String, kind:String, help:String):Keyed {
      final btn = new Button(label, null, () -> sensors.add(kind), canAdd, null, null, null, IconName.Plus);
      return new Keyed(key, new Tooltip(btn, new Text(addHelp(help)), placement: TooltipPlacement.Below));
    }
    return new Row([
      addButton("add-lidar", "LiDAR", "lidar", "Add a LiDAR to the selected robot"),
      addButton("add-imu", "IMU", "imu", "Add an IMU to the selected robot"),
      addButton("add-camera", "Camera mount", "camera",
        "Mark where a camera is mounted. It gives no image: only cameras a project declares do"),
      new Keyed("remove", new Button("Remove", null, () -> sensors.removeSelected(),
        ownership == null && editableSensors && sensors.selected() != null, null, null, null, IconName.Trash))
    ], actionRowStyle());
  }

  static function buildRuntimeActions(app:ReferenceEditorApp, context:BuildContext, ownership:Null<ScriptOwnership>,
      outdated:Bool):View {
    final commands = app.commands;
    // The command owns each action's enabled state, so nothing here can be pressed that the toolbar refuses.
    function commandAction(commandId:String, label:String, explanation:String,
        variant:ButtonVariant = ButtonVariant.Secondary):View {
      return new Tooltip(new CommandButton(commandId, commands, variant:, displayLabel: label), new Text(explanation),
        placement: TooltipPlacement.Below);
    }
    // The toolbar has these actions too, so here their accessible names say which panel's they are.
    function repeatedAction(commandId:String, label:String, explanation:String):View {
      final enabled = context.commandFlags(commands, commandId) & 1 != 0;
      return new Tooltip(new Button(label, null, () -> _ = commands.execute(commandId), enabled,
        accessibilityLabel: "Sensors: " + label), new Text(explanation), placement: TooltipPlacement.Below);
    }
    final applied = app.simulation.appliedRevision != 0;
    final apply = new Keyed("apply", commandAction("sim.rebuild", applied ? "Rebuild" : "Apply",
      applied ? "Rebuild the simulation with the current configuration"
      : "Build the simulation with the current configuration",
      outdated ? ButtonVariant.Primary : ButtonVariant.Secondary));
    final runtimeRows:Array<Keyed> = [];
    // The toolbar has Undo, Redo and the transport for every document; only a scripted setup, which is run and
    // overridden from this panel, repeats them here.
    if (ownership == null) {
      runtimeRows.push(new Keyed("configuration", new Row([apply], actionRowStyle())));
    }
    else {
      runtimeRows.push(new Keyed("configuration", new Row([
        new Keyed("undo",
          repeatedAction("editor.undo", "Undo", "Undo" + app.shortcutHint("editor.undo") + ": revert the last edit")),
        new Keyed("redo",
          repeatedAction("editor.redo", "Redo", "Redo" + app.shortcutHint("editor.redo") + ": repeat the undone edit")),
        apply
      ], actionRowStyle())));
      runtimeRows.push(new Keyed("playback", new Row([
        new Keyed("run", commandAction("sim.play", "Run",
          "Run" + app.shortcutHint("sim.toggle") + ": start or resume the simulation")),
        new Keyed("pause", repeatedAction("sim.pause", "Pause",
          "Pause" + app.shortcutHint("sim.toggle") + ": freeze time, keeping the simulation")),
        new Keyed("step", repeatedAction("sim.step", "Step",
          "Step" + app.shortcutHint("sim.step") + ": advance the simulation by one step")),
        new Keyed("reset", repeatedAction("sim.reset", "Reset",
          "Reset" + app.shortcutHint("sim.reset") + ": return to the starting state and stay in Simulate")),
        new Keyed("design", repeatedAction("sim.stop", "Stop",
          "Stop" + app.shortcutHint("sim.stop") + ": discard the simulation and return to editing"))
      ], actionRowStyle())));
    }
    final runtimeGroup = new RootModifier();
    runtimeGroup.semantics = new Semantics(AccessibilityRole.Group, "Sensors simulation controls");
    return runtimeGroup.modify(new Column(runtimeRows, actionColumnStyle()));
  }

  static function buildBackendActions(app:ReferenceEditorApp, ownership:Null<ScriptOwnership>):View {
    final simulation = app.simulation;
    function setBackend(target:Int):Void {
      if (ownership == null) simulation.setBackend(target);
      else try {
        ownership.setOverride(ScriptOwnership.SIMULATION_TARGET, "backend", "integer", target);
        app.refreshScriptMaterialization("Physics backend override changed");
      } catch (error:Exception) app.log("Override rejected: " + '$error');
    }
    return new Row([
      new Keyed("deterministic", new Button("Test backend", null,
        () -> setBackend(ApplicationSimulation.DETERMINISTIC),
        selected: simulation.backend == ApplicationSimulation.DETERMINISTIC)),
      new Keyed("mujoco", new Button("MuJoCo", null, () -> setBackend(ApplicationSimulation.MUJOCO),
        selected: simulation.backend == ApplicationSimulation.MUJOCO))
    ], actionRowStyle());
  }

  static function insertScriptOwnershipControls(app:ReferenceEditorApp, ownership:ScriptOwnership,
      content:Array<Keyed>):Void {
    final overrideLabel = ownership.overridesEnabled ? "Disable overrides" : "Enable overrides";
    content.insert(4, new Keyed("script-actions",
      new Column([new Keyed("source", new Row([new Keyed("reload", new Button("Reload script", null, () -> {
        try {
          final result = app.session.reloadScript();
          app.simulation.setBackend(result.backend);
          app.simulation.setTimestep(result.timestep);
          app.documentChanged();
          app.log("Script reloaded; Apply/Rebuild restarts simulation");
        } catch (error:Exception) app.log("Script reload rejected; active simulation unchanged: " + '$error');
      })),
        new Keyed("overrides", new Button(overrideLabel, null, () -> {
      ownership.setOverridesEnabled(!ownership.overridesEnabled);
      app.refreshScriptMaterialization(ownership.overridesEnabled ? "Overrides enabled" : "Overrides disabled");
    }))], actionRowStyle())),
      new Keyed("revert", new Row([new Keyed("revert-simulation", new Button("Revert simulation", null, () -> {
      if (ownership.revertTarget(ScriptOwnership.SIMULATION_TARGET))
        app.refreshScriptMaterialization("Simulation settings reverted to script values");
    })),
      new Keyed("remove-stale", new Button("Remove stale", null, () -> {
      if (ownership.removeStaleOverrides()) app.refreshScriptMaterialization("Stale overrides removed");
    }))], actionRowStyle()))], actionColumnStyle())));
    content.insert(5, new Keyed("simulation-origins",
      ReferenceEditorApp.textLines(ownership.propertyOrigins(ScriptOwnership.SIMULATION_TARGET,
      ["backend", "timestep"]))));
    content.insert(6, new Keyed("robot-origins",
      ReferenceEditorApp.textLines(["Robot pose"].concat(ownership.propertyOrigins(app.sensors.robotId,
      ["position", "rotation"])))));
  }

  static function appendSelectedSensor(app:ReferenceEditorApp, selected:robotkit.model.Sensor,
      ownership:Null<ScriptOwnership>, editableSensors:Bool, content:Array<Keyed>):Void {
    final sensors = app.sensors;
    if (ownership != null) {
      final sensorTarget = sensors.robotId + "/" + selected.id;
      final sensorProperties = [
        "updateRate",
        "noiseStddev",
        "noiseSeed",
        "mount.frameId",
        "mount.position",
        "mount.rotation"
      ];
      if (selected.kind == "lidar") {
        sensorProperties.push("rayCount");
        sensorProperties.push("maxRange");
        sensorProperties.push("startAngleRadians");
        sensorProperties.push("fieldOfViewRadians");
      }
      content.push(new Keyed("sensor-origin",
        ReferenceEditorApp.textLines(["Value origins"].concat(ownership.propertyOrigins(sensorTarget,
        sensorProperties)))));
      content.push(new Keyed("rate-actions", new Row([new Keyed("decrease", new Button("Rate -1 Hz", null, () -> {
        try {
          ownership.setSensorRate(sensors.robotId, selected.id, Math.max(0, selected.updateRate - 1));
          app.refreshScriptMaterialization("Sensor rate override changed");
        } catch (error:Exception) app.log("Override rejected: " + '$error');
      }, ownership.overridesEnabled)),
        new Keyed("increase", new Button("Rate +1 Hz", null, () -> {
        try {
          ownership.setSensorRate(sensors.robotId, selected.id, selected.updateRate + 1);
          app.refreshScriptMaterialization("Sensor rate override changed");
        } catch (error:Exception) app.log("Override rejected: " + '$error');
      }, ownership.overridesEnabled)),
        new Keyed("revert", new Button("Revert rate", null, () -> {
        if (ownership.revertSensorRate(sensors.robotId, selected.id))
          app.refreshScriptMaterialization("Sensor rate reverted to script value");
      }, ownership.overridesEnabled))], actionRowStyle())));
      if (!ownership.overridesEnabled) {
        content.push(new Keyed("rate-locked",
          new Text("Enable overrides above to change the script's values.", null,
          app.appearance.theme.tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
      content.push(new Keyed("sensor-revert", new Button("Revert selected sensor", null, () -> {
        if (ownership.revertTarget(sensorTarget)) app.refreshScriptMaterialization("Sensor overrides reverted");
      }, ownership.overridesEnabled)));
    }
    final editable = ownership == null && editableSensors;
    var properties = app.sensorProperties;
    if (properties == null || app.sensorInspectorSensor != selected || app.sensorInspectorModel != sensors.model) {
      properties = sensors.properties();
      app.sensorProperties = properties;
      app.sensorInspectorSensor = selected;
      app.sensorInspectorModel = sensors.model;
    }
    // A narrow dock has no room for a name beside its value, such as the list of sensors that share a mount.
    final inspectorStyle = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit()};
    final inspector = new PropertyInspector(properties, inspectorStyle, null, null, null, "Sensor configuration",
      enabled: editable, labelWidth: 100.0, stackedRows: app.viewportWidth < 1180.0, scrollable: false);
    // Each sensor has its own mount, so edited controls reset when the selection changes.
    content.push(new Keyed("properties:" + selected.id, inspector));
  }

  /** Retained by the observable document, sensor, simulation, session, and world fields it reads. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final simulation = app.simulation;
    final session = app.session;
    final sensors = app.sensors;
    final ownership = session.scriptOwnership;
    final pending = simulation.pending(sensors, app.scene);
    final backend = simulation.userBackendName();
    final editableSensors = sensors.isEditable();
    // A generated machine has its robots and sensors from its project; sensors added here would be on another robot.
    final assembly = session.projectAssemblyDefinition;
    final machineNote = "Sensors of this machine are defined in its project";
    final machineIds = assembly == null ? [] : assemblyRobotIds(session, assembly);
    final style = ReferenceEditorApp.fillStyle();
    style.background = app.appearance.theme.tokens.surface;
    final outdated = pending && simulation.isActive();

    final content:Array<Keyed> = [
      new Keyed("heading", app.sectionHeading("SENSORS")),
      new Keyed("apply-state", new Text(outdated ? "Pending changes · rebuild required"
        : simulation.isActive() ? "Configuration applied" : "No active simulation · Play builds one", null,
        app.appearance.theme.tokens.textSecondary, TextStyleOverride.text(Length.px(12.0)))),
      new Keyed("simulation-mode",
        new Text("Mode: " + (simulation.isActive() ? (simulation.isRunning() ? "Running" : "Paused") : "Design"))),
      new Keyed("ownership", ownership == null ? new Text("Origin: document") : ReferenceEditorApp.textLines([
        "Origin: script",
        ownership.reference,
        'configuration v${ownership.configurationVersion}'
      ])),
      new Keyed("robots-heading", spacedHeading(app, "ROBOTS")),
      new Keyed("robots", new Column(buildRobotRows(app, assembly, ownership, machineIds), listStyle())),
      new Keyed("backend-heading", spacedHeading(app, "PHYSICS · " + backend.toUpperCase())),
      new Keyed("backend-actions", buildBackendActions(app, ownership)),
      new Keyed("devices-heading", spacedHeading(app, "DEVICES")),
      new Keyed("actions", buildDeviceActions(app, assembly, ownership, editableSensors, machineNote)),
      new Keyed("list", new Column(buildDeviceRows(app, assembly, machineNote), listStyle()))
    ];
    if (ownership != null) insertScriptOwnershipControls(app, ownership, content);
    if (!editableSensors) {
      content.push(new Keyed("read-only",
        new Text("Remote robot configuration is read-only")));
    }
    final selected = sensors.selected();
    if (selected != null) appendSelectedSensor(app, selected, ownership, editableSensors, content);
    content.push(new Keyed("fidelity-heading", spacedHeading(app, "PREVIEW FIDELITY")));
    content.push(new Keyed("fidelity", FidelityPanel.build(app)));
    content.push(new Keyed("runtime-heading", spacedHeading(app, "SIMULATION")));
    content.push(new Keyed("runtime-actions", buildRuntimeActions(app, context, ownership, outdated)));

    // Problems come first: the panel is long, and below its settings nobody would see them.
    var problems = [for (diagnostic in sensors.diagnostics()) diagnosticText(sensors, diagnostic)];
    if (simulation.error != null) problems.push("Simulation: " + simulation.error);
    problems = problems.concat(simulation.collisionWarnings).concat(sensors.repairs());
    if (ownership != null) problems = problems.concat(ownership.diagnostics);
    content.insert(1, new Keyed("live-problems", new TrackedScope("live-problems", () -> {
      app.currentFramePresentation();
      return problemLines(app, deviceProblems(app));
    })));
    if (problems.length > 0) content.insert(1, new Keyed("problems", problemLines(app, problems)));
    final contentStyle = new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      // Around the content and not on the scroll view, which would leave as much of the panel's end out of reach.
      padding = new Insets(20.0, 20.0, 20.0, 20.0),
      childGap = 6.0
    };
    return new ScrollView(new Column(content, contentStyle), style);
  }

  static function problemLines(app:ReferenceEditorApp, lines:Array<String>):View {
    final style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 4.0};
    return new Column([
      for (index in 0...lines.length) new Keyed("problem:" + index, new Text(lines[index], null,
        app.appearance.theme.tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter)))
    ], style);
  }

  /** A model problem in words, with the sensor it is about: its code and path mean nothing to a user. */
  static function diagnosticText(sensors:SensorConfiguration,
      diagnostic:robotkit.runtime.RobotCompileDiagnostic):String {
    for (index in 0...sensors.model.sensors.length) {
      final path = "sensors[" + index + "]";
      if (diagnostic.path == path || diagnostic.path.startsWith(path + "."))
        return sensors.model.sensors[index].name + ": " + diagnostic.message;
    }
    return diagnostic.message;
  }

  /** What stopped the running simulation's lasers and cameras. */
  static function deviceProblems(app:ReferenceEditorApp):Array<String> {
    if (!app.simulation.isActive()) return [];
    final lasers = LaserProfileSessionProvider.host(app.simulation);
    final cameras = app.simulation.simulatedCameras();
    final laserFailure = lasers?.failure;
    return (laserFailure == null ? [] : ["Laser sensors stopped: " + laserFailure])
      .concat(cameras == null ? [] : cameras.problems());
  }

  /** The latest from a sensor the project declares: its laser or camera host's state, or its robot's stream. */
  static function declaredReading(app:ReferenceEditorApp, id:String, kind:String):String {
    final frame = app.currentFramePresentation();
    if (kind == "laser") {
      final lasers = LaserProfileSessionProvider.host(app.simulation);
      return lasers == null ? "Not simulated" : lasers.status(id);
    }
    if (kind == "camera") {
      final cameras = app.simulation.simulatedCameras();
      return cameras == null ? "Not simulated" : cameras.status(id);
    }
    return SensorReadings.latest(frame, null, id);
  }

  /** The robots a simulation builds from the project's own machine, one for each of its controllers. */
  static function assemblyRobotIds(session:app.project.ProjectDocumentSession,
      assembly:materia.assembly.AssemblyDefinition):Array<String> {
    final controllers = session.controllers;
    return controllers.length <= 1 ? [AssemblyRobot.idFor(assembly, null)] : [
      for (control in controllers) AssemblyRobot.idFor(assembly, control.id)
    ];
  }
}

/** Puts a sensor's latest observation in words. */
private class SensorReadings {
  static inline final SHOWN_VALUES = 6;

  /**
   * The latest reading of sensor `id` on robot `robotId`, or on any robot when that is null. `maxRange` is what a LiDAR
   * gives for a ray that hits nothing.
   */
  public static function latest(presentation:Null<ApplicationPresentationSnapshot>, robotId:Null<String>, id:String,
      ?maxRange:Float):String {
    if (presentation != null) {
      for (robot in presentation.robots) {
        if (robotId == null || robot.id == robotId) {
          for (frame in robot.sensors) {
            if (frame.sensorId == id) {
              final age = presentation.simulationTime - Int64.toFloat(frame.sourceTimestampNs) * 1e-9;
              // The presented pose can be a little older than the newest reading.
              return describe(frame, maxRange) + (age < -0.1 ? "" : " · " + rounded(Math.max(0.0, age)) + " s ago");
            }
          }
        }
      }
    }
    return "No reading yet";
  }

  static function describe(frame:SensorFrame, maxRange:Null<Float>):String {
    final image = frame.image;
    if (image != null) return 'Image ${image.width} × ${image.height} px';
    final values = frame.values.toArray();
    if (values.length == 0) return "No values";
    return switch frame.kind {
      case "lidar":
        var nearest = values[0];
        for (value in values) nearest = Math.min(nearest, value);
        maxRange != null && nearest >= maxRange ? "Nothing within " + rounded(maxRange) + " m"
          : "Nearest " + rounded(nearest) + " m of " + values.length + " rays";
      case "imu" if (values.length == 6):
        "Turning " + list(values.slice(0, 3)) + " rad/s · acceleration " + list(values.slice(3, 6)) + " m/s²";
      case "joint_encoder":
        "Joints " + list(values) + " (rad or m)";
      case "joint_switch" | "at_speed" | "presence" | "brake_released" | "digital_input" | "presence_input"
        | "zone_input" | "trip_switch" | "tool_contact" | "pressure_input" if (values.length == 1):
        values[0] > 0.5 ? "On" : "Off";
      default:
        list(values);
    };
  }

  static function list(values:Array<Float>):String {
    final shown = [for (value in values.slice(0, SHOWN_VALUES)) rounded(value)].join(", ");
    return values.length > SHOWN_VALUES ? shown + " and " + (values.length - SHOWN_VALUES) + " more" : shown;
  }

  static function rounded(value:Float):String return '${value.roundTo(2)}';
}
