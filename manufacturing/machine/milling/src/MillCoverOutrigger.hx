package materia.machine.milling;

import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.ThreadMaterial;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** A single machined outrigger, clear of the X motor/connector withdrawal corridor. */
class MillCoverOutrigger extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.cover-outrigger", [
      ComponentRecipeSupport.choice("side", ["Left", "Right"], "Right"),
      ComponentRecipeSupport.choice("row", ["Front", "Rear"], "Rear")
    ], v -> MillCoverOutrigger(v.token("side") == "Left" ? -1 : 1,
      v.token("row") == "Front" ? -1 : 1), true)
      .numbered(v -> 'MILL-FRAME-COVER-OUTRIGGER-${v.token("side") == "Left" ? -1 : 1}-${v.token("row") == "Front" ? -1 : 1}'));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues()
    .setToken("side", side < 0 ? "Left" : "Right").setToken("row", ySide < 0 ? "Front" : "Rear")
    .setToken("material", materialSpec());
  public function new(final side:Int, final ySide:Int) {
    if ((side != -1 && side != 1) || (ySide != -1 && ySide != 1)) throw "Outrigger side and row must be -1 or 1";
    super('MILL-COVER-OUTRIGGER-$side-$ySide', "Machined cover outrigger", "steel", true);
    declareDrawingNumber('MILL-FRAME-COVER-OUTRIGGER-$side-$ySide');
    addFacet(materia.machine.component.ProcurementIntent(materia.machine.component.Procurement.Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues().setToken("ratingsBasis",
      "Stated").setToken("errorsBasis",
      "Assumed").setToken("source",
      "")));
  }
  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision
    .fingerprint('$side|$ySide|195x24x16|foot14x24x40',
    1);
  override public function fasteningFaces():Array<BoltedFace> return [
    BoltedFace.clamped("mount",
      BoltedFace.frameOf({x: 0, y: 0, z: 51}, {x: side, y: 0, z: 0}, {x: 0, y: 1, z: 0}),
      [{x: 0, y: 0}],
      6.6,
      14, {size: "M6", drawn: false}),
    BoltedFace.drilledToSuit("wall",
      BoltedFace.frameOf({x: side * 185, y: ySide * 12, z: 72}, {x: 0, y: -ySide, z: 0}, {x: 1, y: 0, z: 0}),
      20,
      16,
      12,
      24, {material: Steel})
  ];
  override public function machinable():Bool return true;
  override public function hasGeometry():Bool return true;
  /** The arm along X from the post, toward `side`; derived holes are added to the recording. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final reach = side * 195.0;
    final post = side * 14.0;
    return b.label(b.unionAll([
      b.label(b.boxBetween(Math.min(0, reach), Math.max(0, reach), -12, 12, 64, 80), "Arm"),
      b.label(b.boxBetween(Math.min(0, post), Math.max(0, post), -12, 12, 40, 80), "Post")
    ]), "Outrigger");
  }
}
