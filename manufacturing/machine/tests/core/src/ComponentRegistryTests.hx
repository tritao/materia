import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import std.thread.Thread;

private class RegistryTestPart extends MachineComponent {
  public function new() super("TEST-REGISTRY", "Test part", "steel");
}

/** One registry read and registered into by several threads at once, including repeated use of the same type. */
class ComponentRegistryTests {
  static inline final WRITERS = 4;
  static inline final READERS = 4;
  static inline final PER_WRITER = 400;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception(message);
  }

  static function type(id:String):ComponentType return ComponentType(id,
    [ComponentRecipeSupport.length("size", 10)], _ -> RegistryTestPart());

  /** Every id `all` lists once and finds again, whatever other threads register meanwhile: how many there were. */
  static function consistent(registry:ComponentRegistry):Int {
    final seen:Map<String, Bool> = [];
    final listed = registry.all();
    for (type in listed) {
      check(!seen.exists(type.id), 'listed twice: ${type.id}');
      seen.set(type.id, true);
      check(registry.has(type.id) && registry.byId(type.id) == type, 'listed but not found: ${type.id}');
    }
    return listed.length;
  }

  /** Runs `write` on `WRITERS` threads while `READERS` threads read `registry`; a failure on any of them is thrown here. */
  static function contend(registry:() -> ComponentRegistry, write:(Int) -> Void):Void {
    final writers = [for (index in 0...WRITERS) Thread.spawn("registry-write", () -> write(index))];
    final readers = [for (_ in 0...READERS) Thread.spawn("registry-read", () -> {
      var before = 0;
      for (_ in 0...60) {
        final count = consistent(registry());
        check(count >= before, 'entries lost: $before, then $count');
        before = count;
        registry().categoryNames();
      }
    })];
    for (thread in writers) thread.join();
    for (thread in readers) thread.join();
  }

  static function oneRegistry():Void {
    final registry = ComponentRegistry();
    final types = [for (writer in 0...WRITERS) [for (index in 0...PER_WRITER) type('test.registry.$writer.$index')]];
    contend(() -> registry, writer -> {
      for (type in types[writer]) {
        registry.register(type);
        registry.classify(type.id, 'Category $writer', ComponentKind.Generic);
      }
    });
    check(consistent(registry) == WRITERS * PER_WRITER, "every registered type is kept");
    check(registry.categoryNames().length == WRITERS, "every category is kept once");
    for (writer in 0...WRITERS) {
      for (type in types[writer]) {
        check(registry.category(type.id) == 'Category $writer'
          && registry.kind(type.id) == ComponentKind.Generic, 'classification lost: ${type.id}');
      }
    }
    var refused = false;
    try registry.register(types[0][0]) catch (_:Exception) refused = true;
    check(refused, "a taken id is still refused");
    final snapshot = registry.all();
    registry.register(type("test.registry.late"));
    check(snapshot.length == WRITERS * PER_WRITER, "a list already returned does not change");
  }

  /** Multiple members can refer to one recipe. Only the exact same type may repeat. */
  static function sharedTypes():Void {
    final types = MachineKitComponents.standard().all();
    final registry = ComponentRegistry();
    contend(() -> registry, writer -> {
      for (index in 0...types.length) registry.include(types[(index + writer * 37) % types.length]);
    });
    check(consistent(registry) == types.length, "each type is collected once");
    var refused = false;
    try registry.include(type(types[0].id)) catch (_:Exception) refused = true;
    check(refused && registry.byId(types[0].id) == types[0], "a conflicting provider replaced the first type");
  }

  public static function run():Void {
    oneRegistry();
    sharedTypes();
    println("component registry tests passed");
  }
}
