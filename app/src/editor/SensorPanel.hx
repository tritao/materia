package app.editor;

import app.ApplicationPresentationSnapshot;
import app.ApplicationSimulation;
import app.LaserProfileSessionProvider;
import app.Main.ReferenceEditorApp;
import app.ScriptOwnership;
import app.SensorConfiguration;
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
@:access(app.Main.ReferenceEditorApp) class SensorPanel {
  /** Retained by the observable document, sensor, simulation, session, and world fields it reads. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var appearance = app.appearance;
    var world = app.world;
    var simulation = app.simulation;
    var session = app.session;
    var scene = app.scene;
    var sensors = app.sensors;
    var commands = app.commands;
    var viewportWidth = app.viewportWidth;
    var ownership = session.scriptOwnership;
    var pending = simulation.pending(sensors, scene);
    var backend = simulation.userBackendName();
    var warnings = simulation.collisionWarnings;
    var editableSensors = sensors.isEditable();
    // A generated machine has its robots and sensors from its project; sensors added here would be on another robot.
    var assembly = session.projectAssemblyDefinition;
    var machineNote = "Sensors of this machine are defined in its project";
    var machineIds = assembly == null ? [] : assemblyRobotIds(session, assembly);
    var fillStyle = () -> ReferenceEditorApp.fillStyle();
    // The panel is dense with small buttons; give them a little more room than the app-wide defaults.
    var actionRowStyle = () -> {
      var rowStyle = ReferenceEditorApp.actionRowStyle();
      rowStyle.childGap = 6.0;
      rowStyle.rowGap = 6.0;
      return rowStyle;
    };
    var actionColumnStyle = () -> {
      var columnStyle = ReferenceEditorApp.actionColumnStyle();
      columnStyle.childGap = 8.0;
      return columnStyle;
    };
    var listStyle = () -> {
      var result = new LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
      return result;
    };
    var sectionHeading = (label:String) -> app.sectionHeading(label);
    // A section heading needs air above it to read as the start of a new group.
    var spacedHeading = (label:String) -> {
      var headingStyle = new LayoutStyle();
      headingStyle.padding = new Insets(0.0, 12.0, 0.0, 0.0);
      return app.sectionHeading(label, headingStyle);
    };
    var textLines = (lines:Array<String>) -> ReferenceEditorApp.textLines(lines);
    var log = (message:String) -> app.log(message);
    var documentChanged = () -> app.documentChanged();
    var refreshScriptMaterialization = (message:String) -> app.refreshScriptMaterialization(message);
    var style = fillStyle();
    style.background = appearance.theme.tokens.surface;
    var robotRows:Array<Keyed> = [];
    var attachedIds = world.robotIds();
    var worldIds = attachedIds.copy();
    var configuredIds = sensors.configuredRobotIds();
    for (id in configuredIds.concat(machineIds)) if (worldIds.indexOf(id) < 0) worldIds.push(id);
    std.Comparison.sort(worldIds);
    for (id in worldIds) {
      var configured = configuredIds.indexOf(id) >= 0;
      if (!configured && machineIds.indexOf(id) >= 0) {
        robotRows.push(new Keyed("robot:" + id, new Text(id + " · defined in the project")));
        continue;
      }
      var robotButton = new Button(id, null, () -> {
        sensors.showRobot(id);
        app.invalidateView();
      }, configured, null, configured && id == sensors.robotId);
      robotRows.push(new Keyed("robot:" + id, robotButton));
    }
    if (robotRows.length == 0) robotRows.push(new Keyed("robot-id", new Text("Robot: " + sensors.robotId)));
    if (assembly == null) robotRows.push(new Keyed("add-robot",
      new Button("Add robot", null, () -> {
        sensors.addRobotConfiguration(worldIds);
        app.invalidateView();
      }, ownership == null, null, null, null, IconName.Plus, accessibilityLabel: "Add robot configuration")));
    var rows:Array<Keyed> = [];
    if (assembly != null) rows.push(new Keyed("machine-sensors", new Text(machineNote, null,
      appearance.theme.tokens.textSecondary, TextStyleOverride.text(Length.px(12.0)))));
    // A reading changes with every presented frame, so each has a text of its own and the panel is not built again.
    var live = (key:String, read:Void->String) -> new Keyed("live:" + key, new LiveText("live", () -> read(), null,
      appearance.theme.tokens.textSecondary, TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    var simulating = simulation.isActive();
    if (assembly != null) for (declared in session.robotSensors) {
      rows.push(new Keyed("declared:" + declared.id,
        new Text(declared.id + " · " + declared.kind + " · defined in the project")));
      if (simulating) rows.push(live("declared:" + declared.id,
        () -> declaredReading(app, declared.id, declared.kind)));
    }
    for (index in 0...sensors.model.sensors.length) {
      var sensor = sensors.model.sensors[index];
      // A narrow dock has no room for the kind as well, and only cameras are mount only.
      var mountOnly = SensorConfiguration.isMountOnly(sensor);
      var fullLabel = sensor.name + " · " + sensor.kind + (mountOnly ? " (mount only)" : "");
      var button = new Button(mountOnly ? sensor.name + " · mount" : fullLabel, null, () -> {
        sensors.select(index);
        app.invalidateView();
      }, null, null, index == sensors.selectedIndex, accessibilityLabel: fullLabel);
      rows.push(new Keyed("sensor:" + sensor.id, button));
      var robotId = sensors.robotId;
      if (simulating && !SensorConfiguration.isMountOnly(sensor)) rows.push(live(robotId + "/" + sensor.id,
        () -> SensorReadings.latest(app.currentFramePresentation(), robotId, sensor.id, sensor.maxRange)));
    }
    var canAdd = ownership == null && assembly == null && editableSensors;
    var addHelp = (help:String) -> assembly != null ? machineNote
      : ownership != null ? "Sensors of this scene are defined by its script"
      : !editableSensors ? "Remote robot configuration is read-only" : help;
    var addLidar = new Button("LiDAR", null, () -> {
      sensors.add("lidar");

    }, canAdd, null, null, null, IconName.Plus);
    var addImu = new Button("IMU", null, () -> {
      sensors.add("imu");

    }, canAdd, null, null, null, IconName.Plus);
    var addCamera = new Button("Camera mount", null, () -> {
      sensors.add("camera");

    }, canAdd, null, null, null, IconName.Plus);
    var removeSensor = new Button("Remove", null, () -> {
      sensors.removeSelected();

    }, ownership == null && editableSensors && sensors.selected() != null, null, null, null, IconName.Trash);
    var actions = new Row([
      new Keyed("add-lidar", new Tooltip(addLidar, new Text(addHelp("Add a LiDAR to the selected robot")),
        placement: TooltipPlacement.Below)),
      new Keyed("add-imu", new Tooltip(addImu, new Text(addHelp("Add an IMU to the selected robot")),
        placement: TooltipPlacement.Below)),
      new Keyed("add-camera", new Tooltip(addCamera,
        new Text(addHelp("Mark where a camera is mounted. It gives no image: only cameras a project declares do")),
        placement: TooltipPlacement.Below)),
      new Keyed("remove", removeSensor)
    ],
      actionRowStyle());
    // The command owns each action's enabled state, so nothing here can be pressed that the toolbar refuses.
    function commandAction(commandId:String, label:String, explanation:String,
        variant:ButtonVariant = ButtonVariant.Secondary):View {
      return new Tooltip(new CommandButton(commandId, commands, variant:, displayLabel: label), new Text(explanation),
        placement: TooltipPlacement.Below);
    }
    // The toolbar has these actions too, so here their accessible names say which panel's they are.
    function repeatedAction(commandId:String, label:String, explanation:String):View {
      var enabled = context.commandFlags(commands, commandId) & 1 != 0;
      return new Tooltip(new Button(label, null, () -> _ = commands.execute(commandId), enabled,
        accessibilityLabel: "Sensors: " + label), new Text(explanation), placement: TooltipPlacement.Below);
    }
    var applied = simulation.appliedRevision != 0;
    // Before a build and after Stop nothing runs an old configuration: Play builds the current one by itself.
    var outdated = pending && simulation.isActive();
    var apply = new Keyed("apply",
      commandAction("sim.rebuild", applied ? "Rebuild" : "Apply",
      applied ? "Rebuild the simulation with the current configuration"
      : "Build the simulation with the current configuration",
      outdated ? ButtonVariant.Primary : ButtonVariant.Secondary));
    var runtimeRows:Array<Keyed> = [];
    // The toolbar has Undo, Redo and the transport for every document; only a scripted setup, which is run and
    // overridden from this panel, repeats them here.
    if (ownership == null) runtimeRows.push(new Keyed("configuration", new Row([apply], actionRowStyle())));
    else {
      runtimeRows.push(new Keyed("configuration", new Row([
        new Keyed("undo",
          repeatedAction("editor.undo", "Undo", "Undo" + app.shortcutHint("editor.undo") + ": revert the last edit")),
        new Keyed("redo",
          repeatedAction("editor.redo", "Redo", "Redo" + app.shortcutHint("editor.redo") + ": repeat the undone edit")),
        apply
      ], actionRowStyle())));
      runtimeRows.push(new Keyed("playback", new Row([
        new Keyed("run",
          commandAction("sim.play", "Run",
          "Run" + app.shortcutHint("sim.toggle") + ": start or resume the simulation")),
        new Keyed("pause",
          repeatedAction("sim.pause", "Pause",
          "Pause" + app.shortcutHint("sim.toggle") + ": freeze time, keeping the simulation")),
        new Keyed("step",
          repeatedAction("sim.step", "Step",
          "Step" + app.shortcutHint("sim.step") + ": advance the simulation by one step")),
        new Keyed("reset",
          repeatedAction("sim.reset", "Reset",
          "Reset" + app.shortcutHint("sim.reset") + ": return to the starting state and stay in Simulate")),
        new Keyed("design",
          repeatedAction("sim.stop", "Stop",
          "Stop" + app.shortcutHint("sim.stop") + ": discard the simulation and return to editing"))
      ], actionRowStyle())));
    }
    var runtimeControls = new Column(runtimeRows, actionColumnStyle());
    // The group says which simulation controls these are, apart from the toolbar's.
    var runtimeGroup = new RootModifier();
    runtimeGroup.semantics = new Semantics(AccessibilityRole.Group, "Sensors simulation controls");
    var runtimeActions = runtimeGroup.modify(runtimeControls);
    var backendActions = new Row([new Keyed("deterministic", new Button("Test backend", null, () -> {
      if (ownership == null) simulation.setBackend(ApplicationSimulation.DETERMINISTIC);
      else try {
        ownership.setOverride(ScriptOwnership.SIMULATION_TARGET,
          "backend",
          "integer",
          ApplicationSimulation.DETERMINISTIC);
        refreshScriptMaterialization("Physics backend override changed");
      } catch (error:Exception) log("Override rejected: " + '$error');

    }, selected: simulation.backend == ApplicationSimulation.DETERMINISTIC)),
      new Keyed("mujoco", new Button("MuJoCo", null, () -> {
      if (ownership == null) simulation.setBackend(ApplicationSimulation.MUJOCO);
      else try {
        ownership.setOverride(ScriptOwnership.SIMULATION_TARGET, "backend", "integer", ApplicationSimulation.MUJOCO);
        refreshScriptMaterialization("Physics backend override changed");
      } catch (error:Exception) log("Override rejected: " + '$error');

    }, selected: simulation.backend == ApplicationSimulation.MUJOCO))], actionRowStyle());
    var content:Array<Keyed> = [
      new Keyed("heading", sectionHeading("SENSORS")),
      new Keyed("apply-state",
        new Text(outdated ? "Pending changes · rebuild required"
        : simulation.isActive() ? "Configuration applied" : "No active simulation · Play builds one",
        null,
        appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))),
      new Keyed("simulation-mode",
        new Text("Mode: " + (simulation.isActive() ? (simulation.isRunning() ? "Running" : "Paused") : "Design"))),
      new Keyed("ownership",
        ownership == null ? new Text("Origin: document") : textLines([
          "Origin: script",
          ownership.reference,
          'configuration v${ownership.configurationVersion}'
        ])),
      new Keyed("robots-heading", spacedHeading("ROBOTS")),
      new Keyed("robots", new Column(robotRows, listStyle())),
      new Keyed("backend-heading", spacedHeading("PHYSICS · " + backend.toUpperCase())),
      new Keyed("backend-actions", backendActions),
      new Keyed("devices-heading", spacedHeading("DEVICES")),
      new Keyed("actions", actions),
      new Keyed("list", new Column(rows, listStyle()))
    ];
    // The selected sensor's properties come between the devices and these.
    var simulationContent:Array<Keyed> = [
      new Keyed("fidelity-heading", spacedHeading("PREVIEW FIDELITY")),
      new Keyed("fidelity", FidelityPanel.build(app)),
      new Keyed("runtime-heading", spacedHeading("SIMULATION")),
      new Keyed("runtime-actions", runtimeActions)
    ];
    if (ownership != null) {
      var overrideLabel = ownership.overridesEnabled ? "Disable overrides" : "Enable overrides";
      content.insert(4, new Keyed("script-actions", new Column([new Keyed("source",
        new Row([new Keyed("reload", new Button("Reload script", null, () -> {
          try {
            var result = session.reloadScript();
            simulation.setBackend(result.backend);
            simulation.setTimestep(result.timestep);
            documentChanged();
            log("Script reloaded; Apply/Rebuild restarts simulation");
          } catch (error:Exception) log("Script reload rejected; active simulation unchanged: " + '$error');

        })), new Keyed("overrides", new Button(overrideLabel, null, () -> {
        ownership.setOverridesEnabled(!ownership.overridesEnabled);
        refreshScriptMaterialization(ownership.overridesEnabled ? "Overrides enabled" : "Overrides disabled");
      }))], actionRowStyle())),
        new Keyed("revert", new Row([new Keyed("revert-simulation", new Button("Revert simulation", null, () -> {
        if (ownership.revertTarget(ScriptOwnership.SIMULATION_TARGET))
          refreshScriptMaterialization("Simulation settings reverted to script values");
      })), new Keyed("remove-stale", new Button("Remove stale", null, () -> {
        if (ownership.removeStaleOverrides()) refreshScriptMaterialization("Stale overrides removed");
      }))], actionRowStyle()))], actionColumnStyle())));
      content.insert(5,
        new Keyed("simulation-origins",
        textLines(ownership.propertyOrigins(ScriptOwnership.SIMULATION_TARGET, ["backend", "timestep"]))));
      content.insert(6,
        new Keyed("robot-origins",
        textLines(["Robot pose"].concat(ownership.propertyOrigins(sensors.robotId, ["position", "rotation"])))));
    }
    var selected = sensors.selected();
    if (!sensors.isEditable()) content.push(new Keyed("read-only",
      new Text("Remote robot configuration is read-only")));
    if (selected != null) {
      if (ownership != null) {
        var sensorTarget = sensors.robotId + "/" + selected.id;
        var sensorProperties = [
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
          textLines(["Value origins"].concat(ownership.propertyOrigins(sensorTarget, sensorProperties)))));
        var decreaseRate = new Button("Rate -1 Hz", null, () -> {
          try {
            ownership.setSensorRate(sensors.robotId, selected.id, Math.max(0, selected.updateRate - 1));
            refreshScriptMaterialization("Sensor rate override changed");
          } catch (error:Exception) log("Override rejected: " + '$error');
        }, ownership.overridesEnabled);
        var increaseRate = new Button("Rate +1 Hz", null, () -> {
          try {
            ownership.setSensorRate(sensors.robotId, selected.id, selected.updateRate + 1);
            refreshScriptMaterialization("Sensor rate override changed");
          } catch (error:Exception) log("Override rejected: " + '$error');
        }, ownership.overridesEnabled);
        var revertRate = new Button("Revert rate", null, () -> {
          if (ownership.revertSensorRate(sensors.robotId,
            selected.id)) refreshScriptMaterialization("Sensor rate reverted to script value");
        }, ownership.overridesEnabled);
        var rateActions = new Row([
          new Keyed("decrease", decreaseRate),
          new Keyed("increase", increaseRate),
          new Keyed("revert", revertRate)
        ], actionRowStyle());
        content.push(new Keyed("rate-actions", rateActions));
        if (!ownership.overridesEnabled) content.push(new Keyed("rate-locked",
          new Text("Enable overrides above to change the script's values.", null,
          appearance.theme.tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
        var revertSensor = new Button("Revert selected sensor", null, () -> {
          if (ownership.revertTarget(sensorTarget)) refreshScriptMaterialization("Sensor overrides reverted");
        }, ownership.overridesEnabled);
        content.push(new Keyed("sensor-revert", revertSensor));
      }
      var editable = ownership == null && editableSensors;
      // The rows edit the selected sensor, whichever frame it is mounted on: they are made again only when the sensor
      // or the model changes.
      var properties = app.sensorProperties;
      if (properties == null || app.sensorInspectorSensor != selected || app.sensorInspectorModel != sensors.model) {
        properties = sensors.properties();
        app.sensorProperties = properties;
        app.sensorInspectorSensor = selected;
        app.sensorInspectorModel = sensors.model;
      }
      // A narrow dock has no room for a name beside its value, such as the list of sensors that share a mount.
      var inspectorStyle = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit()};
      var inspector = new PropertyInspector(properties, inspectorStyle, null, null, null, "Sensor configuration",
        enabled: editable, labelWidth: 100.0, stackedRows: viewportWidth < 1180.0, scrollable: false);
      // Each sensor has its own mount, so edited controls reset when the selection changes.
      content.push(new Keyed("properties:" + selected.id, inspector));
    }
    for (row in simulationContent) content.push(row);
    // Problems come first: the panel is long, and below its settings nobody would see them.
    var problems = [for (diagnostic in sensors.diagnostics()) diagnosticText(sensors, diagnostic)];
    if (simulation.error != null) problems.push("Simulation: " + simulation.error);
    problems = problems.concat(warnings).concat(sensors.repairs());
    if (ownership != null) problems = problems.concat(ownership.diagnostics);
    content.insert(1, new Keyed("live-problems", new TrackedScope("live-problems", () -> {
      app.currentFramePresentation();
      return problemLines(app, deviceProblems(app));
    })));
    if (problems.length > 0) content.insert(1, new Keyed("problems", problemLines(app, problems)));
    var contentStyle = new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      // Around the content and not on the scroll view, which would leave as much of the panel's end out of reach.
      padding = new Insets(20.0, 20.0, 20.0, 20.0),
      childGap = 6.0
    };
    return new ScrollView(new Column(content, contentStyle), style);
  }

  static function problemLines(app:ReferenceEditorApp, lines:Array<String>):View {
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 4.0};
    return new Column([
      for (index in 0...lines.length) new Keyed("problem:" + index, new Text(lines[index], null,
        app.appearance.theme.tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter)))
    ], style);
  }

  /** A model problem in words, with the sensor it is about: its code and path mean nothing to a user. */
  static function diagnosticText(sensors:SensorConfiguration,
      diagnostic:robotkit.runtime.RobotCompileDiagnostic):String {
    for (index in 0...sensors.model.sensors.length) {
      var path = "sensors[" + index + "]";
      if (diagnostic.path == path || diagnostic.path.startsWith(path + "."))
        return sensors.model.sensors[index].name + ": " + diagnostic.message;
    }
    return diagnostic.message;
  }

  /** What stopped the running simulation's lasers and cameras. */
  static function deviceProblems(app:ReferenceEditorApp):Array<String> {
    if (!app.simulation.isActive()) return [];
    var lasers = LaserProfileSessionProvider.host(app.simulation);
    var cameras = app.simulation.simulatedCameras();
    var laserFailure = lasers == null ? null : lasers.failure;
    return (laserFailure == null ? [] : ["Laser sensors stopped: " + laserFailure])
      .concat(cameras == null ? [] : cameras.problems());
  }

  /** The latest from a sensor the project declares: its laser or camera host's state, or its robot's stream. */
  static function declaredReading(app:ReferenceEditorApp, id:String, kind:String):String {
    var frame = app.currentFramePresentation();
    if (kind == "laser") {
      var lasers = LaserProfileSessionProvider.host(app.simulation);
      return lasers == null ? "Not simulated" : lasers.status(id);
    }
    if (kind == "camera") {
      var cameras = app.simulation.simulatedCameras();
      return cameras == null ? "Not simulated" : cameras.status(id);
    }
    return SensorReadings.latest(frame, null, id);
  }

  /** The robots a simulation builds from the project's own machine, one for each of its controllers. */
  static function assemblyRobotIds(session:app.ProjectDocumentSession,
      assembly:materia.assembly.AssemblyDefinition):Array<String> {
    var controllers = session.controllers;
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
    if (presentation != null) for (robot in presentation.robots) if (robotId == null || robot.id == robotId)
      for (frame in robot.sensors) if (frame.sensorId == id) {
      var age = presentation.simulationTime - Int64.toFloat(frame.sourceTimestampNs) * 1e-9;
      // The presented pose can be a little older than the newest reading.
      return describe(frame, maxRange) + (age < -0.1 ? "" : " · " + rounded(Math.max(0.0, age)) + " s ago");
    }
    return "No reading yet";
  }

  static function describe(frame:SensorFrame, maxRange:Null<Float>):String {
    var image = frame.image;
    if (image != null) return 'Image ${image.width} × ${image.height} px';
    var values = frame.values.toArray();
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
    var shown = [for (value in values.slice(0, SHOWN_VALUES)) rounded(value)].join(", ");
    return values.length > SHOWN_VALUES ? shown + " and " + (values.length - SHOWN_VALUES) + " more" : shown;
  }

  static function rounded(value:Float):String return '${Math.fround(value * 100) / 100}';
}
