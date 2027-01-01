package materia.machine.sim.ui;

import app.core.ui.StudioPanel.ToolTileOptions;
import app.core.ui.StudioPanel;
import materia.sim.ui.FidelityPanel;
import materia.machine.sim.ui.MachineSimulationSurface;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.machine.sim.ui.EditorSimulationPanels.EditorSensorPanelHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.ui.EditorStyles;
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
import haxeon.ui.properties.PropertyDescriptor;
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
import materia.assembly.AssemblyDefinition;
import materia.machine.process.perception.LaserProfileSessionProvider;
import materia.process.session.AssemblyRobot;
import materia.robot.core.SensorFrame;
import materia.robot.model.RobotModel;
import materia.robot.model.Sensor;
import materia.robot.runtime.RobotCompileDiagnostic;
import materia.sim.ui.FidelityPanel.FidelityPreviewHost;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import std.Int64;

/** Minimal script-ownership override contract implemented directly by `app.project.ScriptOwnership`. */
interface ScriptOwnershipSurface {
  public private(set) var reference:String;
  public private(set) var configurationVersion:Int;
  public private(set) var overridesEnabled:Bool;
  public private(set) var diagnostics:Array<String>;

  public function setOverridesEnabled(value:Bool):Bool;
  public function setSensorRate(robotId:String, sensorId:String, value:Float):Bool;
  public function revertSensorRate(robotId:String, sensorId:String):Bool;
  public function setOverride(targetId:String, property:String, kind:String, value:Null<Any>):Bool;
  public function propertyOrigins(targetId:String, properties:Array<String>):Array<String>;
  public function revertTarget(targetId:String):Bool;
  public function removeStaleOverrides():Bool;
}

/** Minimal frame-snapshot surface read by sensor readouts; implemented by `ApplicationPresentationSnapshot`. */
interface SensorPresentationSnapshot {
  public final simulationTime:Float;
  public function sensorFrame(robotId:Null<String>, sensorId:String):Null<SensorFrame>;
}

/** Host surface implemented directly by `ReferenceEditorApp` for the Sensors dock panel. */
interface SensorPanelHost extends FidelityPreviewHost {
  public var machineSession:MachineDocumentSurface {
    get;
  }
  public var machineSimulation:MachineSimulationSurface {
    get;
  }

  public function scriptOwnership():Null<ScriptOwnershipSurface>;
  public function isSimulationPending():Bool;
  public function sensorPresentation():Null<SensorPresentationSnapshot>;
  public function simulatedCameraProblems():Array<String>;
  public function simulatedCameraStatus(id:String):String;
  public function reloadScript():Void;
  public function refreshScriptMaterialization(message:String):Void;
}

/** Sensor dock panel and its script-owned controls. */
class SensorPanel {
  public static inline final SIMULATION_TARGET:String = "simulation";
  public static inline final BACKEND_DETERMINISTIC:Int = 0;
  public static inline final BACKEND_MUJOCO:Int = 1;

  /** The selected sensor's rows, rebuilt only when the selection or sensor model changes. */
  var sensorProperties:Null<Array<PropertyDescriptor>> = null;
  var sensorInspectorSensor:Null<Sensor> = null;
  var sensorInspectorModel:Null<RobotModel> = null;

  public function new() {}

  static function actionRowStyle():LayoutStyle {
    final rowStyle = EditorStyles.actionRowStyle();
    rowStyle.childGap = 6.0;
    rowStyle.rowGap = 6.0;
    return rowStyle;
  }

  static function actionColumnStyle():LayoutStyle {
    final columnStyle = EditorStyles.actionColumnStyle();
    columnStyle.childGap = 8.0;
    return columnStyle;
  }

  static function listStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
  }

  // A section bar needs air above it to read as the start of a new group.
  static function spacedHeading(host:SensorPanelHost, label:String):View
    return StudioPanel.sectionBar(label, host.themeTokens(), topSpace: 6.0);

  static function buildRobotRows(host:SensorPanelHost, assembly:Null<AssemblyDefinition>,
      ownership:Null<ScriptOwnershipSurface>, machineIds:Array<String>):Array<Keyed> {
    final sensors = SensorConfiguration.of(host.documentSession);
    final robotRows:Array<Keyed> = [];
    final worldIds = host.machineSimulation.world.robotIds().copy();
    final configuredIds = sensors.configuredRobotIds();
    for (id in configuredIds.concat(machineIds)) {
      if (!worldIds.contains(id)) worldIds.push(id);
    }
    std.Comparison.sort(worldIds);
    for (id in worldIds) {
      final configured = configuredIds.contains(id);
      if (!configured && machineIds.contains(id)) {
        robotRows.push(Keyed("robot:" + id, Text(id + " · defined in the project")));
        continue;
      }
      final robotButton = Button(id, null, () -> {
        sensors.showRobot(id);
        host.invalidateView();
      }, configured, null, configured && id == sensors.robotId);
      robotRows.push(Keyed("robot:" + id, robotButton));
    }
    if (robotRows.length == 0) robotRows.push(Keyed("robot-id", Text("Robot: " + sensors.robotId)));
    if (assembly == null) {
      robotRows.push(Keyed("add-robot",
        Button("Add robot", null, () -> {
          sensors.addRobotConfiguration(worldIds);
          host.invalidateView();
        }, ownership == null, null, null, null, IconName.Plus, accessibilityLabel: "Add robot configuration")));
    }
    return robotRows;
  }

  static function buildDeviceRows(host:SensorPanelHost, assembly:Null<AssemblyDefinition>,
      machineNote:String):Array<Keyed> {
    final sensors = SensorConfiguration.of(host.documentSession);
    final tokens = host.themeTokens();
    final rows:Array<Keyed> = [];
    if (assembly != null) {
      rows.push(Keyed("machine-sensors", Text(machineNote, null,
        tokens.textSecondary, TextStyleOverride.text(Length.px(12.0)))));
    }
    // A reading changes with every presented frame, so each has a text of its own and the panel is not built again.
    function live(key:String, read:() -> String):Keyed {
      return Keyed("live:" + key, LiveText("live", () -> read(), null, tokens.textSecondary,
        TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final simulating = host.machineSimulation.isActive();
    if (assembly != null) {
      for (declared in host.machineSession.robotSensors) {
        rows.push(Keyed("declared:" + declared.id,
          Text(declared.id + " · " + declared.kind + " · defined in the project")));
        if (simulating) {
          rows.push(live("declared:" + declared.id,
            () -> declaredReading(host, declared.id, declared.kind)));
        }
      }
    }
    for (index in 0...sensors.model.sensors.length) {
      final sensor = sensors.model.sensors[index];
      // A narrow dock has no room for the kind as well, and only cameras are mount only.
      final mountOnly = SensorConfiguration.isMountOnly(sensor);
      final fullLabel = sensor.name + " · " + sensor.kind + (mountOnly ? " (mount only)" : "");
      final button = Button(mountOnly ? sensor.name + " · mount" : fullLabel, null, () -> {
        sensors.select(index);
        host.invalidateView();
      }, null, null, index == sensors.selectedIndex, accessibilityLabel: fullLabel);
      rows.push(Keyed("sensor:" + sensor.id, button));
      final robotId = sensors.robotId;
      if (simulating && !SensorConfiguration.isMountOnly(sensor)) {
        rows.push(live(robotId + "/" + sensor.id,
          () -> SensorReadings.latest(host.sensorPresentation(), robotId, sensor.id, sensor.maxRange)));
      }
    }
    return rows;
  }

  /** The devices on a card; no card while there are none, which would draw an empty box. */
  static function deviceList(rows:Array<Keyed>):View
    return rows.length == 0 ? Column(rows, listStyle()) : StudioPanel.card(rows);

  static function buildDeviceActions(host:SensorPanelHost, assembly:Null<AssemblyDefinition>,
      ownership:Null<ScriptOwnershipSurface>, editableSensors:Bool, machineNote:String):View {
    final sensors = SensorConfiguration.of(host.documentSession);
    final canAdd = ownership == null && assembly == null && editableSensors;
    function addHelp(help:String):String return if (assembly != null) machineNote else if (ownership != null)
      "Sensors of this scene are defined by its script" else if (!editableSensors)
      "Remote robot configuration is read-only" else help;
    function addButton(key:String, label:String, kind:String, help:String):Keyed {
      return Keyed(key, StudioPanel.toolTile(label, IconName.Plus, () -> sensors.add(kind),
        ToolTileOptions(enabled: canAdd, tooltip: addHelp(help))));
    }
    return StudioPanel.toolGrid("sensor-actions", [
      addButton("add-lidar", "LiDAR", "lidar", "Add a LiDAR to the selected robot"),
      addButton("add-imu", "IMU", "imu", "Add an IMU to the selected robot"),
      addButton("add-camera", "Camera mount", "camera",
        "Mark where a camera is mounted. It gives no image: only cameras a project declares do"),
      Keyed("remove", StudioPanel.toolTile("Remove", IconName.Trash, () -> sensors.removeSelected(),
        ToolTileOptions(enabled: ownership == null && editableSensors && sensors.selected() != null, danger: true)))
    ]);
  }

  static function buildRuntimeActions(host:SensorPanelHost, context:BuildContext,
      ownership:Null<ScriptOwnershipSurface>, outdated:Bool):View {
    final commands = host.commands;
    // The command owns each action's enabled state, so nothing here can be pressed that the toolbar refuses.
    function commandAction(commandId:String, label:String, explanation:String,
        variant:ButtonVariant = ButtonVariant.Secondary):View {
      return Tooltip(CommandButton(commandId, commands, variant:, displayLabel: label), Text(explanation),
        placement: TooltipPlacement.Below);
    }
    // The toolbar has these actions too, so here their accessible names say which panel's they are.
    function repeatedAction(commandId:String, label:String, explanation:String):View {
      final enabled = context.commandFlags(commands, commandId) & 1 != 0;
      return Tooltip(Button(label, null, () -> _ = commands.execute(commandId), enabled,
        accessibilityLabel: "Sensors: " + label), Text(explanation), placement: TooltipPlacement.Below);
    }
    final applied = host.machineSimulation.appliedRevision != 0;
    final apply = Keyed("apply", commandAction("sim.rebuild", applied ? "Rebuild" : "Apply",
      applied ? "Rebuild the simulation with the current configuration"
      : "Build the simulation with the current configuration",
      outdated ? ButtonVariant.Primary : ButtonVariant.Secondary));
    final runtimeRows:Array<Keyed> = [];
    // The toolbar has Undo, Redo and the transport for every document; only a scripted setup, which is run and
    // overridden from this panel, repeats them here.
    if (ownership == null) {
      runtimeRows.push(Keyed("configuration", Row([apply], actionRowStyle())));
    } else {
      runtimeRows.push(Keyed("configuration", Row([
        Keyed("undo",
          repeatedAction("editor.undo", "Undo", "Undo" + host.shortcutHint("editor.undo") + ": revert the last edit")),
        Keyed("redo",
          repeatedAction("editor.redo", "Redo",
          "Redo" + host.shortcutHint("editor.redo") + ": repeat the undone edit")),
        apply
      ], actionRowStyle())));
      runtimeRows.push(Keyed("playback", Row([
        Keyed("run", commandAction("sim.play", "Run",
          "Run" + host.shortcutHint("sim.toggle") + ": start or resume the simulation")),
        Keyed("pause", repeatedAction("sim.pause", "Pause",
          "Pause" + host.shortcutHint("sim.toggle") + ": freeze time, keeping the simulation")),
        Keyed("step", repeatedAction("sim.step", "Step",
          "Step" + host.shortcutHint("sim.step") + ": advance the simulation by one step")),
        Keyed("reset", repeatedAction("sim.reset", "Reset",
          "Reset" + host.shortcutHint("sim.reset") + ": return to the starting state and stay in Simulate")),
        Keyed("design", repeatedAction("sim.stop", "Stop",
          "Stop" + host.shortcutHint("sim.stop") + ": discard the simulation and return to editing"))
      ], actionRowStyle())));
    }
    final runtimeGroup = RootModifier();
    runtimeGroup.semantics = Semantics(AccessibilityRole.Group, "Sensors simulation controls");
    return runtimeGroup.modify(Column(runtimeRows, actionColumnStyle()));
  }

  static function buildBackendActions(host:SensorPanelHost, ownership:Null<ScriptOwnershipSurface>):View {
    final simulation = host.machineSimulation;
    function setBackend(target:Int):Void {
      if (ownership == null) simulation.setBackend(target);
      else try {
        ownership.setOverride(SIMULATION_TARGET, "backend", "integer", target);
        host.refreshScriptMaterialization("Physics backend override changed");
      } catch (error:Exception) host.log("Override rejected: " + '$error');
    }
    return Row([
      Keyed("deterministic", Button("Test backend", null,
        () -> setBackend(BACKEND_DETERMINISTIC),
        selected: simulation.backend == BACKEND_DETERMINISTIC)),
      Keyed("mujoco", Button("MuJoCo", null, () -> setBackend(BACKEND_MUJOCO),
        selected: simulation.backend == BACKEND_MUJOCO))
    ], actionRowStyle());
  }

  static function insertScriptOwnershipControls(host:SensorPanelHost, ownership:ScriptOwnershipSurface,
      content:Array<Keyed>):Void {
    final overrideLabel = ownership.overridesEnabled ? "Disable overrides" : "Enable overrides";
    content.insert(4, Keyed("script-actions",
      StudioPanel.card([Keyed("source", Row([Keyed("reload", Button("Reload script", null, () -> host.reloadScript())),
      Keyed("overrides", Button(overrideLabel, null, () -> {
        ownership.setOverridesEnabled(!ownership.overridesEnabled);
        host.refreshScriptMaterialization(ownership.overridesEnabled ? "Overrides enabled" : "Overrides disabled");
      }))], actionRowStyle())),
        Keyed("revert", Row([Keyed("revert-simulation", Button("Revert simulation", null, () -> {
      if (ownership.revertTarget(SIMULATION_TARGET))
        host.refreshScriptMaterialization("Simulation settings reverted to script values");
    })),
      Keyed("remove-stale", Button("Remove stale", null, () -> {
      if (ownership.removeStaleOverrides()) host.refreshScriptMaterialization("Stale overrides removed");
    }))], actionRowStyle()))], childGap: 8.0)));
    content.insert(5, Keyed("simulation-origins",
      EditorStyles.textLines(ownership.propertyOrigins(SIMULATION_TARGET, ["backend", "timestep"]))));
    content.insert(6, Keyed("robot-origins",
      EditorStyles.textLines(["Robot pose"]
      .concat(ownership.propertyOrigins(SensorConfiguration.of(host.documentSession).robotId,
      ["position", "rotation"])))));
  }

  function appendSelectedSensor(host:SensorPanelHost, selected:Sensor,
      ownership:Null<ScriptOwnershipSurface>, editableSensors:Bool, content:Array<Keyed>):Void {
    final sensors = SensorConfiguration.of(host.documentSession);
    if (ownership != null) {
      final sensorTarget = sensors.robotId + "/" + selected.id;
      final sensorFields = [
        "updateRate",
        "noiseStddev",
        "noiseSeed",
        "mount.frameId",
        "mount.position",
        "mount.rotation"
      ];
      if (selected.kind == "lidar") {
        sensorFields.push("rayCount");
        sensorFields.push("maxRange");
        sensorFields.push("startAngleRadians");
        sensorFields.push("fieldOfViewRadians");
      }
      content.push(Keyed("sensor-origin",
        EditorStyles.textLines(["Value origins"].concat(ownership.propertyOrigins(sensorTarget, sensorFields)))));
      content.push(Keyed("rate-actions", Row([Keyed("decrease", Button("Rate -1 Hz", null, () -> {
        try {
          ownership.setSensorRate(sensors.robotId, selected.id, Math.max(0, selected.updateRate - 1));
          host.refreshScriptMaterialization("Sensor rate override changed");
        } catch (error:Exception) host.log("Override rejected: " + '$error');
      }, ownership.overridesEnabled)),
        Keyed("increase", Button("Rate +1 Hz", null, () -> {
        try {
          ownership.setSensorRate(sensors.robotId, selected.id, selected.updateRate + 1);
          host.refreshScriptMaterialization("Sensor rate override changed");
        } catch (error:Exception) host.log("Override rejected: " + '$error');
      }, ownership.overridesEnabled)),
        Keyed("revert", Button("Revert rate", null, () -> {
        if (ownership.revertSensorRate(sensors.robotId, selected.id))
          host.refreshScriptMaterialization("Sensor rate reverted to script value");
      }, ownership.overridesEnabled))], actionRowStyle())));
      if (!ownership.overridesEnabled) {
        content.push(Keyed("rate-locked",
          Text("Enable overrides above to change the script's values.", null,
          host.themeTokens().textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
      content.push(Keyed("sensor-revert", Button("Revert selected sensor", null, () -> {
        if (ownership.revertTarget(sensorTarget)) host.refreshScriptMaterialization("Sensor overrides reverted");
      }, ownership.overridesEnabled)));
    }
    final editable = ownership == null && editableSensors;
    var properties = sensorProperties;
    if (properties == null || sensorInspectorSensor != selected || sensorInspectorModel != sensors.model) {
      properties = sensors.properties();
      sensorProperties = properties;
      sensorInspectorSensor = selected;
      sensorInspectorModel = sensors.model;
    }
    // Stacked rows give both field labels ("Maximum range", "Mount ownership") and long read-only values
    // ("imu 2, joint_encoder 3", "None (mount only)") full dock width without wrapping labels or clipping values.
    final inspectorStyle = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit()};
    final inspector = PropertyInspector(properties, inspectorStyle, null, null, null, "Sensor configuration",
      enabled: editable, stackedRows: true, scrollable: false);
    // Each sensor has its own mount, so edited controls reset when the selection changes.
    content.push(Keyed("properties:" + selected.id, inspector));
  }

  /** Retained by the observable document, sensor, simulation, session, and world fields it reads. */
  public function build(host:SensorPanelHost, context:BuildContext):View {
    final simulation = host.machineSimulation;
    final session = host.machineSession;
    final sensors = SensorConfiguration.of(host.documentSession);
    final ownership = host.scriptOwnership();
    final pending = host.isSimulationPending();
    final backend = simulation.userBackendName();
    final editableSensors = sensors.isEditable();
    final tokens = host.themeTokens();
    // A generated machine has its robots and sensors from its project; sensors added here would be on another robot.
    final assembly = session.projectAssemblyDefinition;
    final machineNote = "Sensors of this machine are defined in its project";
    final machineIds = assembly == null ? [] : assemblyRobotIds(session, assembly);
    final style = EditorStyles.fillStyle();
    style.background = tokens.surface;
    final outdated = pending && simulation.isActive();

    final content:Array<Keyed> = [
      Keyed("heading", StudioPanel.sectionBar("SENSORS", tokens)),
      Keyed("apply-state",
        StudioPanel.badge(if (outdated) "Pending changes · rebuild required" else if (simulation.isActive())
        "Configuration applied" else "No active simulation · Play builds one",
        if (outdated) tokens.accent else if (simulation.isActive()) tokens.success else tokens.textSecondary, tokens)),
      Keyed("simulation-mode",
        Text("Mode: "
        + (if (simulation.isActive())(if (simulation.isRunning()) "Running" else "Paused") else "Design"))),
      Keyed("ownership", ownership == null ? Text("Origin: document") : EditorStyles.textLines([
        "Origin: script",
        ownership.reference,
        'configuration v${ownership.configurationVersion}'
      ])),
      Keyed("robots-heading", spacedHeading(host, "ROBOTS")),
      Keyed("robots", StudioPanel.card(buildRobotRows(host, assembly, ownership, machineIds))),
      Keyed("backend-heading", spacedHeading(host, "PHYSICS · " + backend.toUpperCase())),
      Keyed("backend-actions", buildBackendActions(host, ownership)),
      Keyed("devices-heading", spacedHeading(host, "DEVICES")),
      Keyed("actions", buildDeviceActions(host, assembly, ownership, editableSensors, machineNote)),
      Keyed("list", deviceList(buildDeviceRows(host, assembly, machineNote)))
    ];
    if (ownership != null) insertScriptOwnershipControls(host, ownership, content);
    if (!editableSensors) {
      content.push(Keyed("read-only",
        Text("Remote robot configuration is read-only")));
    }
    final selected = sensors.selected();
    if (selected != null) appendSelectedSensor(host, selected, ownership, editableSensors, content);
    content.push(Keyed("fidelity-heading", spacedHeading(host, "PREVIEW FIDELITY")));
    content.push(Keyed("fidelity", FidelityPanel.build(host)));
    content.push(Keyed("runtime-heading", spacedHeading(host, "SIMULATION")));
    content.push(Keyed("runtime-actions", buildRuntimeActions(host, context, ownership, outdated)));

    // Problems come first: the panel is long, and below its settings nobody would see them.
    var problems = [for (diagnostic in sensors.diagnostics()) diagnosticText(sensors, diagnostic)];
    if (simulation.error != null) problems.push("Simulation: " + simulation.error);
    problems = problems.concat(simulation.collisionWarnings).concat(sensors.repairs());
    if (ownership != null) problems = problems.concat(ownership.diagnostics);
    content.insert(1, Keyed("live-problems", TrackedScope("live-problems", () -> {
      host.sensorPresentation();
      return problemLines(host, deviceProblems(host));
    })));
    if (problems.length > 0) content.insert(1, Keyed("problems", problemLines(host, problems)));
    final contentStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      // Around the content and not on the scroll view, which would leave as much of the panel's end out of reach.
      padding = Insets(12.0, 14.0, 12.0, 14.0),
      childGap = 6.0
    };
    return ScrollView(Column(content, contentStyle), style);
  }

  static function problemLines(host:SensorPanelHost, lines:Array<String>):View {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4.0};
    return Column([
      for (index in 0...lines.length) Keyed("problem:" + index, Text(lines[index], null,
        host.themeTokens().danger, TextStyleOverride.paragraph(TextWrap.WordCharacter)))
    ], style);
  }

  /** A model problem in words, with the sensor it is about: its code and path mean nothing to a user. */
  static function diagnosticText(sensors:SensorConfiguration, diagnostic:RobotCompileDiagnostic):String {
    for (index in 0...sensors.model.sensors.length) {
      final path = "sensors[" + index + "]";
      if (diagnostic.path == path || diagnostic.path.startsWith(path + "."))
        return sensors.model.sensors[index].name + ": " + diagnostic.message;
    }
    return diagnostic.message;
  }

  /** What stopped the running simulation's lasers and cameras. */
  static function deviceProblems(host:SensorPanelHost):Array<String> {
    if (!host.machineSimulation.isActive()) return [];
    final lasers = LaserProfileSessionProvider.host(host.machineSimulation);
    final laserFailure = lasers?.failure;
    return (laserFailure == null ? [] : ["Laser sensors stopped: " + laserFailure])
      .concat(host.simulatedCameraProblems());
  }

  /** The latest from a sensor the project declares: its laser or camera host's state, or its robot's stream. */
  static function declaredReading(host:SensorPanelHost, id:String, kind:String):String {
    final frame = host.sensorPresentation();
    if (kind == "laser") {
      final lasers = LaserProfileSessionProvider.host(host.machineSimulation);
      return lasers == null ? "Not simulated" : lasers.status(id);
    }
    if (kind == "camera") return host.simulatedCameraStatus(id);
    return SensorReadings.latest(frame, null, id);
  }

  /** The robots a simulation builds from the project's own machine, one for each of its controllers. */
  static function assemblyRobotIds(session:MachineDocumentSurface,
      assembly:AssemblyDefinition):Array<String> {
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
  public static function latest(presentation:Null<SensorPresentationSnapshot>, robotId:Null<String>, id:String,
      ?maxRange:Float):String {
    final frame = presentation?.sensorFrame(robotId, id);
    if (presentation != null && frame != null) {
      final age = presentation.simulationTime - Int64.toFloat(frame.sourceTimestampNs) * 1e-9;
      // The presented pose can be a little older than the newest reading.
      return describe(frame, maxRange) + (age < -0.1 ? "" : " · " + rounded(Math.max(0.0, age)) + " s ago");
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

/** What the sensor panel needs of a host. */
class SensorPanelHosts {
  public static final KEY = ExtensionKey<SensorPanelHost>("sim.sensor-panel-host", raw -> raw as? SensorPanelHost);

  /**
   * The capability attached to `owner`, or `owner` itself when it implements the interface, else one made over the
   * simulation services of `owner` and kept in its slot; null without them.
   */
  @:borrowed public static function of(owner:Null<WorkbenchHost>):Null<SensorPanelHost> {
    if (owner == null) return null;
    final attached = owner.extensions.get(KEY) ?? (owner as? SensorPanelHost);
    if (attached != null) return attached;
    final service = owner.extensions.get(MachineSimulationServices.HOST);
    final transport = owner.extensions.get(SimulationHostServices.TRANSPORT);
    if (service == null || transport == null) return null;
    return owner.extensions.getOrCreate(KEY, () -> EditorSensorPanelHost(owner, service, transport));
  }
}
