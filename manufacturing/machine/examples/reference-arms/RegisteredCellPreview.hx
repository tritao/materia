import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.toolpath.machining.MachiningArtifact;

/** A diagnostic scene at the chosen candidate base, with frozen mill and jaw states. */
class RegisteredCellPreview {
  static final ROOT = ReferenceAssetLocation.DIRECTORY + "/cell-registration";
  static function scaled(f:AssemblyFrame, s:Float):AssemblyFrame return AssemblyFrame(f.x * s, f.y * s, f.z * s,
    f.qx, f.qy, f.qz, f.qw);
  static function frozen(file:String, toolOnly:Bool = false):SceneArtifactData {
    final scene = SceneArtifact.decode(std.fs.Files.read(ROOT + "/" + file).unwrap());
    final state = materia.cad.modeling.AssemblyState(SceneDefinitions.of(scene), scene.assemblyState);
    final flat = AssemblyDefinitionFlattener.flatten(SceneDefinitions.of(scene));
    final definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: flat.id + "-snapshot",
      lengthUnit: flat.lengthUnit,
      definitions: [],
      occurrences: [],
      joints: []
    };
    final used:Map<String, Bool> = [];
    for (o in flat.occurrences) {
      if (!toolOnly || o.id.startsWith("tool/")) {
        o.initialPose = state.worldPose(o.id);
        o.grounded = !toolOnly;
        definition.occurrences.push(o);
        used.set(o.definition, true);
      }
    }
    for (d in flat.definitions) {
      if (used.exists(d.id)) {
        d.connectors.push({name: "registrationOrigin", frame: AssemblyFrames.identity()});
        definition.definitions.push(d);
      }
    }
    scene.parts = [for (p in scene.parts) if (used.exists(p.id)) p];
    scene.assemblyDefinition = definition;
    scene.assemblyState = null;
    scene.missions = null;
    scene.controllers = null;
    scene.machineMotion = null;
    scene.robotTools = null;
    scene.project = null;
    scene.signals = null;
    final extensions = scene.extensions;
    if (extensions != null) scene.extensions = [for (entry in extensions) if (entry.id != MachiningArtifact.ID) entry];
    return scene;
  }
  static function pedestal(width:Float, height:Float, base:AssemblyFrame):SceneArtifactData {
    final points:Array<Float> = [];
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
    for (z in [0.0, height]) {
      for (p in [
        [-width / 2, -width / 2],
        [width / 2, -width / 2],
        [width / 2, width / 2],
        [-width / 2, width / 2]
      ]) {
        points.push(p[0]);
        points.push(p[1]);
        points.push(z);
      }
    }
    final vertices = std.bytes.Bytes.alloc(24 * 8);
    final normals = std.bytes.Bytes.alloc(24 * 8);
    final indices = std.bytes.Bytes.alloc(36 * 4);
    for (i in 0...24) vertices.setDouble(i * 8, points[i]);
    for (i in 0...8) normals.setDouble(i * 24 + 16, points[i * 3 + 2] == 0 ? -1 : 1);
    for (i in 0...36) indices.setInt32(i * 4, faces[i]);
    final volume = width * width * height;
    return {
      lengthUnit: "m",
      metresPerUnit: 1,
      parts: [{
        id: "pedestal",
        name: "Pedestal clearance envelope",
        red: 0.35,
        green: 0.4,
        blue: 0.45,
        materialId: "steel",
        materialDensity: 7850,
        materialSpec: "Solid clearance envelope; pedestal fabrication and anchoring pending",
        volume: volume,
        centerOfMass: [0.0, 0.0, height / 2],
        inertia: [
          volume * (width * width + height * height) / 12,
          0.0,
          0.0,
          0.0,
          volume * (width * width + height * height) / 12,
          0.0,
          0.0,
          0.0,
          volume * width * width / 6
        ],
        vertexCount: 8,
        indexCount: 36,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: [{faceIndex: 0, firstIndex: 0, indexCount: 36}]
      }],
      assemblyDefinition: {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: "candidate-pedestal",
        lengthUnit: "m",
        definitions: [{id: "pedestal", connectors: []}],
        occurrences: [{
          id: "pedestal",
          definition: "pedestal",
          grounded: true,
          initialPose: AssemblyFrame(base.x, base.y, 0.0, 0.0, 0.0, 0.0, 1.0)
        }],
        joints: []
      }
    };
  }
  public static function save(id:String,
      base:AssemblyFrame,
      q:Array<Float>,
      mountZ:AssemblyFrame,
      tcpA:AssemblyFrame,
      pedestalWidth:Float,
      seats:Array<std.json.JsonObject>):Void {
    final output:SceneArtifactData = {
      lengthUnit: "m",
      metresPerUnit: 1,
      parts: [],
      assemblyDefinition: {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: id + "-registered-cell-review",
        lengthUnit: "m",
        definitions: [],
        occurrences: [],
        joints: []
      },
      recipeDiagnostics: [
        "Candidate CAD cell registration. Frozen mill loading state and open gripper jaws; no tending mission or hardware qualification.",
        "Trays/table are proposed study placements. Arm mounting adapter and physical installation remain unverified."
      ]
    };
    ComparisonProject.append(output, ComparisonProject.source(id), "arm/", base);
    ComparisonProject.append(output, frozen("mill.mtrg"), "mill/", AssemblyFrames.identity());
    ComparisonProject.append(output, frozen("trays.mtrg"), "trays/", AssemblyFrames.identity());
    ComparisonProject.append(output, pedestal(pedestalWidth, base.z, base), "stand/", AssemblyFrames.identity());
    final definition:AssemblyDefinition = SceneDefinitions.of(output);
    final stock = [for (o in definition.occurrences) if (o.id == "mill/mill/stock") o][0];
    for (seat in seats) {
      definition.occurrences.push({
        id: "inventory/" + StudyInput.text(seat, "name"),
        definition: stock.definition,
        grounded: true,
        initialPose: scaled(CellRegistration.readFrame(StudyInput.object(seat, "frame")), 0.001)
      });
    }
    final moving = [for (j in definition.joints) if (j.type != "fixed") j];
    var state = materia.cad.modeling.AssemblyState(definition);
    for (i in 0...moving.length) state.setJoint(moving[i].id, q[i]);
    final terminal = [for (o in definition.occurrences) for (d in definition.definitions) if (d.id == o.definition
      && d.robotFlangeConnector != null) o];
    if (terminal.length != 1) throw "Registered preview requires one robot flange";
    final root = terminal[0];
    final component = [for (d in definition.definitions) if (d.id == root.definition) d][0];
    final flangeConnector = component.robotFlangeConnector;
    if (flangeConnector == null) throw "Registered preview flange has no connector";
    final connector = [for (c in component.connectors) if (c.name == flangeConnector) c][0];
    final worldFlange = state.worldConnector(root.id, flangeConnector);
    final tool = frozen("tool-empty.mtrg", true);
    final inverseMount = AssemblyFrames.inverse(scaled(mountZ, 0.001));
    final localPoses = [for (o in SceneDefinitions.of(tool).occurrences) {
      id: "eoat/" + o.id, frame: AssemblyFrames.compose(inverseMount, scaled(o.initialPose, tool.metresPerUnit))
    }];
    ComparisonProject.append(output, tool, "eoat/", AssemblyFrames.compose(worldFlange, inverseMount));
    for (i in 0...localPoses.length) {
      final entry = localPoses[i];
      final name = 'registeredTool$i';
      component.connectors.push({name: name, frame: AssemblyFrames.compose(connector.frame, entry.frame)});
      definition.joints.push({
        id: 'tool-fixed-$i',
        type: "fixed",
        role: "tree",
        parent: root.id,
        parentConnector: name,
        child: entry.id,
        childConnector: "registrationOrigin",
        axis: AssemblyVector(0, 0, 1),
        limits: {lower: null, upper: null, velocity: null, effort: null},
        defaultValue: 0
      });
    }
    state = materia.cad.modeling.AssemblyState(definition);
    for (i in 0...moving.length) state.setJoint(moving[i].id, q[i]);
    output.assemblyState = state.record();
    final bytes = SceneArtifact.encode(output);
    final saved = SceneArtifact.decode(bytes);
    final actual = materia.cad.modeling.AssemblyState(SceneDefinitions.of(saved), saved.assemblyState);
    final expectedTcp = AssemblyFrames.compose(worldFlange, AssemblyFrames.compose(inverseMount, scaled(tcpA, 0.001)));
    final savedTcp = actual.worldConnector("eoat/tool/gripperA/body", "tcp");
    if (Math.abs(expectedTcp.x - savedTcp.x) + Math.abs(expectedTcp.y
      - savedTcp.y) + Math.abs(expectedTcp.z - savedTcp.z) > 1e-8) {
      throw "Registered saved tool TCP differs";
    }
    std.fs.Files.write(ROOT + "/" + id + "-cell.mtrg", bytes).unwrap();
    final meshDirectory = ROOT + "/" + id + "-preview";
    std.fs.Files.createDirectory(meshDirectory).unwrap();
    final entries:Array<std.json.JsonObject> = [];
    for (part in saved.parts) {
      final stem = part.id.split("/").join("_");
      std.fs.Files.write(meshDirectory + "/" + stem + ".vertices", part.vertices).unwrap();
      std.fs.Files.write(meshDirectory + "/" + stem + ".indices", part.indices).unwrap();
    }
    for (o in SceneDefinitions.of(saved).occurrences) {
      final part = [for (p in saved.parts) if (p.id == o.definition) p][0];
      entries.push(StudyReport.row([
        "id" => o.id,
        "stem" => part.id.split("/").join("_"),
        "pose" => actual.worldPose(o.id),
        "color" => [part.red, part.green, part.blue]
      ]));
    }
    std.fs.Files.writeText(meshDirectory + "/meshes.json", materia.project.CanonicalJson.write(entries)).unwrap();
    println(id + " saved registered CAD review with checked physical tool TCP");
  }
}
