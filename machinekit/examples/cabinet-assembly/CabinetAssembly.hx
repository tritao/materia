import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyEvidence;
import machinekit.assembly.AssemblyRecipe.AssemblyOperation;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import haxe.io.Bytes;
import haxe.Json;
import sys.io.File;
import sys.FileSystem;
import machinekit.assembly.AssemblyPreview;
import materia.project.SceneArtifact;

/** CAD entrypoints and a process walkthrough, without claiming robot or electrical execution. */
class CabinetAssembly {
	public static function assembled():Bytes
		return SceneArtifact.encode(AssemblyPreview.scene(new CabinetProduct().assembly(), CabinetProduct.ID));

	public static function kitted():Bytes
		return SceneArtifact.encode(AssemblyPreview.scene(new CabinetProduct().assembly([], false), CabinetProduct.ID + "-kit"));

	public static function backplate():Bytes {
		var product = new CabinetProduct(), completed:Array<String> = [];
		for (op in product.recipe().ordered()) {
			completed.push(op.id);
			if (op.id == "test-backplate") break;
		}
		return SceneArtifact.encode(AssemblyPreview.scene(product.assembly(completed, false, true), CabinetProduct.ID + "-backplate"));
	}

	public static function main():Void {
		var args = Sys.args();
		var command = args.length == 0 ? "check" : args[0];
		switch command {
			case "ui-extension":
				if (args.length != 3) throw "Usage: ui-extension REQUEST.json RESPONSE.json";
				var response = CabinetUiExtension.render(Json.parse(File.getContent(args[1])));
				File.saveContent(args[2], Json.stringify(response) + "\n");
			case "check": CabinetChecks.run();
			case "fastening-scene":
				if (args.length != 2) throw "Usage: fastening-scene OUTPUT.mtrg";
				File.saveBytes(args[1],CabinetScrewdrivingCell.preview());
				Sys.println('Exported reference controller screw operation to ${args[1]}');
			case "plan":
				var recipe = new CabinetProduct().recipe();
				for (op in recipe.ordered()) Sys.println('${op.id} [${op.executor}] ${op.label} <- ${op.requires.join(", ")}');
			case "fastening-map":
				if (args.length != 2) throw "Usage: fastening-map OUTPUT.json";
				var product=new CabinetProduct();
				var connections=machinekit.screwdriving.Fastenings.find(product.controllerMountingAssembly()).require();
				connections.sort((a,b) -> Reflect.compare(a.screw.member,b.screw.member));
				File.saveContent(args[1],Json.stringify({version:1,scope:"controller mounting CAD design",lengthUnit:"mm",
					executionQualified:false,connections:[for (connection in connections) {
						id:connection.name(),screw:connection.screw,clamped:connection.clamped,threaded:connection.threaded,
						thread:Json.parse(haxeon.wire.JsonWire.encode(connection.thread.data())),engagementLength:connection.engagementLength,
						minimumEngagement:connection.minimumEngagement,
						entry:[connection.frame.origin.x,connection.frame.origin.y,connection.frame.origin.z],
						axis:[connection.frame.normal.x,connection.frame.normal.y,connection.frame.normal.z],
						tip:[connection.tip.x,connection.tip.y,connection.tip.z],angleWindow:connection.angleWindow,
						torqueTarget:connection.torqueTarget
					}]},null,"\t")+"\n");
				Sys.println('Exported ${connections.length} CAD controller fastening connections to ${args[1]}');
			case "collision-fixture":
				if (args.length != 2) throw "Usage: collision-fixture DIRECTORY";
				ensureDirectory(args[1]);
				// Export the actual production partition, not a second implementation
				// of its algorithm in the native SDF benchmark.
				var width = 20.0, depth = 12.0, z0 = -1.5, z1 = 1.5, boreRadius = 1.7;
				var hulls = machinekit.component.DrilledCollision.plate(width,depth,z0,z1,[{x:0.0,y:0.0,radius:boreRadius}]);
				var assets = new StringBuf(), geoms = new StringBuf();
				assets.add("<mujocoinclude>\n"); geoms.add("<mujocoinclude>\n");
				for (i in 0...hulls.length) {
					var vertices = [for (value in hulls[i]) Std.string(value*0.001)].join(" ");
					assets.add('<mesh name="partition-$i" vertex="$vertices"/>\n');
					geoms.add('<geom type="mesh" mesh="partition-$i"/>\n');
				}
				assets.add("</mujocoinclude>\n"); geoms.add("</mujocoinclude>\n");
				File.saveContent(args[1]+"/plate-assets.xml",assets.toString());
				File.saveContent(args[1]+"/plate-geoms.xml",geoms.toString());
				File.saveContent(args[1]+"/plate.json",Json.stringify({version:1,lengthUnit:"m",producer:"machinekit.component.DrilledCollision.plate",
					width:width*0.001,depth:depth*0.001,zMin:z0*0.001,thickness:(z1-z0)*0.001,boreRadius:boreRadius*0.001,radialError:0.00001,
					hulls:[for (hull in hulls) [for (value in hull) value*0.001]]})+"\n");
				Sys.println('Exported ${hulls.length} production collision pieces to ${args[1]}');
			case "export":
				if (args.length != 2) throw "Usage: export DIRECTORY";
				var dir = args[1];
				ensureDirectory(dir);
				var product = new CabinetProduct();
				File.saveContent(dir + "/assembly-recipe.json", product.recipe().encode() + "\n");
				File.saveContent(dir + "/product.json", Json.stringify({version: 1, id: CabinetProduct.ID, lengthUnit: "mm",
					fidelity: "concept", parts: [for (entry in product.members) {id: entry.id, designation: entry.component.designation,
						parent: entry.parent, matingConnector: entry.connector, target: entry.target,
						connectors: entry.component.connectors()}], connections: product.connections,
					bom: product.assembly().billOfMaterials().lines()}, null, "\t") + "\n");
				File.saveBytes(dir + "/assembled.mtrg", assembled());
				File.saveBytes(dir + "/kitted.mtrg", kitted());
				File.saveBytes(dir + "/backplate.mtrg", backplate());
				Sys.println('Exported product, recipe and three CAD scenes to $dir');
			case "walkthrough":
				var recipe = new CabinetProduct().recipe(), run = new AssemblyRun(recipe, "walkthrough");
				for (op in recipe.ordered()) {
					run.complete(op.id, "walkthrough", demonstrationEvidence(op));
					Sys.println('${op.id}: planned ${op.skill} (${op.executor})');
				}
				Sys.println("Walkthrough finished; acceptance evidence is synthetic, no physical work or tests performed.");
				if (args.length == 2) File.saveContent(args[1], run.report() + "\n");
			default: throw "Usage: check | plan | collision-fixture DIRECTORY | export DIRECTORY | walkthrough [REPORT.json] | ui-extension REQUEST RESPONSE";
		}
	}

	static function ensureDirectory(path:String):Void {
		if (FileSystem.exists(path)) {
			if (!FileSystem.isDirectory(path)) throw 'Export path "$path" is not a directory';
			return;
		}
		var parent = haxe.io.Path.directory(path);
		if (parent != "" && parent != path) ensureDirectory(parent);
		FileSystem.createDirectory(path);
	}

	public static function demonstrationEvidence(op:AssemblyOperation):Array<AssemblyEvidence>
		return [for (check in op.checks) {checkId: check.id, passed: true, positionErrorMm: 0.0, angleErrorRad: 0.0}];
}
