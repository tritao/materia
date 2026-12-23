package app.editor;

import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import app.ApplicationSimulation;
import app.Main.ReferenceEditorApp;
import app.ScriptOwnership;
import app.SensorConfiguration;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import processkit.session.AssemblyRobot;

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
      var result = new LayoutStyle();
      result.width = LayoutAxis.grow();
      result.childGap = 6.0;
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
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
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
    if (assembly != null) for (declared in session.robotSensors) rows.push(new Keyed("declared:" + declared.id,
      new Text(declared.id + " · " + declared.kind + " · defined in the project")));
    for (index in 0...sensors.model.sensors.length) {
      var sensor = sensors.model.sensors[index];
      var button = new Button(sensor.name + " · " + sensor.kind
        + (SensorConfiguration.isMountOnly(sensor) ? " (mount only)" : ""), null, () -> {
          sensors.select(index);
          app.invalidateView();
        }, null, null, index == sensors.selectedIndex);
      rows.push(new Keyed("sensor:" + sensor.id, button));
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
          commandAction("editor.undo", "Undo", "Undo" + app.shortcutHint("editor.undo") + ": revert the last edit")),
        new Keyed("redo",
          commandAction("editor.redo", "Redo", "Redo" + app.shortcutHint("editor.redo") + ": repeat the undone edit")),
        apply
      ], actionRowStyle())));
      runtimeRows.push(new Keyed("playback", new Row([
        new Keyed("run",
          commandAction("sim.play", "Run",
          "Run" + app.shortcutHint("sim.toggle") + ": start or resume the simulation")),
        new Keyed("pause",
          commandAction("sim.pause", "Pause",
          "Pause" + app.shortcutHint("sim.toggle") + ": freeze time, keeping the simulation")),
        new Keyed("step",
          commandAction("sim.step", "Step",
          "Step" + app.shortcutHint("sim.step") + ": advance the simulation by one step")),
        new Keyed("reset",
          commandAction("sim.reset", "Reset",
          "Reset" + app.shortcutHint("sim.reset") + ": return to the starting state and stay in Simulate")),
        new Keyed("design",
          commandAction("sim.stop", "Stop",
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

    })), new Keyed("mujoco", new Button("MuJoCo", null, () -> {
      if (ownership == null) simulation.setBackend(ApplicationSimulation.MUJOCO);
      else try {
        ownership.setOverride(ScriptOwnership.SIMULATION_TARGET, "backend", "integer", ApplicationSimulation.MUJOCO);
        refreshScriptMaterialization("Physics backend override changed");
      } catch (error:Exception) log("Override rejected: " + '$error');

    }))], actionRowStyle());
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
      new Keyed("list", new Column(rows, listStyle())),
      new Keyed("fidelity-heading", spacedHeading("PREVIEW FIDELITY")),
      new Keyed("fidelity", FidelityPanel.build(app)),
      new Keyed("runtime-heading", spacedHeading("SIMULATION")),
      new Keyed("runtime-actions", runtimeActions)
    ];
    if (warnings.length > 0) content.push(new Keyed("collision-warnings",
      textLines(warnings)));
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
      }))])),
        new Keyed("revert", new Row([new Keyed("revert-simulation", new Button("Revert simulation", null, () -> {
        if (ownership.revertTarget(ScriptOwnership.SIMULATION_TARGET))
          refreshScriptMaterialization("Simulation settings reverted to script values");
      })), new Keyed("remove-stale", new Button("Remove stale", null, () -> {
        if (ownership.removeStaleOverrides()) refreshScriptMaterialization("Stale overrides removed");
      }))]))])));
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
        ]);
        content.push(new Keyed("rate-actions", rateActions));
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
      var inspectorStyle = new LayoutStyle();
      inspectorStyle.width = LayoutAxis.stretch();
      inspectorStyle.height = LayoutAxis.fit();
      var inspector = new PropertyInspector(properties, inspectorStyle, null, null, null, "Sensor configuration",
        enabled: editable, labelWidth: viewportWidth < 820.0 ? 76.0 : 100.0, scrollable: false);
      // Each sensor has its own mount, so edited controls reset when the selection changes.
      content.push(new Keyed("properties:" + selected.id, inspector));
    }
    var repairs = sensors.repairs();
    if (repairs.length > 0) content.push(new Keyed("repairs", textLines(repairs)));
    var diagnostics = sensors.diagnostics();
    if (diagnostics.length > 0) content.push(new Keyed("diagnostics",
      new Text(diagnostics[0].code + ": " + diagnostics[0].message)));
    if (ownership != null && ownership.diagnostics.length > 0) content.push(new Keyed("script-diagnostics",
      textLines(ownership.diagnostics)));
    var contentStyle = new LayoutStyle();
    contentStyle.width = LayoutAxis.stretch();
    contentStyle.height = LayoutAxis.fit();
    contentStyle.padding = new Insets(8.0, 8.0, 8.0, 8.0);
    contentStyle.childGap = 6.0;
    return new ScrollView(new Column(content, contentStyle), style);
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
