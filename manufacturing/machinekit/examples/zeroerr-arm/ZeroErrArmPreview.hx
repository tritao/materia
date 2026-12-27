import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.PosedParts;
import machinekit.robotics.ZeroErrReferenceArm;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

private typedef PairOverlap = {a:String, b:String, volumeMm3:Float};
private typedef PairFailure = {a:String, b:String, error:String};
private typedef ClearanceObservation = {
  joints:Array<Float>,
  overlaps:Array<PairOverlap>,
  indeterminatePairs:Array<PairFailure>
};
private typedef SolidProperties = {
  id:String,
  volumeMm3:Float,
  centroidMm:Array<Float>,
  inertiaMm5:Array<Array<Float>>
};
private typedef OccurrenceMesh = {id:String, material:Null<String>, vertices:Array<Float>, indices:Array<Int>};

class ZeroErrArmPreview {
  public static final DIRECTORY = "manufacturing/machinekit/examples/zeroerr-arm";
  static function straight():Bool return std.process.Environment.arguments().contains("--straight");
  static function revised():Bool return straight() || std.process.Environment.arguments().contains("--revised");
  static function buildDirectory():String return DIRECTORY + (straight()
    ? "/build/straight" : revised() ? "/build/revised" : "/build");
  static function layoutPath():String return straight() ? StraightArmPreparation.paths().layoutPath
    : DIRECTORY + (revised() ? "/revised-layout.json" : "/reference-layout.json");
  public static function make():ZeroErrReferenceArm return new ZeroErrReferenceArm(layoutPath(),
    straight() ? StraightArmPreparation.paths().vendorDirectory : buildDirectory() + "/vendor");

  /** Independent world-axis product of exponentials, using Rodrigues rotations. */
  static function expected(arm:ZeroErrReferenceArm,
      id:String,
      q:Array<Float>,
      definition:materia.assembly.AssemblyDefinition):Array<Float> {
    var frame = arm.referencePoses.get(id);
    if (frame == null) throw "Missing reference pose: " + id;
    // An off-axis local point also detects an incorrect wrist roll or orientation.
    var point = AssemblyFrames.transformPoint(frame, 17, -11, 7);
    var out = [point.x, point.y, point.z];
    // Only the tree ancestors of this member act on its reference point.
    var joints = definition.joints;
    var active:Map<String, Bool> = [], cursor = id;
    while (cursor != "base") {
      var found = false;
      for (joint in joints) {
        if (joint.child == cursor) {
          if (joint.type == "revolute") active.set(joint.id, true);
          cursor = joint.parent;
          found = true;
          break;
        }
      }
      if (!found) throw "Reference arm has a disconnected tree";
    }
    for (reverse in 0...6) {
      var i = 5 - reverse, name = 'j${i + 1}';
      if (!active.exists(name)) continue;
      var f = arm.jointFrames.get(name);
      if (f == null) throw "Missing joint frame: " + name;
      var a = AssemblyFrames.transformVector(f, 0, 1, 0);
      var x = out[0] - f.x, y = out[1] - f.y, z = out[2] - f.z;
      var c = Math.cos(q[i]), s = Math.sin(q[i]), d = a.x * x + a.y * y + a.z * z;
      out = [
        f.x + x * c + (a.y * z - a.z * y) * s + a.x * d * (1 - c),
        f.y + y * c + (a.z * x - a.x * z) * s + a.y * d * (1 - c),
        f.z + z * c + (a.x * y - a.y * x) * s + a.z * d * (1 - c)
      ];
    }
    return out;
  }

  static function near(a:Float, b:Float, label:String,
      tolerance:Float = 1e-5):Void if (!Math.isFinite(a) || Math.abs(a - b) > tolerance) throw '$label: $a != $b';

  public static function check(arm:ZeroErrReferenceArm):Void {
    println("Checking reference assembly and supplier solids");
    _ = std.io.Stdio.stdout().flush();
    arm.validate();
    var model = new AssemblyModel("mm");
    arm.addTo(model, "");
    var definition = model.definition("zeroerr-5kg");
    var moving = [for (j in definition.joints) if (j.type == "revolute") j];
    if (moving.length != 6) throw "ZeroErr arm must have six revolute joints";
    for (j in moving) {
      if (j.passive != true
        || j.driven == true) {
        throw "Uncommissioned reference joints must be passive";
      }
    }
    var state = new AssemblyState(definition);
    for (entry in arm.components()) {
      var actual = state.worldPose(entry.id);
      var ref = arm.referencePoses.get(entry.id);
      if (ref == null) throw "Missing reference pose: " + entry.id;
      near(actual.x, ref.x, entry.id + " zero x");
      near(actual.y, ref.y, entry.id + " zero y");
      near(actual.z, ref.z, entry.id + " zero z");
      var a = AssemblyFrames.toRotationMatrix(actual), b = AssemblyFrames.toRotationMatrix(ref);
      for (i in 0...9) near(a[i], b[i], entry.id + " zero orientation");
    }
    PosedParts.scope(parts -> {
      var checked:Array<machinekit.component.MachineComponent> = [];
      for (entry in arm.components()) {
        if (!checked.contains(entry.component)) {
          var part = parts.local(entry.component);
          if (!part.valid() || part.solidCount() != 1) throw 'Invalid supplier solid: ${entry.id}';
          checked.push(entry.component);
        }
      }
      if (!revised()) {
        // Actual supplier geometry must reproduce the complete supplier assembly bounds.
        var whole = new Part(cadkit.Shape.importStep(DIRECTORY + "/build/vendor/assembly.STEP"));
        var supplied = PosedParts.boxOf(whole);
        whole.close();
        var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (entry in arm.components()) {
          var placed = parts.posed(entry.component, state.worldPose(entry.id));
          var box = PosedParts.boxOf(placed);
          placed.close();
          var l = [box.minX, box.minY, box.minZ], h = [box.maxX, box.maxY, box.maxZ];
          for (i in 0...3) {
            low[i] = Math.min(low[i], l[i]);
            high[i] = Math.max(high[i], h[i]);
          }
        }
        for (i in 0...3) {
          near(low[i], [supplied.minX, supplied.minY, supplied.minZ][i], "Supplier bounds minimum", 0.02);
          near(high[i], [supplied.maxX, supplied.maxY, supplied.maxZ][i], "Supplier bounds maximum", 0.02);
        }
      }
    });
    var poses:Array<Array<Float>> = [[0, 0, 0, 0, 0, 0], ready(), [0.2, -0.4, 0.7, 0.2, -0.3, 0.4]];
    println("Checking independent six-axis kinematics");
    _ = std.io.Stdio.stdout().flush();
    for (i in 0...6) {
      var q = [0.0, 0, 0, 0, 0, 0];
      q[i] = 0.3;
      poses.push(q);
    }
    var probes = [
      "toolFlange",
      "joint1-stator",
      "joint1-rotor",
      "joint2-stator",
      "joint2-rotor",
      "joint1-outputSpigot",
      "joint2-outputSpigot",
      "joint3-outputSpigot",
      "upperArm",
      "elbowHousing",
      "forearm",
      "joint5-stator",
      "joint5-rotor"
    ];
    for (entry in arm.components()) {
      if (entry.id.endsWith("-outputSpigot")
        && !probes.contains(entry.id)) {
        probes.push(entry.id);
      }
    }
    if (straight()) {
      for (id in ["forearm-proximal",
        "forearm-distal", "forearm-proximal-cover", "forearm-distal-cover"]) {
        probes.push(id);
      }
    }
    for (q in poses) {
      for (i in 0...6) state.setJoint('j${i+1}', q[i]);
      for (id in probes) {
        var actual = AssemblyFrames.transformPoint(state.worldPose(id), 17, -11, 7),
          wanted = expected(arm,
            id,
            q,
            definition);
        near(actual.x, wanted[0], id + " FK x");
        near(actual.y, wanted[1], id + " FK y");
        near(actual.z, wanted[2], id + " FK z");
      }
    }
    println('ZeroErr reference: ${arm.components().length} valid source-derived solids, zero placements, six articulated joints, independent FK at ${poses.length} poses');
  }

  public static function ready():Array<Float> return [0.2, -0.8, 1.0, 0.1, -0.6, 0.2];

  /** Exact overlap observations; positive volumes are reported, never silently exempted. */
  static function clearance(arm:ZeroErrReferenceArm, screen:Bool = false):Void {
    var model = new AssemblyModel("mm");
    arm.addTo(model, "");
    var state = new AssemblyState(model.definition("zeroerr-clearance"));
    // Structural solids and output flanges; supplier fasteners are separately
    // retained in the model but are not a thread-fit validation by this report.
    var ids = [
      "base",
      "joint1-stator",
      "joint1-rotor",
      "joint1-outputSpigot",
      "joint2-stator",
      "joint2-rotor",
      "joint2-outputSpigot",
      "upperArm",
      "joint3-stator",
      "joint3-rotor",
      "joint3-outputSpigot",
      "elbowOutputAdapter",
      "elbowHousingAdapter",
      "elbowHousing",
      "forearm",
      "joint4-stator",
      "joint4-rotor",
      "joint5-stator",
      "joint5-rotor",
      "joint6-stator",
      "joint6-rotor",
      "toolFlange"
    ];
    for (entry in arm.components()) {
      if (entry.id.endsWith("-outputSpigot")
        && !ids.contains(entry.id)) {
        ids.push(entry.id);
      }
    }
    if (straight()) {
      for (id in ["forearm-proximal",
        "forearm-distal", "forearm-proximal-cover", "forearm-distal-cover"]) {
        ids.push(id);
      }
    }
    var entries = [for (id in ids) [for (e in arm.components()) if (e.id == id) e][0]];
    var report:Array<ClearanceObservation> = [];
    var samples:Array<Array<Float>> = [[0.0, 0, 0, 0, 0, 0], ready()];
    if (screen) {
      // Synthetic +/-90 degree exploration, explicitly not commissioned limits.
      var primes = [2, 3, 5, 7, 11, 13];
      for (n in 1...25) {
        var q:Array<Float> = [];
        for (b in primes) {
          var index = n, factor = 1.0, h = 0.0;
          while (index > 0) {
            factor /= b;
            h += factor * (index % b);
            index = (index / b).toInt();
          }
          q.push((2 * h - 1) * Math.PI / 2);
        }
        samples.push(q);
      }
      for (j in 0...6) {
        for (sign in [-1, 1]) {
          var q = ready();
          q[j] = sign * Math.PI / 2;
          samples.push(q);
        }
      }
    }
    if (revised() && screen) {
      // Broader exploratory travel and a joint-space tending surrogate; no
      // supplier limits, cell registration or IK feasibility is claimed.
      samples = [[0.0, 0, 0, 0, 0, 0], ready()];
      for (n in 1...13) {
        var q:Array<Float> = [];
        for (b in [2, 3, 5, 7, 11, 13]) {
          var index = n, factor = 1.0, h = 0.0;
          while (index > 0) {
            factor /= b;
            h += factor * (index % b);
            index = (index / b).toInt();
          }
          q.push((2 * h - 1) * 170 * Math.PI / 180);
        }
        samples.push(q);
      }
      for (j in 0...6) {
        for (sign in [-1, 1]) {
          var q = ready();
          q[j] = sign * 170 * Math.PI / 180;
          samples.push(q);
        }
      }
      for (q in [
        [0.2, -0.8, 1.0, 0.1, -0.6, 0.2],
        [0.5, -0.9, 1.2, 0.2, -0.5, 0.1],
        [0.5, -1.0, 1.3, 0.2, -0.6, 0.1],
        [0.5, -0.9, 1.2, 0.2, -0.5, 0.1],
        [-0.4, -0.7, 0.8, -0.1, -0.7, 0.2],
        [-0.4, -0.8, 0.9, -0.1, -0.8, 0.2],
        [-0.4, -0.7, 0.8, -0.1, -0.7, 0.2]
      ]) {
        samples.push(q);
      }
    }
    var shard = 0, shards = 1;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--shard=")) shard = Int.parse(arg.substr(8).trim()).unwrapOr(-1);
      if (arg.startsWith("--shards=")) shards = Int.parse(arg.substr(9).trim()).unwrapOr(-1);
    }
    if (shards < 1 || shard < 0 || shard >= shards) throw "Invalid motion screen shard";
    samples = [for (i in 0...samples.length) if (i % shards == shard) samples[i]];
    var custom = false, poseFile:Null<String> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--pose-file=")) {
        poseFile = arg.substr(12);
        var rows = cadkit.parametric.DocumentCodec.parseJsonValue(std.fs.Files.readText(poseFile).unwrap()).asList();
        if (rows == null) throw "Motion probes must be a list of poses";
        custom = true;
        samples = [];
        for (row in rows) {
          var values = row.asList(), q:Array<Float> = [];
          if (values == null || values.length != 6) throw "A motion probe needs six coordinates";
          for (v in values) {
            var coordinate = v.asNumber();
            if (coordinate == null || !Math.isFinite(coordinate)) throw "Nonfinite motion probe";
            q.push(coordinate);
          }
          samples.push(q);
        }
      }
    }
    var reportPath = buildDirectory() + "/" + (screen ? (custom ? 'motion-screen-custom-$shard.json'
      : (shards > 1 ? 'motion-screen-$shard.json' : "motion-screen.json")) : "clearance-report.json");
    var coversOnly = std.process.Environment.arguments().contains("--cover-regression");
    if (coversOnly) {
      if (!straight() || !screen || !custom) throw "Cover regression requires straight custom motion probes";
      reportPath = buildDirectory() + '/cover-motion-$shard.json';
    }
    var provenance:Array<JsonField> = [];
    if (coversOnly) {
      var customPoseFile = poseFile;
      if (customPoseFile == null) throw "Cover regression requires --pose-file";
      provenance = [
        new JsonField("layoutSha256", JsonValue.Text(std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(layoutPath()).unwrap()))
          .toHex())),
        new JsonField("poseFileSha256", JsonValue.Text(std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(customPoseFile).unwrap()))
          .toHex())),
        new JsonField("producerSha256", JsonValue.Text(std.crypto.Sha256.digest(std.bytes.Bytes
          .ofString(std.fs.Files.readText(DIRECTORY + "/ZeroErrArmPreview.hx").unwrap())).toHex())),
        new JsonField("scope",
          JsonValue.Text("Every pair involving either service cover among the 29 structural solids")),
        new JsonField("poses", JsonValue.Integer(Int64.ofInt(samples.length)))
      ];
      std.fs.Files.writeText(reportPath, "[]\n").unwrap();
      writeCoverProvenance(reportPath, "incomplete", provenance);
    }
    // Cache fixed-body pair results; moving pairs remain checked at every pose.
    var roots:Map<String, String> = [];
    var joints = model.definition("clearance-roots").joints;
    for (id in ids) {
      var cursor = id, searching = true;
      while (searching) {
        searching = false;
        for (j in joints) {
          if (j.child == cursor && j.type == "fixed") {
            cursor = j.parent;
            searching = true;
            break;
          }
        }
      }
      roots.set(id, cursor);
    }
    var fixedVolumes:Map<String, Float> = [];
    PosedParts.scope(parts -> {
      for (q in samples) {
        println('Checking structural overlap at $q');
        _ = std.io.Stdio.stdout().flush();
        for (i in 0...6) state.setJoint('j${i+1}', q[i]);
        var overlaps:Array<PairOverlap> = [], indeterminate:Array<PairFailure> = [];
        var poses = [for (e in entries) state.worldPose(e.id)];
        var boxes = [for (i in 0...entries.length) parts.box(entries[i].component, poses[i])];
        var placed:Array<Null<Part>> = [for (_ in entries) null];
        {
          defer {
            for (p in placed) p?.close();
          }
          for (i in 0...entries.length) {
            for (j in i + 1...entries.length) {
              if (coversOnly && !entries[i].id.endsWith("-cover") && !entries[j].id.endsWith("-cover")) continue;
              var key = entries[i].id + "/" + entries[j].id;
              var fixedPair = roots.get(entries[i].id) == roots.get(entries[j].id);
              if (fixedPair && fixedVolumes.exists(key)) {
                var v:Float = fixedVolumes.get(key);
                if (v > 1e-3) overlaps.push({a: entries[i].id, b: entries[j].id, volumeMm3: v});
                continue;
              }
              if (PosedParts.apart(boxes[i], boxes[j])) {
                if (fixedPair) fixedVolumes.set(key, 0);
                continue;
              }
              if (placed[i] == null) placed[i] = parts.posed(entries[i].component, poses[i]);
              if (placed[j] == null) placed[j] = parts.posed(entries[j].component, poses[j]);
              var first:Part = placed[i] ?? throw new Exception('Missing placed part ${entries[i].id}'),
                second:Part = placed[j] ?? throw new Exception('Missing placed part ${entries[j].id}');
              // Face-only contact is legal; it need not construct a solid Part.
              var v:Float;
              try {
                var common = first.shape.common(second.shape);
                defer common.close();
                v = common.subshapeCount(CadKit.ShapeKind.Solid) == 0 ? 0 : common.volume(1e-8);
              } catch (error:Exception) {
                indeterminate.push({a: entries[i].id, b: entries[j].id, error: '$error'});
                continue;
              }
              if (fixedPair) fixedVolumes.set(key, v);
              if (v > 1e-3) overlaps.push({a: entries[i].id, b: entries[j].id, volumeMm3: v});
            }
          }
        }
        report.push({joints: q, overlaps: overlaps, indeterminatePairs: indeterminate});
        // Preserve completed observations even if a subsequent pose fails.
        std.fs.Files.writeText(reportPath,
          std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
        println('${overlaps.length} positive overlap observations; ${indeterminate.length} indeterminate pairs');
        _ = std.io.Stdio.stdout().flush();
      }
    });
    std.fs.Files.writeText(reportPath,
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    if (coversOnly) {
      provenance.push(new JsonField("observationsSha256", JsonValue.Text(std.crypto.Sha256
        .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(reportPath).unwrap())).toHex())));
      writeCoverProvenance(reportPath, "complete", provenance);
    }
  }

  static function writeCoverProvenance(reportPath:String, status:String, fields:Array<JsonField>):Void
    std.fs.Files.writeText(reportPath + ".provenance.json",
      std.json.Json.print(JsonValue.Object(JsonObject.of([new JsonField("status", JsonValue.Text(status))]
      .concat(fields))), "  ")).unwrap();

  /** Exterior properties for an explicitly estimated engineering mass model. */
  static function engineering(arm:ZeroErrReferenceArm):Void {
    var model = new AssemblyModel("mm");
    arm.addTo(model, "");
    var definition = model.definition("engineering-input");
    var records:Array<SolidProperties> = [];
    PosedParts.scope(parts -> {
      for (entry in arm.components()) {
        var refPose = arm.referencePoses.get(entry.id);
        if (refPose == null) throw "Missing reference pose: " + entry.id;
        var p = parts.posed(entry.component, refPose);
        var props = p.massProperties(), c = props.centerOfMass, t = props.inertia;
        records.push({
          id: entry.id,
          volumeMm3: props.volume,
          centroidMm: [c.x, c.y, c.z],
          inertiaMm5: [[t.xx, t.xy, t.xz], [t.xy, t.yy, t.yz], [t.xz, t.yz, t.zz]]
        });
        p.close();
      }
    });
    var axes:Array<{id:String, originMm:Array<Float>, axis:Array<Float>}> = [];
    for (i in 0...6) {
      var id = 'j${i+1}', f = arm.jointFrames.get(id);
      if (f == null) throw "Missing joint frame: " + id;
      var a = AssemblyFrames.transformVector(f, 0, 1, 0);
      axes.push({id: id, originMm: [f.x, f.y, f.z], axis: [a.x, a.y, a.z]});
    }
    var tool = arm.referencePoses.get("toolFlange");
    if (tool == null) throw "Missing toolFlange reference pose";
    var normal = AssemblyFrames.transformVector(tool, 0, -1, 0);
    std.fs.Files.writeText(buildDirectory() + "/engineering-input.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        layoutSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(layoutPath()).unwrap()))
          .toHex(),
        solids: records,
        joints: definition.joints,
        axes: axes,
        toolFaceMm: [tool.x, tool.y, tool.z],
        toolNormal: [normal.x, normal.y, normal.z]
      }),
      "  ")).unwrap();
    println("Exported exterior engineering properties; supplier actuator masses must replace CAD mass");
  }

  public static function export(arm:ZeroErrReferenceArm):Void {
    println("Building review scene from supplier CAD");
    _ = std.io.Stdio.stdout().flush();
    var scene:materia.project.SceneArtifact.SceneArtifactData = AssemblyPreview.scene(arm,
      straight() ? "zeroerr-straight80-prototype"
      : revised() ? "zeroerr-wrist80-engineering-revision" : "zeroerr-erobot5-reference");
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "ZeroErr review scene lost its assembly definition";
    var planningHash:Null<String> = null;
    var geometryReview = std.process.Environment.arguments().contains("--geometry-review-export");
    if (geometryReview && !straight()) throw "Geometry review export requires --straight";
    var diagnostics = scene.recipeDiagnostics;
    if (straight() && !geometryReview) {
      planningHash = StraightPlanningWindow.apply(definition, layoutPath());
      if (diagnostics == null) diagnostics = [];
      diagnostics.push("J3/J4 carry additional simulation planning restrictions from conditional hull slices. Collision checks remain required; these are not commissioned physical stops.");
    }
    var state = new AssemblyState(definition);
    for (i in 0...6) state.setJoint('j${i+1}', ready()[i]);
    // Source tool face normal is -Y; RobotKit's flange approach axis is +Z.
    var terminal = [for (o in definition.occurrences) if (o.id == "toolFlange") o][0];
    var updatedDefinitions = [for (component in definition.definitions) {
      if (component.id == terminal.definition) {
        var connectors = component.connectors.copy();
        connectors.push({
          name: "flangeZ",
          frame: AssemblyFrames.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, -1, 0, 1, 0])
        });
        {
          id: component.id,
          connectors: connectors,
          robotFlangeConnector: "flangeZ",
          collisionHulls: component.collisionHulls
        };
      } else {
        component;
      }
    }];
    definition = {
      schemaVersion: definition.schemaVersion,
      id: definition.id,
      lengthUnit: definition.lengthUnit,
      definitions: updatedDefinitions,
      occurrences: definition.occurrences,
      joints: definition.joints,
      couplings: definition.couplings,
      assemblies: definition.assemblies,
      exposedConnectors: definition.exposedConnectors,
      mates: definition.mates,
      actuators: definition.actuators,
      encoders: definition.encoders,
      elasticNetworks: definition.elasticNetworks,
      sensors: definition.sensors,
      switches: definition.switches
    };
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: definition,
      assemblyState: state.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: diagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    var stem = buildDirectory() + (straight()
      ? "/zeroerr5-straight80" : revised() ? "/zeroerr5-wrist80" : "/zeroerr5") + (geometryReview ? "-geometry" : "");
    var artifact = SceneArtifact.encode(scene);
    std.fs.Files.write(stem + ".scene", artifact).unwrap();
    std.fs.Files.write(stem + ".mtrg", artifact).unwrap();
    var hash = std.crypto.Sha256.digest(artifact), hex = new StringBuilder();
    for (i in 0...hash.length) hex.append(std.text.Format.hex(hash.get(i), 2));
    std.fs.Files.writeText(stem + ".provenance.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        artifactSha256: hex.toString(),
        layoutSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(layoutPath()).unwrap()))
          .toHex(),
        planningWindowSha256: planningHash,
        exporterSha256: std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY + "/ZeroErrArmPreview.hx").unwrap())).toHex()
      }),
      "  ")).unwrap();
    var meshes:Array<OccurrenceMesh> = [];
    for (occurrence in definition.occurrences) {
      var pose = state.worldPose(occurrence.id);
      for (part in scene.parts) {
        if (part.id == occurrence.definition) {
          var v:Array<Float> = [];
          for (i in 0...part.vertexCount) {
            var p = AssemblyFrames.transformPoint(pose,
              part.vertices.getDouble(i * 24),
              part.vertices.getDouble(i * 24 + 8),
              part.vertices.getDouble(i * 24 + 16));
            v.push(p.x);
            v.push(p.y);
            v.push(p.z);
          }
          meshes.push({
            id: occurrence.id,
            material: part.materialId,
            vertices: v,
            indices: [for (i in 0...part.indexCount) part.indices.getInt32(i * 4)]
          });
        }
      }
    }
    std.fs.Files.writeText(stem + ".mesh.json", materia.project.CanonicalJson.write(meshes)).unwrap();
    println('Exported $stem.scene and $stem.mesh.json');
  }

  /** Apply reviewed simulation restrictions without rebuilding unchanged CAD meshes. */
  static function applyPlanningWindow():Void {
    var directory = DIRECTORY + "/build/straight/zeroerr5-straight80";
    var bytes = std.fs.Files.read(directory + "-geometry.mtrg").unwrap();
    var record = cadkit.parametric.DocumentCodec
      .parseJsonObject(std.fs.Files.readText(directory + "-geometry.provenance.json").unwrap());
    var hash = std.crypto.Sha256.digest(bytes), hex = new StringBuilder();
    for (i in 0...hash.length) hex.append(std.text.Format.hex(hash.get(i), 2));
    var layout = StraightArmPreparation.paths().layoutPath;
    var layoutSha256 = record.string("layoutSha256"), exporterSha256 = record.string("exporterSha256");
    if (record.string("artifactSha256") != hex.toString() || layoutSha256
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(layout).unwrap())).toHex()
      || exporterSha256
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(DIRECTORY
      + "/ZeroErrArmPreview.hx").unwrap())).toHex()) {
      throw "Geometry review export is stale";
    }
    var scene = SceneArtifact.decode(bytes);
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Geometry review export lost its assembly definition";
    var planningHash = StraightPlanningWindow.apply(definition, layout);
    // Validate that the saved review configuration also respects the window.
    _ = new AssemblyState(definition, scene.assemblyState);
    var diagnostics = scene.recipeDiagnostics;
    if (diagnostics == null) diagnostics = [];
    diagnostics.push("J3/J4 simulation planning restrictions from conditional hull slices; pose and continuous collision checks remain required. Physical travel is uncommissioned.");
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: diagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    bytes = SceneArtifact.encode(scene);
    hash = std.crypto.Sha256.digest(bytes);
    hex = new StringBuilder();
    for (i in 0...hash.length) hex.append(std.text.Format.hex(hash.get(i), 2));
    std.fs.Files.write(directory + ".mtrg", bytes).unwrap();
    std.fs.Files.write(directory + ".scene", bytes).unwrap();
    std.fs.Files.writeText(directory + ".provenance.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        artifactSha256: hex.toString(),
        layoutSha256: layoutSha256,
        planningWindowSha256: planningHash,
        exporterSha256: exporterSha256
      }),
      "  ")).unwrap();
    std.fs.Files.write(directory + ".mesh.json",
      std.fs.Files.read(directory + "-geometry.mesh.json").unwrap()).unwrap();
    println("Applied reviewed J3/J4 simulation restrictions; CAD geometry unchanged");
  }

  public static function run():Void {
    if (std.process.Environment.arguments().contains("--apply-planning-window")) {
      applyPlanningWindow();
      return;
    }
    println("Loading pinned ZeroErr reference CAD");
    _ = std.io.Stdio.stdout().flush();
    var arm = make();
    defer arm.close();
    if (!std.process.Environment.arguments().contains("--cover-regression")
      || std.process.Environment.arguments().contains("--export")) {
      check(arm);
    }
    if (std.process.Environment.arguments().contains("--clearance")) clearance(arm);
    if (std.process.Environment.arguments().contains("--engineering")) engineering(arm);
    if (std.process.Environment.arguments().contains("--export")) export(arm);
    if (std.process.Environment.arguments().contains("--motion-screen")) clearance(arm, true);
  }
}

function main():Void ZeroErrArmPreview.run();
