package materia.project.scene;

typedef PreparedSceneCacheContext = {
  var store:PreparedSceneStore;
  var buildIdentity:String;
};

/** Host policy only; decoding and preparation accept their cache as a dependency. */
class PreparedSceneCaches {
  @:processWide("the page's cache, set once before its editor starts; read only on Wasm, on one thread")
  static var browser:Null<PreparedSceneCacheContext>;
  public static function configureBrowser(buildIdentity:String):Void {
    if (buildIdentity == null || buildIdentity.byteLength() != 64) throw "Missing browser build identity";
    browser = {store: FilePreparedSceneStore("/cache/materia/prepared-scenes"), buildIdentity: buildIdentity};
  }
  public static function current():Null<PreparedSceneCacheContext> {
    #if wasm
    return browser;
    #else
    // Prepared scenes are kept per build of the editor: another build may prepare them differently.
    final identity = std.process.ProgramIdentity.current();
    final cache = std.process.Environment.cacheDirectory();
    if (identity == null || cache == null) return null;
    return {
      store: FilePreparedSceneStore(cache.join("materia/prepared-scenes").toString()),
      buildIdentity: identity
    };
    #end
  }
}
