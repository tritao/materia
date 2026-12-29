package materia.cad.parametric;

/** Activation of a retained feature graph node participates in undo and redo. */
class FeatureActiveChange implements DocumentChange {

  public function new(private final feature:Feature, private final before:Bool, private final after:Bool) {}

  public function undo():Void feature.restoreActive(before);

  public function redo():Void feature.restoreActive(after);
}
