import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.CompiledAssembly;

/** Checks that recorded mates solve independently of insertion order. */
class AssemblyModelSmoke {
  public static function run():Void {
    checkAutomaticClosure();
    checkDefaultPoses();
    final ordered = chain(false);
    final reversed = chain(true);
    near(ordered.pose("middle").x, 110, "parent-first middle pose");
    near(ordered.pose("leaf").x, 115, "parent-first leaf pose");
    near(reversed.pose("middle").x, ordered.pose("middle").x, "child-first middle pose");
    near(reversed.pose("leaf").x, ordered.pose("leaf").x, "child-first leaf pose");
    near(reversed.worldPoint("leaf", "base").x, 115, "world connector uses solved pose");
    if (reversed.definition() == reversed.definition()) throw "Definition exposes mutable model data";
    final namedA = reversed.definition("a");
    final namedB = reversed.definition("b");
    if (namedA.id != "a"
      || namedB.id != "b" || reversed.definition().id != "assembly") {
      throw "Definition export changed the model id";
    }
    near(reversed.definition().occurrences[2].initialPose.x, 0, "definition retains recorded placement");
    throws(() -> reversed.place("leaf", AssemblyFrames.identity()), "cannot be placed independently");
    reversed.place("root", at(200));
    near(reversed.pose("leaf").x, 215, "root placement invalidates cached solve");
    final earlier = reversed.initialState();
    reversed.place("root", at(300));
    near(earlier.worldPose("root").x, 200, "initial state retains its original placement");
    near(reversed.pose("root").x, 300, "model placement changes independently");
    final returned = reversed.solve();
    returned.setRootPose("root", at(400));
    near(reversed.pose("root").x, 300, "returned state cannot mutate model pose");
    reversed.place("root", at(200));
    reversed.constrain("closed", "fixed", "root", "tip", "middle", "base");
    near(reversed.pose("leaf").x, 215, "closure checks solved frames");

    final open = chain(true);
    open.constrain("separated", "fixed", "root", "tip", "leaf", "base");
    throws(() -> open.pose("leaf"), "separated connectors");
    throws(() -> CompiledAssembly.solveDefaultPoses(open.definition()), "separated connectors");
    final moving = AssemblyModel();
    moving.add("base");
    moving.add("slide");
    moving.connector("base", "axis", AssemblyFrames.identity());
    moving.connector("slide", "axis", AssemblyFrames.identity());
    moving.mate("travel", "prismatic", "base", "axis", "slide", "axis");
    final detached = moving.solve();
    detached.setJoint("travel", 12);
    near(moving.pose("slide").y, 0, "returned joint state cannot mutate model pose");
  }

  static function checkDefaultPoses():Void {
    final source = chain(true).definition();
    final poses = CompiledAssembly.solveDefaultPoses(source);
    final leaf = poses.get("leaf") ?? throw Exception("Missing leaf pose");
    final root = poses.get("root") ?? throw Exception("Missing root pose");
    near(leaf.x, 115, "one-shot child-first solve");
    final detachedRoot = AssemblyFrame(0.0, root.y, root.z, root.qx, root.qy, root.qz, root.qw);
    near(detachedRoot.x, 0, "computed frames are detached locally");
    near(source.occurrences[0].initialPose.x, 100, "computed frames are detached from input");
    final editedOccurrence = source.occurrences[0];
    final editedPose = editedOccurrence.initialPose;
    final editedSource:materia.assembly.AssemblyDefinition = {
      schemaVersion: source.schemaVersion,
      id: source.id,
      lengthUnit: source.lengthUnit,
      definitions: source.definitions,
      occurrences: [
        {
          id: editedOccurrence.id,
          definition: editedOccurrence.definition,
          initialPose: AssemblyFrame(200.0, editedPose.y, editedPose.z, editedPose.qx, editedPose.qy, editedPose.qz,
            editedPose.qw),
          assembly: editedOccurrence.assembly,
          grounded: editedOccurrence.grounded,
          includePath: editedOccurrence.includePath,
          visible: editedOccurrence.visible,
          groupPath: editedOccurrence.groupPath,
          selectionKinds: editedOccurrence.selectionKinds,
          includeFolder: editedOccurrence.includeFolder
        }
      ].concat(source.occurrences.slice(1)),
      joints: source.joints,
      couplings: source.couplings,
      assemblies: source.assemblies,
      exposedConnectors: source.exposedConnectors,
      mates: source.mates,
      actuators: source.actuators,
      encoders: source.encoders,
      elasticNetworks: source.elasticNetworks,
      sensors: source.sensors,
      switches: source.switches
    };
    near(leaf.x, 115, "earlier solve remains detached");
    final updated = CompiledAssembly.solveDefaultPoses(editedSource).get("leaf")
      ?? throw Exception("Missing edited leaf");
    near(updated.x, 215, "fresh solve sees edited placement");
    final badSource:materia.assembly.AssemblyDefinition = {
      schemaVersion: -1,
      id: editedSource.id,
      lengthUnit: editedSource.lengthUnit,
      definitions: editedSource.definitions,
      occurrences: editedSource.occurrences,
      joints: editedSource.joints,
      couplings: editedSource.couplings,
      assemblies: editedSource.assemblies,
      exposedConnectors: editedSource.exposedConnectors,
      mates: editedSource.mates,
      actuators: editedSource.actuators,
      encoders: editedSource.encoders,
      elasticNetworks: editedSource.elasticNetworks,
      sensors: editedSource.sensors,
      switches: editedSource.switches
    };
    throws(() -> CompiledAssembly.solveDefaultPoses(badSource), "unsupported");
  }

  static function chain(childFirst:Bool):AssemblyModel {
    final model = AssemblyModel();
    model.add("root", at(100));
    model.add("middle");
    model.add("leaf");
    model.connector("root", "tip", at(10));
    model.connector("middle", "base", AssemblyFrames.identity());
    model.connector("middle", "tip", at(5));
    model.connector("leaf", "base", AssemblyFrames.identity());
    if (childFirst) {
      model.mate("second", "fixed", "middle", "tip", "leaf", "base");
      near(model.pose("leaf").x, 5, "pose after child-first mate");
      model.mate("first", "fixed", "root", "tip", "middle", "base");
    } else {
      model.mate("first", "fixed", "root", "tip", "middle", "base");
      model.mate("second", "fixed", "middle", "tip", "leaf", "base");
    }
    return model;
  }

  static function at(x:Float):AssemblyFrame return AssemblyFrame(x, 0, 0, 0, 0, 0,
    1);

  static function near(actual:Float, expected:Float, label:String):Void {
    if (Math.abs(actual - expected) > 1e-9) throw '$label: expected $expected, got $actual';
  }

  /** Mating a fourth bar onto an already jointed one closes the loop: it becomes a closure, not an error. */
  static function checkAutomaticClosure():Void {
    final model = AssemblyModel();
    for (name in ["ground", "crank", "coupler", "rocker"]) model.add(name);
    for (name in ["ground", "crank", "coupler", "rocker"]) {
      model.connector(name, "a", AssemblyFrames.identity());
      model.connector(name, "b", AssemblyFrames.translation(1000, 0, 0));
    }
    model.mateOnAxis("crank", "revolute", {occurrence: "ground", connector: "a"},
      {occurrence: "crank", connector: "a"}, AssemblyVector(0, 0, 1), 0.6);
    model.mateOnAxis("coupler", "revolute", {occurrence: "crank", connector: "b"},
      {occurrence: "coupler", connector: "a"}, AssemblyVector(0, 0, 1), 0.2);
    model.mateOnAxis("rocker", "revolute", {occurrence: "ground", connector: "b"},
      {occurrence: "rocker", connector: "a"}, AssemblyVector(0, 0, 1), 1.4);
    model.mateOnAxis("pin", "revolute", {occurrence: "coupler", connector: "b"},
      {occurrence: "rocker", connector: "b"}, AssemblyVector(0, 0, 1));
    final roles = [for (joint in model.definition().joints) joint.id + ":" + joint.role].join(",");
    if (roles
      != "crank:tree,coupler:tree,rocker:tree,pin:closure") {
      throw 'the loop-closing joint becomes a closure: $roles';
    }
    // Mating back up the tree (the parent hangs below the child) closes a loop too.
    model.mateOnAxis("back", "revolute", {occurrence: "coupler", connector: "a"},
      {occurrence: "ground", connector: "a"}, AssemblyVector(0, 0, 1));
    if (model.definition().joints[4].role != "closure") throw "a joint whose parent hangs below its child is a closure";
    throws(() -> model.mateOnAxis("valued", "revolute", {occurrence: "rocker", connector: "b"},
      {occurrence: "coupler", connector: "b"}, AssemblyVector(0, 0, 1), 0.3),
      "no coordinate of its own");
  }

  static function throws(action:() -> Void, fragment:String):Void {
    try {
      action();
    } catch (error:Exception) {
      if ('$error'.contains(fragment)) return;
      throw error;
    }
    throw 'Expected error containing "$fragment"';
  }
}
