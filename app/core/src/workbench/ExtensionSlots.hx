package app.core.workbench;

import std.Disposable;
import std.Observable;

/**
 * A typed slot key for `ExtensionMap`: domain packages declare keys for their own session or scene
 * extensions and read or write typed values without `app-core` knowing domain types.
 */
class ExtensionKey<T> {
  final pack:(escaping value:T) -> Any;
  final unpack:(Any) -> Null<T>;

  public function new(public final id:String, escaping unpack:(Any) -> Null<T>,
      escaping ?pack:(escaping value:T) -> Any) {
    this.unpack = unpack;
    this.pack = pack ?? (value -> value);
  }

  internal function encode(escaping value:T):Any return pack(value);

  @:borrowed internal function decode(raw:Any):Null<T> return unpack(raw);
}

/**
 * Typed, null-safe extension slot store attached to core surfaces (`DocumentSessionSurface`,
 * `SceneSurface`) so domain packages can attach per-document or per-scene runtime state without
 * coupling `app-core` to domain types. Values implementing `std.Disposable` are disposed
 * automatically when replaced, removed, cleared, or when the owning surface is disposed.
 */
class ExtensionMap implements Observable implements Disposable {
  final values = Map<String, Any>();
  /** Monotonic revision bumped whenever any slot is added, replaced, removed, or cleared. */
  public private(set) var revision:Int = 0;

  public function new() {}

  /** Returns the typed value stored under `key`, or `null` if absent or stored under another type. */
  @:borrowed public function get<T>(key:ExtensionKey<T>):Null<T> {
    final _ = revision;
    final raw = values.get(key.id);
    return raw == null ? null : key.decode(raw);
  }

  /** Whether a value matching `key`'s type is currently stored under `key`. */
  public function has<T>(key:ExtensionKey<T>):Bool return get(key) != null;

  /**
   * Stores `value` under `key`, or removes the slot when `value` is `null`.
   * Replaces and disposes any different existing `Disposable` value, and bumps `revision`.
   */
  public function set<T>(key:ExtensionKey<T>, escaping value:Null<T>):Void {
    if (value == null) {
      remove(key);
      return;
    }
    final encoded = key.encode(value);
    final previous = values.get(key.id);
    if (previous == encoded) return;
    values.set(key.id, encoded);
    revision++;
    if (previous is Disposable) previous.dispose();
  }

  /**
   * Returns the existing value for `key`, or creates, stores, and returns a new one via `factory`.
   *
   * Lazy initialization acts as a read-through cache and intentionally does not bump `revision`,
   * so callers may invoke `getOrCreate` safely inside reactive `View.build()` /
   * `DockPanelContent.observing()` scopes while still subscribing to future `set`, `remove`, or
   * `clear` mutations via the preceding `get(key)` read.
   */
  @:borrowed public function getOrCreate<T>(key:ExtensionKey<T>, factory:() -> T):T {
    final existing = get(key);
    if (existing != null) return existing;
    final created = factory();
    final previous = values.get(key.id);
    values.set(key.id, key.encode(created));
    if (previous is Disposable) previous.dispose();
    return created;
  }

  /** Removes the value stored under `key`, disposing it if `Disposable`. Returns `true` if removed. */
  public function remove<T>(key:ExtensionKey<T>):Bool {
    final previous = values.get(key.id);
    if (previous == null) return false;
    values.remove(key.id);
    revision++;
    if (previous is Disposable) previous.dispose();
    return true;
  }

  /** Removes all slots, disposing every `Disposable` value in reverse insertion order, and bumps `revision`. */
  public function clear():Void {
    final entries = values.valueArray();
    if (entries.length == 0) return;
    values.clear();
    revision++;
    var index = entries.length - 1;
    while (index >= 0) {
      final entry = entries[index];
      if (entry is Disposable) entry.dispose();
      index--;
    }
  }

  public function dispose():Void return clear();
}
