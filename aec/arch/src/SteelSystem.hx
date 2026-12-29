package materia.arch;

import materia.bim.core.Assembly;
import materia.bim.core.Wall;
import materia.bim.core.WallBracing;
import materia.bim.core.WallFastening;
import std.collections.ReadonlyArray;
import std.document.Block;

/** Assembly defaults. Authored wall fields win even when set to a schema default. */
class SteelSystem {
  public static final fields:ReadonlyArray<String> = ["steelPreset", "steelTrack", "studSpacing"]
    .concat(Authoring.fasteningFields.copy()).concat(Authoring.bracingFields.copy());

  final fastening:WallFastening;
  final bracing:WallBracing;

  public function new(final profile:String, final track:String, final spacing:Int, fastening:Null<WallFastening>,
      bracing:Null<WallBracing>) {
    this.fastening = fastening ?? WallFastening.defaults;
    this.bracing = bracing ?? WallBracing.defaults;
  }

  public function validate(assembly:Assembly, ?framing:FramingExtension):Result<Void, String>
    return framing?.validateSteelSystem(assembly, profile, track, spacing) ?? Ok();

  public function inherit(w:Wall, block:Null<Block>):Wall {
    function own(name:String):Bool return block != null && (block.field(name) != null || block.inherited(name) != null);
    final f = w.fastening ?? WallFastening.defaults;
    final b = w.bracing ?? WallBracing.defaults;
    final rule = WallFastening(own("steelRivet") ? f.rivet : fastening.rivet,
      own("steelPitch") ? f.pitch : fastening.pitch,
      own("steelEndDistance") ? f.endDistance : fastening.endDistance,
      own("steelEdgeDistance") ? f.edgeDistance : fastening.edgeDistance,
      own("steelFlangeSide") ? f.flangeSide : fastening.flangeSide,
      own("steelRowSide") ? f.rowSide : fastening.rowSide);
    final brace = WallBracing(own("steelBrace") ? b.pattern : bracing.pattern,
      own("steelBraceWidth") ? b.width : bracing.width,
      own("steelBraceGauge") ? b.gauge : bracing.gauge,
      own("steelBridgeHeight") ? b.bridge : bracing.bridge,
      own("steelBlockHeight") ? b.blockHeight : bracing.blockHeight,
      own("steelBlockSpacing") ? b.blockSpacing : bracing.blockSpacing);
    return w.with(steelPreset: own("steelPreset") ? w.steelPreset : profile,
      fastening: rule.same(WallFastening.defaults) ? null : rule,
      bracing: brace.same(WallBracing.defaults) ? null : brace,
      steelTrack: own("steelTrack") ? w.steelTrack : track,
      studSpacing: own("studSpacing") ? w.studSpacing : spacing);
  }
}
