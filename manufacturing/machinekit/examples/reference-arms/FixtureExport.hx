import machinekit.testing.CncRouterFixture.RouterPlate;
import cadbridge.AssemblyPhysicalPartView;
import cadkit.parametric.GeometricConnectors;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.pneumatic.AirSupply;
import machinekit.robotics.DualArmGripperTool;
import machinekit.robotics.RobotFlange;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import robotkit.collision.CollisionClearance;
import robotkit.manipulation.Grasp;
import robotkit.manipulation.Grasp.GraspPlane;
import spatialkit.Vec3;
import std.json.JsonObject;
import std.text.StringBuilder;

/** Current tending fixtures/tool only; never imports or regenerates the generic arm certificate. */
class FixtureExport {
  static function digest(bytes:std.bytes.Bytes):String {
    var hash = std.crypto.Sha256.digest(bytes), result = new StringBuilder();
    for (i in 0...hash.length) result.append(std.text.Format.hex(hash.get(i), 2));
    return result.toString();
  }
  public static function main():Void {
    var directory = ReferenceAssetLocation.DIRECTORY + "/cell-registration";
    std.fs.Files.createDirectory(directory).unwrap();
    var configPath = ReferenceAssetLocation.DIRECTORY + "/../tending-registration-config.json";
    var config = StudyInput.read(configPath);
    var mill = new EnclosedBenchMill();
    var scene = AssemblyPreview.scene(mill, "tending-fixture-reference");
    var sceneDef = scene.assemblyDefinition;
    if (sceneDef == null) throw "Missing mill scene assembly definition";
    var state = new cadkit.modeling.AssemblyState(sceneDef);
    for (i in 0...3) state.setJoint("mill/" + mill.mill.specs[i].id, mill.loadPosition[i]);
    state.setJoint("door", mill.doorStroke);
    state.setJoint("mill/vise/jaw", 0);
    scene.assemblyState = state.record();
    var bytes = SceneArtifact.encode(scene);
    std.fs.Files.write(directory + "/mill.mtrg", bytes).unwrap();
    var tool = new DualArmGripperTool(32,
      BenchMill.STOCK_WIDTH,
      60,
      16,
      false,
      BenchMill.STOCK_DEPTH - 4 * CollisionClearance.MARGIN * 1000,
      6,
      10);
    var effector = tool.build(new RobotFlange(50));
    var assembly = new MachineAssembly();
    assembly.group("Tool and fixtures");
    assembly.include("tool", effector);
    assembly.addComponent("airSupply", new AirSupply(), AssemblyFrames.translation(1200, -500, 0));
    assembly.connectPorts("tool-air", "airSupply", "air", "tool", "compressedAir");
    var toolScene = AssemblyPreview.scene(assembly, "tending-dual-tool-template");
    var toolBytes = SceneArtifact.encode(toolScene);
    std.fs.Files.write(directory + "/tool.mtrg", toolBytes).unwrap();
    var toolStates:Array<JsonObject> = [];
    for (holding in ["empty", "A", "B", "AB"]) {
      var toolDef = toolScene.assemblyDefinition;
      if (toolDef == null) throw "Missing tool scene assembly definition";
      var gripState = new cadkit.modeling.AssemblyState(toolDef);
      for (channel in ["A", "B"]) {
        if (holding.contains(channel)) {
          gripState.setJoint('tool/gripper$channel/jaw-left-slide',
            (tool.spec.maximumPartWidth() - BenchMill.STOCK_WIDTH) / 2);
        }
      }
      toolScene.assemblyState = gripState.record();
      var packed = SceneArtifact.encode(toolScene);
      var name = 'tool-$holding.mtrg';
      std.fs.Files.write(directory + "/" + name, packed).unwrap();
      toolStates.push(StudyReport.row(["holding" => holding, "file" => name, "sha256" => digest(packed)]));
    }
    toolScene.assemblyState = null;
    var toolDef = toolScene.assemblyDefinition;
    if (toolDef == null) throw "Missing tool scene assembly definition";
    var toolState = new cadkit.modeling.AssemblyState(toolDef);
    var mount = toolState.worldConnector("tool/plate", "robot");
    // MachineKit mates use +Y normal; imported URDF flanges use +Z normal.
    var mountZ = AssemblyFrames.compose(mount,
      AssemblyFrames.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, 1, 0, -1, 0]));
    var normalY = AssemblyFrames.transformVector(mount, 0, 1, 0),
      normalZ = AssemblyFrames.transformVector(mountZ,
        0,
        0,
        1);
    if (Math.abs(normalY.x - normalZ.x) > 1e-10 || Math.abs(normalY.y - normalZ.y) > 1e-10
      || Math.abs(normalY.z - normalZ.z) > 1e-10) {
      throw "Tool mount normal conversion differs";
    }
    var savedMill = SceneArtifact.decode(bytes), savedTool = SceneArtifact.decode(toolBytes);
    var savedMillDef = savedMill.assemblyDefinition, savedToolDef = savedTool.assemblyDefinition;
    if (savedMillDef == null || savedToolDef == null) throw "Saved scene missing assembly definition";
    var millCheck = new cadkit.modeling.AssemblyState(savedMillDef, savedMill.assemblyState);
    var toolCheck = new cadkit.modeling.AssemblyState(savedToolDef, savedTool.assemblyState);
    for (name in ["mill/vise/body", "mill/stock"]) {
      var expected = state.worldPose(name), actual = millCheck.worldPose(name);
      if (Math.abs(expected.x - actual.x) + Math.abs(expected.y - actual.y) + Math.abs(expected.z - actual.z)
        > 1e-8) {
        throw "Saved fixture position differs";
      }
    }
    for (name in ["tool/plate", "tool/gripperA/body", "tool/gripperB/body"]) {
      var expected = toolState.worldPose(name), actual = toolCheck.worldPose(name);
      if (Math.abs(expected.x - actual.x) + Math.abs(expected.y - actual.y) + Math.abs(expected.z - actual.z)
        > 1e-8) {
        throw "Saved tool position differs";
      }
    }
    var frames = {
      millLoad: state.worldConnector("mill/vise/body", "load"),
      stock: state.worldPose("mill/stock"),
      toolMount: mount,
      toolMountZ: mountZ,
      toolA: toolState.worldConnector("tool/gripperA/body", "tcp"),
      toolB: toolState.worldConnector("tool/gripperB/body", "tcp")
    };
    var stock = new RouterPlate(null,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      BenchMill.STOCK_HEIGHT,
      "aluminium 6061",
      "Bearing block blank");
    var stockShape = stock.geometry();
    var faces = GeometricConnectors.planarFaces(GeometricConnectors.describeFaces(stockShape.shape));
    stockShape.close();
    var physical = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    var hull = [for (part in physical.parts) if (part.id == "mill/stock") part.collisionHull][0];
    if (hull == null) throw "Missing collision hull for mill/stock";
    var grasp = Grasp.find([
      for (face in faces) new GraspPlane(origin: new Vec3(face.origin.x, face.origin.y, face.origin.z),
        normal: new Vec3(face.normal.x, face.normal.y, face.normal.z))
    ], [for (i in 0...(hull.length / 3).toInt()) new Vec3(hull[i * 3], hull[i * 3 + 1], hull[i * 3 + 2])], new Vec3(0,
      0,
      1), tool.spec.minimumPartWidth(),
      tool.spec.expectedPartWidth, tool.spec.maximumPartWidth(), tool.spec.fingerLength, new Vec3(1,
      0,
      0));
    var graspLocal = new AssemblyFrame(grasp.contact.x, grasp.contact.y, grasp.contact.z, grasp.toolRotation.x,
      grasp.toolRotation.y, grasp.toolRotation.z, grasp.toolRotation.w);
    var trays = new MachineAssembly(), seats:Array<JsonObject> = [];
    trays.group("Tool and fixtures");
    var pitch = StudyInput.numbers(config, "trayPitchMm"), centre = StudyInput.numbers(config, "trayTableCenterMm");
    var top = StudyInput.number(config, "trayTableTopMm"), offset = StudyInput.number(config, "trayBankOffsetMm");
    var rows = StudyInput.integer(config, "trayRows"), columns = StudyInput.integer(config, "trayColumns");
    var bank = new PartTray(rows, columns, BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, pitch[0], pitch[1], 0);
    trays.include("table",
      new TendingCellTable(bank.width, bank.depth, top, offset),
      AssemblyFrames.translation(centre[0], centre[1], centre[2]));
    for (index in 0...2) {
      var name = index == 0 ? "infeed" : "outfeed";
      var placement = AssemblyFrames.translation(centre[0] + (index == 0 ? -offset : offset), centre[1], top);
      trays.include(name,
        new PartTray(rows, columns, BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, pitch[0], pitch[1], index * 4),
        placement);
      for (row in 0...rows) {
        for (column in 0...columns) {
          seats.push(StudyReport.row([
            "name" => '$name-$row-$column',
            "frame" => AssemblyFrames.record(AssemblyFrames.compose(placement, bank.seat(row, column)))
          ]));
        }
      }
    }
    var trayBytes = SceneArtifact.encode(AssemblyPreview.scene(trays, "candidate-tending-trays"));
    std.fs.Files.write(directory + "/trays.mtrg", trayBytes).unwrap();
    var production = TendingCyclePlan.bearingBlocks();
    var transfers = [for (request in production.transferRequests()) {
      station: request.site == null ? '${request.role}' : TendingPoses.siteName(request.site),
      tool: request.tool,
      fromTool: request.fromTool,
      fromPose: TendingPoses.name(request.from),
      toPose: TendingPoses.name(request.to),
      door: '${request.door}',
      role: '${request.role}'
    }];
    var mass = effector.massPropertiesAtMount();
    var centreZ = AssemblyFrames.transformPoint(AssemblyFrames.fromRotationMatrix(0, 0, 0,
      [1, 0, 0, 0, 0, -1, 0, 1, 0]),
      mass.centreOfMass.x,
      mass.centreOfMass.y,
      mass.centreOfMass.z);
    std.fs.Files.writeText(directory + "/fixtures.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        status: "current_fixture_geometry_not_registered_arm",
        lengthUnit: "mm",
        millArtifactSha256: digest(bytes),
        toolArtifactSha256: digest(toolBytes),
        frames: frames,
        loadPosition: mill.loadPosition,
        doorStroke: mill.doorStroke,
        toolMountBasis: "Existing tending dual gripper with generic 50-4-M6 plate; ZeroErr adapter fit is unverified",
        stockDimensionsMm: [BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, BenchMill.STOCK_HEIGHT],
        exportBytecodeSha256: digest(std.fs.Files.read(std.process.Environment.programPath().toString()).unwrap()),
        configSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(configPath).unwrap()))
          .toHex(),
        toolStates: toolStates,
        trayArtifactSha256: digest(trayBytes),
        traySeats: seats,
        graspLocal: AssemblyFrames.record(graspLocal),
        transfers: transfers,
        toolMassEstimate: {
          massKg: mass.mass,
          centerOfMassAtMountZMm: [centreZ.x,
            centreZ.y, centreZ.z],
          unaccounted: mass.unaccounted,
          unaccountedInertia: mass.unaccountedInertia,
          scope: "Existing tool component declared/CAD mass estimates; external air supply excluded; not measured delivered hardware"
        },
        checks: ["Saved fixture/tool frame positions", "MachineKit +Y to URDF +Z tool mount normal"],
        scope: "Current CAD mill loading state and tool; proposed native tray layout; open and held jaw states; source production transfers. No arm mission or reach certificate reused."
      }),
      "  ")).unwrap();
    println("Exported current tending mill and physical dual-tool template to " + directory);
  }
}
