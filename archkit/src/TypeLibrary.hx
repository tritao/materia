package archkit;

import haxe.ds.ReadOnlyArray;
import std.bytes.Bytes;
import std.json.Json;

typedef TypeFamily = componentkit.TypeFamily;

typedef TypeEntry = componentkit.TypeIndex.TypeEntry;

/** ArchKit owns ID allocation, naming and publication of building edits. */
class TypeLibrary {
  public final entries:ReadOnlyArray<TypeEntry>;
  final plan:Plan;
  final index:componentkit.TypeIndex;

  internal function new(plan:Plan,families:Array<TypeFamily>) {
    this.plan = plan;
    index = new componentkit.TypeIndex(plan.binding.document.roots[0],families);
    entries = index.entries;
  }

  public function find(id:String):Null<TypeEntry> return index.find(id);

  public function duplicate(id:String):Result<Plan,String> {
    final entry = find(id);
    final block = plan.binding.document.byId(id);
    if (entry == null || block == null || block.children.length != 0) return Err("Choose a flat type definition");
    final base = entry.name + " copy";
    var name = base;
    var n = 2;
    final names:Map<String,Bool> = [];
    for (item in entries) if (item.kind == entry.kind) names.set(item.name.toLowerCase(),true);
    while (names.exists(name.toLowerCase()))
      name = base + " " + n++;
    final bytes = Bytes.ofString(plan.binding.document.source);
    final fresh = Authoring.allocator(plan)();
    var text = block.kind + " " + Json.print(Text(name)) + " #" + fresh + " {";
    for (field in block.fields)
      text += "\n  " + field.name + " = " + bytes.getString(field.start,field.end - field.start);
    final root = plan.binding.document.roots[0];
    return Plan.resolve(try plan.binding.restructure([Insert(root,text + "\n}")]));
  }

  public function remove(id:String):Result<Plan,String> {
    final entry = find(id);
    final block = plan.binding.document.byId(id);
    if (entry == null || block == null) return Err("Choose a type");
    if (entry.users.length > 0) return Err('Reassign or detach the instances of #$id first');
    return Plan.resolve(try plan.binding.restructure([Delete(block)]));
  }
}
