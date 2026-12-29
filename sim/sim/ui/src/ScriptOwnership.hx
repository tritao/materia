package materia.sim.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import materia.project.CanonicalJson;
import materia.project.scene.SceneObjectData;
import materia.project.scene.ScriptOverrideRecord;
import materia.project.scene.ScriptOwnershipRecord;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.sim.ui.ScriptOverrides.ScriptSettings;
import materia.sim.ui.SensorPanel.ScriptOwnershipSurface;

/** Materialized script baseline and overrides before the host builds its scene wrapper. */
typedef ScriptedMaterializationData = {
  var objects:Array<SceneObjectData>;
  var sensors:SensorConfiguration;
  var backend:Int;
  var timestep:Float;
}

/**
 * Non-Disposable wrapper so `ExtensionMap.clear()` during script reload does not prematurely
 * dispose a reused `ScriptOwnership`; the session lifecycle owns disposal explicitly.
 */
private class ScriptOwnershipSlot {
  public function new(public final ownership:ScriptOwnership) {}
}

/** Owns a script baseline plus stable-ID document overrides. Scripts are unsandboxed compiled Haxe. */
class ScriptOwnership implements ScriptOwnershipSurface implements std.Disposable {
  /** Session extension slot carrying the active document's `ScriptOwnership`. */
  public static final SESSION_KEY = ExtensionKey<ScriptOwnership>("sim.script-ownership",
    raw -> (raw as? ScriptOwnershipSlot)?.ownership,
    value -> ScriptOwnershipSlot(value));

  public final document:EditorDocument;
  public private(set) var configurationVersion:Int;
  public private(set) var configurationSha256:String;
  public private(set) var savedVersion:Int;
  public private(set) var overridesEnabled:Bool;
  public private(set) var diagnostics:Array<String> = [];
  public private(set) var staleOverrides:Array<String> = [];
  public private(set) var identityMismatch:Null<String> = null;
  var baseline:ScriptedSetup;
  final overrides:Map<String, ScriptOverrideRecord> = Map();

  public function new(public private(set) var reference:String, ?record:ScriptOwnershipRecord,
      ?sharedDocument:EditorDocument) {
    document = sharedDocument ?? EditorDocument("script-overrides");
    if (record == null) {
      overridesEnabled = false;
      savedVersion = 0;
    } else {
      final loaded:ScriptOwnershipRecord = record;
      overridesEnabled = loaded.overridesEnabled;
      savedVersion = loaded.version;
      for (item in loaded.overrides)
        overrides.set(ScriptOverrides.key(item.targetId, item.property), ScriptOverrides.copy(item));
    }
    baseline = ScriptedSetup();
    final provider = SetupScriptRegistry.provider(reference);
    try provider().evaluate(baseline) catch (error:Exception) {
      baseline.dispose();
      throw error;
    }
    try validateSetup(baseline, reference) catch (error:Exception) {
      baseline.dispose();
      throw error;
    }
    configurationVersion = baseline.version;
    configurationSha256 = contentHash(baseline);
    if (record != null) {
      try verifyIdentity(record) catch (error:Exception) {
        baseline.dispose();
        throw error;
      }
    }
    if (record != null) refreshDiagnostics();
    document.markSaved();
  }

  /** Re-evaluates the setup script and commits the candidate only if `build` succeeds. */
  public function withReload<T>(build:(ScriptedMaterializationData) -> T):T {
    final candidate = ScriptedSetup();
    final previous = baseline;
    final provider = SetupScriptRegistry.provider(reference);
    try provider().evaluate(candidate) catch (error:Exception) {
      candidate.dispose();
      throw error;
    }
    try validateSetup(candidate, reference) catch (error:Exception) {
      candidate.dispose();
      throw error;
    }
    baseline = candidate;
    configurationVersion = candidate.version;
    configurationSha256 = contentHash(candidate);
    refreshDiagnostics();
    try {
      final result = build(materializeData());
      previous.dispose();
      return result;
    } catch (error:Exception) {
      baseline = previous;
      configurationVersion = previous.version;
      configurationSha256 = contentHash(previous);
      candidate.dispose();
      refreshDiagnostics();
      throw error;
    }
  }

  /** Evaluates the current baseline and overrides into fresh sensors and copied scene objects. */
  public function materializeData():ScriptedMaterializationData {
    final source = baseline.sensors;
    if (source == null) throw "Script baseline sensors are unavailable";
    final sensors = SensorConfiguration(source.records(), document);
    try {
      final objects = cloneObjects();
      final settings = ScriptSettings(baseline.backend, baseline.timestep);
      applyOverrides(sensors, objects, settings);
      validateSensors(sensors);
      if (!settings.valid()) {
        throw "Invalid overridden simulation settings";
      }
      return {objects: objects, sensors: sensors, backend: settings.backend, timestep: settings.timestep};
    } catch (error:Exception) {
      sensors.dispose();
      throw error;
    }
  }

  public function setOverridesEnabled(value:Bool):Bool {
    if (value == overridesEnabled) return false;
    final before = overridesEnabled;
    document.apply(EditOperation(value ? "Enable script overrides" : "Disable script overrides",
      () -> overridesEnabled = value,
      () -> overridesEnabled = before));
    return true;
  }

  public function setSensorRate(robotId:String, sensorId:String, value:Float):Bool {
    return setOverride(robotId + "/" + sensorId, "updateRate", "number", value);
  }

  public function revertSensorRate(robotId:String, sensorId:String):Bool {
    return revertOverride(robotId + "/" + sensorId, "updateRate");
  }

  public function sensorRateOrigin(robotId:String, sensorId:String):String return origin(robotId + "/" + sensorId,
    "updateRate");

  public function setOverride(targetId:String, property:String, kind:String, value:Null<Any>):Bool {
    if (!overridesEnabled) throw "Enable overrides before changing script-owned values";
    final next = ScriptOverrides.record(targetId, property, kind, value);
    ScriptOverrides.validate(next);
    final k = ScriptOverrides.key(targetId, property);
    final before = overrides.get(k);
    if (before != null && before.kind == next.kind && before.encodedValue == next.encodedValue) return false;
    overrides.set(k, next);
    try validateCandidate(k) catch (error:Exception) {
      if (before != null) overrides.set(k, before);
      else overrides.remove(k);
      refreshDiagnostics();
      throw error;
    }
    if (before != null) overrides.set(k, before);
    else overrides.remove(k);
    document.apply(EditOperation("Override " + property, () -> overrides.set(k, next), () -> {
      if (before != null) overrides.set(k, before);
      else overrides.remove(k);
    }));
    refreshDiagnostics();
    return true;
  }

  public function revertOverride(targetId:String, property:String):Bool {
    final k = ScriptOverrides.key(targetId, property);
    final before = overrides.get(k);
    if (before == null) return false;
    document.apply(EditOperation("Revert " + property,
      () -> overrides.remove(k),
      () -> overrides.set(k, before)));
    refreshDiagnostics();
    return true;
  }

  public function origin(targetId:String, property:String):String return (overridesEnabled
    && overrides.exists(ScriptOverrides.key(targetId,
    property))) ? "override" : "script";

  public function propertyOrigins(targetId:String,
      properties:Array<String>):Array<String> return [for (property in properties) property + ": " + origin(targetId,
    property)];

  public function revertTarget(targetId:String):Bool {
    final removed:Array<ScriptOverrideRecord> = [];
    for (value in overrides) {
      final item = value;
      if (item.targetId == targetId) removed.push(item);
    }
    if (removed.length == 0) return false;
    document.apply(EditOperation("Revert script overrides for " + targetId, () -> {
      for (item in removed) overrides.remove(ScriptOverrides.key(item.targetId, item.property));
    }, () -> {
      for (item in removed) overrides.set(ScriptOverrides.key(item.targetId, item.property), item);
    }));
    refreshDiagnostics();
    return true;
  }

  public function removeStaleOverrides():Bool {
    if (staleOverrides.length == 0) return false;
    final removed:Array<ScriptOverrideRecord> = [];
    for (k in staleOverrides) {
      final item = overrides.get(k);
      if (item != null) removed.push(item);
    }
    document.apply(EditOperation("Remove stale script overrides", () -> {
      for (item in removed) overrides.remove(ScriptOverrides.key(item.targetId, item.property));
    }, () -> {
      for (item in removed) overrides.set(ScriptOverrides.key(item.targetId, item.property), item);
    }));
    refreshDiagnostics();
    return true;
  }

  public function backend():Int {
    final item = overrides.get(ScriptOverrides.key(ScriptOverrides.SIMULATION_TARGET, "backend"));
    return overridesEnabled && item != null ? ScriptOverrides.intValue(ScriptOverrides.value(item)) : baseline.backend;
  }

  public function timestep():Float {
    final item = overrides.get(ScriptOverrides.key(ScriptOverrides.SIMULATION_TARGET, "timestep"));
    return overridesEnabled && item != null
      ? ScriptOverrides.numberValue(ScriptOverrides.value(item)) : baseline.timestep;
  }

  public function markSaved():Void {
    savedVersion = configurationVersion;
    document.markSaved();
    refreshDiagnostics();
  }

  public function record():ScriptOwnershipRecord {
    final packageIdentity = SetupScriptRegistry.identity(reference);
    final values:Array<ScriptOverrideRecord> = [];
    for (value in overrides) values.push(ScriptOverrides.copy(value));
    values.sort((a, b) -> std.Comparison.compare(a.targetId + "/" + a.property, b.targetId + "/" + b.property));
    return {
      reference: reference,
      version: configurationVersion,
      identityVersion: 1,
      packageId: packageIdentity.packageId,
      packageVersion: packageIdentity.packageVersion,
      sourceSha256: packageIdentity.sourceSha256,
      configurationSha256: configurationSha256,
      overrideVersion: ScriptOverrides.VERSION,
      overridesEnabled: overridesEnabled,
      overrides: values
    };
  }

  static function contentHash(value:ScriptedSetup):String {
    final sensors = value.sensors;
    if (sensors == null) throw "Scripted setup has no sensors";
    return CanonicalJson.digest({
      version: value.version,
      sensors: sensors.records(),
      objects: value.objects,
      backend: value.backend,
      timestep: value.timestep
    });
  }

  function verifyIdentity(record:ScriptOwnershipRecord):Void {
    final packageIdentity = SetupScriptRegistry.identity(reference);
    // Earlier files have no identity. They acquire one on their next save.
    if (record.identityVersion == null && record.packageId == null
      && record.packageVersion == null && record.sourceSha256 == null && record.configurationSha256 == null) {
      return;
    }
    if (record.identityVersion != 1
      || record.packageId != packageIdentity.packageId || record.packageVersion != packageIdentity.packageVersion
      || record.sourceSha256 != packageIdentity.sourceSha256 || record.configurationSha256
      != configurationSha256) {
      identityMismatch = 'Setup script identity mismatch: $reference';
    }
  }

  function applyOverrides(sensors:SensorConfiguration, objects:Array<SceneObjectData>, settings:ScriptSettings):Void {
    final found = Map<String, Bool>();
    final orderedKeys = [for (k in overrides.keys()) k];
    orderedKeys.sort((left, right) -> {
      final leftPriority = overrides.get(left)?.property == "mount.frameId" ? 0 : 1;
      final rightPriority = overrides.get(right)?.property == "mount.frameId" ? 0 : 1;
      return leftPriority == rightPriority ? std.Comparison.compare(left, right) : leftPriority - rightPriority;
    });
    for (k in orderedKeys) {
      final item = overrides.get(k) ?? throw "Missing script override: " + k;
      var applied = false;
      if (item.targetId == ScriptOverrides.SIMULATION_TARGET)
        applied = ScriptOverrides.applySimulation(item, settings, overridesEnabled);
      if (!applied) {
        for (robot in sensors.robotModels()) {
          if (item.targetId == robot.id) applied = applyRobot(item, sensors, robot.id);
          for (sensor in robot.model.sensors) {
            if (item.targetId == robot.id + "/" + sensor.id) {
              applied = ScriptOverrides.applySensor(item, sensor, robot.model, overridesEnabled);
            }
          }
        }
      }
      if (!applied) {
        for (object in objects) {
          if (item.targetId == object.id) applied = ScriptOverrides.applyObject(item, object, overridesEnabled);
        }
      }
      if (applied) found.set(k, true);
    }
    diagnostics = [];
    if (identityMismatch != null) diagnostics.push(identityMismatch);
    staleOverrides = [];
    if (savedVersion > 0 && savedVersion != configurationVersion)
      diagnostics.push('Configuration version changed from $savedVersion to $configurationVersion; stable-ID overrides were revalidated');
    for (k in orderedKeys) {
      if (!found.exists(k)) {
        staleOverrides.push(k);
        diagnostics.push("Stale or unsupported override: " + k);
      }
    }
    std.Comparison.sort(staleOverrides);
  }

  function refreshDiagnostics():Void {
    var sensors:Null<SensorConfiguration> = null;
    try {
      final source = baseline.sensors;
      if (source == null) throw "Script baseline sensors are unavailable";
      sensors = SensorConfiguration(source.records());
      final objects = cloneObjects();
      final settings = ScriptSettings(baseline.backend, baseline.timestep);
      applyOverrides(sensors, objects, settings);
      validateSensors(sensors);
    } catch (error:Exception) {
      if (diagnostics.length == 0) diagnostics = ['$error'];
    }
    sensors?.dispose();
  }

  function validateCandidate(changedKey:String):Void {
    final source = baseline.sensors;
    if (source == null) throw "Script baseline sensors are unavailable";
    final sensors = SensorConfiguration(source.records());
    defer sensors.dispose();
    final objects = cloneObjects();
    final settings = ScriptSettings(baseline.backend, baseline.timestep);
    applyOverrides(sensors, objects, settings);
    validateSensors(sensors);
    if (staleOverrides.contains(changedKey)) throw "Unknown override target or property: " + changedKey;
    if (!settings.valid()) {
      throw "Invalid overridden simulation settings";
    }
    for (object in objects) {
      if (!Math.isFinite(object.x) || !Math.isFinite(object.y)
        || !Math.isFinite(object.z) || !Math.isFinite(object.width) || !Math.isFinite(object.height)
        || !Math.isFinite(object.depth) || object.width <= 0 || object.height <= 0 || object.depth <= 0
        || !Math.isFinite(object.mass) || object.mass <= 0) {
        throw "Invalid overridden environment object";
      }
    }
  }

  static function validateSensors(sensors:SensorConfiguration):Void {
    for (robot in sensors.robotModels()) {
      final issues = RobotRuntimeCompiler.validate(robot.model, robot.profile);
      if (issues.length > 0) throw issues[0].code + ": " + issues[0].message;
    }
  }

  function cloneObjects():Array<SceneObjectData> return [for (object in baseline.objects) copyObject(object)];

  static function copyObject(source:SceneObjectData):SceneObjectData {
    final copy = SceneObjectData();
    copy.id = source.id;
    copy.label = source.label;
    copy.type = source.type;
    copy.x = source.x;
    copy.y = source.y;
    copy.z = source.z;
    copy.width = source.width;
    copy.height = source.height;
    copy.depth = source.depth;
    copy.collisionEnabled = source.collisionEnabled;
    copy.dynamicBody = source.dynamicBody;
    copy.mass = source.mass;
    copy.red = source.red;
    copy.green = source.green;
    copy.blue = source.blue;
    final appearance = source.appearance;
    copy.appearance = appearance == null ? null : {
      finish: appearance.finish,
      metallic: appearance.metallic,
      roughness: appearance.roughness
    };
    copy.materialId = source.materialId;
    copy.visible = source.visible;
    copy.hiddenBy = source.hiddenBy?.copy();
    copy.rotation = source.rotation?.copy();
    copy.cadGraph = source.cadGraph;
    copy.meshSnapshot = source.meshSnapshot;
    copy.sketchDraft = source.sketchDraft;
    final worker = source.worker;
    copy.worker = worker == null ? null : {
      asset: worker.asset,
      job: worker.job,
      zones: worker.zones.copy()
    };
    copy.extensions = SceneObjectData.copyExtensions(source.extensions);
    return copy;
  }

  static function validateSetup(value:ScriptedSetup, expectedReference:String):Void {
    final sensors = value.sensors;
    if (value.reference != expectedReference || value.reference.trim() == ""
      || value.version < 1 || sensors == null || value.objects == null
      || !Math.isFinite(value.timestep) || value.timestep <= 0) {
      throw "Invalid setup script result";
    }
    if (!ScriptOverrides.supportedBackend(value.backend)) throw "Unsupported setup physics backend";
    validateSensors(sensors);
  }

  function applyRobot(item:ScriptOverrideRecord,
      sensors:SensorConfiguration,
      robotId:String):Bool switch item.property {
    case "position":
      if (item.kind != "vector") return false;
      if (overridesEnabled)
        sensors.setRobotPose(robotId, ScriptOverrides.vectorValue(item), sensors.robotRotation(robotId));
      return true;
    case "rotation":
      if (item.kind != "vector") return false;
      if (overridesEnabled)
        sensors.setRobotPose(robotId, sensors.robotPosition(robotId), ScriptOverrides.vectorValue(item));
      return true;
    default:
      return false;
  }

  public function dispose():Void baseline.dispose();
}
