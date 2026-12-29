package materia.bim.ui;

import materia.arch.OpeningFields;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import materia.bim.core.Opening;
import std.expression.Value;

/** Rebuild proposals from the original snapshot, never from a partially edited type. */
class OpeningDraft {
  public final kind:String;
  public final keys:Array<String>;
  public final users:Array<String>;
  public var name:String;
  public var candidate:Null<Plan>;
  public var problem = "";
  public var affected:Array<String> = [];
  public var preview:Opening;
  final input = Map<String, String>();

  public function new(public final seed:Plan, public final id:String) {
    final entry = OpeningTypes.library(seed).find(id);
    if (entry == null) throw Exception("Missing opening type");
    kind = entry.kind;
    name = entry.name;
    keys = OpeningTypes.properties(kind);
    users = [for (user in entry.users) user.id ?? ""];
    preview = prototype(seed);
    candidate = seed;
  }

  function prototype(plan:Plan):Opening return switch OpeningTypes.prototype(plan, id) {
    case Ok(opening): opening;
    case Err(reason): throw Exception('Could not build opening type #$id: $reason');
  };

  static function resolved(plan:Plan, id:String, key:String):Value {
    final block = plan.binding.document.byId(id);
    if (block == null) throw Exception("Missing opening");
    final path = block.kind + ".id_" + id + "." + key;
    if (!plan.binding.model.hasBinding(path)) return Nil;
    return switch plan.binding.model.resolve(path) {
      case Ok(found): found;
      case Err(reason): throw Exception('Could not resolve $key of #$id: $reason');
    };
  }

  static function display(value:Value):String return switch value {
    case Number(n, _): '${n}';
    case Text(s): s;
    case Nil: "";
    default: throw Exception("Unsupported opening property");
  };

  public function read(key:String):String
    return input.get(key) ?? display(resolved(candidate ?? seed, id, key));

  public function formula(key:String):Bool {
    final field = seed.binding.document.byId(id)?.field(key);
    return field != null && switch field.expression {
      case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Reference(_), Nil: false;
      default: true;
    };
  }

  public function write(key:String, value:String):Void {
    input.set(key, value);
    refresh();
  }

  public function refresh():Void {
    affected = [];
    candidate = null;
    problem = "";
    final changes = Map<String, Value>();
    for (key in keys) {
      final text = input.get(key);
      if (text == null) continue;
      final old = resolved(seed, id, key);
      if (text == display(old)) continue;
      switch old {
        case Number(_, unit):
          final n = text == "0" ? 0 : PlanCreation.dimension(text);
          if (text == "" || n < 0) {
            problem = OpeningFields.label(key) + " needs a nonnegative whole number.";
            return;
          }
          changes.set(key, Number(n, unit));
        default: changes.set(key, Text(text));
      }
    }
    switch OpeningTypes.configure(seed, id, name, changes) {
      case Err(reason): problem = reason;
      case Ok(next):
        candidate = next;
        preview = prototype(next);
        for (user in users) {
          for (key in keys) {
            if (display(resolved(seed, user, key)) != display(resolved(next, user, key))) {
              affected.push(user);
              break;
            }
          }
        }
    }
  }
}
