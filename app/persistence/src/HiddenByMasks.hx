package app.persistence;

/** The inherited visibility masks of a scene object: the tree groups that hide it, in no particular order. */
class HiddenByMasks {
  public static function copy(value:Null<Array<String>>):Array<String> return value?.copy() ?? [];

  public static function same(a:Null<Array<String>>, b:Null<Array<String>>):Bool {
    final first = a ?? [];
    final second = b ?? [];
    return first.length == second.length && first.all(key -> second.contains(key));
  }
}
