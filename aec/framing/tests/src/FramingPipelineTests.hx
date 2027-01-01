import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.framing.authoring.FramingAuthoring;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

final presetWallSource = Embed.text("../../examples/wall-assemblies.hxon");
final canonicalHousePath = "../examples/housing-t2.hxon";

@:test function pureArchkitHasNoHiddenGlobalFramingHooks():Void {
  // Without an explicit FramingExtension, steel assembly presets fail deterministically instead of
  // silently relying on a process-wide `__init__` hook.
  Expect.that(Plan.load(presetWallSource).isErr());

  // Passing FramingAuthoring.extension() explicitly via FramingPipeline succeeds and attaches the extension.
  final framed = FramingPipeline.load(presetWallSource, extensions: MepAuthoring.extensions()).unwrap();
  Expect.that(framed.framing != null);
  Expect.that(framed.framing == FramingAuthoring.extension());

  // Subsequent pure Plan.load calls remain isolated with zero global state leakage.
  Expect.that(Plan.load(presetWallSource).isErr());
}

@:test function explicitFramingPipelineRunsBuildingFramingAndMepStages():Void {
  final plan = FramingPipeline.loadFile(canonicalHousePath, extensions: MepAuthoring.extensions()).unwrap();
  final result = FramingPipeline.run(plan).unwrap();
  Expect.that(result.plan.framing != null);
  Expect.that(result.framing.walls.length > 0);
  Expect.that(result.routes.segments.length > 0);
  Expect.equal(result.clashes.length, 0);

  // Pure Plan.loadFile on the same canonical house (Custom steel assemblies) still works without framing,
  // and passing FramingAuthoring.extension() explicitly routes MEP intent on demand.
  final purePlan = Plan.loadFile(canonicalHousePath).unwrap();
  Expect.that(purePlan.framing == null);
  final routedSegments = ServiceLayout.resolve(purePlan, MepAuthoring.extension()).unwrap();
  Expect.equal(routedSegments.length, result.routes.segments.length);
}
