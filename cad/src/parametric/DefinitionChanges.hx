package materia.cad.parametric;

import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.TypedProperty;

class DefinitionCreateChange implements DocumentChange {
  final document:Document;
  final definition:Definition;
  final index:Int;

  public function new(document, definition, index) {
    this.document = document;
    this.definition = definition;
    this.index = index;
  }

  public function undo():Void document.restoreDefinitionRemoval(definition);

  public function redo():Void document.restoreDefinitionInsertion(definition, index);
}

class DefinitionRemoveChange extends DefinitionCreateChange {
  override public function undo():Void super.redo();
  override public function redo():Void super.undo();
}

/** Snapshot of one definition default value, user-edited flag, and revision counter. */
typedef DefinitionDefaultSnapshot = {
  value:DefinitionValue,
  editedByUser:Bool,
  revision:Int
}

class DefinitionDefaultChange implements DocumentChange {
  final document:Document;
  final definition:Definition;
  final name:String;
  final before:DefinitionValue;
  final beforeEditedByUser:Bool;
  final beforeRevision:Int;
  final after:DefinitionValue;
  final afterEditedByUser:Bool;
  final afterRevision:Int;

  public function new(doc:Document,
      d:Definition,
      n:String,
      before:DefinitionDefaultSnapshot,
      after:DefinitionDefaultSnapshot) {
    document = doc;
    definition = d;
    name = n;
    this.before = before.value;
    beforeEditedByUser = before.editedByUser;
    beforeRevision = before.revision;
    this.after = after.value;
    afterEditedByUser = after.editedByUser;
    afterRevision = after.revision;
  }

  public function undo():Void document.restoreDefinitionDefault(definition,
    name,
    before,
    beforeRevision,
    beforeEditedByUser);

  public function redo():Void document.restoreDefinitionDefault(definition,
    name,
    after,
    afterRevision,
    afterEditedByUser);
}

class InstanceOverrideChange implements DocumentChange {
  final document:Document;
  final instance:InstanceElement;
  final name:String;
  final before:Null<DefinitionValue>;
  final after:Null<DefinitionValue>;

  public function new(d:Document, i:InstanceElement, n:String, b:Null<DefinitionValue>, a:Null<DefinitionValue>) {
    document = d;
    instance = i;
    name = n;
    before = b;
    after = a;
  }

  public function undo():Void document.restoreInstanceOverride(instance, name, before);

  public function redo():Void document.restoreInstanceOverride(instance, name, after);
}

class InstanceDefinitionChange implements DocumentChange {

  public function new(final document:Document, final instance:InstanceElement, final before:DefinitionId,
      final after:DefinitionId) {}

  public function undo():Void document.restoreInstanceDefinition(instance, before);

  public function redo():Void document.restoreInstanceDefinition(instance, after);
}

class DefinitionPropertyChange implements DocumentChange {

  public function new(final document:Document,
      final definition:Definition,
      final name:String,
      final before:Null<TypedProperty>,
      final after:Null<TypedProperty>) {}

  public function undo():Void document.restoreDefinitionProperty(definition, name, before);

  public function redo():Void document.restoreDefinitionProperty(definition, name, after);
}
