import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import robotkit.model.CollisionApproximation;
import robotkit.model.CollisionShape;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.RobotRuntimeIdentity;
import robotkit.simulation.SimulatedContactSurfaces;

/** Runtime built from reviewed meshes, with explicit collision and mass assumptions for physics. */
class TendingElectricSimScene {
  public final arm:AssemblySimulationBridge.AssemblySimulationModel;
  public final tool:AssemblySimulationBridge.AssemblySimulationModel;
  public final blueprint:RobotRuntimeBlueprint;
  public final gravity:robotkit.kinematics.GravityTorques;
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
  public final graspManipulator:robotkit.manipulation.Manipulator;
  public final flangeLink:Int;
  public final flangeOffset:AssemblyFrame;
  public function new(armScene:SceneArtifactData,
      toolScene:SceneArtifactData,
      toolSha256:String,
      graspProfile:String = "tending-top-entry") {
    var armDef = armScene.assemblyDefinition;
    if (armDef == null) throw "Missing arm scene assembly definition";
    arm = AssemblySimulationBridge.toRobotModel(armDef,
      AssemblyPhysicalPartView.fromSceneArtifact(armScene));
    // Reference blanks are illustration geometry, not a second copy of the cell stock.
    var rawDefinition:materia.assembly.AssemblyDefinition = toolScene.assemblyDefinition
      ?? throw new Exception("Missing tool scene assembly definition");
    var referenceState = new AssemblyState(rawDefinition),
      referenceGrasps:Map<String, AssemblyFrame> = [];
    for (side in ["a", "b"]) referenceGrasps.set(side, referenceState.worldPose(side + "-blank-60"));
    var hidden = ["a-blank-60", "b-blank-60"];
    var filteredOccurrences = [for (o in rawDefinition.occurrences) if (!hidden.contains(o.id)) o];
    var filteredJoints = [for (j in rawDefinition.joints) if (!hidden.contains(j.parent)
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
    var authored = new AssemblyState(definition);
    for (side in ["a", "b"]) jawOriginMm.set(side, authored.joint(side + "-jaw-opening"));
    var physical = AssemblyPhysicalPartView.fromSceneArtifact(toolScene);
    var inflation:Map<String, Float> = [];
    var reference =
      TendingElectricReports.referenceFrame(std.fs.Files
      .readText("manufacturing/machinekit/examples/dh-gripper/build/reference-frame.json")
      .unwrap()),
      offset = reference.offset;
    var updatedDefinitions:Array<materia.assembly.AssemblyDefinition.AssemblyComponentDefinition> = [];
    for (d in definition.definitions) {
      var hulls:Array<Array<Float>>;
      if (d.id.contains("finger-")) {
        var boxes = machinekit.robotics.OffsetFingerGeometry.collisionBoxes(d.id.endsWith("left"));
        var rendered = [for (p in toolScene.parts) if (p.id == d.id) p][0];
        for (i in 0...rendered.vertexCount) {
          var covered = false;
          for (box in boxes) {
            var fits = true;
            for (a in 0...3) {
              var v = rendered.vertices.getDouble(i * 24 + a * 8) - offset[a];
              if (v < box[a * 2] - 0.000001 || v > box[a * 2 + 1] + 0.000001) fits = false;
            }
            if (fits) covered = true;
          }
          if (!covered) throw "Simulation finger construction no longer encloses the reviewed finger mesh";
        }
        hulls = [for (box in boxes) {
          var points:Array<Float> = [];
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
        var rendered = [for (p in toolScene.parts) if (p.id == d.id) p][0];
        var vertices = [for (i in 0...rendered.vertexCount * 3) rendered.vertices.getDouble(i * 8)];
        var indices = [for (i in 0...rendered.indexCount) rendered.indices.getInt32(i * 4)];
        var cache = "manufacturing/machinekit/examples/machine-tending/build/electric-simulation-inputs/convex-v1-"
          + toolSha256 + "-" + d.id + ".json";
        if (std.fs.Files.metadata(cache).isOk()) {
          var saved = TendingRecordReader.parse(std.fs.Files.readText(cache).unwrap(), "Convex piece cache");
          hulls = saved.samples("pieces");
          inflation.set(d.id, saved.number("inflationMm"));
        } else {
          println("Decomposing electric service geometry: " + d.id);
          var decomposed = new collisionkit.native.NativeConvexDecomposer().decompose(vertices, indices, 32, 0);
          hulls = decomposed.pieces;
          inflation.set(d.id, decomposed.inflation);
          std.fs.Files.writeText(cache,
            materia.project.CanonicalJson.write({pieces: decomposed.pieces, inflationMm: decomposed.inflation}))
            .unwrap();
        }
      } else {
        var rendered = [for (p in toolScene.parts) if (p.id == d.id) p][0];
        hulls = [spatialkit.ConvexHullVertices.enclosingFromMesh(rendered.vertices,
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
      physical, null, null, id -> {
        var occurrence = [for (o in definition.occurrences) if (o.id == id) o][0];
        var part = [for (p in physical.parts) if (p.id == occurrence.definition) p][0];
        if (id.endsWith("pgc-140-50")) return 1.0;
        // Explicit simulation mass estimates; imported reference visuals declare zero mass.
        return part.volume * ((id.contains("finger")
          || id == "adapter") ? 2700 : id.contains("jaw-") ? 7800 : 1100) * 1e-9;
      });
    for (link in tool.model.links) {
      for (shape in link.collisionShapes) {
        if (inflation.exists(shape.name))
          shape.inflation = (inflation.get(shape.name) + 0.151) * 0.001;
      }
    }
    // The bridge rebases every joint around the CAD default, not around zero.
    var kinematic = robotkit.kinematics.RobotKinematics.compile(tool.model);
    var state = new kinematicskit.KinematicState(kinematic),
      snapshot = new kinematicskit.KinematicSnapshot(kinematic),
      checks = 0;
    for (opening in [0.0, 17.0, 25.0]) {
      for (side in ["a", "b"]) {
        authored.setJoint(side + "-jaw-opening", opening);
        state.q[kinematic.dofIndex(side + "-jaw-opening")] = 0.017 - opening * 0.001;
      }
      snapshot.evaluate(state);
      for (side in ["a", "b"]) {
        for (member in ["jaw-left", "jaw-right", "finger-left", "finger-right"]) {
          var id = side + "-" + member,
            part:AssemblySimulationBridge.AssemblyPartLink = tool.partLinks.get(id)
              ?? throw new Exception('Missing tool part link $id');
          var p = snapshot.bodyPose(kinematic.bodyIndex(tool.model.links[part.link].id));
          var actual = AssemblyFrames.compose(new AssemblyFrame(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw),
            part.offset),
            expected = authored.worldPose(id);
          var orientation = actual.qx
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
      var groups:Map<String, Array<CollisionShape>> = [];
      for (shape in link.collisionShapes) {
        var values = groups.get(shape.name);
        if (values == null) {
          values = [];
          groups.set(shape.name, values);
        }
        values.push(shape);
      }
      var compact:Array<CollisionShape> = [];
      for (name => value in groups) {
        var values:Array<CollisionShape> = value;
        if (values.length > 1
          && (name.contains("Bolt") || name.contains("bolt") || name.contains("screw"))) {
          var points:Array<Float> = [];
          for (shape in values) {
            for (v in shape.convexVertices()) points.push(v);
          }
          var bytes = std.bytes.Bytes.alloc(points.length * 8);
          for (i in 0...points.length) bytes.setDouble(i * 8, points[i]);
          var hull = spatialkit.ConvexHullVertices.enclosingFromMesh(bytes, (points.length / 3).toInt(), 0.000001, 0);
          var shape = new CollisionShape(Convex(hull.vertices));
          shape.name = name;
          compact.push(shape);
        } else {
          for (shape in values) compact.push(shape);
        }
      }
      link.collisionShapes = compact;
    }
    var model = arm.model, linkMap:Map<String, Link> = [];
    for (link in tool.model.links) {
      var copy = new Link("electric/" + link.name) {
        mass = link.mass,
        centerOfMass = link.centerOfMass.copy(),
        inertiaTensor = link.inertiaTensor.copy(),
        collisionShapes = link.collisionShapes.copy()
      };
      linkMap.set(link.id, copy);
      model.addLink(copy);
    }
    for (j in tool.model.joints) {
      var parent = linkMap.get(j.parent.id), child = linkMap.get(j.child.id);
      if (parent == null || child == null) throw 'Missing copied tool link for joint ${j.name}';
      var copy = new Joint("electric/" + j.name, j.type, parent, child) {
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
      model.addCoupling(new JointCoupling("electric/" + c.id,
        "electric/" + c.leader,
        "electric/" + c.follower,
        c.ratio,
        c.offset));
    }
    var carrier:AssemblySimulationBridge.AssemblyPartLink = arm.partLinks.get("toolFlange")
      ?? throw new Exception("Missing arm tool flange");
    var adapter:AssemblySimulationBridge.AssemblyPartLink = tool.partLinks.get("adapter")
      ?? throw new Exception("Missing tool adapter");
    flangeLink = carrier.link;
    flangeOffset = carrier.offset;
    var adapterLink = linkMap.get(tool.model.links[adapter.link].id);
    if (adapterLink == null) throw "Missing copied adapter link";
    var mount = new Joint("electric-mount",
      JointType.Fixed,
      model.links[carrier.link],
      adapterLink);
    var frame = AssemblyFrames.compose(carrier.offset, AssemblyFrames.inverse(adapter.offset));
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
      var at = AssemblyFrames.compose(referenceGrasps.get(side) ?? throw new Exception('Missing reference grasp $side'),
        TendingStockDatum.local(reference, graspProfile));
      graspFrames.set(side,
        AssemblyFrames.compose(carrier.offset,
        new AssemblyFrame(at.x * 0.001, at.y * 0.001, at.z * 0.001, at.qx, at.qy, at.qz, at.qw)));
    }
    var graspFrame = model.addFrame(new Frame("observed-grasp-carrier", model.links[carrier.link]));
    var base:AssemblySimulationBridge.AssemblyPartLink = arm.partLinks.get("baseFlange")
      ?? throw new Exception("Missing arm base flange");
    graspManipulator = new robotkit.manipulation.Manipulator(model, model.links[base.link].id, graspFrame.id);
    // Imported CAD hulls define collision coverage. Coordinate-only links have no fallback volume.
    model.collisionApproximation = CollisionApproximation.None;
    blueprint = RobotRuntimeCompiler.compile(model, arm.profile);
    var identity:RobotRuntimeIdentity = blueprint.identity ?? throw new Exception("Missing runtime identity");
    gravity = new robotkit.kinematics.GravityTorques(model, identity);
    armJoints = [for (j in 1...7) identity.jointIndex("j" + j)];
    for (side in ["a", "b"]) {
      var joint = identity.jointIndex("electric/" + side + "-jaw-opening");
      if (joint < 0) throw "Electric jaw leader was lost";
      jawJoints.set(side, joint);
      blueprint.processModelJoints.push(joint);
      // Explicit simulation-only jaw loop; no vendor motor/controller model is supplied.
      blueprint.joints[joint].servoStiffness = 10000;
      blueprint.joints[joint].servoDamping = 100;
      var links = [blueprint.joints[joint].childLink];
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
