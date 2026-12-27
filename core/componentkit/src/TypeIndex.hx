package componentkit;

import std.collections.ReadonlyArray;
import std.document.Block;

/** A root-level specification and its explicitly assigned instances.
    A fully overridden instance still counts as a user. */
class TypeEntry {
  public final id:String;
  public final name:String;
  public final kind:String;
  public final users:ReadonlyArray<Block>;

  internal function new(block:Block, kind:String, users:Array<Block>) {
    id = block.id ?? "";
    name = block.labels[0];
    this.kind = kind;
    this.users = users;
  }
}

/** Index flat, named specifications with literal ID assignments. Domain code
    supplies the families and owns validation of each specification's fields. */
class TypeIndex {
  public final entries:Array<TypeEntry>;
  final index = new Map<String, TypeEntry>();

  public function new(root:Block, families:Array<TypeFamily>) {
    final items:Array<TypeEntry> = [];
    final users = new Map<String, Array<Block>>();
    for (spec in root.children) {
      for (family in families) {
        if (spec.kind == family.definition) {
          final assigned:Array<Block> = [];
          final entry = new TypeEntry(spec, family.instance, assigned);
          items.push(entry);
          index.set(entry.id, entry);
          users.set(entry.id, assigned);
        }
      }
    }
    function visit(block:Block):Void {
      for (family in families) {
        if (family.instance == block.kind) {
          switch family.reference(block) {
            case Ok(id) if (id != ""):
              final assigned = users.get(id);
              if (assigned != null && index.get(id)?.kind == block.kind) assigned.push(block);
            default:
          }
        }
      }
      for (child in block.children) visit(child);
    }
    visit(root);
    entries = items;
  }

  public function find(id:String):Null<TypeEntry> return index.get(id);
}
