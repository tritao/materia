package machinekit.tooling;

import cadkit.modeling.Part;
import machinekit.assembly.PosedParts;
import machinekit.component.MachineComponent;
import machinekit.structural.CastInsert;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertAnchorage;
import materia.casting.InsertSpec;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.CastingToolingInput;

class InsertAnchorScreenDefect extends Exception {}

/** A remembered derivation: the anchored source's values, or why no pattern fits. */
enum InsertAnchorDerivation {
  Built(values:machinekit.component.ComponentValues);
  Failed(reason:String);
}

/** The cropped casting around one insert's possible anchors, and the window's box in the insert's frame. */
typedef AnchorWindow = {
  var region:Part;
  var min:{x:Float, y:Float, z:Float};
  var max:{x:Float, y:Float, z:Float};
}

enum InsertAnchorContext {
  FootprintOnly;
  /** `bodyKey` names `body`'s geometry, as `MachineComponent.geometryKey` of the casting it was realized from: equal
   * keys must mean equal solids. A derivation in a keyed casting is remembered; null derives every time. */
  Casting(body:Part, pose:materia.assembly.AssemblyRecord.AssemblyFrame, bodyKey:Null<String>);
}


enum abstract InsertAnchorComponentKind(String) to String {
  var Bolt = "bolt";
}

typedef InsertAnchorComponent = {
  /** Local occurrence role, independent of source anchor hashes or coordinates. */
  var role:String;
  var anchorId:String;
  var kind:InsertAnchorComponentKind;
  var part:MachineComponent;
  var pose:AssemblyFrame;
}


/** Native checks of source hardware. Strength, locking evidence and tooling
 * interference remain separate; source shape bounds never substitute for solids. */
class InsertAnchorGeometry {
  /** Proud steel is permitted only beyond the declared casting face. Inside
 * the envelope it must remain in resin and clear all other source inserts,
 * `neighbours`, whose steel is built once for every candidate tried. */
  public static function checkSourceClearance(candidate:machinekit.structural.MineralFoundation.CastInsertPlacement,
      neighbours:SourceSteel,
      resin:cadkit.modeling.Part,
      dimensions:Array<Float>,
      minimumClearance:Float):Void
    InsertAnchorCadReview.checkSourceClearance(candidate, neighbours, resin, dimensions, minimumClearance);

  /** Actual source hardware against every realized tooling member. The insert's
	 * own threaded engagement and its own flange bearing geometry are intentional. */
  public static function reviewMold(plan:materia.tooling.casting.CastingMoldPlan):Array<ToolingValidation>
    return InsertAnchorCadReview.reviewMold(plan);

  public static function review(input:CastingToolingInput,
      ?bearingStrengthMPa:Float, ?tensileStrengthMPa:Float):Array<ToolingValidation>
    return InsertAnchorCadReview.review(input, bearingStrengthMPa, tensileStrengthMPa);

  /** Source authoring: add only the declared back-hole pattern. Existing bought-part
	 * hole routes remain unchanged, including transfer drilling after casting. */
  public static function backPattern(source:CastInsert,
      thread:cadkit.threads.ThreadSpec,
      rules:InsertAnchorRules,
      points:Array<InsertBackAnchorChoice>):CastInsert
    return InsertAnchorHardware.backPattern(source, thread, rules, points);

  public static function demand(spec:InsertSpec,
      ruleId:String,
      factor:Float,
      liftingShareN:Float,
      anchorHoleIds:Array<String>):InsertAnchorDemand
    return InsertAnchorHardware.demand(spec, ruleId, factor, liftingShareN, anchorHoleIds);

  public static function choose(spec:InsertSpec,
      rules:InsertAnchorRules, choices:Array<InsertAnchorChoice>):InsertAnchorage
    return InsertAnchorHardware.choose(spec, rules, choices);

  public static function components(spec:InsertSpec):Array<InsertAnchorComponent>
    return InsertAnchorHardware.components(spec);

  /** Both holes must retain their declared material wall. Screw diametral
	 * clearance alone cannot protect the steel between intersecting bore spans. */
  public static function requiredHoleLigament(a:materia.casting.InsertHole,
      b:materia.casting.InsertHole):Float
    return InsertAnchorHardware.requiredHoleLigament(a, b);

  /** Exact ray exit to the exposed composite-casting boundary. Steel/resin
	 * interfaces do not substitute for that surface. Used by source sizing and
	 * its independent tooling review; source geometry is borrowed. */
  public static function axialEmbedment(point:materia.assembly.AssemblyDefinition.AssemblyVector,
      direction:materia.assembly.AssemblyDefinition.AssemblyVector,
      bulk:cadkit.modeling.Part):Float
    return InsertAnchorCadReview.axialEmbedment(point, direction, bulk);

  /** Square land for a central clearance bore and corner anchors. Both bore
	 * walls survive: the corner bore must lie wholly outside the central wall. */
  public static function minimumClearancePadSide(diameter:Float,
      thickness:Float,
      material:materia.casting.InsertMaterial):Float
    return InsertAnchorHardware.minimumClearancePadSide(diameter, thickness, material);

  /** Resin land for the demand-admitted back pattern. Use the same footprint
	 * rule as the final native selection, rather than the smallest catalogue
	 * thread. Final casting containment and cover remain mandatory. */
  public static function minimumOuterLand(id:String,
      source:CastInsert,
      rule:InsertAnchorPatternRule,
      liftingShareN:Float):{
        x:Float,
        y:Float
      } return InsertAnchorHardware.minimumOuterLand(id, source, rule, liftingShareN);

  public static function derive(id:String,
      source:CastInsert,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float):CastInsert
    return InsertAnchorPatternSolver.derive(id, source, rule, context, liftingShareN);

  /** Copy exact trimmed planar boundaries once per selector invocation. The
	 * body already comes from the shared finished-cavity realization; no local
	 * clipping, tessellation or bounding-box cavity substitution occurs here. */
  public static function planarBoundary(body:Part):Array<AnchorFace>
    return InsertAnchorCadReview.planarBoundary(body);

  /**
   * `embeddedParts` as solids named by the screw's recipe and pose, built on demand from `screws` (which the caller closes
   * once the solids are used), for integrals that already know most of them.
   */
  public static function embeddedSolids(rows:Array<EmbeddedInsertAnchors>,
      screws:PosedParts):Array<machinekit.structural.BoxMaterialVolume.KeyedSolid>
    return InsertAnchorHardware.embeddedSolids(rows, screws);

  public static function embeddedParts(rows:Array<EmbeddedInsertAnchors>):Array<Part>
    return InsertAnchorHardware.embeddedParts(rows);
}
