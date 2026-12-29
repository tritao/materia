package materia.machine.document;

import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentPort;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.Connector;
import materia.machine.component.ConnectorRole;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.PortInterface;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import materia.machine.component.Procurement;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.expression.Value;

/**
 * ADR-006 Order of Work #5: Compatibility bridge wrapping any legacy MachineKit `ComponentType`
 * recipe (without modifying the ~240 existing recipes) into a neutral `ComponentDescriptor`.
 *
 * Maps `recipe.parameters()` -> `Array<InputSpec>`, and evaluates `recipe.create(values)` into
 * a deterministic, kernel-free `Blueprint` carrying connectors as `DatumFrame` ports, purchasing
 * and material metadata as typed `BlueprintFacet`s, and descriptor/identity metadata in
 * `BlueprintBody.FeatureGraph`. The body names the recipe rather than its geometry, so compiling one needs
 * `externalSolidProvider`.
 */
class RecipeBlueprintAdapter {
  /** The kind of the one feature in a wrapped recipe's body. */
  static inline final RECIPE_KIND = "machinekit.recipe";
  static inline final RAD_TO_DEG = 180.0 / Math.PI;
  static inline final DEG_TO_RAD = Math.PI / 180.0;

  /** Wrap a single legacy MachineKit `ComponentType` as a neutral ADR-006 `ComponentDescriptor`. */
  public static function wrap(recipe:ComponentType, ?version:String):ComponentDescriptor {
    final ver = version ?? '${recipe.generatorVersion}.0.0';
    final params = recipe.parameters();
    final specs = [for (p in params) parameterToInputSpec(p)];
    return ComponentDescriptor({id: recipe.id, label: recipe.label(), version: ver, sourceKind: Code}, specs, [],
      (resolved, _host) -> buildBlueprint(recipe, ver, resolved));
  }

  /** Wrap a batch of legacy `ComponentType` recipes into neutral `ComponentDescriptor`s. */
  public static function wrapAll(recipes:Array<ComponentType>):Array<ComponentDescriptor>
    return [for (recipe in recipes) wrap(recipe)];

  /**
   * Builds the solids of wrapped recipes for `BlueprintCompiler`, from `registry` or the built-in recipes. It answers
   * null for another feature kind and for a recipe the registry does not have.
   */
  public static function externalSolidProvider(?registry:ComponentRegistry):ExternalFeatureProvider {
    return (feature, inputs) -> {
      if (feature.kind != RECIPE_KIND) return null;
      final recipes = registry ?? MachineKitComponents.defaultRegistry();
      final recipeId = switch feature.fields.get("recipeId") {
        case Text(id): id;
        default: return null;
      };
      if (!recipes.has(recipeId)) return null;
      final recipe = recipes.byId(recipeId);
      final values = ComponentValues();
      for (param in recipe.parameters()) {
        switch decodeParameterValue(param, inputs.get(param.name)) {
          case Ok(value): values.set(param.name, value);
          case Err(message): throw Exception(message);
        }
      }
      return recipe.create(values).geometry(ComponentDetail.Preview);
    };
  }

  /** Convert one legacy `ComponentParameter` into a neutral ADR-006 `InputSpec`. */
  public static function parameterToInputSpec(param:ComponentParameter):InputSpec {
    final optional = param.type.match(Optional(_));
    final inner = unwrapOptional(param.type);
    final isRadAngle = inner.match(Angle) && param.unit == "rad";

    final baseType = switch inner {
      case Length: "quantity:length";
      case Angle: "quantity:angle";
      case Scalar: "Float";
      case Count: "Int";
      case Bool: "Bool";
      case Text, Choice(_), CatalogDesignation(_): "String";
      case Optional(_): "Any";
    };
    final hxonType = optional ? 'Null<$baseType>' : baseType;

    final unit:Null<String> = switch inner {
      case Length: param.unit ?? "mm";
      case Angle: "deg"; // Canonical HXON angle unit; radian recipes convert transparently on decode.
      default: param.unit;
    };

    final choices:Array<String> = switch inner {
      case Choice(options): options.copy();
      case CatalogDesignation(index): index.designations().copy();
      default: [];
    };
    final catalog = inner.match(CatalogDesignation(_));
    final minBound:Null<Float> = if (param.minimum == null) null else if (isRadAngle) param.minimum * RAD_TO_DEG
      else param.minimum;
    final maxBound:Null<Float> = if (param.maximum == null) null else if (isRadAngle) param.maximum * RAD_TO_DEG
      else param.maximum;
    final hints = ParameterHints(choices, minBound, maxBound, catalog);

    final defaultValue:Null<Value> = switch param.defaultValue {
      case Unset: optional ? Value.Nil : null;
      case Number(n):
        switch inner {
          case Length: Number(n, "length");
          case Angle: Number(isRadAngle ? n * RAD_TO_DEG : n, "angle");
          default: Number(n, "");
        }
      case Integer(i): Number(i, "");
      case Boolean(b): Boolean(b);
      case Token(s): Text(s);
    };

    final required = !optional && param.defaultValue.match(Unset);
    return InputSpec(param.name, hxonType, defaultValue, unit, hints, "", required);
  }

  /** Convert a MachineKit quaternion `AssemblyFrame` to a kernel-free orthonormal `BlueprintPose`. */
  public static function frameToBlueprintPose(frame:AssemblyFrame):BlueprintPose {
    final norm = Math.sqrt(frame.qx * frame.qx + frame.qy * frame.qy + frame.qz * frame.qz + frame.qw * frame.qw);
    if (!Math.isFinite(norm) || norm < 1e-12) {
      return BlueprintPose.translate(cleanZero(frame.x), cleanZero(frame.y), cleanZero(frame.z));
    }
    final x = frame.qx / norm;
    final y = frame.qy / norm;
    final z = frame.qz / norm;
    final w = frame.qw / norm;

    // Column 0 = local +X, Column 1 = local +Y, Column 2 = local +Z (matches AssemblyFrames.toRotationMatrix).
    final xx = cleanZero(1.0 - 2.0 * (y * y + z * z));
    final xy = cleanZero(2.0 * (x * y + z * w));
    final xz = cleanZero(2.0 * (x * z - y * w));
    final yx = cleanZero(2.0 * (x * y - z * w));
    final yy = cleanZero(1.0 - 2.0 * (x * x + z * z));
    final yz = cleanZero(2.0 * (y * z + x * w));
    final zx = cleanZero(2.0 * (x * z + y * w));
    final zy = cleanZero(2.0 * (y * z - x * w));
    final zz = cleanZero(1.0 - 2.0 * (x * x + y * y));

    return BlueprintPose(cleanZero(frame.x), cleanZero(frame.y), cleanZero(frame.z), xx, xy, xz, yx, yy, yz, zx,
      zy, zz);
  }

  static function buildBlueprint(recipe:ComponentType, version:String,
      resolved:Map<String, Value>):Result<Blueprint, String> {
    final params = recipe.parameters();
    final values = ComponentValues();
    final canonicalInputs = Map<String, Value>();

    for (p in params) {
      final raw = resolved.get(p.name);
      final decoded = try decodeParameterValue(p, raw);
      values.set(p.name, decoded);
      canonicalInputs.set(p.name, encodeComponentValue(p, decoded));
    }

    var component:MachineComponent;
    try {
      component = recipe.create(values);
    } catch (e:Exception) {
      return Err('Recipe "${recipe.id}" failed: ${e.message}');
    }

    final resolvedValues = recipe.resolve(values);
    final bom = component.bom;
    final partNumber = bom.partNumber;
    final valuesKey = recipe.key(resolvedValues);
    final bomKey = recipe.bomKey(resolvedValues);

    // Pure-data FeatureGraph body carrying deterministic recipe identity & resolved inputs (no CAD kernel call).
    final features:Array<BlueprintFeature> = [
      BlueprintFeature("recipe", RECIPE_KIND, [
        "recipeId" => Text(recipe.id),
        "generatorVersion" => Number(recipe.generatorVersion, ""),
        "designation" => Text(component.designation),
        "description" => Text(component.description),
        "partNumber" => Text(partNumber),
        "valuesKey" => Text(valuesKey),
        "bomKey" => Text(bomKey),
        "fingerprint" => Text(bom.fingerprint ?? ""),
        "material" => Text(component.materialSpec()),
        "inputs" => Record(canonicalInputs)
      ])
    ];

    final ports = buildPorts(component);
    final facets = buildFacets(recipe, component, bom, partNumber, bomKey);
    return Ok(Blueprint(recipe.id, version, Blueprint.featuresBody(features), ports, facets, []));
  }

  static function buildPorts(component:MachineComponent):Array<BlueprintPort> {
    final ports:Array<BlueprintPort> = [];
    final connectorByName = Map<String, Connector>();
    final usedNames = Map<String, Bool>();

    // Index service ports bound to specific connectors so we can enrich their metadata.
    final serviceByConnector = Map<String, ComponentPort>();
    for (servicePort in component.ports()) {
      if (servicePort.connector != null && !serviceByConnector.exists(servicePort.connector)) {
        serviceByConnector.set(servicePort.connector, servicePort);
      }
    }

    for (conn in component.connectors()) {
      connectorByName.set(conn.name, conn);
      usedNames.set(conn.name, true);
      final meta:Map<String, Value> = [
        "role" => Text(connectorRoleName(conn.role)),
        "source" => Text("machinekit.connector")
      ];
      final bound = serviceByConnector.get(conn.name);
      if (bound != null) attachServiceMetadata(meta, bound);
      ports.push(BlueprintPort.datum(conn.name, connectorPortKind(conn.role), frameToBlueprintPose(conn.frame), meta));
    }

    // Preserve any MachineKit service ports not already named identically to a connector.
    for (servicePort in component.ports()) {
      if (usedNames.exists(servicePort.name)) continue;
      usedNames.set(servicePort.name, true);
      final anchorConn = servicePort.connector == null ? null : connectorByName.get(servicePort.connector);
      final pose = anchorConn != null ? frameToBlueprintPose(anchorConn.frame) : BlueprintPose.identity();
      final meta:Map<String, Value> = ["source" => Text("machinekit.port")];
      attachServiceMetadata(meta, servicePort);
      ports.push(BlueprintPort.datum(servicePort.name, servicePortKind(servicePort.kind), pose, meta));
    }

    return ports;
  }

  static function buildFacets(recipe:ComponentType, component:MachineComponent,
      bom:materia.machine.component.BomItem, partNumber:String, bomKey:String):Array<BlueprintFacet> {
    final purchasingFields:Map<String, Value> = [
      "partNumber" => Text(partNumber),
      "designation" => Text(component.designation),
      "description" => Text(component.description),
      "recipeId" => Text(recipe.id),
      "bomKey" => Text(bomKey),
      "fingerprint" => Text(bom.fingerprint ?? "")
    ];

    final proc = bom.procurement;
    if (proc == null) {
      purchasingFields.set("policy", Text("unspecified"));
    } else {
      switch proc {
        case Make(process):
          purchasingFields.set("policy", Text("make"));
          purchasingFields.set("process", Text(process));
        case Buy(manufacturer, mpn, standard):
          purchasingFields.set("policy", Text("buy"));
          if (manufacturer != null) purchasingFields.set("manufacturer", Text(manufacturer));
          if (mpn != null) purchasingFields.set("mpn", Text(mpn));
          if (standard != null) purchasingFields.set("standard", Text(standard));
        case NotSupplied:
          purchasingFields.set("policy", Text("not-supplied"));
      }
    }

    if (bom.familyId != null) purchasingFields.set("familyId", Text(bom.familyId));
    if (bom.manufacturingVariant != null) purchasingFields.set("manufacturingVariant", Text(bom.manufacturingVariant));
    if (bom.manufacturingProcess != null) purchasingFields.set("manufacturingProcess", Text(bom.manufacturingProcess));
    if (bom.maturity != null) purchasingFields.set("maturity", Text(bom.maturity));
    if (bom.requirements != null && bom.requirements.length > 0) {
      final reqList:Array<Value> = [];
      for (req in bom.requirements) {
        final rec:Map<String, Value> = [
          "name" => Text(req.name),
          "unit" => Text(req.unit)
        ];
        if (req.min != null) rec.set("min", Text(req.min));
        if (req.max != null) rec.set("max", Text(req.max));
        if (req.nominal != null) rec.set("nominal", Text(req.nominal));
        reqList.push(Record(rec));
      }
      purchasingFields.set("requirements", List(reqList));
    }

    final materialFields:Map<String, Value> = [
      "id" => Text(component.materialId),
      "spec" => Text(component.materialSpec()),
      "editable" => Boolean(recipe.materialEditable),
      "conducts" => Boolean(component.conducts())
    ];

    final facets:Array<BlueprintFacet> = [
      BlueprintFacet("machinekit.purchasing", purchasingFields),
      BlueprintFacet("materialkit.material", materialFields)
    ];

    final engMeta = EngineeringMetadata.of(component);
    if (engMeta != null) {
      facets.push(BlueprintFacet("machinekit.engineering-metadata", [
        "ratingsBasis" => Text('${engMeta.ratingsBasis}'),
        "errorsBasis" => Text('${engMeta.errorsBasis}'),
        "source" => Text(engMeta.source)
      ]));
    }

    return facets;
  }

  static function decodeParameterValue(param:ComponentParameter, raw:Null<Value>):Result<ComponentValue, String> {
    final optional = param.type.match(Optional(_));
    final inner = unwrapOptional(param.type);
    final isRadAngle = inner.match(Angle) && param.unit == "rad";

    if (raw == null || raw.match(Nil)) {
      if (optional) return Ok(Unset);
      if (!param.defaultValue.match(Unset)) return Ok(param.defaultValue);
      return Err('Missing required input "${param.name}"');
    }

    return switch inner {
      case Length:
        switch raw {
          case Number(n, _): Ok(Number(n));
          default: Err('Input "${param.name}" expects a length number');
        }
      case Angle:
        switch raw {
          case Number(n, _): Ok(Number(isRadAngle ? n * DEG_TO_RAD : n));
          default: Err('Input "${param.name}" expects an angle number');
        }
      case Scalar:
        switch raw {
          case Number(n, _): Ok(Number(n));
          default: Err('Input "${param.name}" expects a numeric value');
        }
      case Count:
        switch raw {
          case Number(n, _): Ok(Integer(Math.round(n)));
          default: Err('Input "${param.name}" expects an integer count');
        }
      case Bool:
        switch raw {
          case Boolean(b): Ok(Boolean(b));
          default: Err('Input "${param.name}" expects a boolean');
        }
      case Text, Choice(_), CatalogDesignation(_):
        switch raw {
          case Text(s): Ok(Token(s));
          default: Err('Input "${param.name}" expects text');
        }
      case Optional(_):
        Err('Nested optional parameter "${param.name}" is unsupported');
    };
  }

  static function encodeComponentValue(param:ComponentParameter, value:ComponentValue):Value {
    final inner = unwrapOptional(param.type);
    final isRadAngle = inner.match(Angle) && param.unit == "rad";
    return switch value {
      case Unset: Value.Nil;
      case Boolean(b): Boolean(b);
      case Token(s): Text(s);
      case Integer(i): Number(i, "");
      case Number(n):
        switch inner {
          case Length: Number(n, "length");
          case Angle: Number(isRadAngle ? n * RAD_TO_DEG : n, "angle");
          default: Number(n, "");
        }
    };
  }

  static function attachServiceMetadata(meta:Map<String, Value>, port:ComponentPort):Void {
    meta.set("serviceKind", Text(servicePortKind(port.kind)));
    meta.set("serviceRole", Text(portRoleName(port.role)));
    meta.set("required", Boolean(port.required));
    switch port.iface {
      case PushIn(tubeOd):
        meta.set("interfaceKind", Text("push-in"));
        meta.set("tubeOd", Number(tubeOd, "length"));
      case Thread(designation):
        meta.set("interfaceKind", Text("thread"));
        meta.set("thread", Text(designation));
      case Plug(designation, pins):
        meta.set("interfaceKind", Text("plug"));
        meta.set("plug", Text(designation));
        meta.set("pins", Number(pins, ""));
      case Coupling(key, channel):
        meta.set("interfaceKind", Text("coupling"));
        meta.set("coupling", Text(key));
        meta.set("channel", Number(channel, ""));
      case Unspecified:
        meta.set("interfaceKind", Text("unspecified"));
    }
  }

  static function unwrapOptional(type:ComponentParameterType):ComponentParameterType {
    return switch type {
      case Optional(inner): inner;
      default: type;
    };
  }

  static function connectorPortKind(role:ConnectorRole):String {
    return switch role {
      case Axis: "machinekit.axis";
      case Face: "machinekit.face";
      case Mount: "machinekit.mount";
      case Shaft: "machinekit.shaft";
      case Pitch: "machinekit.pitch";
      case Terminal: "machinekit.terminal";
      case Sensing: "machinekit.sensing";
    };
  }

  static function connectorRoleName(role:ConnectorRole):String {
    return switch role {
      case Axis: "axis";
      case Face: "face";
      case Mount: "mount";
      case Shaft: "shaft";
      case Pitch: "pitch";
      case Terminal: "terminal";
      case Sensing: "sensing";
    };
  }

  static function servicePortKind(kind:PortKind):String {
    return switch kind {
      case Pneumatic: "machinekit.pneumatic";
      case Vacuum: "machinekit.vacuum";
      case ElectricalPower: "machinekit.electrical.power";
      case Signal: "machinekit.electrical.signal";
      case Gas: "machinekit.gas";
      case Wire: "machinekit.wire";
      case Hydraulic: "machinekit.hydraulic";
      case ScrewFeed: "machinekit.screw-feed";
    };
  }

  static function portRoleName(role:PortRole):String {
    return switch role {
      case Supply: "supply";
      case Consumer: "consumer";
      case Passive: "passive";
    };
  }

  static function cleanZero(v:Float):Float return Math.abs(v) < 1e-12 ? 0.0 : v;
}
