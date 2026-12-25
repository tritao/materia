package machinekit.component;

import std.collections.ReadonlyArray;

/** Component recipes by stable id; loading a saved assembly rebuilds its members through one. */
class ComponentRegistry {
  // Any number of threads may register into a registry and read it: each call is atomic, and a list it returns is a snapshot.

  final lock = new std.thread.Mutex();
  final types:Array<ComponentType> = [];
  final byKey:Map<String, ComponentType> = [];
  final categories:Map<String, String> = [];
  final kinds:Map<String, ComponentKind> = [];
  final categoryOrder:Array<String> = [];

  public function new() {}

  public function register(type:ComponentType):Void {
    if (type == null) throw "Null component type";
    if (!registerIfAbsent(type)) throw 'Duplicate component type "${type.id}"';
  }

  /** Registers `type` unless its id is taken: whether it did. */
  function registerIfAbsent(type:ComponentType):Bool {
    lock.acquire();
    defer lock.release();
    if (byKey.exists(type.id)) return false;
    types.push(type);
    byKey.set(type.id, type);
    return true;
  }

  /** Collect repeated occurrences of one resolved type without allowing conflicting bindings. */
  public function include(type:ComponentType):Void {
    if (!registerIfAbsent(type) && byId(type.id) != type) throw 'Conflicting component types with id "${type.id}"';
  }

  public function registerFamily(family:ComponentFamily):Void register(family.recipe);

  public function familyForType(id:String):Null<ComponentFamily> return byId(id).manufacturingFamily;

  public function has(id:String):Bool {
    lock.acquire();
    defer lock.release();
    return byKey.exists(id);
  }

  public function byId(id:String):ComponentType {
    lock.acquire();
    defer lock.release();
    var type = byKey.get(id);
    if (type == null) throw 'Unknown machine component type "$id"';
    return type;
  }

  /**
	 * Files a registered type under a category (a heading within its package, such as "Linear guides") and a kind,
	 * for catalogues and part pickers. MachineKit's built-ins are all classified (`ComponentClassification`).
	 */
  public function classify(id:String, category:String, kind:ComponentKind):Void {
    byId(id);
    if (category == null || category.length == 0) throw 'Empty category for "$id"';
    lock.acquire();
    defer lock.release();
    categories.set(id, category);
    kinds.set(id, kind);
    if (categoryOrder.indexOf(category) < 0) categoryOrder.push(category);
  }

  /** Every category, in the order types were first filed under it (the display order). */
  public function categoryNames():ReadonlyArray<String> {
    lock.acquire();
    defer lock.release();
    return categoryOrder.copy();
  }

  /** The type's category, or null when it has not been classified. */
  public function category(id:String):Null<String> {
    lock.acquire();
    defer lock.release();
    return categories.get(id);
  }

  public function kind(id:String):Null<ComponentKind> {
    lock.acquire();
    defer lock.release();
    return kinds.get(id);
  }

  /** Registered types in registration order. */
  public function all():ReadonlyArray<ComponentType> {
    lock.acquire();
    defer lock.release();
    return types.copy();
  }
}
