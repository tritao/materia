import materia.machine.assembly.AssemblyPreview;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyEvidence;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyOperation;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyRun;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import std.bytes.Bytes;
import std.fs.Files;
import std.json.Json;
import std.text.StringBuilder;

/** CAD entrypoints and a process walkthrough, without claiming robot or electrical execution. */
class CabinetAssembly {
  public static function assembled():Bytes
    return SceneArtifact.encode(AssemblyPreview.scene(CabinetProduct().assembly(), CabinetProduct.ID));

  public static function kitted():Bytes
    return SceneArtifact.encode(AssemblyPreview.scene(CabinetProduct().assembly([], false),
      CabinetProduct.ID + "-kit"));

  public static function backplate():Bytes {
    final product = CabinetProduct();
    final completed:Array<String> = [];
    for (op in product.recipe().ordered()) {
      completed.push(op.id);
      if (op.id == "test-backplate") break;
    }
    return SceneArtifact.encode(AssemblyPreview.scene(product.assembly(completed, false, true),
      CabinetProduct.ID + "-backplate"));
  }

  public static function main():Void {
    final args = std.process.Environment.arguments();
    final command = args.length == 0 ? "check" : args[0];
    switch command {
      case "ui-extension":
        if (args.length != 3) throw "Usage: ui-extension REQUEST.json RESPONSE.json";
        final response = CabinetUiExtension.render(Json.parse(Files.readText(args[1]).unwrap()).unwrap());
        Files.writeText(args[2], CanonicalJson.write(response) + "\n").unwrap();
      case "check":
        CabinetChecks.run();
      case "fastening-scene":
        if (args.length != 2) throw "Usage: fastening-scene OUTPUT.mtrg";
        Files.write(args[1], CabinetScrewdrivingCell.preview()).unwrap();
        println('Exported reference controller screw operation to ${args[1]}');
      case "plan":
        final recipe = CabinetProduct().recipe();
        for (op in recipe.ordered()) println('${op.id} [${op.executor}] ${op.label} <- ${op.requires.join(", ")}');
      case "fastening-map":
        if (args.length != 2) throw "Usage: fastening-map OUTPUT.json";
        final product = CabinetProduct();
        final connections =
          materia.machine.screwdriving.Fastenings.find(product.controllerMountingAssembly()).require();
        connections.sort((a, b) -> std.Comparison.compare(a.screw.member, b.screw.member));
        Files.writeText(args[1],
          CanonicalJson.write({
            version: 1,
            scope: "controller mounting CAD design",
            lengthUnit: "mm",
            executionQualified: false,
            connections: [for (connection in connections) {
              id: connection.name(),
              screw: connection.screw,
              clamped: connection.clamped,
              threaded: connection.threaded,
              thread: Json.parse(std.wire.JsonWire.encode(connection.thread.data())).unwrap(),
              engagementLength: connection.engagementLength,
              minimumEngagement: connection.minimumEngagement,
              entry: [connection.frame.origin.x, connection.frame.origin.y, connection.frame.origin.z],
              axis: [connection.frame.normal.x, connection.frame.normal.y, connection.frame.normal.z],
              tip: [connection.tip.x, connection.tip.y, connection.tip.z],
              angleWindow: connection.angleWindow,
              torqueTarget: connection.torqueTarget
            }]
          }) + "\n").unwrap();
        println('Exported ${connections.length} CAD controller fastening connections to ${args[1]}');
      case "collision-fixture":
        if (args.length != 2) throw "Usage: collision-fixture DIRECTORY";
        ensureDirectory(args[1]);
        // Export the actual production partition, not a second implementation
        // of its algorithm in the native SDF benchmark.
        final width = 20.0;
        final depth = 12.0;
        final z0 = -1.5;
        final z1 = 1.5;
        final boreRadius = 1.7;
        final hulls = materia.machine.component.DrilledCollision.plate(width,
          depth,
          z0,
          z1,
          [materia.machine.component.DrilledCollision.CollisionBore(0.0, 0.0, boreRadius)]);
        final assets = StringBuilder();
        final geoms = StringBuilder();
        assets.append("<mujocoinclude>\n");
        geoms.append("<mujocoinclude>\n");
        for (i in 0...hulls.length) {
          final vertices = [for (value in hulls[i]) '${value * 0.001}'].join(" ");
          assets.append('<mesh name="partition-$i" vertex="$vertices"/>\n');
          geoms.append('<geom type="mesh" mesh="partition-$i"/>\n');
        }
        assets.append("</mujocoinclude>\n");
        geoms.append("</mujocoinclude>\n");
        Files.writeText(args[1] + "/plate-assets.xml", assets.toString()).unwrap();
        Files.writeText(args[1] + "/plate-geoms.xml", geoms.toString()).unwrap();
        Files.writeText(args[1] + "/plate.json",
          CanonicalJson.write({
            version: 1,
            lengthUnit: "m",
            producer: "materia.machine.component.DrilledCollision.plate",
            width: width * 0.001,
            depth: depth * 0.001,
            zMin: z0 * 0.001,
            thickness: (z1 - z0) * 0.001,
            boreRadius: boreRadius * 0.001,
            radialError: 0.00001,
            hulls: [for (hull in hulls) [for (value in hull) value * 0.001]]
          }) + "\n").unwrap();
        println('Exported ${hulls.length} production collision pieces to ${args[1]}');
      case "export":
        if (args.length != 2) throw "Usage: export DIRECTORY";
        final dir = args[1];
        ensureDirectory(dir);
        final product = CabinetProduct();
        Files.writeText(dir + "/assembly-recipe.json", product.recipe().encode() + "\n").unwrap();
        Files.writeText(dir + "/product.json",
          CanonicalJson.write({
            version: 1,
            id: CabinetProduct.ID,
            lengthUnit: "mm",
            fidelity: "concept",
            parts: [for (entry in product.members) {
              id: entry.id,
              designation: entry.component.designation,
              parent: entry.parent,
              matingConnector: entry.connector,
              target: entry.target,
              connectors: entry.component.connectors()
            }],
            connections: product.connections,
            bom: product.assembly().billOfMaterials().lines()
          }) + "\n").unwrap();
        Files.write(dir + "/assembled.mtrg", assembled()).unwrap();
        Files.write(dir + "/kitted.mtrg", kitted()).unwrap();
        Files.write(dir + "/backplate.mtrg", backplate()).unwrap();
        println('Exported product, recipe and three CAD scenes to $dir');
      case "walkthrough":
        final recipe = CabinetProduct().recipe();
        final run = AssemblyRun(recipe, "walkthrough");
        for (op in recipe.ordered()) {
          run.complete(op.id, "walkthrough", demonstrationEvidence(op));
          println('${op.id}: planned ${op.skill} (${op.executor})');
        }
        println("Walkthrough finished; acceptance evidence is synthetic, no physical work or tests performed.");
        if (args.length == 2) Files.writeText(args[1], run.report() + "\n").unwrap();
      default:
        throw "Usage: check | plan | collision-fixture DIRECTORY | export DIRECTORY | walkthrough [REPORT.json] | ui-extension REQUEST RESPONSE";
    }
  }

  static function ensureDirectory(path:String):Void {
    if (Files.metadata(path) is Ok(meta)) {
      if (!meta.isDirectory()) throw 'Export path "$path" is not a directory';
      return;
    }
    Files.createDirectory(path).unwrap();
  }

  public static function demonstrationEvidence(op:AssemblyOperation):Array<AssemblyEvidence>
    return [for (check in op.checks) {checkId: check.id, passed: true, positionErrorMm: 0.0, angleErrorRad: 0.0}];
}
