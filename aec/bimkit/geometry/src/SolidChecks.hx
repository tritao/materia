package bimkit.geometry;

import cadkit.Shape;
import cadkit.parametric.Element;

private typedef Verified = {shape:Shape, expected:Float}

/** One generation of verified immutable CAD outputs. Rigid placement does not change volume. */
internal class SolidChecks {
  final verified = new Map<String, Verified>();
  public function new() {}

  public function check(element:Element, expected:Float, ?previous:SolidChecks):Void {
    final key = element.id.value;
    final shape = element.output?.currentShape();
    final prior = previous == null ? null : previous.verified.get(key);
    if (shape == null || shape.isClosed() || prior == null || prior.shape != shape || prior.expected != expected)
      Materialize.verify(element, expected);
    if (shape != null) verified.set(key, {shape: shape, expected: expected});
  }
}
