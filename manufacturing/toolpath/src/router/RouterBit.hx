package materia.toolpath.router;

import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.CutterSegment;
import materia.toolpath.tool.CutterZone;
import materia.toolpath.tool.Tool;

typedef RouterBitSpec = {
  number:Int,
  diameter:Float,
  cuttingLength:Float,
  stickOut:Float,
  gaugeLength:Float,
  flutes:Int,
  helix:String,
  collet:String,
  holder:String,
  holderDiameter:Float,
  holderLength:Float
}

/** Router tooling dimensions in metres; the holder envelope includes the collet/nut.
    Gauge length is spindle gauge plane to tip, independent of exposed cutting length. */
class RouterBit {
  public final tool:Tool;
  public final flutes:Int;
  public final helix:String;
  public final collet:String;
  public final holder:String;
  public final holderDiameter:Float;
  public final holderLength:Float;
  public function new(spec:RouterBitSpec) {
    final number = spec.number;
    final diameter = spec.diameter;
    final cuttingLength = spec.cuttingLength;
    final stickOut = spec.stickOut;
    final gaugeLength = spec.gaugeLength;
    flutes = spec.flutes;
    helix = spec.helix;
    collet = spec.collet;
    holder = spec.holder;
    holderDiameter = spec.holderDiameter;
    holderLength = spec.holderLength;
    if (flutes < 1 || (switch helix {
      case "up" | "down" | "compression" | "straight": false;
      default: true;
    })
      || collet == "" || holder == "") {
      throw "Invalid router flutes/helix/holder";
    }
    for (v in [diameter, cuttingLength, stickOut,
      gaugeLength, holderDiameter, holderLength]) {
      if (!Math.isFinite(v) || v <= 0) throw "Invalid router dimension";
    }
    if (cuttingLength > stickOut || stickOut + holderLength > gaugeLength
      || holderDiameter < diameter) {
      throw "Router tool exceeds its gauge/holder envelope";
    }
    final radius = diameter / 2;
    final outer = holderDiameter / 2;
    final profile = CutterProfile([
      CutterSegment.Line(0, 0, radius, 0, CutterZone.Cutting),
      CutterSegment.Line(radius, 0, radius, cuttingLength, CutterZone.Cutting),
      CutterSegment.Line(radius, cuttingLength, radius, stickOut, CutterZone.Shank),
      CutterSegment.Line(radius, stickOut, outer, stickOut, CutterZone.Holder),
      CutterSegment.Line(outer, stickOut, outer, gaugeLength, CutterZone.Holder)
    ]);
    tool = Tool(number, gaugeLength, diameter, profile, cuttingLength, stickOut);
  }
}
