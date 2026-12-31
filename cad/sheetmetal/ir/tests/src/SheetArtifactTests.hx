import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.cad.sheetmetal.ir.BoundaryOrigin;
import materia.cad.sheetmetal.ir.SceneArtifactSheet;
import materia.cad.sheetmetal.ir.SceneArtifactSheet.SceneArtifactSheetAngle;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.cad.sheetmetal.ir.SheetDefinition.SheetDefinitions;
import materia.cad.sheetmetal.ir.SheetDefinition.SheetSegmentDefinition;
import materia.project.Appearance.Appearances;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactProject;
import std.bytes.Bytes;
import std.wire.JsonWire;

/** Authored sheet stock carried by a scene artifact: round trip and the scene rules it must satisfy. */
class SheetArtifactTests {
  static var assertions = 0;

  static function main():Void {
    stockExtension();
    println('Sheet artifact tests passed ($assertions assertions)');
  }

  static function stockExtension():Void {
    final sheetBase = SceneArtifact.decode(SceneArtifact.encode(sceneData()));
    final sheetDef = definition([]);
    final sheetProject:SceneArtifactProject = {dynamicParts: ["arm"], motions: []};
    final points = [{x: 0.0, y: 0.0}, {x: 10.0, y: 0.0}, {x: 10.0, y: 20.0}, {x: 0.0, y: 20.0}];
    function makeStock(?occurrence:String, ?maximumErrorMm:Float,
        ?initialAngles:Array<SceneArtifactSheetAngle>,
        ?version:Int):SceneArtifactSheet return {
          occurrence: occurrence ?? "arm",
          maximumErrorMm: maximumErrorMm ?? 0.05,
          initialAngles: initialAngles ?? [],
          graph: {
            version: version ?? SheetDefinitions.VERSION,
            thickness: 1.0,
            placement: AssemblyFrames.identity(),
            material: {
              id: "steel",
              kFactors: [{ratio: 0.0, k: 0.33}],
              process: null,
              mechanical: {uts: 400, yield: 250, youngs: 205000},
              defaultRadiusRatio: null,
              minRadiusRatio: null,
              grainAngle: null
            },
            walls: [{
              id: 1,
              outline: {
                loops: [[for (i in 0...4) SheetSegmentDefinition.Line(points[i], points[(i + 1) % 4])]],
                identities: [["a", "b", "c", "d"]],
                origins: [[
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored
                ]]
              }
            }],
            bends: [],
            rips: []
          }
        };
    final stock = makeStock();
    final sheetScene = withData(sheetBase,
      [SheetBendingArtifact.stockExtension([stock])], sheetDef, sheetProject);
    final sheetBytes = SceneArtifact.encode(sheetScene);
    final sheetCopy = SceneArtifact.decode(sheetBytes);
    final sheetView = SceneArtifact.decodeView(sheetBytes);
    final copySheets = SheetBendingArtifact.sheets(sheetCopy.extensions);
    final viewSheets = SheetBendingArtifact.sheets(sheetView.extensions);
    check(copySheets.length == 1 && copySheets[0].occurrence == "arm" && copySheets[0].graph.thickness == 1,
      "typed authored sheet metadata round trips with its occurrence");
    check(JsonWire.encode(viewSheets) == JsonWire.encode(copySheets),
      "borrowed scene decoding retains the same typed authored sheet records");
    function checkSheets(scene:SceneArtifactData):Void {
      SceneArtifact.encode(scene);
      SheetBendingArtifact.validate(scene);
    }
    checkSheets(sheetScene);
    rejects(() -> checkSheets(withData(sheetScene,
      [SheetBendingArtifact.stockExtension([stock, stock])])), "duplicate sheet occurrence");
    rejects(() -> checkSheets(withData(sheetScene,
      [SheetBendingArtifact.stockExtension([makeStock("missing")])])),
      "unknown sheet occurrence");
    rejects(() -> checkSheets(withData(sheetScene, project: {dynamicParts: [], motions: []})),
      "sheet stock cannot be static");
    rejects(() -> checkSheets(withData(sheetScene, assemblyDefinition: definition([hinge()]))),
      "sheet stock cannot be a joint member");
    rejects(() -> checkSheets(withData(sheetScene,
      [SheetBendingArtifact.stockExtension([makeStock(null, Math.NaN)])])),
      "sheet patch resolution must be finite");
    rejects(() -> checkSheets(withData(sheetScene,
      [SheetBendingArtifact.stockExtension([makeStock(null, null, [{bend: 99, angle: 0.2}])])])),
      "actual sheet angle must name an authored bend");
    rejects(() -> checkSheets(withData(sheetScene,
      [SheetBendingArtifact.stockExtension([makeStock(null, null, null, 0)])])),
      "old authored sheet graph format is rejected");
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  static function withData(d:SceneArtifactData, ?extensions:Array<materia.project.SceneArtifactExtension>,
      ?assemblyDefinition:AssemblyDefinition, ?project:SceneArtifactProject):SceneArtifactData return {
        extensions: extensions ?? d.extensions,
        lengthUnit: d.lengthUnit,
        metresPerUnit: d.metresPerUnit,
        parts: d.parts,
        assemblyDefinition: assemblyDefinition ?? d.assemblyDefinition,
        project: project ?? d.project,
        recipeDocument: d.recipeDocument,
        recipeDiagnostics: d.recipeDiagnostics
      };

  static function definition(joints:Array<KinematicJoint>):AssemblyDefinition {
    final frame = AssemblyFrames.identity();
    return {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "fixture",
      lengthUnit: "mm",
      definitions: [{id: "body", connectors: [{name: "pin", frame: frame}]}],
      occurrences: [
        {id: "base", definition: "body", initialPose: frame},
        {id: "arm", definition: "body", initialPose: frame}
      ],
      joints: joints
    };
  }

  static function hinge():KinematicJoint return {
    id: "hinge",
    type: AssemblyJointType.Revolute,
    role: AssemblyJointRole.Tree,
    parent: "base",
    parentConnector: "pin",
    child: "arm",
    childConnector: "pin",
    axis: AssemblyVector(0.0, 0.0, 1.0),
    limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
    defaultValue: 0.0
  };

  /** A closed tetrahedron, the part that `definition` instances. */
  static function sceneData():SceneArtifactData {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    return {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "Body",
        red: 0.2,
        green: 0.3,
        blue: 0.4,
        appearance: Appearances.machinedSteel(),
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: [],
        faceDescriptors: "[{\"index\":0}]"
      }]
    };
  }
}
