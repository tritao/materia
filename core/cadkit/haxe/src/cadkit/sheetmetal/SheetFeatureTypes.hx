package cadkit.sheetmetal;

import cadkit.parametric.DocumentCodec;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureCodec;
import cadkit.parametric.FeatureCodecContext;
import cadkit.parametric.ParametricError;
import cadkit.parametric.TopologyReference;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sheetmetal.SheetFeatureRecord.SheetBaseRecord;
import cadkit.sheetmetal.SheetFeatureRecord.SheetCornerRecord;
import cadkit.sheetmetal.SheetFeatureRecord.SheetCutRecord;
import cadkit.sheetmetal.SheetFeatureRecord.SheetEdgeRecord;
import cadkit.sheetmetal.SheetFeatureRecord.SheetFlangeRecord;
import cadkit.sheetmetal.SheetFeatureRecord.SheetHemRecord;
import cadkit.sheetmetal.SheetFeatureRecord.SheetRipRecord;
import std.Int64;
import std.collections.ReadonlyArray;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

/**
 * Sheet-metal document features, saved through `FeatureTypeRegistry` like CadKit's other added types (`CadKitFeatureTypes`).
 * Each payload is the typed `SheetFeatureRecord`, validated by `JsonWire` before a feature is constructed.
 */
class SheetFeatureTypes {
  /** Registers the seven sheet feature types lazily with `FeatureTypeRegistry`. */
  public static function register():Void {
    cadkit.parametric.FeatureTypeRegistry.registerProvider("cadkit.sheetmetal", codecs);
  }

  /** The seven sheet feature types. */
  public static function codecs():Array<FeatureCodec> return [
    new SheetBaseCodec(),
    new SheetEdgeFlangeCodec(),
    new SheetHemCodec(),
    new SheetRipCodec(),
    new SheetCornerCodec(),
    new SheetCutCodec(),
    new SheetHolesCodec()
  ];

  /** A sheet feature dependency of the expected class, or a named error. */
  public static function sheetSource(context:FeatureCodecContext, id:Int, what:String):SheetFeature {
    var source = (cast SheetFeature:Class<SheetFeature>).downcast(context.feature(id));
    if (source == null) throw new ParametricError('$what source must be a sheet feature');
    return source;
  }

  public static function wire(data:JsonObject):String return DocumentCodec.wireObjectText(data);

  public static function payload(encoded:String):JsonObject return DocumentCodec.parseJsonObject(encoded);

  public static function encodeEdge(edge:SheetEdgeReference):SheetEdgeRecord
    return {wall: edge.wall, identity: edge.identity};

  public static function encodeEdges(edges:ReadonlyArray<SheetEdgeReference>):Array<SheetEdgeRecord>
    return [for (edge in edges) encodeEdge(edge)];

  public static function decodeEdge(edge:SheetEdgeRecord):SheetEdgeReference
    return new SheetEdgeReference(edge.wall, edge.identity);

  public static function decodeEdges(edges:Array<SheetEdgeRecord>):Array<SheetEdgeReference>
    return [for (edge in edges) decodeEdge(edge)];
}

/** Shared parts of the sheet codecs: no owned references, rows named by type. */
private class SheetCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw new ParametricError("sheet codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw new ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw new ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class SheetBaseCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-base";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var base = (cast SheetBaseFeature:Class<SheetBaseFeature>).downcast(feature);
    if (base == null) throw new ParametricError("sheet-base has the wrong feature class");
    var data:SheetBaseRecord = {
      source: context.featureId(base.source),
      thickness: base.thickness.value,
      side: base.side,
      material: SheetStockCodec.describe(base.stock()),
      identities: {nextWall: base.identityLedger().wallCounter(), nextBend: base.identityLedger().bendCounter()},
      wall: base.wallId()
    };
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:SheetBaseRecord = switch JsonWire.decode<SheetBaseRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    var source = (cast ConstrainedSketchFeature:Class<ConstrainedSketchFeature>).downcast(context.feature(data.source));
    if (source == null) throw new ParametricError("sheet base source must be a constrained sketch");
    return new SheetBaseFeature(source,
      SheetStockCodec.restore(data.material, data.thickness),
      data.side,
      new SheetIdentityLedger(data.identities.nextWall, data.identities.nextBend),
      data.wall);
  }
}

private class SheetEdgeFlangeCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-edge-flange";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var flange = (cast SheetEdgeFlangeFeature:Class<SheetEdgeFlangeFeature>).downcast(feature);
    if (flange == null) throw new ParametricError("sheet-edge-flange has the wrong feature class");
    var data:SheetFlangeRecord = {
      source: context.featureId(flange.source),
      angle: flange.angle.value,
      length: flange.length.value,
      radius: flange.useMaterialRadius ? null : flange.radius.value,
      lengthSpec: flange.lengthSpec,
      position: flange.position,
      offset: flange.offset.value,
      gap1: flange.gap1.value,
      gap2: flange.gap2.value,
      extend1: flange.extend1.value,
      extend2: flange.extend2.value,
      walls: flange.wallIds().copy(),
      bends: flange.bendIds().copy(),
      edges: SheetFeatureTypes.encodeEdges(flange.edges()),
      reliefType: flange.reliefType,
      reliefSizing: flange.reliefSizing,
      reliefWidth: flange.reliefWidth.value,
      reliefDepth: flange.reliefDepth.value
    };
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:SheetFlangeRecord = switch JsonWire.decode<SheetFlangeRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new SheetEdgeFlangeFeature(SheetFeatureTypes.sheetSource(context, data.source, "flange"),
      SheetFeatureTypes.decodeEdges(data.edges),
      data.length,
      data.angle,
      data.radius,
      data.lengthSpec,
      data.position,
      data.offset,
      data.gap1,
      data.gap2,
      data.extend1,
      data.extend2,
      data.walls,
      data.bends,
      data.reliefType,
      data.reliefSizing,
      data.reliefWidth,
      data.reliefDepth);
  }
}

private class SheetHemCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-hem";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var hem = (cast SheetHemFeature:Class<SheetHemFeature>).downcast(feature);
    if (hem == null) throw new ParametricError("sheet-hem has the wrong feature class");
    var data:SheetHemRecord = {
      source: context.featureId(hem.source),
      length: hem.length.value,
      spec: hem.authoredSpec(),
      side: hem.side,
      walls: hem.wallIds().copy(),
      bends: hem.bendIds().copy(),
      edges: SheetFeatureTypes.encodeEdges(hem.edges())
    };
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:SheetHemRecord = switch JsonWire.decode<SheetHemRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new SheetHemFeature(SheetFeatureTypes.sheetSource(context, data.source, "hem"),
      SheetFeatureTypes.decodeEdges(data.edges),
      data.spec,
      data.length,
      data.side,
      data.walls,
      data.bends);
  }
}

private class SheetRipCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-rip";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var rip = (cast SheetRipFeature:Class<SheetRipFeature>).downcast(feature);
    if (rip == null) throw new ParametricError("sheet-rip has the wrong feature class");
    var data:SheetRipRecord = {source: context.featureId(rip.source), bend: rip.bend};
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:SheetRipRecord = switch JsonWire.decode<SheetRipRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new SheetRipFeature(SheetFeatureTypes.sheetSource(context, data.source, "rip"), data.bend);
  }
}

private class SheetCornerCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-corner";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var corner = (cast SheetCornerFeature:Class<SheetCornerFeature>).downcast(feature);
    if (corner == null) throw new ParametricError("sheet-corner has the wrong feature class");
    var data:SheetCornerRecord = {
      source: context.featureId(corner.source),
      first: SheetFeatureTypes.encodeEdge(corner.first),
      second: SheetFeatureTypes.encodeEdge(corner.second),
      join: corner.join,
      gap: corner.gap.value,
      overlap: corner.overlap.value,
      relief: corner.relief,
      reliefSize: corner.reliefSize.value
    };
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:SheetCornerRecord = switch JsonWire.decode<SheetCornerRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new SheetCornerFeature(SheetFeatureTypes.sheetSource(context, data.source, "corner"),
      SheetFeatureTypes.decodeEdge(data.first),
      SheetFeatureTypes.decodeEdge(data.second),
      data.join,
      data.gap,
      data.overlap,
      data.relief,
      data.reliefSize);
  }
}

private class SheetCutCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-cut";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var cut = (cast SheetCutFeature:Class<SheetCutFeature>).downcast(feature);
    if (cut == null) throw new ParametricError("sheet-cut has the wrong feature class");
    var data:SheetCutRecord = {
      source: context.featureId(cut.source),
      profile: context.featureId(cut.profile),
      wall: cut.wall,
      side: cut.side
    };
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:SheetCutRecord = switch JsonWire.decode<SheetCutRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    var source = (cast SheetFeature:Class<SheetFeature>).downcast(context.feature(data.source));
    var profile =
      (cast ConstrainedSketchFeature:Class<ConstrainedSketchFeature>).downcast(context.feature(data.profile));
    if (source == null
      || profile == null) throw new ParametricError("sheet cut requires a sheet source and constrained sketch");
    return new SheetCutFeature(source, profile, data.wall, data.side);
  }
}

private class SheetHolesCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-holes";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var drilled = (cast SheetHolesFeature:Class<SheetHolesFeature>).downcast(feature);
    if (drilled == null) throw new ParametricError("sheet-holes has the wrong feature class");
    var specs:Array<cadkit.parametric.HoleSpec> = drilled.holes;
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(drilled.source)))),
      new JsonField("holes", DocumentCodec.parseJsonValue(JsonWire.encode(specs)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    var specs:Array<cadkit.parametric.HoleSpec> =
      switch JsonWire.decode<Array<cadkit.parametric.HoleSpec>>(DocumentCodec.wireText(context.field(data, "holes"))) {
        case Ok(value): value;
        case Err(error): throw new WireFailure(error);
      };
    return new SheetHolesFeature(SheetFeatureTypes.sheetSource(context, context.integer(data, "source"),
      "holes"), specs);
  }

  override public function defaultLabel(feature:Feature):String return "Holes";
}
