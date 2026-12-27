import ProjectKitTestSupport.check;
import ProjectKitTestSupport.near;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;

/** Flattened occurrence paths resolved back to the assembly that authored them. */
class AssemblyOccurrenceSourceTests {
  static function part(id:String, definition:String, x:Float = 0):AssemblyComponentOccurrence return {
    id: id,
    definition: definition,
    initialPose: AssemblyFrames.translation(x, 0, 0)
  };

  static function include(id:String, assembly:String, x:Float = 0, ?groupPath:String):AssemblyComponentOccurrence
    return {
      id: id,
      definition: assembly,
      assembly: assembly,
      initialPose: AssemblyFrames.translation(x, 0, 0),
      groupPath: groupPath
    };

  /** Two axles of two wheels, and "plate" authored separately in the root, the axle and the wheel. */
  static function cart():AssemblyDefinition return {
    schemaVersion: AssemblyDefinitionCodec.VERSION,
    id: "cart",
    lengthUnit: "mm",
    definitions: [{id: "plate", connectors: []}],
    occurrences: [part("deck", "plate"), include("front", "axle", 100, "Running gear"), include("rear", "axle", -100)],
    joints: [],
    assemblies: [
      {
        id: "axle",
        definitions: [{id: "plate", connectors: []}],
        occurrences: [part("beam", "plate"), include("left", "wheel", 10), include("right", "wheel", -10)],
        joints: []
      },
      {
        id: "wheel",
        definitions: [{id: "plate", connectors: []}],
        occurrences: [part("rim", "plate", 1), part("hub", "plate")],
        joints: []
      }
    ]
  };

  /** `assembly|occurrence|definition`, with "-" for the root assembly, or "none". */
  static function resolve(source:AssemblyDefinition, path:String):String {
    final found = AssemblyDefinitionFlattener.sourceOf(source, path);
    return found == null ? "none" : '${found.assembly ?? "-"}|${found.occurrence}|${found.definition}';
  }

  static function expect(source:AssemblyDefinition, path:String, expected:String):Void {
    final actual = resolve(source, path);
    check(actual == expected, 'source of "$path": expected $expected, got $actual');
  }

  public static function run():Void {
    final source = cart();
    final before = AssemblyDefinitionCodec.encode(source);
    final flat = AssemblyDefinitionFlattener.flatten(source);
    final flatBefore = AssemblyDefinitionCodec.encode(flat);

    expect(source, "deck", "-|deck|plate");
    expect(source, "front/beam", "axle|beam|plate");
    expect(source, "rear/beam", "axle|beam|plate");
    expect(source, "front/left/rim", "wheel|rim|plate");

    final parts = Map<String, Int>();
    final flatDefinitions = Map<String, Bool>();
    for (occurrence in flat.occurrences) {
      final found = AssemblyDefinitionFlattener.sourceOf(source, occurrence.id);
      if (found == null) throw 'Flat occurrence "${occurrence.id}" has no source';
      final key = '${found.assembly ?? "-"}|${found.definition}';
      parts.set(key, (parts.get(key) ?? 0) + 1);
      flatDefinitions.set(occurrence.definition, true);
    }
    check(parts.get("-|plate") == 1 && parts.get("axle|plate") == 2 && parts.get("wheel|plate") == 8,
      "repeated uses share a source part; equal IDs in other assemblies stay distinct");
    check([for (key in parts.keys()) key].length == 3 && [for (key in flatDefinitions.keys()) key].length == 7,
      "flat definition IDs do not count source parts");

    for (path in ["front", "front/left"]) expect(source, path, "none");
    for (path in [
      "",
      "/",
      "missing",
      "front/",
      "/deck",
      "front//rim",
      "front/missing",
      "front/left/missing",
      "deck/rim",
      "Running gear",
      "Running gear/front/beam"
    ]) {
      expect(source, path, "none");
    }

    expect(flat, "front/left/rim", "-|front/left/rim|front/left/plate");
    expect(flat, "front/left", "none");

    check(AssemblyDefinitionCodec.encode(source) == before, "resolving leaves the source unchanged");
    check(AssemblyDefinitionCodec.encode(AssemblyDefinitionFlattener.flatten(source)) == flatBefore,
      "resolving leaves solver inputs and placements unchanged");

    // Saved subassembly poses use the same path walk.
    final state = AssemblyDefinitionFlattener.flattenState(source, {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: source.id,
      jointCoordinates: [],
      rootPoses: [
        {occurrence: "front/left", pose: AssemblyFrames.translation(500, 0, 0)},
        {occurrence: "deck", pose: AssemblyFrames.translation(7, 0, 0)}
      ]
    });
    check([for (root in state.rootPoses) root.occurrence].join(",") == "front/left/rim,front/left/hub,deck",
      "a subassembly pose moves its members and a component pose is kept");
    near(state.rootPoses[0].pose.x, 501, "nested members keep their offset from the saved pose");
    near(state.rootPoses[2].pose.x, 7, "component pose is unchanged");
  }
}
