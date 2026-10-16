import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;

/** Stateless replay of the editor's action history, confined to the synthetic walkthrough domain. */
class CabinetUiExtension {
	public static function render(request:Dynamic):Dynamic {
		if (Reflect.field(request, "protocol") != "materia.project-ui.v1") throw "Unsupported cabinet UI protocol";
		var events:Array<Dynamic> = Reflect.field(request, "actions");
		if (events == null) throw "Cabinet UI request needs an action history";
		var recipe = new CabinetProduct().recipe(), run = new AssemblyRun(recipe, "walkthrough");
		for (event in events) {
			var kind:String = Reflect.field(event, "kind"), id:String = Reflect.field(event, "id");
			switch kind {
				case "select": // Selection does not provide acceptance evidence.
				case "action": switch id {
					case "next":
						var ready = run.ready();
						if (ready.length > 0) run.complete(ready[0].id, "walkthrough", CabinetAssembly.demonstrationEvidence(ready[0]));
					case "reset": run = new AssemblyRun(recipe, "walkthrough");
					case "rework":
						var completed = run.completed();
						if (completed.length > 0) run.invalidate(completed[completed.length - 1]);
					default: throw 'Unknown cabinet walkthrough action "$id"';
				}
				default: throw 'Unknown cabinet UI event "$kind"';
			}
		}
		var ready = run.ready(), completed = run.completed(), next = ready.length == 0 ? null : ready[0];
		var rows:Array<Dynamic> = [
			{key: "mode", text: "Process walkthrough · synthetic evidence"},
			{key: "progress", text: '${completed.length}/${recipe.data.operations.length} operations reviewed'},
			{key: "status", text: next == null ? "Recipe review finished" : "Next: " + next.label}
		];
		if (next != null) {
			rows.push({key: "executor", text: 'Executor: ${next.executor} · Skill: ${next.skill}'});
			rows.push({key: "parts", text: "Parts: " + next.parts.join(", ")});
			rows.push({key: "tools", text: "Tools: " + next.tools.join(", ")});
			rows.push({key: "checks", text: "Checks: " + [for (check in next.checks) check.id].join(", ")});
			rows.push({key: "recovery", text: "Recovery: " + next.recovery});
		}
		rows.push({key: "fidelity", text: "Concept geometry; robot motion, tightening and electrical tests are pending."});
		var active = next == null ? [] : next.parts, installed = new Map<String, Bool>();
		for (id in completed) for (part in recipe.operation(id).parts) installed.set(part, true);
		var colours:Array<Dynamic> = [for (part in recipe.data.parts) {
			id: "project:" + part,
			r: active.indexOf(part) >= 0 ? 1.0 : installed.exists(part) ? 0.25 : 0.55,
			g: active.indexOf(part) >= 0 ? 0.65 : installed.exists(part) ? 0.75 : 0.58,
			b: active.indexOf(part) >= 0 ? 0.15 : installed.exists(part) ? 0.35 : 0.62
		}];
		return {protocol: "materia.project-ui.v1", panel: {title: "CABINET ASSEMBLY", actionAfter: 3, rows: rows,
			actions: [{id: "next", label: "Review next", enabled: !run.finished()},
				{id: "rework", label: "Review again", enabled: completed.length > 0},
				{id: "reset", label: "Restart", enabled: completed.length > 0}]}, colours: colours, selectScene: null};
	}
}
