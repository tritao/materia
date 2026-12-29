import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.DocumentCodec;

/** Nested schema, compatibility input, and solver equivalence. */
class AssemblyNestingSmoke {
  public static function run():Void {
    final nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "nested-test",
      definitions: [{id: "root-part", connectors: [{name: "tip", frame: at(10)}]}],
      occurrences: [
        {id: "root", definition: "root-part", initialPose: at(100)},
        {id: "module", definition: "module-design", assembly: "module-design", initialPose: at(10)}
      ],
      joints: [{
        id: "join",
        type: AssemblyJointType.Fixed,
        role: AssemblyJointRole.Tree,
        parent: "root",
        parentConnector: "tip",
        child: "module",
        childConnector: "base",
        axis: AssemblyVector(0, 1, 0),
        limits: emptyLimits(),
        defaultValue: 0
      }],
      assemblies: [{
        id: "module-design",
        definitions: [{
          id: "part",
          connectors: [{name: "base", frame: AssemblyFrames.identity()}, {name: "tip", frame: at(5)}]
        }],
        occurrences: [{id: "body", definition: "part", initialPose: AssemblyFrames.identity()}],
        joints: [],
        exposedConnectors: [
          {name: "base", occurrence: "body", connector: "base"},
          {name: "tip", occurrence: "body", connector: "tip"}
        ]
      }]
    };
    AssemblyDefinitionCodec.validate(nested);
    final flat = AssemblyDefinitionFlattener.flatten(nested);
    if (flat.occurrences.length != 2 || flat.occurrences[1].id != "module/body"
      || flat.joints[0].child != "module/body") {
      throw "Nested assembly did not flatten correctly";
    }
    final handBuilt:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "nested-test",
      definitions: [
        {id: "root-part", connectors: [{name: "tip", frame: at(10)}]},
        {id: "module/part", connectors: [{name: "base", frame: AssemblyFrames.identity()}, {name: "tip", frame: at(5)}]}
      ],
      occurrences: [
        {id: "root", definition: "root-part", initialPose: at(100), includePath: ""},
        {id: "module/body", definition: "module/part", initialPose: at(10), includePath: "module"}
      ],
      joints: [{
        id: "join",
        type: AssemblyJointType.Fixed,
        role: AssemblyJointRole.Tree,
        parent: "root",
        parentConnector: "tip",
        child: "module/body",
        childConnector: "base",
        axis: AssemblyVector(0, 1, 0),
        limits: emptyLimits(),
        defaultValue: 0,
        includePath: ""
      }],
      couplings: []
    };
    if (!AssemblyDefinitionCodec.same(flat, handBuilt)) throw "Nested and flat assembly definitions differ";
    final restored = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nested));
    if (!AssemblyDefinitionCodec.same(AssemblyDefinitionFlattener.flatten(restored),
      flat)) {
      throw "Nested assembly JSON round trip changed the flattened definition";
    }
    final state = AssemblyState(restored);
    if (Math.abs(state.worldPose("module/body").x - 110) > 1e-9) throw "Nested assembly solved to the wrong pose";
    final saved = state.record();
    final loadedState = AssemblyDefinitionCodec.decodeState(restored,
      AssemblyDefinitionCodec.encodeState(restored, saved));
    if (AssemblyDefinitionCodec.encodeState(restored, loadedState) != AssemblyDefinitionCodec.encodeState(restored,
      saved)) {
      throw "Nested assembly state JSON round trip changed the state";
    }
    final deeper = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nested));
    final occ1 = deeper.occurrences[1];
    deeper.occurrences[1] = {
      id: occ1.id,
      definition: "wrapper",
      assembly: "wrapper",
      initialPose: occ1.initialPose,
      grounded: occ1.grounded,
      includePath: occ1.includePath,
      visible: occ1.visible,
      groupPath: occ1.groupPath,
      selectionKinds: occ1.selectionKinds,
      includeFolder: occ1.includeFolder
    };
    final deeperAssemblies = deeper.assemblies;
    if (deeperAssemblies == null) throw "Nested assembly lost its subassemblies";
    deeperAssemblies.push({
      id: "wrapper",
      definitions: [],
      occurrences: [{
        id: "inner",
        definition: "module-design",
        assembly: "module-design",
        initialPose: AssemblyFrames.identity()
      }],
      joints: [],
      exposedConnectors: [{name: "base", occurrence: "inner", connector: "base"}]
    });
    AssemblyDefinitionCodec.validate(deeper);
    if (Math.abs(AssemblyState(deeper).worldPose("module/inner/body").x - 110)
      > 1e-9) {
      throw "Two-level assembly nesting solved to the wrong pose";
    }
    var unjoined = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nested));
    unjoined = {
      schemaVersion: unjoined.schemaVersion,
      id: unjoined.id,
      lengthUnit: unjoined.lengthUnit,
      definitions: unjoined.definitions,
      occurrences: unjoined.occurrences,
      joints: [],
      couplings: unjoined.couplings,
      assemblies: unjoined.assemblies,
      exposedConnectors: unjoined.exposedConnectors,
      mates: unjoined.mates,
      actuators: unjoined.actuators,
      encoders: unjoined.encoders,
      elasticNetworks: unjoined.elasticNetworks,
      sensors: unjoined.sensors,
      switches: unjoined.switches
    };
    final groupPose:materia.assembly.AssemblyDefinition.AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: unjoined.id,
      jointCoordinates: [],
      rootPoses: [{occurrence: "module", pose: at(200)}]
    };
    AssemblyDefinitionCodec.validateState(unjoined, groupPose);
    if (Math.abs(AssemblyState(unjoined, groupPose).worldPose("module/body").x - 200)
      > 1e-9) {
      throw "Saved subassembly root pose did not reach its flattened member";
    }
    final legacy = DocumentCodec.toJsonValue(handBuilt).asObject();
    if (legacy == null) throw "Expected assembly definition object";
    final legacyJson = std.json.JsonValue.Object(std.json.JsonObject.of([
      for (entry in legacy) std.json.JsonField(entry.name,
        entry.name == "schemaVersion" ? std.json.JsonValue.Integer(std.Int64.ofInt(1)) : entry.value)
    ]));
    reject(() -> AssemblyDefinitionCodec.decode(std.json.Json.print(legacyJson)),
      "old JSON assembly definition");
    final oldState = DocumentCodec.toJsonValue(saved).asObject();
    if (oldState == null) throw "Expected assembly state object";
    final oldStateJson = std.json.JsonValue.Object(std.json.JsonObject.of([
      for (entry in oldState) std.json.JsonField(entry.name,
        entry.name == "schemaVersion" ? std.json.JsonValue.Integer(std.Int64.ofInt(1)) : entry.value)
    ]));
    reject(() -> AssemblyDefinitionCodec.decodeState(restored, std.json.Json.print(oldStateJson)),
      "old JSON assembly state");
    final nestedAssemblies = nested.assemblies;
    if (nestedAssemblies == null) throw "Expected nested assemblies";
    final moduleAssembly = nestedAssemblies[0];
    final moduleExposed = moduleAssembly.exposedConnectors;
    if (moduleExposed == null) throw "Expected exposed connectors";
    final e0 = moduleExposed[0];
    moduleExposed[0] = {name: e0.name, occurrence: e0.occurrence, connector: "missing"};
    reject(() -> AssemblyDefinitionCodec.validate(nested), "missing connector");
    moduleExposed[0] = {name: e0.name, occurrence: e0.occurrence, connector: "base"};
    final mo0 = moduleAssembly.occurrences[0];
    moduleAssembly.occurrences[0] = {
      id: mo0.id,
      definition: "module-design",
      assembly: "module-design",
      initialPose: mo0.initialPose,
      grounded: mo0.grounded,
      includePath: mo0.includePath,
      visible: mo0.visible,
      groupPath: mo0.groupPath,
      selectionKinds: mo0.selectionKinds,
      includeFolder: mo0.includeFolder
    };
    reject(() -> AssemblyDefinitionCodec.validate(nested), "cycle");
  }

  static function reject(action:() -> Void, message:String):Void {
    try action() catch (_:Exception) return;
    throw 'Expected invalid $message to be rejected';
  }

  static function at(x:Float):AssemblyFrame return AssemblyFrame(x, 0, 0, 0, 0, 0, 1);

  static function emptyLimits():materia.assembly.AssemblyDefinition.AssemblyJointLimits return {
    lower: null,
    upper: null,
    velocity: null,
    effort: null
  };
}
