import materia.machine.process.assembly.AssemblyRecipe.AssemblyRun;
import std.json.JsonObject;
import std.json.JsonValue;

typedef CabinetUiRow = {key:String, text:String}

typedef CabinetUiAction = {id:String, label:String, enabled:Bool}

typedef CabinetUiColour = {id:String, r:Float, g:Float, b:Float}

/** What the editor draws for one request. */
typedef CabinetUiResponse = {
  protocol:String,
  panel:{title:String, actionAfter:Int, rows:Array<CabinetUiRow>, actions:Array<CabinetUiAction>},
  colours:Array<CabinetUiColour>,
  selectScene:Null<String>
}

/** Stateless replay of the editor's action history, confined to the synthetic walkthrough domain. */
class CabinetUiExtension {
  static function requireObject(value:JsonValue, what:String):JsonObject return switch value {
    case Object(obj): obj;
    case _: throw '$what needs an object';
  };

  static function requireText(obj:JsonObject, name:String):String {
    final v = obj.field(name);
    if (v == null) throw 'Cabinet UI field "$name" needs a string';
    return switch v {
      case Text(s): s;
      case _: throw 'Cabinet UI field "$name" needs a string';
    };
  }

  static function requireList(obj:JsonObject, name:String):Array<JsonValue> {
    final v = obj.field(name);
    if (v == null) throw 'Cabinet UI field "$name" needs an array';
    return switch v {
      case List(items): items;
      case _: throw 'Cabinet UI field "$name" needs an array';
    };
  }

  public static function render(request:JsonValue):CabinetUiResponse {
    final root = requireObject(request, "Cabinet UI request");
    if (requireText(root, "protocol") != "materia.project-ui.v1") throw "Unsupported cabinet UI protocol";
    final events = requireList(root, "actions");
    final recipe = CabinetProduct().recipe();
    var run = AssemblyRun(recipe, "walkthrough");
    for (item in events) {
      final event = requireObject(item, "Cabinet UI event");
      final kind = requireText(event, "kind");
      final id = requireText(event, "id");
      switch kind {
        case "select":
        // Selection does not provide acceptance evidence.
        case "action":
          switch id {
            case "next":
              final ready = run.ready();
              if (ready.length > 0) {
                run.complete(ready[0].id,
                  "walkthrough",
                  CabinetAssembly.demonstrationEvidence(ready[0]));
              }
            case "reset":
              run = AssemblyRun(recipe, "walkthrough");
            case "rework":
              final completed = run.completed();
              if (completed.length > 0) run.invalidate(completed[completed.length - 1]);
            default:
              throw 'Unknown cabinet walkthrough action "$id"';
          }
        default:
          throw 'Unknown cabinet UI event "$kind"';
      }
    }
    final ready = run.ready();
    final completed = run.completed();
    final next = ready.length == 0 ? null : ready[0];
    final rows:Array<CabinetUiRow> = [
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
    final active = next?.parts ?? [];
    final installed = Map<String, Bool>();
    for (id in completed) {
      for (part in recipe.operation(id).parts) installed.set(part, true);
    }
    final colours:Array<CabinetUiColour> = [for (part in recipe.data.parts) {
      id: "project:" + part,
      r: if (active.contains(part)) 1.0 else if (installed.exists(part)) 0.25 else 0.55,
      g: if (active.contains(part)) 0.65 else if (installed.exists(part)) 0.75 else 0.58,
      b: if (active.contains(part)) 0.15 else if (installed.exists(part)) 0.35 else 0.62
    }];
    return {
      protocol: "materia.project-ui.v1",
      panel: {
        title: "CABINET ASSEMBLY",
        actionAfter: 3,
        rows: rows,
        actions: [
          {id: "next", label: "Review next", enabled: !run.finished()},
          {id: "rework", label: "Review again", enabled: completed.length > 0},
          {id: "reset", label: "Restart", enabled: completed.length > 0}
        ]
      },
      colours: colours,
      selectScene: null
    };
  }
}
