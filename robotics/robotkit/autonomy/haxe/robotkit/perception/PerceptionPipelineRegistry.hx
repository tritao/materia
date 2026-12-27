package robotkit.perception;

import robotkit.deployment.PerceptionPipelineConfig;

/** Deployment metadata is independent of optional pipeline implementations. */
class PerceptionPipelineRegistry {
  @:processWide("guards factories")
  static final lock = new std.thread.Mutex();
  @:processWide("the pipelines the program links, under lock")
  static final factories:Map<String, PerceptionPipelineConfig -> String -> PerceptionPipeline> = [];
  public static function supports(name:String):Bool return name == "object_detector" || factoryOf(name) != null;
  public static function register(name:String, factory:(PerceptionPipelineConfig, String) -> PerceptionPipeline):Void {
    if (name == null || name == "" || factory == null) throw "Pipeline registration requires a name and factory";
    lock.acquire();
    defer lock.release();
    factories.set(name, factory);
  }
  public static function create(config:PerceptionPipelineConfig, producerId:String):PerceptionPipeline {
    var factory = factoryOf(config.pipeline);
    if (factory == null) throw 'Perception pipeline ${config.pipeline} requires its optional implementation package';
    return factory(config, producerId);
  }
  static function factoryOf(name:String):Null<(PerceptionPipelineConfig, String) -> PerceptionPipeline> {
    lock.acquire();
    defer lock.release();
    return factories.get(name);
  }
}
