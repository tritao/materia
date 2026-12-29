import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.robot.model.CollisionApproximation;
import materia.robot.model.CollisionShape;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeIdentity;
import materia.robot.simulation.SimulatedContactSurfaces;

/** Runtime built from reviewed meshes, with explicit collision and mass assumptions for physics. */
class TendingElectricSimScene {
  public final arm:AssemblySimulationBridge.AssemblySimulationModel;
  public final tool:AssemblySimulationBridge.AssemblySimulationModel;
  public final blueprint:RobotRuntimeBlueprint;
  public final gravity:materia.robot.kinematics.GravityTorques;
  public final armJoints:Array<Int>;
  public final jawJoints:Map<String, Int> = [];
  public final jawOriginMm:Map<String, Float> = [];
  public final jawFrameChecks:Int;
  public function jawTarget(side:String,
      openingMm:Float):Float return (openingMm - jawOrigin(side)) * 0.001;
  public function jawOpeningMm(side:String,
      runtimeM:Float):Float return runtimeM * 1000 + jawOrigin(side);
  function jawOrigin(side:String):Float return jawOriginMm.get(side) ?? throw 'Unknown jaw "$side"';
  public final jawLinks:Map<String, Array<Int>> = [];
  public final graspFrames:Map<String, AssemblyFrame> = [];
  public final graspManipulator:materia.robot.manipulation.Manipulator;
  public final flangeLink:Int;
  public final flangeOffset:AssemblyFrame;
  public function new(armScene:SceneArtifactData,
      toolScene:SceneArtifactData,
      toolSha256:String,
      graspProfile:String = "tending-top-entry") {
    final armDef = armScene.assemblyDefinition;
    if (armDef == null) throw "Missing arm scene assembly definition";
    arm = AssemblySimulationBridge.toRobotModel(armDef,
      AssemblyPhysicalPartView.fromSceneArtifact(armScene));
    // Reference blanks are illustration geometry, not a second copy of the cell stock.
    final rawDefinition:materia.assembly.AssemblyDefinition = toolScene.assemblyDefinition
      ?? throw Exception("Missing tool scene assembly definition");
    final referenceState = AssemblyState(rawDefinition);
    final referenceGrasps:Map<String, AssemblyFrame> = [];
    for (side in ["a", "b"]) referenceGrasps.set(side, referenceState.worldPose(side + "-blank-60"));
    final hidden = ["a-blank-60", "b-blank-60"];
    final filteredOccurrences = [for (o in rawDefinition.occurrences) if (!hidden.contains(o.id)) o];
    final filteredJoints = [for (j in rawDefinition.joints) if (!hidden.contains(j.parent)
      && !hidden.contains(j.child)) j];
    var definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: rawDefinition.schemaVersion,
      id: rawDefinition.id,
      lengthUnit: rawDefinition.lengthUnit,
      definitions: rawDefinition.definitions,
      occurrences: filteredOccurrences,
      joints: filteredJoints,
      couplings: rawDefinition.couplings,
      assemblies: rawDefinition.assemblies,
      exposedConnectors: rawDefinition.exposedConnectors,
      mates: rawDefinition.mates,
      actuators: rawDefinition.actuators,
      encoders: rawDefinition.encoders,
      elasticNetworks: rawDefinition.elasticNetworks,
      sensors: rawDefinition.sensors,
      switches: rawDefinition.switches
    };
    final authored = AssemblyState(definition);
    for (side in ["a", "b"]) jawOriginMm.set(side, authored.joint(side + "-jaw-opening"));
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(toolScene);
    final inflation:Map<String, Float> = [];
    final reference =
      TendingElectricReports.referenceFrame(std.fs.Files
      .readText("manufacturing/machine/examples/dh-gripper/build/reference-frame.json")
      .unwrap());
    final offset = reference.offset;
    final updatedDefinitions:Array<materia.assembly.AssemblyDefinition.AssemblyComponentDefinition> = [];
    for (d in definition.definitions) {
      var hulls:Array<Array<Float>>;
      if (d.id.contains("finger-")) {
        final boxes = materia.machine.robotics.OffsetFingerGeometry.collisionBoxes(d.id.endsWith("left"));
        final rendered = [for (p in toolScene.parts) if (p.id == d.id) p][0];
        for (i in 0...rendered.vertexCount) {
          var covered = false;
          for (box in boxes) {
            var fits = true;
            for (a in 0...3) {
              final v = rendered.vertices.getDouble(i * 24 + a * 8) - offset[a];
              if (v < box[a * 2] - 0.000001 || v > box[a * 2 + 1] + 0.000001) fits = false;
            }
            if (fits) covered = true;
          }
          if (!covered) throw "Simulation finger construction no longer encloses the reviewed finger mesh";
        }
        hulls = [for (box in boxes) {
          final points:Array<Float> = [];
          for (x in [box[0], box[1]]) {
            for (y in [box[2], box[3]]) {
              for (z in [box[4], box[5]]) {
                points.push(x + offset[0]);
                points.push(y + offset[1]);
                points.push(z + offset[2]);
              }
            }
          }
          points;
        }];
      } else if (d.id.contains("cable") || d.id.contains("lead") || d.id.contains("branch")) {
        final rendered = [for (p in toolScene.parts) if (p.id == d.id) p][0];
        final vertices = [for (i in 0...rendered.vertexCount * 3) rendered.vertices.getDouble(i * 8)];
        final indices = [for (i in 0...rendered.indexCount) rendered.indices.getInt32(i * 4)];
        final cache = "manufacturing/machine/tests/machine-tending/build/electric-simulation-inputs/convex-v1-"
          + toolSha256 + "-" + d.id + ".json";
        if (std.fs.Files.metadata(cache).isOk()) {
          final saved = TendingRecordReader.parse(std.fs.Files.readText(cache).unwrap(), "Convex piece cache");
          hulls = saved.samples("pieces");
          inflation.set(d.id, saved.number("inflationMm"));
        } else {
          println("Decomposing electric service geometry: " + d.id);
          final decomposed = materia.collision.native.NativeConvexDecomposer().decompose(vertices, indices, 32, 0);
          hulls = decomposed.pieces;
          inflation.set(d.id, decomposed.inflation);
          std.fs.Files.writeText(cache,
            materia.project.CanonicalJson.write({pieces: decomposed.pieces, inflationMm: decomposed.inflation}))
            .unwrap();
        }
      } else {
        final rendered = [for (p in toolScene.parts) if (p.id == d.id) p][0];
        hulls = [materia.spatial.ConvexHullVertices.enclosingFromMesh(rendered.vertices,
          rendered.vertexCount,
          0.001,
          0.151).vertices];
      }
      updatedDefinitions.push({
        id: d.id,
        connectors: d.connectors,
        robotFlangeConnector: d.robotFlangeConnector,
        collisionHulls: hulls
      });
    }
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
    tool = AssemblySimulationBridge.toRobotModel(definition,
      physical, null, {massOf: id -> {
        final occurrence = [for (o in definition.occurrences) if (o.id == id) o][0];
        final part = [for (p in physical.parts) if (p.id == occurrence.definition) p][0];
        if (id.endsWith("pgc-140-50")) return 1.0;
        // Explicit simulation mass estimates; imported reference visuals declare zero mass.
        return part.volume * (if (id.contains("finger")
          || id == "adapter") 2700 else if (id.contains("jaw-")) 7800 else 1100) * 1e-9;
      }
    });
    for (link in tool.model.links) {
      for (shape in link.collisionShapes) {
        if (inflation.exists(shape.name))
          shape.inflation = (inflation.get(shape.name) + 0.151) * 0.001;
      }
    }
    // The bridge rebases every joint around the CAD default, not around zero.
    final kinematic = materia.robot.kinematics.RobotKinematics.compile(tool.model);
    final state = materia.kinematics.KinematicState(kinematic);
    final snapshot = materia.kinematics.KinematicSnapshot(kinematic);
    var checks = 0;
    for (opening in [0.0, 17.0, 25.0]) {
      for (side in ["a", "b"]) {
        authored.setJoint(side + "-jaw-opening", opening);
        state.q[kinematic.dofIndex(side + "-jaw-opening")] = 0.017 - opening * 0.001;
      }
      snapshot.evaluate(state);
      for (side in ["a", "b"]) {
        for (member in ["jaw-left", "jaw-right", "finger-left", "finger-right"]) {
          final id = side + "-" + member;
          final part:AssemblySimulationBridge.AssemblyPartLink = tool.partLinks.get(id)
            ?? throw Exception('Missing tool part link $id');
          final p = snapshot.bodyPose(kinematic.bodyIndex(tool.model.links[part.link].id));
          final actual = AssemblyFrames.compose(AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw),
            part.offset);
          final expected = authored.worldPose(id);
          final orientation = actual.qx
            * expected.qx + actual.qy * expected.qy + actual.qz * expected.qz + actual.qw * expected.qw;
          if (Math.abs(Math.abs(orientation) - 1) > 0.0000000001
            || Math.abs(actual.x * 1000 - expected.x) + Math.abs(actual.y * 1000 - expected.y)
            + Math.abs(actual.z * 1000
            - expected.z) > 0.000001) {
            throw "Electric jaw runtime/CAD coordinate conversion changed the physical pose";
          }
          checks++;
        }
      }
    }
    jawFrameChecks = checks;
    // Fastener socket/recess detail is enclosed by one hull per rigid fastener.
    // Keep long-link and housing construction pieces separate.
    for (link in arm.model.links) {
      final groups:Map<String, Array<CollisionShape>> = [];
      for (shape in link.collisionShapes) {
        var values = groups.get(shape.name);
        if (values == null) {
          values = [];
          groups.set(shape.name, values);
        }
        values.push(shape);
      }
      final compact:Array<CollisionShape> = [];
      for (name => value in groups) {
        final values:Array<CollisionShape> = value;
        if (values.length > 1
          && (name.contains("Bolt") || name.contains("bolt") || name.contains("screw"))) {
          final points:Array<Float> = [];
          for (shape in values) {
            for (v in shape.convexVertices()) points.push(v);
          }
          final bytes = std.bytes.Bytes.alloc(points.length * 8);
          for (i in 0...points.length) bytes.setDouble(i * 8, points[i]);
          final hull = materia.spatial.ConvexHullVertices.enclosingFromMesh(bytes, (points.length / 3).toInt(),
            0.000001, 0);
          final shape = CollisionShape(Convex(hull.vertices));
          shape.name = name;
          compact.push(shape);
        } else {
          for (shape in values) compact.push(shape);
        }
      }
      link.collisionShapes = compact;
    }
    final model = arm.model;
    final linkMap:Map<String, Link> = [];
    for (link in tool.model.links) {
      final copy = Link("electric/" + link.name) {
        mass = link.mass,
        centerOfMass = link.centerOfMass.copy(),
        inertiaTensor = link.inertiaTensor.copy(),
        collisionShapes = link.collisionShapes.copy()
      };
      linkMap.set(link.id, copy);
      model.addLink(copy);
    }
    for (j in tool.model.joints) {
      final parent = linkMap.get(j.parent.id);
      final child = linkMap.get(j.child.id);
      if (parent == null || child == null) throw 'Missing copied tool link for joint ${j.name}';
      final copy = Joint("electric/" + j.name, j.type, parent, child) {
        limits = j.limits.copy(),
        parentFramePosition = j.parentFramePosition.copy(),
        parentFrameRotation = j.parentFrameRotation.copy(),
        childFramePosition = j.childFramePosition.copy(),
        childFrameRotation = j.childFrameRotation.copy(),
        axis = j.axis.copy()
      };
      model.addJoint(copy);
    }
    for (c in tool.model.couplings) {
      model.addCoupling(JointCoupling("electric/" + c.id,
        "electric/" + c.leader,
        "electric/" + c.follower,
        c.ratio,
        c.offset));
    }
    final carrier:AssemblySimulationBridge.AssemblyPartLink = arm.partLinks.get("toolFlange")
      ?? throw Exception("Missing arm tool flange");
    final adapter:AssemblySimulationBridge.AssemblyPartLink = tool.partLinks.get("adapter")
      ?? throw Exception("Missing tool adapter");
    flangeLink = carrier.link;
    flangeOffset = carrier.offset;
    final adapterLink = linkMap.get(tool.model.links[adapter.link].id);
    if (adapterLink == null) throw "Missing copied adapter link";
    final mount = Joint("electric-mount",
      JointType.Fixed,
      model.links[carrier.link],
      adapterLink);
    final frame = AssemblyFrames.compose(carrier.offset, AssemblyFrames.inverse(adapter.offset));
    mount.parentFramePosition = [frame.x, frame.y, frame.z];
    mount.parentFrameRotation = [frame.qx, frame.qy, frame.qz, frame.qw];
    model.addJoint(mount);

    for (link in model.links) {
      for (shape in link.collisionShapes) {
        shape.surface = shape.name.contains("finger-")
          ? SimulatedContactSurfaces.gripperFinger(0.5) : SimulatedContactSurfaces.robotPart();
      }
    }
    for (side in ["a", "b"]) {
      final at = AssemblyFrames.compose(referenceGrasps.get(side) ?? throw Exception('Missing reference grasp $side'),
        TendingStockDatum.local(reference, graspProfile));
      graspFrames.set(side,
        AssemblyFrames.compose(carrier.offset,
        AssemblyFrame(at.x * 0.001, at.y * 0.001, at.z * 0.001, at.qx, at.qy, at.qz, at.qw)));
    }
    final graspFrame = model.addFrame(Frame("observed-grasp-carrier", model.links[carrier.link]));
    final base:AssemblySimulationBridge.AssemblyPartLink = arm.partLinks.get("baseFlange")
      ?? throw Exception("Missing arm base flange");
    graspManipulator = materia.robot.manipulation.Manipulator(model, model.links[base.link].id, graspFrame.id);
    // Imported CAD hulls define collision coverage. Coordinate-only links have no fallback volume.
    model.collisionApproximation = CollisionApproximation.None;
    blueprint = RobotRuntimeCompiler.compile(model, arm.profile);
    final identity:RobotRuntimeIdentity = blueprint.identity ?? throw Exception("Missing runtime identity");
    gravity = materia.robot.kinematics.GravityTorques(model, identity);
    armJoints = [for (j in 1...7) identity.jointIndex("j" + j)];
    for (side in ["a", "b"]) {
      final joint = identity.jointIndex("electric/" + side + "-jaw-opening");
      if (joint < 0) throw "Electric jaw leader was lost";
      jawJoints.set(side, joint);
      blueprint.processModelJoints.push(joint);
      // Explicit simulation-only jaw loop; no vendor motor/controller model is supplied.
      blueprint.joints[joint].servoStiffness = 10000;
      blueprint.joints[joint].servoDamping = 100;
      final links = [blueprint.joints[joint].childLink];
      for (c in blueprint.couplings) {
        if (c.leader == joint) links.push(blueprint.joints[c.follower].childLink);
      }
      if (links.length != 2) throw "Electric jaw coupling was lost";
      jawLinks.set(side, links);
    }
    for (j in armJoints) {
      if (j < 0) throw "Arm axis lost in electric runtime";
    }
  }
}
