package materia.cad.sheetmetal;

import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureCodec;
import materia.cad.parametric.FeatureCodecContext;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.TopologyReference;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sheetmetal.SheetFeatureRecord.SheetBaseRecord;
import materia.cad.sheetmetal.SheetFeatureRecord.SheetCornerRecord;
import materia.cad.sheetmetal.SheetFeatureRecord.SheetCutRecord;
import materia.cad.sheetmetal.SheetFeatureRecord.SheetEdgeRecord;
import materia.cad.sheetmetal.SheetFeatureRecord.SheetFlangeRecord;
import materia.cad.sheetmetal.SheetFeatureRecord.SheetHemRecord;
import materia.cad.sheetmetal.SheetFeatureRecord.SheetRipRecord;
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
    materia.cad.parametric.FeatureTypeRegistry.registerProvider("cadkit.sheetmetal", codecs);
  }

  /** The seven sheet feature types. */
  public static function codecs():Array<FeatureCodec> return [
    SheetBaseCodec(),
    SheetEdgeFlangeCodec(),
    SheetHemCodec(),
    SheetRipCodec(),
    SheetCornerCodec(),
    SheetCutCodec(),
    SheetHolesCodec()
  ];

  /** A sheet feature dependency of the expected class, or a named error. */
  public static function sheetSource(context:FeatureCodecContext, id:Int, what:String):SheetFeature {
    final source = context.feature(id) as? SheetFeature;
    if (source == null) throw ParametricError('$what source must be a sheet feature');
    return source;
  }

  public static function wire(data:JsonObject):String return DocumentCodec.wireObjectText(data);

  public static function payload(encoded:String):JsonObject return DocumentCodec.parseJsonObject(encoded);

  public static function encodeEdge(edge:SheetEdgeReference):SheetEdgeRecord
    return {wall: edge.wall, identity: edge.identity};

  public static function encodeEdges(edges:ReadonlyArray<SheetEdgeReference>):Array<SheetEdgeRecord>
    return [for (edge in edges) encodeEdge(edge)];

  public static function decodeEdge(edge:SheetEdgeRecord):SheetEdgeReference
    return SheetEdgeReference(edge.wall, edge.identity);

  public static function decodeEdges(edges:Array<SheetEdgeRecord>):Array<SheetEdgeReference>
    return [for (edge in edges) decodeEdge(edge)];
}

/** Shared parts of the sheet codecs: no owned references, rows named by type. */
private class SheetCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw ParametricError("sheet codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class SheetBaseCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-base";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final base = feature as? SheetBaseFeature;
    if (base == null) throw ParametricError("sheet-base has the wrong feature class");
    final data:SheetBaseRecord = {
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
    final data:SheetBaseRecord = switch JsonWire.decode<SheetBaseRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final source = context.feature(data.source) as? ConstrainedSketchFeature;
    if (source == null) throw ParametricError("sheet base source must be a constrained sketch");
    return SheetBaseFeature(source,
      SheetStockCodec.restore(data.material, data.thickness),
      data.side,
      SheetIdentityLedger(data.identities.nextWall, data.identities.nextBend),
      data.wall);
  }
}

private class SheetEdgeFlangeCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-edge-flange";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final flange = feature as? SheetEdgeFlangeFeature;
    if (flange == null) throw ParametricError("sheet-edge-flange has the wrong feature class");
    final data:SheetFlangeRecord = {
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
    final data:SheetFlangeRecord = switch JsonWire.decode<SheetFlangeRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return SheetEdgeFlangeFeature(SheetFeatureTypes.sheetSource(context, data.source, "flange"),
      SheetFeatureTypes.decodeEdges(data.edges),
      data.length,
      data.angle,
      data.radius,
      {
        lengthSpec: data.lengthSpec,
        position: data.position,
        offset: data.offset,
        gap1: data.gap1,
        gap2: data.gap2,
        extend1: data.extend1,
        extend2: data.extend2,
        savedWallIds: data.walls,
        savedBendIds: data.bends,
        reliefType: data.reliefType,
        reliefSizing: data.reliefSizing,
        reliefWidth: data.reliefWidth,
        reliefDepth: data.reliefDepth
      });
  }
}

private class SheetHemCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-hem";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final hem = feature as? SheetHemFeature;
    if (hem == null) throw ParametricError("sheet-hem has the wrong feature class");
    final data:SheetHemRecord = {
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
    final data:SheetHemRecord = switch JsonWire.decode<SheetHemRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return SheetHemFeature(SheetFeatureTypes.sheetSource(context, data.source, "hem"),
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
    final rip = feature as? SheetRipFeature;
    if (rip == null) throw ParametricError("sheet-rip has the wrong feature class");
    final data:SheetRipRecord = {source: context.featureId(rip.source), bend: rip.bend};
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:SheetRipRecord = switch JsonWire.decode<SheetRipRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return SheetRipFeature(SheetFeatureTypes.sheetSource(context, data.source, "rip"), data.bend);
  }
}

private class SheetCornerCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-corner";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final corner = feature as? SheetCornerFeature;
    if (corner == null) throw ParametricError("sheet-corner has the wrong feature class");
    final data:SheetCornerRecord = {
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
    final data:SheetCornerRecord = switch JsonWire.decode<SheetCornerRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return SheetCornerFeature(SheetFeatureTypes.sheetSource(context, data.source, "corner"),
      SheetFeatureTypes.decodeEdge(data.first),
      SheetFeatureTypes.decodeEdge(data.second),
      {
        join: data.join,
        gap: data.gap,
        overlap: data.overlap,
        relief: data.relief,
        reliefSize: data.reliefSize
      });
  }
}

private class SheetCutCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-cut";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final cut = feature as? SheetCutFeature;
    if (cut == null) throw ParametricError("sheet-cut has the wrong feature class");
    final data:SheetCutRecord = {
      source: context.featureId(cut.source),
      profile: context.featureId(cut.profile),
      wall: cut.wall,
      side: cut.side
    };
    return SheetFeatureTypes.payload(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:SheetCutRecord = switch JsonWire.decode<SheetCutRecord>(SheetFeatureTypes.wire(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final source = context.feature(data.source) as? SheetFeature;
    final profile =
      context.feature(data.profile) as? ConstrainedSketchFeature;
    if (source == null
      || profile == null) {
      throw ParametricError("sheet cut requires a sheet source and constrained sketch");
    }
    return SheetCutFeature(source, profile, data.wall, data.side);
  }
}

private class SheetHolesCodec extends SheetCodec {
  public function new() super();

  override public function type():String return "sheet-holes";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final drilled = feature as? SheetHolesFeature;
    if (drilled == null) throw ParametricError("sheet-holes has the wrong feature class");
    final specs:Array<materia.cad.parametric.HoleSpec> = drilled.holes;
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(drilled.source)))),
      JsonField("holes", DocumentCodec.parseJsonValue(JsonWire.encode(specs)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final specs:Array<materia.cad.parametric.HoleSpec> =
      switch JsonWire.decode<Array<materia.cad.parametric.HoleSpec>>(DocumentCodec.wireText(context.field(data,
      "holes"))) {
        case Ok(value): value;
        case Err(error): throw WireFailure(error);
      };
    return SheetHolesFeature(SheetFeatureTypes.sheetSource(context, context.integer(data, "source"),
      "holes"), specs);
  }

  override public function defaultLabel(feature:Feature):String return "Holes";
}
