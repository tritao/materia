package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import app.core.hxon.ComponentInspector;
import componentkit.ComponentContract;
import componentkit.ComponentContract.ParameterState;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import machinekit.authoring.RecipeDocument;
import std.expression.Value;

/** One component draft. Rebuild rows after staging, regenerate the assembly only on Apply. */
class RecipeInspector implements std.Observable {
  final base:RecipeDocument;
  final revision:Int;
  final contract:ComponentContract;
  final pending = Map<String, Null<Value>>();
  @:unobservable var closed = false;
  var changes = 0;

  public function live(session:RecipeSessionSurface):Bool return !stale() && session.mechanical == project
    && session.canSaveRecipeAssembly() && project.current.memberOf(session.recipeScene.selectedId) == id;

  public function hasChanges():Bool {
    _ = changes;
    return pending.keys().hasNext();
  }

  public function new(final project:RecipeProject, final id:String) {
    base = project.current.source;
    revision = project.document.revision;
    contract = (switch base.family(id) {
      case Ok(family): family;
      case Err(reason): throw Exception('Could not find the recipe of #$id: $reason');
    }).contract;
  }

  function stale():Bool return closed || project.current.isClosed() || project.current.source != base
    || project.document.revision != revision;

  function stage(key:String, value:Null<Value>):PropertyEditResult {
    if (stale()) return Rejected("Reopen the component inspector");
    pending.set(key, value);
    changes++;
    return Applied;
  }

  public function rows():Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    final block = base.document.byId(id) ?? throw Exception("Missing component #" + id);
    final prefix = ComponentContract.path(block) + ".";
    for (spec in contract.parameters) {
      final key = spec.key;
      final original = switch base.inspect(id, key) {
        case Ok(found): found;
        case Err(reason): throw Exception('Could not read $key of #$id: $reason');
      };
      final value = pending.get(key);
      final reset = pending.exists(key) && value == null;
      final inherited = switch original.source {
        case Inherited(_): true;
        default: false;
      };
      final field = value == null ? original : ParameterState(spec, value, Authored, false,
        inherited || original.canReset || spec.fallback != null);
      final label = key + (reset ? " (reset on Apply)" : "");
      result.push(ComponentInspector.scalar(contract, field, {
        id: prefix + key,
        label: label,
        category: block.kind,
        locked: stale() || reset
      }, v -> stage(key, v)));
      if (inherited || original.canReset || field.canReset) {
        result.push(ComponentInspector.pin(field, prefix + key + ".override", "Override " + key, block.kind,
          stale(), v -> {
            if (stale()) return Rejected("Reopen the component inspector");
            if (reset || (v == null && !original.canReset)) {
              pending.remove(key);
              changes++;
              return Applied;
            }
            return stage(key, v);
          }, reset));
      }
    }
    return result;
  }

  public function affectedMembers():Array<String>
    return stale() ? [] : base.affectedMembers(id, [for (key in pending.keys()) key]);

  public function cancel():Void {
    pending.clear();
    closed = true;
  }

  public function apply():PropertyEditResult {
    if (stale()) return Rejected("Reopen the component inspector");
    if (!pending.keys().hasNext()) return Unchanged;
    return switch project.apply(base, base.patch(id, pending)) {
      case Err(reason): Rejected(reason);
      case Ok(changed):
        cancel();
        changed ? Applied : Unchanged;
    };
  }
}
