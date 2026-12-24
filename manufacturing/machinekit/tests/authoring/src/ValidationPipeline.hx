import componentkit.ComponentDiagnostic;
import machinekit.assembly.AssemblyValidation;
import machinekit.assembly.AssemblyValidation.AssemblyRule;
import machinekit.assembly.Diagnostics;
import machinekit.assembly.MotorPlate;
import machinekit.authoring.RecipeContract;
import machinekit.authoring.RecipeDocument;
import machinekit.motion.NemaStepper;
import machinekit.standard.SocketHeadCapScrew;

class ValidationPipeline {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception(message);
  }

  static function contract(rules:Array<AssemblyRule>):RecipeContract return RecipeContract.compileAssembly([
    "plate" => MotorPlate.recipeType(), "motor" => NemaStepper.namedRecipeType(),
    "screw" => SocketHeadCapScrew.recipeType()
  ], new AssemblyValidation(rules)).unwrap();

  public static function run():Void {
    final source = Embed.text("../motor-mount.hxon");
    final issues:Array<ComponentDiagnostic> = [];
    final warning:AssemblyRule = assembly -> {
      final result = new Diagnostics();
      result.warning("fixture.warning", "c2", "Review finish");
      return result;
    };
    final reject:AssemblyRule = assembly -> {
      final result = new Diagnostics();
      result.error("fixture.reject", "c2", "Plate unavailable");
      return result;
    };
    final extra = [warning];
    final advisory = contract(extra);
    extra.push(reject);
    final accepted = RecipeDocument.load(advisory, source, issues).unwrap();
    check(issues.length == 1 && issues[0].severity == Warning && issues[0].id == "c2", "Warning blocked or lost");
    check(accepted.edit("a2", ["thickness" => Number(8, "length")], issues).isOk() && issues.length == 2,
      "Rule list changed after compilation or diagnostics overwritten");
    issues.truncate(0);
    final combined = RecipeDocument.load(contract(extra), source.replace('size = "M3"', 'size = "M4"'), issues);
    check(issues.length == 6 && issues[0].code == "mount.thread" && issues[4].severity == Warning
      && issues[5].code == "fixture.reject", "Failed to compose built-in and host rules");
    check(switch combined {
      case Err(message): message.contains("mount.thread") && message.contains("fixture.reject")
        && !message.contains("fixture.warning");
      case Ok(_): false;
    }, "String error contract lost");
    issues.truncate(0);
    final broken:AssemblyRule = assembly -> throw new Exception("Unavailable rule");
    check(RecipeDocument.load(contract([broken, reject]), source, issues).isErr() && issues.length == 2
      && issues[0].code == "assembly.rule" && issues[1].code == "fixture.reject",
      "Rule failed silently or stopped later checks");

    final plain = contract([]);
    final original = RecipeDocument.load(plain, source).unwrap();
    function expect(code:String, id:String):Void {
      check(issues.length == 1 && issues[0].code == code && issues[0].id == id && issues[0].severity == Error,
        "Expected " + code + " on " + id + ", got " + [for (item in issues) item.describe()].join(", "));
      issues.truncate(0);
    }
    function invalid(text:String, code:String, id:String):Void {
      check(RecipeDocument.load(plain, text, issues).isErr(), "Accepted " + code);
      expect(code, id);
    }
    issues.truncate(0);
    check(RecipeDocument.load(plain, "assembly {", issues).isErr() && issues[0].offset != null
      && !issues[0].describe().startsWith("#"), "Parse location or document identity lost");
    expect("document.parse", "");
    invalid(source.replace("6mm", "6deg"), "document.schema", "");
    invalid(source.replace("#b2 { version = 1", "#b2 { version = 2"), "recipe.version", "b2");
    invalid(source.replace('type = "a2"', 'type = "ff"'), "recipe.type", "c2");
    invalid(source.replace('child = "c3"', 'child = "ff"'), "assembly.member", "d2");
    invalid(source.replace('parentConnector = "bolt1"', 'parentConnector = "unknown"'), "assembly.mate", "d2");
    check(original.edit("c3", ["size" => Text("invalid")], issues).isErr(), "Invalid screw accepted");
    expect("recipe.component", "c3");
    check(original.edit("a3", ["length" => Number(10, "length")], issues).isErr(), "Formula edited");
    expect("recipe.edit", "a3");
    check(original.reset("a3", "length", issues).isErr(), "Formula reset");
    expect("recipe.reset", "a3");
    check(original.makeUnique("c3", "a3", "Copy", issues).isErr(), "Duplicate ID");
    expect("recipe.makeUnique", "c3");
    check(original.inspect("c3", "unknown", issues).isErr(), "Unknown parameter");
    expect("recipe.inspect", "c3");
    check(original.values("ff", issues).isErr(), "Unknown member");
    expect("recipe.member", "ff");
    println("Assembly validation composition, warnings and structured authoring diagnostics passed");
  }
}
