import machinekit.component.ComponentKind;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentRegistry;
import machinekit.component.ComponentType;
import machinekit.component.MachineComponent;
import machinekit.component.MachineKitComponents;
import std.thread.Thread;

private class RegistryTestPart extends MachineComponent {
  public function new() super("TEST-REGISTRY", "Test part", "steel");
}

/** One registry read and registered into by several threads at once, and the fallback registry decoding shares. */
class ComponentRegistryTests {
  static inline var WRITERS = 4;
  static inline var READERS = 4;
  static inline var PER_WRITER = 400;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception(message);
  }

  static function type(id:String):ComponentType return new ComponentType(id,
    [ComponentRecipeSupport.length("size", 10)], _ -> new RegistryTestPart());

  /** Every id `all` lists once and finds again, whatever other threads register meanwhile: how many there were. */
  static function consistent(registry:ComponentRegistry):Int {
    var seen:Map<String, Bool> = [];
    var listed = registry.all();
    for (type in listed) {
      check(!seen.exists(type.id), 'listed twice: ${type.id}');
      seen.set(type.id, true);
      check(registry.has(type.id) && registry.byId(type.id) == type, 'listed but not found: ${type.id}');
    }
    return listed.length;
  }

  /** Runs `write` on `WRITERS` threads while `READERS` threads read `registry`; a failure on any of them is thrown here. */
  static function contend(registry:() -> ComponentRegistry, write:Int->Void):Void {
    var writers = [for (index in 0...WRITERS) Thread.spawn("registry-write", () -> write(index))];
    var readers = [for (_ in 0...READERS) Thread.spawn("registry-read", () -> {
      var before = 0;
      for (_ in 0...60) {
        var count = consistent(registry());
        check(count >= before, 'entries lost: $before, then $count');
        before = count;
        registry().categoryNames();
      }
    })];
    for (thread in writers) thread.join();
    for (thread in readers) thread.join();
  }

  static function oneRegistry():Void {
    var registry = new ComponentRegistry();
    var types = [for (writer in 0...WRITERS)[for (index in 0...PER_WRITER) type('test.registry.$writer.$index')]];
    contend(() -> registry, writer -> {
      for (type in types[writer]) {
        registry.register(type);
        registry.classify(type.id, 'Category $writer', ComponentKind.Generic);
      }
    });
    check(consistent(registry) == WRITERS * PER_WRITER, "every registered type is kept");
    check(registry.categoryNames().length == WRITERS, "every category is kept once");
    for (writer in 0...WRITERS) for (type in types[writer]) check(registry.category(type.id) == 'Category $writer'
      && registry.kind(type.id) == ComponentKind.Generic, 'classification lost: ${type.id}');
    var refused = false;
    try registry.register(types[0][0]) catch (_:Exception) refused = true;
    check(refused, "a taken id is still refused");
    var snapshot = registry.all();
    registry.register(type("test.registry.late"));
    check(snapshot.length == WRITERS * PER_WRITER, "a list already returned does not change");
  }

  /** Every thread records every built-in, so each id is contended, while others read the fallback registry. */
  static function fallback():Void {
    var before = ComponentRegistry.fallback();
    // The built-ins themselves, so the process keeps no test recipe afterwards.
    var types = MachineKitComponents.standard().all();
    var registry = new ComponentRegistry();
    ComponentRegistry.setFallback(registry);
    defer ComponentRegistry.setFallback(before);
    contend(ComponentRegistry.fallback, writer -> {
      for (index in 0...types.length) ComponentRegistry.recordBuiltin(types[(index + writer * 37) % types.length]);
    });
    check(ComponentRegistry.fallback() == registry, "the fallback registry is not replaced");
    check(consistent(registry) == types.length, "every recorded built-in reaches the fallback registry once");
    for (type in types) check(registry.has(type.id), 'recorded built-in lost: ${type.id}');
  }

  public static function run():Void {
    oneRegistry();
    fallback();
    println("component registry tests passed");
  }
}
