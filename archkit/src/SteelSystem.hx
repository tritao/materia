package archkit;

import bimkit.core.Assembly;
import bimkit.core.Wall;
import bimkit.core.WallBracing;
import bimkit.core.WallFastening;
import framingkit.SteelFraming;
import std.document.Block;

/** Assembly defaults. Authored wall fields win even when set to a schema default. */
class SteelSystem {
  public static final fields = ["steelPreset", "steelTrack", "studSpacing"]
    .concat(Authoring.fasteningFields).concat(Authoring.bracingFields);

  final profile:String;
  final track:String;
  final spacing:Int;
  final fastening:WallFastening;
  final bracing:WallBracing;

  public function new(profile:String, track:String, spacing:Int, fastening:Null<WallFastening>,
      bracing:Null<WallBracing>) {
    this.profile = profile;
    this.track = track;
    this.spacing = spacing;
    this.fastening = fastening ?? WallFastening.defaults;
    this.bracing = bracing ?? WallBracing.defaults;
  }

  public function validate(assembly:Assembly):Result<Void, String> {
    try {
      final section = SteelFraming.selectTrack(assembly.id, assembly, profile, track);
      if (spacing < 2 * section.flange) return Err('Stud spacing on #${assembly.id} must allow two flanges');
    } catch (error:Exception) return Err(error.message);
    return Ok();
  }

  public function inherit(w:Wall, block:Null<Block>):Wall {
    function own(name:String):Bool return block?.field(name) != null;
    final f = w.fastening ?? WallFastening.defaults;
    final b = w.bracing ?? WallBracing.defaults;
    final rule = new WallFastening(own("steelRivet") ? f.rivet : fastening.rivet,
      own("steelPitch") ? f.pitch : fastening.pitch,
      own("steelEndDistance") ? f.endDistance : fastening.endDistance,
      own("steelEdgeDistance") ? f.edgeDistance : fastening.edgeDistance,
      own("steelFlangeSide") ? f.flangeSide : fastening.flangeSide,
      own("steelRowSide") ? f.rowSide : fastening.rowSide);
    final brace = new WallBracing(own("steelBrace") ? b.pattern : bracing.pattern,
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
