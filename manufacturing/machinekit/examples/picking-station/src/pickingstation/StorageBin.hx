package pickingstation;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

typedef StorageBinEnvelope = {
  var width:Float;
  var depth:Float;
  var height:Float;
}

/** Open-top storage bin. The Envelope detail is the external package envelope. */
class StorageBin extends MachineComponent {
  override public function componentType():Null<machinekit.component.ComponentType> return PickingStationRecipes.bin();
  override public function values():machinekit.component.ComponentValues return PickingStationRecipes.values(this);
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final wallThickness:Float;

  public function new(width:Float, depth:Float, height:Float, wallThickness:Float = 3) {
    if (!positive(width) || !positive(depth)
      || !positive(height) || !positive(wallThickness)) {
      throw "Storage bin dimensions must be finite and positive";
    }
    if (2 * wallThickness >= Math.min(width, Math.min(depth, height))) throw "Storage bin wall thickness is too large";
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.wallThickness = wallThickness;
    super('BIN-${fmt(width)}x${fmt(depth)}x${fmt(height)}',
      'Open-top storage bin ${fmt(width)} x ${fmt(depth)} x ${fmt(height)} mm');
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("base", ConnectorRole.Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("pick", ConnectorRole.Face, AssemblyFrames.axial(0, -depth / 2, height));
  }

  public function externalEnvelope():StorageBinEnvelope return {width: width, depth: depth, height: height};

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) {
      return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height),
        "Envelope");
    }
    var inner = width - 2 * wallThickness;
    return b.label(b.unionAll([
      wall(b, "bottom", width, depth, wallThickness, 0, 0),
      wall(b, "left", wallThickness, depth, height, -(width - wallThickness) / 2, 0),
      wall(b, "right", wallThickness, depth, height, (width - wallThickness) / 2, 0),
      wall(b, "front", inner, wallThickness, height, 0, -(depth - wallThickness) / 2),
      wall(b, "back", inner, wallThickness, height, 0, (depth - wallThickness) / 2)
    ]), "Storage bin");
  }

  /** A wall standing on z = 0 centred at (x, y), its faces named under `tag`. */
  static function wall(b:DocumentBuilder,
      tag:String, sizeX:Float, sizeY:Float, sizeZ:Float, x:Float, y:Float):Feature
    return b.label(b.boxBetween(x - sizeX / 2, x + sizeX / 2, y - sizeY / 2, y + sizeY / 2, 0, sizeZ), tag);

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return '${value.roundTo(1)}';
}
