package materia.cad.parametric;

import materia.cad.parametric.TypedProperty;

class RelationshipCreateChange implements DocumentChange {

  public function new(final document:Document, final relationship:Relationship, final index:Int) {}

  public function undo():Void document.restoreRelationshipRemoval(relationship);
  public function redo():Void document.restoreRelationshipInsertion(relationship, index);
}

class RelationshipRemoveChange implements DocumentChange {

  public function new(final document:Document, final relationship:Relationship, final index:Int) {}

  public function undo():Void document.restoreRelationshipInsertion(relationship, index);
  public function redo():Void document.restoreRelationshipRemoval(relationship);
}

class RelationshipEndpointsChange implements DocumentChange {

  public function new(final document:Document,
      final relationship:Relationship,
      final beforeSource:ElementReference,
      final beforeTarget:ElementReference,
      final afterSource:ElementReference,
      final afterTarget:ElementReference) {}

  public function undo():Void document.restoreRelationshipEndpoints(relationship, beforeSource, beforeTarget);
  public function redo():Void document.restoreRelationshipEndpoints(relationship, afterSource, afterTarget);
}

class RelationshipPropertyChange implements DocumentChange {

  public function new(final document:Document,
      final relationship:Relationship,
      final name:String,
      final before:Null<TypedProperty>,
      final after:Null<TypedProperty>) {}

  public function undo():Void document.restoreRelationshipProperty(relationship, name, before);
  public function redo():Void document.restoreRelationshipProperty(relationship, name, after);
}
