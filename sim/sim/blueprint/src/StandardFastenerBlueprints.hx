package materia.sim.blueprint;

import haxeon.mcp.CommandError;
import materia.cad.standards.IsoFastenerCatalog;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.InputSpec;
import materia.component.ComponentRegistry;
import materia.cad.blueprint.commands.BlueprintCommandService.BlueprintFastenerMatchInfo;
import materia.cad.blueprint.commands.BlueprintCommandService.BlueprintPopulateFastenersRequest;
import materia.cad.blueprint.commands.BlueprintCommandService.BlueprintPopulateFastenersResult;
import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.cad.blueprint.commands.FastenerPopulatorCapability;
import materia.component.extensions.ExtensionCapability;
import materia.component.extensions.ExtensionManifest;
import materia.sim.blueprint.BlueprintFastenerPopulator.BlueprintFastenerOptions;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** One row per thread size of `IsoFastenerCatalog`, in mm. */
internal struct StandardFastenerSize {
  public final name:String;
  public final diameter:Float;
  public final tapDrill:Float;
  public final clearanceMin:Float;
  public final clearanceMax:Float;
  public final headDiameter:Float;
  public final headHeight:Float;
  public final socketSize:Float;
  public final socketDepth:Float;
  public final hexAcrossFlats:Float;
  public final hexHeadHeight:Float;
  public final flatHeadDiameter:Float;
  public final flatHeadHeight:Float;
  public final flatSocketSize:Float;
  public final flatSocketDepth:Float;
  public final washerInner:Float;
  public final washerOuter:Float;
  public final washerThickness:Float;
  public final nutAcrossFlats:Float;
  public final nutHeight:Float;
}

/** Contributes the ISO standard fastener components to an `ExtensionCatalog`. */
class StandardFastenersExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.standard-fasteners";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Standard fasteners");

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String>
    return StandardFastenerBlueprints.register(registry);

  public function capabilities():Array<ExtensionCapability> return [StandardFastenerPopulatorCapability()];
}

private class StandardFastenerPopulatorCapability implements FastenerPopulatorCapability {
  public function new() {}

  public function populateFasteners(source:String, registry:ComponentRegistry,
      request:BlueprintPopulateFastenersRequest):Result<BlueprintPopulateFastenersResult, CommandError> {
    final options = BlueprintFastenerOptions(includeWashers: request.includeWashers ?? false,
      includeNuts: request.includeNuts ?? true, headStyle: request.headStyle ?? "auto",
      parametricMates: request.parametricMates ?? true);
    final plan = try BlueprintFastenerPopulator.populateSource(source, registry, options)
      .mapErr(msg -> CommandError("populate_failed", msg));
    return Ok(BlueprintPopulateFastenersResult(true, plan.insertedOccurrences.length, plan.skippedExisting, [
      for (match in plan.matches)
        BlueprintFastenerMatchInfo(match.size, match.length, match.headStyle, match.occurrences, match.through,
        match.parametricMate)
    ], plan.insertedOccurrences, plan.warnings, plan.updatedSource, request.outputPath));
  }
}

/**
 * The ISO screw, bolt, washer and nut components: pure data with native geometry, sized from `IsoFastenerCatalog`, so an
 * assembly that uses them compiles with no external solid provider.
 *
 * A screw is drawn at tap drill (core) diameter, so a seated screw does not register as a clash with its tapped hole.
 */
class StandardFastenerBlueprints {
  public static inline final SCREW_ID = "machinekit:socket-head-cap-screw";
  public static inline final WASHER_ID = "machinekit:flat-washer";
  public static inline final NUT_ID = "machinekit:hex-nut";
  public static inline final HEX_BOLT_ID = "machinekit:hex-bolt";
  public static inline final COUNTERSUNK_ID = "machinekit:countersunk-screw";
  static inline final VERSION = "1";

  /** Thread sizes, smallest first. */
  internal static final SIZES:ReadonlyArray<String> = ["M3", "M4", "M5", "M6", "M8", "M10", "M12"];

  /** Add the screw, bolt, washer and nut components to `registry`; safe to call again. */
  public static function register(registry:ComponentRegistry):Result<Void, String> {
    for (descriptor in [
      screwDescriptor(), hexBoltDescriptor(), countersunkDescriptor(), washerDescriptor(), nutDescriptor()
    ]) {
      if (registry.has(descriptor.id, descriptor.version)) continue;
      _ = try registry.register(descriptor);
    }
    return Ok();
  }

  internal static function sizeTable():Map<String, StandardFastenerSize> {
    final catalog = IsoFastenerCatalog.builtIn();
    final mm = IsoFastenerCatalog.mm;
    final result = Map<String, StandardFastenerSize>();
    for (name in SIZES) {
      final cap = catalog.socketHeadCapScrew.find(row -> row.header.labels[0] == name);
      final hex = catalog.hexBolt.find(row -> row.header.labels[0] == name);
      final flat = catalog.countersunkScrew.find(row -> row.header.labels[0] == name);
      final washer = catalog.flatWasher.find(row -> row.header.labels[0] == name);
      final nut = catalog.hexNut.find(row -> row.header.labels[0] == name);
      if (cap == null || hex == null || flat == null || washer == null || nut == null) continue;
      result.set(name, StandardFastenerSize(name, mm(cap.diameter), mm(cap.tapDrill), mm(cap.clearanceFine),
        mm(cap.clearanceCoarse), mm(cap.headDiameter), mm(cap.headHeight), mm(cap.socketSize), mm(cap.socketDepth),
        mm(hex.acrossFlats), mm(hex.headHeight), mm(flat.headDiameter), mm(flat.headHeight), mm(flat.socketSize),
        mm(flat.socketDepth), mm(washer.innerDiameter), mm(washer.outerDiameter), mm(washer.thickness),
        mm(nut.acrossFlats), mm(nut.height)));
    }
    return result;
  }

  static function lengthSpec():InputSpec
    return InputSpec("length", "quantity:length", Number(16, "length"), "mm", ParameterHints([], 1, null, false), "",
      false);

  static function lengthOf(inputs:Map<String, Value>):Float return switch inputs.get("length") {
    case Number(value, _): value;
    default: 16.0;
  };

  static function screwDescriptor():ComponentDescriptor
    return descriptor(SCREW_ID, "Socket head cap screw (ISO 4762)", [sizeSpec(), lengthSpec()], (size, inputs) -> {
      final length = lengthOf(inputs);
      if (!(length > 0)) return Err("A screw needs a positive length");
      final features = [
        cylinder("head", size.headDiameter, 0, size.headHeight),
        cylinder("shank", size.tapDrill, -length, 0),
        boolean("body", "fuse", "head", "shank"),
        cylinder("socket", size.socketSize, size.headHeight - size.socketDepth, size.headHeight + 1),
        boolean("screw", "cut", "body", "socket")
      ];
      return Ok(part(SCREW_ID, features, 'ISO4762-${size.name}x${Math.round(length)}',
        'Socket head cap screw ${size.name} x ${Math.round(length)}', "ISO 4762"));
    });

  static function hexBoltDescriptor():ComponentDescriptor
    return descriptor(HEX_BOLT_ID, "Hex bolt (ISO 4017)", [sizeSpec(), lengthSpec()], (size, inputs) -> {
      final length = lengthOf(inputs);
      if (!(length > 0)) return Err("A bolt needs a positive length");
      return Ok(part(HEX_BOLT_ID, [
        hexagon("head", size.hexAcrossFlats, 0, size.hexHeadHeight),
        cylinder("shank", size.tapDrill, -length, 0),
        boolean("bolt", "fuse", "head", "shank")
      ], 'ISO4017-${size.name}x${Math.round(length)}', 'Hex bolt ${size.name} x ${Math.round(length)}', "ISO 4017"));
    });

  /** The head's top is the seat, at z=0; `length` includes the head. */
  static function countersunkDescriptor():ComponentDescriptor
    return descriptor(COUNTERSUNK_ID, "Countersunk screw (ISO 10642)", [sizeSpec(), lengthSpec()], (size, inputs) -> {
      final length = lengthOf(inputs);
      if (!(length > size.flatHeadHeight)) return Err("A countersunk screw is longer than its head");
      final top = size.flatHeadDiameter / 2;
      final neck = Math.max(top - size.flatHeadHeight, size.tapDrill / 2);
      final profile:Array<Value> = [
        point(0, -size.flatHeadHeight), point(neck, -size.flatHeadHeight), point(top, 0), point(0, 0)
      ];
      return Ok(part(COUNTERSUNK_ID, [
        BlueprintFeature("head", "revolve", ["points" => List(profile)]),
        cylinder("shank", size.tapDrill, -length, -size.flatHeadHeight),
        boolean("body", "fuse", "head", "shank"),
        hexagon("socket", size.flatSocketSize, -size.flatSocketDepth, 1),
        boolean("screw", "cut", "body", "socket")
      ], 'ISO10642-${size.name}x${Math.round(length)}',
        'Countersunk screw ${size.name} x ${Math.round(length)}', "ISO 10642"));
    });

  static function washerDescriptor():ComponentDescriptor
    return descriptor(WASHER_ID, "Flat washer (ISO 7089)", [sizeSpec()], (size, _) -> Ok(part(WASHER_ID, [
      cylinder("disc", size.washerOuter, 0, size.washerThickness),
      cylinder("bore", size.washerInner, -1, size.washerThickness + 1),
      boolean("washer", "cut", "disc", "bore")
    ], 'ISO7089-${size.name}', 'Flat washer ${size.name}', "ISO 7089")));

  static function nutDescriptor():ComponentDescriptor
    return descriptor(NUT_ID, "Hex nut (ISO 4032)", [sizeSpec()], (size, _) -> Ok(part(NUT_ID, [
      hexagon("body", size.nutAcrossFlats, 0, size.nutHeight),
      cylinder("bore", size.tapDrill, -1, size.nutHeight + 1),
      boolean("nut", "cut", "body", "bore")
    ], 'ISO4032-${size.name}', 'Hex nut ${size.name}', "ISO 4032")));

  static function point(x:Float, y:Float):Value return List([Number(x, "length"), Number(y, "length")]);

  /** A hexagonal prism of the given width across its flats, over `[from, to]`. */
  static function hexagon(id:String, acrossFlats:Float, from:Float, to:Float):BlueprintFeature {
    final corner = acrossFlats / Math.sqrt(3);
    final points:Array<Value> = [
      for (i in 0...6) point(corner * Math.cos(i * Math.PI / 3), corner * Math.sin(i * Math.PI / 3))
    ];
    return BlueprintFeature(id, "extrude", [
      "points" => List(points),
      "height" => Number(to - from, "length"),
      "origin_z" => Number(from, "length")
    ]);
  }

  static function descriptor(id:String, label:String, specs:Array<InputSpec>,
      build:(StandardFastenerSize, Map<String, Value>) -> Result<Blueprint, String>):ComponentDescriptor
    return ComponentDescriptor({id: id, label: label, version: VERSION, sourceKind: Code}, specs, [],
      (resolved, _host) -> {
        final name = switch resolved.get("size") {
          case Text(value): value;
          default: "M5";
        };
        final size = sizeTable().get(name);
        if (size == null) return Err('No fastener size "$name" (expected: ${SIZES.join(", ")})');
        return build(size, resolved);
      });

  static function sizeSpec():InputSpec
    return InputSpec("size", "String", Text("M5"), null, ParameterHints([for (name in SIZES) name], null, null, false),
      "Thread size", false);

  static function part(id:String, features:Array<BlueprintFeature>, partNumber:String,
      description:String, standard:String):Blueprint {
    final facets = [
      BlueprintFacet("machinekit.purchasing", [
        "partNumber" => Text(partNumber),
        "designation" => Text(partNumber),
        "description" => Text(description),
        "policy" => Text("buy"),
        "standard" => Text(standard)
      ]),
      BlueprintFacet("materialkit.material", ["id" => Text("steel-s355")])
    ];
    final ports = [BlueprintPort.datum("seat", "machinekit.face", BlueprintPose.identity(), [])];
    return Blueprint(id, VERSION, Blueprint.featuresBody(features), ports, facets, []);
  }

  static function cylinder(id:String, diameter:Float, from:Float, to:Float):BlueprintFeature
    return BlueprintFeature(id, "cylinder", [
      "diameter" => Number(diameter, "length"),
      "from" => Number(from, "length"),
      "to" => Number(to, "length")
    ]);

  static function boolean(id:String, kind:String, first:String, second:String):BlueprintFeature
    return BlueprintFeature(id, kind, ["first" => Text(first), "second" => Text(second)]);
}
