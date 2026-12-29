package materia.framing.authoring;

import materia.arch.BuildingInput;
import materia.arch.FramingExtension;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.arch.ServiceReview;
import materia.arch.ServiceReview.ServiceClash;
import materia.framing.ResolvedFraming;
import std.document.ImportResolver;
import std.schema.Binding;

/** Output of running the explicit `Building → Framing → MepRouter → Clashes` pipeline stages. */
class FramingPipelineResult {

  public function new(public final plan:Plan, public final framing:ResolvedFraming, public final routes:ServiceRoutes,
      public final clashes:Array<ServiceClash>) {}
}

/**
 * Explicit pipeline composition for framing-aware AEC authoring (`Building → Framing → MepRouter`):
 * passes `FramingAuthoring.extension()` explicitly instead of relying on process-wide global hooks.
 */
class FramingPipeline {
  /** Returns the explicit structural framing extension. */
  public static function extension():FramingExtension return FramingAuthoring.extension();

  /** Loads and validates an HXON building source with structural framing enabled. */
  public static function load(source:String):Result<Plan, String>
    return Plan.load(source, FramingAuthoring.extension());

  /** Loads an HXON building source with `import` resolution and structural framing enabled. */
  public static function loadWithImports(source:String, escaping resolveImport:ImportResolver,
      sourcePath:String = ""):Result<Plan, String>
    return Plan.loadWithImports(source, resolveImport, sourcePath, FramingAuthoring.extension());

  /** Loads an HXON building file from disk with structural framing enabled. */
  public static function loadFile(path:String):Result<Plan, String>
    return Plan.loadFile(path, FramingAuthoring.extension());

  /** Resolves an already-bound `BuildingInput` with structural framing enabled. */
  public static function resolve(binding:Binding<BuildingInput>, minIdSerial:Int = 0):Result<Plan, String>
    return Plan.resolve(binding, minIdSerial, FramingAuthoring.extension());

  /** Ensures a pure `materia.arch` `Plan` is re-validated with `FramingAuthoring.extension()`. */
  public static function attach(plan:Plan):Result<Plan, String>
    return plan.framing != null ? Ok(plan) : plan.withFraming(FramingAuthoring.extension());

  /** Executes the explicit staged pipeline: `Building → ResolvedFraming → ServiceLayout/MepRouter → ServiceReview`. */
  public static function run(plan:Plan):Result<FramingPipelineResult, String> {
    final ext = FramingAuthoring.extension();
    final framedPlan = try attach(plan);
    var resolvedFraming:ResolvedFraming;
    try {
      resolvedFraming = ResolvedFraming(framedPlan.building);
    } catch (error:Exception) {
      return Err(error.message);
    }
    final routes = try ServiceLayout.routes(framedPlan, ext);
    final clashes = try ServiceReview.clashes(framedPlan, ext);
    return Ok(FramingPipelineResult(framedPlan, resolvedFraming, routes, clashes));
  }
}
