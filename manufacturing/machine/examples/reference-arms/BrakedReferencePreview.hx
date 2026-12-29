import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblySensor;
import materia.assembly.AssemblyFrames;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.project.SceneArtifact;
import std.json.JsonObject;

/** Frozen supplier geometry with whole-module inertials and brake-capable drives. */
class BrakedReferencePreview {
  public static function slowMove():Void {
    final root = ReferenceAssetLocation.DIRECTORY + "/arm-design";
    final scene = SceneArtifact.decode(std.fs.Files.read(root + "/zeroerr-braked.mtrg").unwrap());
    final definition:AssemblyDefinition = SceneDefinitions.of(scene);
    final joints = [for (j in definition.joints) if (j.type != "fixed") j];
    final distance = 5 * Math.PI / 180;
    for (j in joints) {
      j.limits.velocity = 2 * Math.PI / 180;
      j.limits.acceleration = 4 * Math.PI / 180;
    }
    final out = [for (_ in joints) 0.0];
    out[1] = distance;
    // Runtime coordinates start at the saved inspection pose, not the supplier zero.
    scene.machineMotion = {
      belts: [],
      program: {
        axes: [for (j in joints) j.id],
        waypoints: [out, [for (_ in joints) 0.0]],
        loop: false,
        positionTolerance: 0.005
      }
    };
    std.fs.Files.write(root + "/zeroerr-slow.mtrg", SceneArtifact.encode(scene)).unwrap();
    println("Single J2 excursion: +5 degrees and return; 2 deg/s, 4 deg/s^2; one pass, then powered hold");
  }

  public static function run():Void {
    final root = ReferenceAssetLocation.DIRECTORY;
    final vendor = root + "/../../zeroerr-arm";
    final baseline = StudyInput.read(vendor + "/reference-baseline.json");
    final layout = StudyInput.read(vendor + "/reference-layout.json");
    final config = StudyInput.read(vendor + "/original-comparison-config.json");
    final lumps = StudyInput.object(baseline, "wholeModuleLumps");
    final ratings = StudyInput.object(baseline, "ratingsAtAssumedNominal100");
    final catalogs = StudyInput.object(config, "catalog");
    final nominalRatio = StudyInput.number(baseline, "nominalRatioForDiagnostics");
    if (std.crypto.Sha256
      .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(vendor + "/reference-layout.json").unwrap())).toHex()
      != baseline.string("layoutSha256")) {
      throw "Frozen layout changed";
    }
    final scene = SceneArtifact.decode(std.fs.Files.read(root + "/arm-design/zeroerr-original.mtrg").unwrap());
    final definition:AssemblyDefinition = SceneDefinitions.of(scene);
    final occurrences = StudyInput.rows(layout, "occurrences");
    final densities:Map<String, Float> = [
      "base" => 2810,
      "baseCover" => 2700,
      "upperArm" => 2810,
      "forearm" => 2700,
      "elbowOutputAdapter" => 2810,
      "elbowHousingAdapter" => 2810,
      "toolFlange" => 2810
    ];
    for (part in scene.parts) {
      var module:Null<JsonObject> = null;
      final members = [for (o in definition.occurrences) if (o.definition == part.id) o.id];
      if (members.length == 0) throw "Unplaced reference part";
      for (row in occurrences) {
        if (StudyInput.has(row, "statorSolid")
          && members[0].startsWith(StudyInput.text(row, "id") + "-")) {
          module = row;
        }
      }
      if (module != null) {
        part.physicalMassKg = 0;
        part.physicalMassDeclared = true;
        part.physicalInertiaKgM2 = [for (_ in 0...9) 0.0];
        if (members[0].endsWith("-stator")) {
          final family = module.string("asset") == "asset2" ? "eRob110T" : "eRob70T";
          final lump = StudyInput.object(lumps, family);
          final mass = StudyInput.number(lump, "massKg");
          final cog = StudyInput.numbers(lump, "cogMm");
          final rotation = StudyInput.table(lump, "manualToAssetRotation");
          final origin = StudyInput.numbers(lump, "outputOriginAssetMm");
          final packed = StudyInput.numbers(lump, "inertiaAtOutputGmm2");
          final tensor = [
            packed[0],
            packed[3],
            packed[4],
            packed[3],
            packed[1],
            packed[5],
            packed[4],
            packed[5],
            packed[2]
          ];
          var squared = 0.0;
          for (v in cog) squared += v * v * 1e-6;
          for (i in 0...3) {
            for (j in 0...3) {
              tensor[i * 3 + j] = tensor[i * 3 + j] * 1e-9 - mass * ((i
                == j ? squared : 0.0) - cog[i] * cog[j] * 1e-6);
            }
          }
          final center = origin.copy();
          for (i in 0...3) {
            for (j in 0...3) center[i] += rotation[i][j] * cog[j];
          }
          part.centerOfMass = [for (v in center) v * 0.001 / scene.metresPerUnit];
          final rotated = [for (_ in 0...9) 0.0];
          for (i in 0...3) {
            for (j in 0...3) {
              for (k in 0...3) {
                for (l in 0...3) {
                  rotated[i
                    * 3 + j] += rotation[i][k] * tensor[k * 3 + l] * rotation[j][l];
                }
              }
            }
          }
          part.physicalMassKg = mass;
          part.physicalInertiaKgM2 = rotated;
        }
      } else if (part.id != "comparison-tool") {
        final density = densities.exists(members[0]) ? densities.get(members[0]) : 2700.0;
        final volume = part.volume;
        if (volume == null) throw "Reference part has no geometric volume: " + part.id;
        part.physicalMassKg = volume * density * Math.pow(scene.metresPerUnit, 3);
        part.physicalMassDeclared = true;
        final inertia = part.inertia;
        if (inertia == null) throw "Reference part has no geometric inertia: " + part.id;
        part.physicalInertiaKgM2 = [for (v in inertia) v * density * Math.pow(scene.metresPerUnit, 5)];
      }
    }
    final actuators:Array<AssemblyActuator> = [];
    final sensors:Array<AssemblySensor> = [];
    definition.actuators = actuators;
    definition.sensors = sensors;
    final joints = [for (j in definition.joints) if (j.type != "fixed") j];
    if (joints.length != 6) throw "Expected six frozen joints";
    for (i in 0...6) {
      final joint = joints[i];
      final family = i < 3 ? "eRob110T" : "eRob70T";
      final rating = StudyInput.object(ratings, family);
      final catalog = StudyInput.object(catalogs, family);
      final rated = StudyInput.number(rating, "ratedNm");
      final startStopPeak = StudyInput.number(rating, "repeatedStartStopPeakNm");
      // The native runtime owns servo holding and its brake release interlock.
      joint.passive = false;
      final inertia = StudyInput.number(catalog, "motorRotorInertiaGmm2") * 1e-9 * Math.pow(nominalRatio + 1, 2);
      actuators.push({
        id: joint.id + "-module",
        joint: joint.id,
        drive: "servo",
        maxEffort: rated,
        maxRate: Math.PI,
        rotorInertia: inertia,
        // Existing simulator defaults, not measured vendor gains.
        servoStiffness: startStopPeak / 0.01,
        servoDamping: startStopPeak,
        ratedTorque: rated,
        peakTorque: startStopPeak,
        ratedSpeed: Math.PI,
        maxSpeed: Math.PI,
        assumed: ["Offline preview only; nominal ratio 100 and simulator servo gains; not hardware tuning"],
        brake: {
          id: joint.id + "-brake",
          releaseChannel: joint.id + "-release",
          releasedSensor: joint.id + "-released",
          holdingEffort: StudyInput.number(rating, "brakeStaticAcceptanceNm"),
          releaseDelay: 0.0,
          applicationDelay: 0.0,
          releaseTimeoutMs: 1000,
          feedbackMaxAgeMs: 100
        }
      });
      sensors.push({id: joint.id + "-released", kind: "brake_released", joint: joint.id});
    }
    // Dedicated offline cabinet; native brake interlock, no hardware connection.
    scene.controllers = [{
      id: "zeroerr-inspection",
      kind: "robot",
      joints: [for (j in joints) j.id],
      sensors: [for (s in sensors) s.id],
      channels: [for (j in joints) j.id + "-release"],
      analogChannels: []
    }];
    scene.project = {dynamicParts: [], motions: []};
    // Round-trip before reporting to exercise the same artifact validation as the app.
    final bytes = SceneArtifact.encode(scene);
    final decoded = SceneArtifact.decode(bytes);
    final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(decoded),
      AssemblyPhysicalPartView.fromSceneArtifact(decoded),
      decoded.assemblyState);
    var mass = 0.0;
    for (link in converted.model.links) mass += link.mass;
    if (Math.abs(mass - 24.827373568836893) > 1e-8) throw "Whole-module mass mismatch: " + mass;
    final out = root + "/arm-design/zeroerr-braked.mtrg";
    std.fs.Files.write(out, bytes).unwrap();
    final zero = materia.cad.modeling.AssemblyState(definition);
    final bodies:Array<JsonObject> = [];
    for (o in definition.occurrences) {
      final part = [for (p in scene.parts) if (p.id == o.definition) p][0];
      if (part.physicalMassKg == 0) continue;
      final pose = zero.worldPose(o.id);
      final c = part.centerOfMass;
      if (c == null) throw "Reference part has no centre of mass: " + part.id;
      final p = AssemblyFrames.transformPoint(pose, c[0], c[1], c[2]);
      bodies.push(StudyReport.row([
        "id" => o.id,
        "massKg" => part.physicalMassKg,
        "centerMetres" => [p.x * scene.metresPerUnit, p.y * scene.metresPerUnit, p.z * scene.metresPerUnit],
        "rotation" => AssemblyFrames.toRotationMatrix(pose),
        "localInertia" => part.physicalInertiaKgM2
      ]));
    }
    std.fs.Files.writeText(root + "/arm-design/zeroerr-braked-inertials.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({totalMassKg: mass, bodies: bodies}),
      "  ")).unwrap();
    println("Stationary original preview: "
      + out + "; total mass=" + mass + " kg; brakes=" + converted.model.brakes.length);
  }
}
