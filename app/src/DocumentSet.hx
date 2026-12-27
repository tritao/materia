package app;

import projectkit.authoring.DocumentVariant;
import projectkit.authoring.ProjectModel.ProjectContent;
import projectkit.authoring.ProjectReader;
import std.fs.Path;

/** Files given to the editor together, such as a building variant with the files it builds on, or a folder of designs. */
class DocumentSet {
  final paths:Array<String> = [];
  /** The files that each file names, of the ones in the set. */
  final uses:Map<String, Array<String>> = [];
  /** Projects whose code must be compiled, which other documents do not need. */
  final generators:Array<String> = [];

  public function new() {}

  /** Adds a file. `text` is null for one that names no others, such as a prebuilt artifact. */
  public function add(path:String, text:Null<String>):Void {
    if (!paths.contains(path)) paths.push(path);
    uses.set(path, text == null ? [] : names(path, text));
  }

  /**
   * The files that no other one in the set uses, the one to open first. A project comes before the documents beside it,
   * and otherwise the file that brings the most others together does.
   */
  public function tops():Array<String> {
    final result = paths.filter(path -> !paths.exists(other -> other != path && reached(other).contains(path)));
    // Files that use each other are all errors, which opening one of them explains.
    final found = result.length == 0 ? paths.copy() : result;
    found.sort((a, b) -> {
      final byRank = rank(a) - rank(b), bySize = reached(b).length - reached(a).length;
      byRank != 0 ? byRank : bySize != 0 ? bySize : a < b ? -1 : a > b ? 1 : 0;
    });
    return found;
  }

  function rank(path:String):Int return generators.contains(path) ? 2 : path.endsWith(".project.hxon") ? 0 : 1;

  /** Every file in the set that `path` needs, directly or through others. */
  function reached(path:String):Array<String> {
    final result:Array<String> = [], open = [path];
    while (open.length > 0) {
      for (next in uses.get(open.pop() ?? "") ?? []) {
        if (paths.contains(next)
          && !result.contains(next)) {
          result.push(next);
          open.push(next);
        }
      }
    }
    return result;
  }

  /** A file that cannot be read names none. Opening it says what is wrong. */
  function names(path:String, text:String):Array<String> {
    if (!path.endsWith(".hxon")) return [];
    final directory = Path.of(path).parent() ?? Path.of(".");
    var sources:Array<String> = [];
    if (path.endsWith(".project.hxon")) {
      switch ProjectReader.parseHxon(text) {
        case Ok(model): switch model.content {
            case Documents(_, links): sources = [for (link in links) link.source];
            case Generator(_): generators.push(path);
          }
        case Err(_):
      }
    } else if (DocumentVariant.sourcesOf(text) is Ok(found)) {
      sources = found ?? [];
    }
    return [for (source in sources) directory.join(source).toString()];
  }
}
