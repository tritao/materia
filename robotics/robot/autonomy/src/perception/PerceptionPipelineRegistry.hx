package materia.robot.perception;

import materia.robot.deployment.PerceptionPipelineConfig;
import std.thread.Guarded;

/** Deployment metadata is independent of optional pipeline implementations. */
class PerceptionPipelineRegistry {
  @:processWide("the pipelines the program links, guarded")
  static final factories = Guarded<Map<String, PerceptionPipelineConfig -> String -> PerceptionPipeline>>([]);

  public static function supports(name:String):Bool return name == "object_detector" || factoryOf(name) != null;

  public static function register(name:String, factory:(PerceptionPipelineConfig, String) -> PerceptionPipeline):Void {
    if (name == null || name == "" || factory == null) throw "Pipeline registration requires a name and factory";
    factories.withVoid(map -> map.set(name, factory));
  }

  public static function create(config:PerceptionPipelineConfig, producerId:String):PerceptionPipeline {
    final factory = factoryOf(config.pipeline);
    if (factory == null) throw 'Perception pipeline ${config.pipeline} requires its optional implementation package';
    return factory(config, producerId);
  }

  static function factoryOf(name:String):Null<(PerceptionPipelineConfig, String) -> PerceptionPipeline>
    return factories.with(map -> map.get(name));
}
