package materia.machine.component;

import std.collections.ReadonlyArray;
import std.thread.Guarded;

private class ComponentRegistryState {
  public final types:Array<ComponentType> = [];
  public final byKey:Map<String, ComponentType> = [];
  public final categories:Map<String, String> = [];
  public final kinds:Map<String, ComponentKind> = [];
  public final categoryOrder:Array<String> = [];

  public function new() {}
}

/** Component recipes by stable id; loading a saved assembly rebuilds its members through one. */
class ComponentRegistry {
  // Any number of threads may register into a registry and read it: each call is atomic, and a list it returns is a snapshot.
  final state = Guarded(ComponentRegistryState());

  public function new() {}

  public function register(type:ComponentType):Void {
    if (type == null) throw "Null component type";
    if (!registerIfAbsent(type)) throw 'Duplicate component type "${type.id}"';
  }

  /** Registers `type` unless its id is taken: whether it did. */
  function registerIfAbsent(type:ComponentType):Bool {
    return state.with(s -> {
      if (s.byKey.exists(type.id)) return false;
      s.types.push(type);
      s.byKey.set(type.id, type);
      true;
    });
  }

  /** Collect repeated occurrences of one resolved type without allowing conflicting bindings. */
  public function include(type:ComponentType):Void {
    if (!registerIfAbsent(type) && byId(type.id) != type) throw 'Conflicting component types with id "${type.id}"';
  }

  public function registerFamily(family:ComponentFamily):Void register(family.recipe);

  public function familyForType(id:String):Null<ComponentFamily> return byId(id).manufacturingFamily;

  public function has(id:String):Bool return state.with(s -> s.byKey.exists(id));

  public function byId(id:String):ComponentType {
    return state.with(s -> {
      final type = s.byKey.get(id);
      if (type == null) throw 'Unknown machine component type "$id"';
      type;
    });
  }

  /**
   * Files a registered type under a category (a heading within its package, such as "Linear guides") and a kind,
   * for catalogues and part pickers. MachineKit's built-ins are all classified (`ComponentClassification`).
   */
  public function classify(id:String, category:String, kind:ComponentKind):Void {
    _ = byId(id);
    if (category == null || category == "") throw 'Empty category for "$id"';
    state.withVoid(s -> {
      s.categories.set(id, category);
      s.kinds.set(id, kind);
      if (!s.categoryOrder.contains(category)) s.categoryOrder.push(category);
    });
  }

  /** Every category, in the order types were first filed under it (the display order). */
  public function categoryNames():ReadonlyArray<String> return state.with(s -> s.categoryOrder.copy());

  /** The type's category, or null when it has not been classified. */
  public function category(id:String):Null<String> return state.with(s -> s.categories.get(id));

  public function kind(id:String):Null<ComponentKind> return state.with(s -> s.kinds.get(id));

  /** Registered types in registration order. */
  public function all():ReadonlyArray<ComponentType> return state.with(s -> s.types.copy());
}
