import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.bytes.Bytes;
import std.text.StringBuilder;

/** Metre-scale comparison of prepared arms with an identical synthetic tool. */
class ComparisonProject {
  public static final ROOT = ReferenceAssetLocation.DIRECTORY;
  static function scaled(frame:AssemblyFrame, factor:Float):AssemblyFrame return AssemblyFrame(frame.x * factor,
    frame.y * factor, frame.z * factor, frame.qx, frame.qy, frame.qz, frame.qw);
  static function streamScaled(bytes:Bytes, factor:Float):Bytes {
    final output = Bytes.alloc(bytes.length);
    for (i in 0...(bytes.length / 8).toInt()) output.setDouble(i * 8, bytes.getDouble(i * 8) * factor);
    return output;
  }
  public static function source(id:String):SceneArtifactData {
    if (id == "zeroerr-unrestricted") {
      final scene = source("zeroerr");
      final definition:AssemblyDefinition = SceneDefinitions.of(scene);
      for (j in definition.joints) {
        if (j.type == "revolute") {
          j.limits.lower = null;
          j.limits.upper = null;
        }
      }
      return scene;
    }
    if (id == "zeroerr-original") {
      final directory = ROOT + "/../../zeroerr-arm";
      final stem = directory + "/build/zeroerr5";
      final bytes = std.fs.Files.read(stem + ".mtrg").unwrap();
      final record = StudyInput.read(stem + ".provenance.json");
      final hash = std.crypto.Sha256.digest(bytes);
      final hex = StringBuilder();
      for (i in 0...hash.length) hex.append(std.text.Format.hex(hash.get(i), 2));
      if (record.string("artifactSha256") != hex.toString() || record.string("layoutSha256")
        != std.crypto.Sha256
        .digest(Bytes.ofString(std.fs.Files.readText(directory + "/reference-layout.json").unwrap())).toHex()
        || record.string("exporterSha256")
        != std.crypto.Sha256.digest(Bytes.ofString(std.fs.Files.readText(directory
        + "/ZeroErrArmPreview.hx").unwrap())).toHex() || StudyInput.has(record,
        "planningWindowSha256")) {
        throw "Original supplier arm is stale or carries modified-arm restrictions";
      }
      return SceneArtifact.decode(bytes);
    }
    if (id == "zeroerr") {
      final directory = ROOT + "/../../zeroerr-arm";
      final stem = directory + "/build/straight/zeroerr5-straight80";
      final bytes = std.fs.Files.read(stem + ".mtrg").unwrap();
      final record = StudyInput.read(stem + ".provenance.json");
      final current = StudyInput.read(directory + "/build/straight/current.json");
      final prepared = StudyInput.object(StudyInput.read(StudyInput.text(current, "preparationPath")), "inputs");
      final hash = std.crypto.Sha256.digest(bytes);
      final hex = StringBuilder();
      for (i in 0...hash.length) hex.append(std.text.Format.hex(hash.get(i), 2));
      if (record.string("artifactSha256") != hex.toString() || record.string("layoutSha256")
        != std.crypto.Sha256
        .digest(Bytes.ofString(std.fs.Files.readText(StudyInput.text(current, "layoutPath")).unwrap()))
        .toHex()
        || record.string("exporterSha256")
        != std.crypto.Sha256.digest(Bytes.ofString(std.fs.Files.readText(directory
        + "/ZeroErrArmPreview.hx").unwrap())).toHex() || record.string("planningWindowSha256")
        != std.crypto.Sha256
        .digest(Bytes.ofString(std.fs.Files.readText(directory + "/straight-planning-window.json").unwrap())).toHex()
        || prepared.string("configSha256")
        != std.crypto.Sha256.digest(Bytes.ofString(std.fs.Files.readText(directory
        + "/straight-link-config.json").unwrap())).toHex() || prepared.string("generatorSha256")
        != std.crypto.Sha256
        .digest(Bytes.ofString(std.fs.Files.readText(directory + "/straight-link.cpp").unwrap())).toHex()
        || prepared.string("preparerSha256")
        != std.crypto.Sha256.digest(Bytes.ofString(std.fs.Files.readText(directory
        + "/prepare-straight.py").unwrap())).toHex() || prepared.string("baselineLayoutSha256")
        != std.crypto.Sha256.digest(Bytes.ofString(std.fs.Files.readText(directory
        + "/revised-layout.json").unwrap())).toHex()) {
        throw "Straight comparison source is stale; prepare and export it again";
      }
      return SceneArtifact.decode(bytes);
    }
    return ReferenceRobot(ROOT + "/" + id).scene;
  }
  public static function taskSamples(id:String):Array<Array<Float>> {
    final rows = StudyInput.table(StudyInput.read(ROOT + "/comparison/" + id + "-task.json"), "samples");
    if (rows.length != 21) throw "Comparison task requires 21 samples";
    for (row in rows) {
      if (row.length != 6) throw "Comparison task requires six coordinates";
      for (value in row) {
        if (!Math.isFinite(value)) throw "Nonfinite comparison coordinate";
      }
    }
    return rows;
  }
  /** The tool body is a 40 x 40 x 150 mm envelope, not a released mounting adapter. */
  static function tool(id:String):SceneArtifactPart {
    final values = [
      -0.02,
      -0.02,
      0.0,
      0.02,
      -0.02,
      0.0,
      0.02,
      0.02,
      0.0,
      -0.02,
      0.02,
      0.0,
      -0.02,
      -0.02,
      0.15,
      0.02,
      -0.02,
      0.15,
      0.02,
      0.02,
      0.15,
      -0.02,
      0.02,
      0.15
    ];
    final faces = [
      0,
      2,
      1,
      0,
      3,
      2,
      4,
      5,
      6,
      4,
      6,
      7,
      0,
      1,
      5,
      0,
      5,
      4,
      1,
      2,
      6,
      1,
      6,
      5,
      2,
      3,
      7,
      2,
      7,
      6,
      3,
      0,
      4,
      3,
      4,
      7
    ];
    final vertices = Bytes.alloc(24 * 8);
    final normals = Bytes.alloc(24 * 8);
    final indices = Bytes.alloc(36 * 4);
    for (i in 0...24) vertices.setDouble(i * 8, values[i]);
    for (i in 0...8) {
      final x = values[i * 3];
      final y = values[i * 3 + 1];
      final z = values[i * 3 + 2] - 0.075;
      final length = Math.sqrt(x * x + y * y + z * z);
      normals.setDouble(i * 24, x / length);
      normals.setDouble(i * 24 + 8, y / length);
      normals.setDouble(i * 24 + 16, z / length);
    }
    for (i in 0...36) indices.setInt32(i * 4, faces[i]);
    final volume = 0.04 * 0.04 * 0.15;
    final inertia = [
      (0.04 * 0.04 + 0.15 * 0.15) / 12,
      0.0,
      0.0,
      0.0,
      (0.04 * 0.04 + 0.15 * 0.15) / 12,
      0.0,
      0.0,
      0.0,
      2 * 0.04 * 0.04 / 12
    ];
    return {
      id: id,
      name: "Common synthetic tool envelope",
      red: 0.92,
      green: 0.56,
      blue: 0.19,
      materialId: "comparison-tool",
      materialDensity: 1 / volume,
      materialSpec: "1 kg uniform comparison envelope; mounting hardware unspecified",
      volume: volume,
      centerOfMass: [0.0, 0.0, 0.075],
      inertia: [for (v in inertia) v * volume],
      physicalMassKg: 1,
      physicalMassDeclared: true,
      physicalInertiaKgM2: inertia,
      vertexCount: 8,
      indexCount: 36,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: [{faceIndex: 0, firstIndex: 0, indexCount: 36}]
    };
  }
  public static function withTool(scene:SceneArtifactData):SceneArtifactData {
    final definition:AssemblyDefinition = SceneDefinitions.of(scene);
    final terminal = [for (occurrence in definition.occurrences) for (component in definition.definitions)
      if (component.id == occurrence.definition && component.robotFlangeConnector != null) occurrence];
    if (terminal.length != 1) throw "Comparison source needs exactly one flange";
    final flange = terminal[0];
    final component = [for (d in definition.definitions) if (d.id == flange.definition) d][0];
    final flangeConnector = component.robotFlangeConnector;
    if (flangeConnector == null) throw "Comparison source flange has no connector";
    final connector = [for (c in component.connectors) if (c.name == flangeConnector) c][0];
    final factor = 1 / scene.metresPerUnit;
    final part = tool("comparison-tool");
    part.vertices = streamScaled(part.vertices, factor);
    part.volume = (part.volume ?? throw "Comparison tool needs a geometric volume") * Math.pow(factor, 3);
    part.centerOfMass = [0.0, 0.0, 0.075 * factor];
    final inertia = part.inertia;
    if (inertia == null) throw "Comparison tool needs a geometric inertia";
    part.inertia = [for (v in inertia) v * Math.pow(factor, 5)];
    // The physical mass/inertia fields are already SI and remain unchanged.
    scene.parts.push(part);
    definition.definitions.push({
      id: part.id,
      connectors: [
        {name: "origin", frame: AssemblyFrames.identity()},
        {name: "tcp", frame: scaled(AssemblyFrame(0, 0, 0.15, 0, 0, 0, 1), factor)}
      ]
    });
    definition.occurrences.push({
      id: part.id,
      definition: part.id,
      initialPose: AssemblyFrames.compose(flange.initialPose, connector.frame)
    });
    definition.joints.push({
      id: "comparison-tool-mount",
      type: "fixed",
      role: "tree",
      parent: flange.id,
      parentConnector: flangeConnector,
      child: part.id,
      childConnector: "origin",
      axis: AssemblyVector(0, 0, 1),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0
    });
    return scene;
  }
  public static function append(target:SceneArtifactData,
      source:SceneArtifactData, prefix:String, mount:AssemblyFrame):Void {
    final definition:AssemblyDefinition = SceneDefinitions.of(source);
    final out:AssemblyDefinition = SceneDefinitions.of(target);
    final factor = source.metresPerUnit;
    if ((definition.assemblies != null
      && definition.assemblies.length > 0) || (definition.couplings != null && definition.couplings.length > 0)
      || (definition.actuators != null && definition.actuators.length > 0) || (definition.mates != null
      && definition.mates.length > 0)) {
      throw "Comparison merger supports flat uncoupled geometry sources only";
    }
    for (part in source.parts) {
      part.id = prefix + part.id;
      part.vertices = streamScaled(part.vertices, factor);
      final edgeSegments = part.edgeSegments;
      if (edgeSegments != null) part.edgeSegments = streamScaled(edgeSegments, factor);
      if (part.volume != null) part.volume = part.volume * Math.pow(factor, 3);
      if (part.centerOfMass != null) part.centerOfMass = [for (v in part.centerOfMass) v * factor];
      if (part.inertia != null) part.inertia = [for (v in part.inertia) v * Math.pow(factor, 5)];
      // B-rep face and thread metadata refers to source units and is not used in this comparison.
      part.faceDescriptors = null;
      part.threads = null;
      target.parts.push(part);
    }
    for (component in definition.definitions) {
      component.id = prefix + component.id;
      for (connector in component.connectors) connector.frame = scaled(connector.frame, factor);
      if (component.collisionHulls != null) {
        component.collisionHulls =
          [for (hull in component.collisionHulls) [for (value in hull) value * factor]];
      }
      out.definitions.push(component);
    }
    for (occurrence in definition.occurrences) {
      occurrence.id = prefix + occurrence.id;
      occurrence.definition = prefix + occurrence.definition;
      occurrence.initialPose = AssemblyFrames.compose(mount, scaled(occurrence.initialPose, factor));
      out.occurrences.push(occurrence);
    }
    for (joint in definition.joints) {
      if (joint.type == "prismatic") throw "Comparison sources require angular or fixed joints";
      joint.id = prefix + joint.id;
      joint.parent = prefix + joint.parent;
      joint.child = prefix + joint.child;
      if (joint.closureTolerance != null) joint.closureTolerance *= factor;
      out.joints.push(joint);
    }
  }
  public static function scene(mounting:String = "floor"):SceneArtifactData {
    final rotation = switch mounting {
      case "floor":
        AssemblyFrames.identity();
      case "wall":
        AssemblyFrame(0.0, 0.0, 1.1, Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5));
      case "ceiling":
        AssemblyFrame(0.0, 0.0, 1.5, 1.0, 0.0, 0.0, 0.0);
      default:
        throw "Unknown comparison mounting";
    };
    final target:SceneArtifactData = {
      lengthUnit: "m",
      metresPerUnit: 1,
      parts: [],
      assemblyDefinition: {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: "arm-comparison-" + mounting,
        lengthUnit: "m",
        definitions: [],
        occurrences: [],
        joints: []
      },
      recipeDiagnostics: [
        "Actual-scale side-by-side geometry; 1.2 m display spacing, not a registered cell.",
        "Identical 40 x 40 x 150 mm / 1 kg tool envelope; mounting adapter and drive dynamics unqualified."
      ]
    };
    final ids = ["zeroerr", "ur5e", "fairino5_v6"];
    for (i in 0...ids.length) {
      final raw = source(ids[i]);
      final report = StudyInput.read(ROOT + "/comparison/" + ids[i] + "-task.json");
      if (report.string("sourceFingerprint")
        != ComparisonReview.fingerprint(raw)) {
        throw "Stale comparison task; rerun --comparison";
      }
      final source = withTool(raw);
      final placement = AssemblyFrame(rotation.x + (i - 1) * 1.2, rotation.y, rotation.z, rotation.qx, rotation.qy,
        rotation.qz, rotation.qw);
      append(target, source, ids[i] + "/", placement);
    }
    AssemblyDefinitionCodec.validate(SceneDefinitions.of(target));
    final state = materia.cad.modeling.AssemblyState(SceneDefinitions.of(target));
    for (id in ids) {
      final q = taskSamples(id)[0];
      final merged:AssemblyDefinition = SceneDefinitions.of(target);
      final moving = [for (j in merged.joints) if (j.id.startsWith(id + "/") && j.type != "fixed") j];
      for (i in 0...moving.length) state.setJoint(moving[i].id, q[i]);
    }
    target.assemblyState = state.record();
    return target;
  }
  public static function floor():Bytes return SceneArtifact.encode(scene("floor"));
  public static function wall():Bytes return SceneArtifact.encode(scene("wall"));
  public static function ceiling():Bytes return SceneArtifact.encode(scene("ceiling"));
}
