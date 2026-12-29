package materia.machine.extrusion;

import materia.cad.parametric.Document;
import materia.cad.parametric.InstanceElement;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.document.MachineKitDocuments;

typedef ExtrusionLibraryEntry = {
  var id:String;
  var title:String;
  var series:String;
  var kind:String;
  var type:ComponentType;
  var values:ComponentValues;
}

/** Searchable library and document operations shared by editor hosts and scripts.
 * Each insertion owns its definition, so subsequent length edits affect only that occurrence.
 */
class ExtrusionLibrary {
  var last:Null<{id:String, length:Float}>;

  public function new(public final document:Document) {
    if (document == null) throw "Extrusion library needs a document";
    ExtrusionComponents.registerDefault();
  }

  public static function search(query:String = "", ?series:String, ?kind:String):Array<ExtrusionLibraryEntry> {
    final entries:Array<ExtrusionLibraryEntry> = [];
    for (id in ExtrusionCatalog.catalog().designations()) {
      final profile = ExtrusionProfile(id);
      entries.push({
        id: 'profile:$id',
        title: profile.profileDescription(),
        series: profile.series.id,
        kind: "profile",
        type: ExtrusionMember.recipeType(),
        values: ExtrusionMember(id).values()
      });
      entries.push({
        id: 'cap:$id',
        title: 'End cap $id ${profile.width}x${profile.height}',
        series: profile.series.id,
        kind: "cap",
        type: ExtrusionAccessory.capType(),
        values: ExtrusionAccessory.cap(id).values()
      });
    }
    for (id in ExtrusionCatalog.seriesIds()) {
      for (thread in ExtrusionCatalog.series(id).threads) {
        entries.push({
          id: 'nut:$id:$thread',
          title: '$id slot nut $thread',
          series: id,
          kind: "nut",
          type: ExtrusionAccessory.nutType(),
          values: ExtrusionAccessory.nut(id, thread).values()
        });
      }
      for (width in [1, 2]) {
        entries.push({
          id: 'bracket:$id:$width',
          title: '$id angle bracket $width grid wide',
          series: id,
          kind: "bracket",
          type: ExtrusionAccessory.bracketType(),
          values: ExtrusionAccessory.bracket(id, width).values()
        });
      }
    }
    final words = splitWords(query);
    return [for (entry in entries) if ((series == null || entry.series == series)
      && (kind == null || entry.kind == kind) && matches(entry, words)) entry];
  }

  static function splitWords(query:String):Array<String> {
    final trimmed = query.trim().toLowerCase();
    if (trimmed == "") return [];
    final result:Array<String> = [];
    final cursor = std.text.TextCursor(trimmed);
    while (!cursor.atEnd()) {
      cursor.skipWhile(code -> code == 32 || code == 9 || code == 10 || code == 13);
      if (cursor.atEnd()) break;
      final start = cursor.index();
      cursor.skipWhile(code -> code != 32 && code != 9 && code != 10 && code != 13);
      result.push(cursor.sliceFrom(start));
    }
    return result;
  }

  static function matches(entry:ExtrusionLibraryEntry, words:Array<String>):Bool {
    final system = entry.series.startsWith("I") ? "Type-I" : "Type-B";
    final slot = entry.series == "" ? "" : entry.series.slice(entry.series.indexAfter(entry.series.startIndex()));
    final text = (entry.id + " " + entry.title + " " + system + " slot " + slot).toLowerCase();
    for (word in words) {
      if (!text.contains(word)) return false;
    }
    return true;
  }

  public static function component(id:String, length:Float = 100):MachineComponent {
    for (entry in search()) {
      if (entry.id == id) {
        if (entry.kind == "profile") entry.values.setNumber("length", length);
        return entry.type.create(entry.values);
      }
    }
    throw 'Unknown extrusion library part "$id"';
  }

  /** One undo step includes the definition and occurrence. Failed insertion cancels both. */
  public function insert(id:String, length:Float = 100):InstanceElement {
    final part = component(id, length);
    final type = part.type;
    if (type == null) throw 'Extrusion library part "$id" has no recipe type';
    final transaction = document.beginTransaction();
    try {
      final definition = MachineKitDocuments.define(document, type, part.values());
      final instance = document.createInstance(part.designation, definition);
      transaction.commit();
      last = {id: id, length: length};
      return instance;
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function repeat():InstanceElement {
    if (last == null) throw "No extrusion library insertion to repeat";
    return insert(last.id, last.length);
  }

  public function changeLength(instance:InstanceElement, length:Float):Void {
    if (instance == null || instance.document != document || !Math.isFinite(length) || length <= 0)
      throw "Length change needs an instance in this document and a finite positive length";
    if (document.definition(instance.definitionId).recipe != ExtrusionMember.recipeType().id)
      throw "Only extrusion members have a cut length";
    final transaction = document.beginTransaction();
    try {
      instance.setOverride("length", length, "mm");
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }
}
