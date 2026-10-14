import haxe.io.Bytes;
import haxe.Json;
import sys.io.File;
import sys.FileSystem;
import AssemblyRecipe.AssemblyRun;
import AssemblyRecipe.AssemblyEvidence;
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
			case "plan":
				var recipe = new CabinetProduct().recipe();
				for (op in recipe.ordered()) Sys.println('${op.id} [${op.executor}] ${op.label} <- ${op.requires.join(", ")}');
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
			default: throw "Usage: check | plan | export DIRECTORY | walkthrough [REPORT.json] | ui-extension REQUEST RESPONSE";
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

	public static function demonstrationEvidence(op:AssemblyRecipe.AssemblyOperation):Array<AssemblyEvidence>
		return [for (check in op.checks) {checkId: check.id, passed: true, positionErrorMm: 0.0, angleErrorRad: 0.0}];
}
