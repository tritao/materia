package materia.cad.parametric;

import CadKit;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DocumentCodecError.DocumentCodecErrors;
import materia.cad.parametric.SolidFeatureRecord.SolidFingerprintRecord;
import materia.cad.parametric.TypedProperty;
import materia.project.JsonText;
import std.Int64;
import std.Result;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.MessagePack;

/** Binary MessagePack envelope for a versioned `cadkit.document` payload. */
@:wire typedef DocumentWireEnvelope = {
  @:id(1) var format:String;
  @:id(2) var version:Int;
  @:id(3) var json:String;
}

/** Versioned JSON persistence for the Haxeon parametric document layer. */
class DocumentCodec {
  public static inline final FORMAT:String = "cadkit.document";
  public static inline final VERSION:Int = 19;

  public static function encode(document:Document, ?registry:FeatureTypeRegistry):String
    return Json.print(JsonValue.Object(record(document, registry)));

  /** Encode `document` as a typed `@:wire` MessagePack binary payload. */
  public static function encodeBytes(document:Document, ?registry:FeatureTypeRegistry):Bytes {
    final envelope:DocumentWireEnvelope = {format: FORMAT, version: VERSION, json: encode(document, registry)};
    return MessagePack.encode(envelope);
  }

  /** Decode a binary `@:wire` MessagePack document payload without throwing. */
  public static function tryDecodeBytes(bytes:Bytes, clone:Bool = false,
      evaluate:Bool = true, ?configure:(Document) -> Void,
      ?registry:FeatureTypeRegistry):Result<Document, DocumentCodecError> {
    final envelope:DocumentWireEnvelope = switch MessagePack.decode<DocumentWireEnvelope>(bytes) {
      case Ok(value): value;
      case Err(error): return Err(InvalidStructure('invalid document MessagePack payload: $error'));
    };
    if (envelope.format != FORMAT) return Err(UnsupportedFormat(envelope.format));
    if (envelope.version != VERSION) return Err(UnsupportedVersion(envelope.version, VERSION));
    return tryDecode(envelope.json, clone, evaluate, configure, registry);
  }

  /** Decode a binary `@:wire` MessagePack document payload, throwing `ParametricError` on failure. */
  public static function decodeBytes(bytes:Bytes, clone:Bool = false, evaluate:Bool = true,
      ?configure:(Document) -> Void, ?registry:FeatureTypeRegistry):Document
    return unwrapDecode(tryDecodeBytes(bytes, clone, evaluate, configure, registry));

  /** JSON `text` as plain values, for a caller that reads a record of its own shape; prefer `parseJsonValue`. */
  public static function parseJson(text:String):Null<Any> return fromJson(parseJsonValue(text));

  public static function parseJsonValue(text:String):JsonValue return switch Json.parse(text) {
    case Ok(value): value;
    case Err(error): throw ParametricError('invalid JSON: $error');
  };

  public static function parseJsonObject(text:String):JsonObject {
    final obj = parseJsonValue(text).asObject();
    if (obj == null) throw ParametricError("JSON payload must be an object");
    return obj;
  }

  /** Serialize a decoded JSON wire value directly via `Json.print`. */
  public static function wireText(raw:JsonValue):String return Json.print(raw);

  /** Serialize a decoded JSON wire object directly via `Json.print`. */
  public static function wireObjectText(raw:JsonObject):String return Json.print(JsonValue.Object(raw));

  public static function toJsonValue(value:Null<Any>):JsonValue
    return orderWireEnvelopes(materia.project.CanonicalJson.toJsonValue(value));

  static function orderWireEnvelopes(value:JsonValue):JsonValue return switch value {
    case List(items):
      JsonValue.List([for (item in items) orderWireEnvelopes(item)]);
    case Object(obj):
      if (obj.length == 3 && obj.has("format") && obj.has("version") && obj.has("value")) {
        final fmt = obj.field("format");
        final ver = obj.field("version");
        final val = obj.field("value");
        JsonValue.Object(JsonObject.of([
          JsonField("format", orderWireEnvelopes(fmt ?? JsonValue.Null)),
          JsonField("version", orderWireEnvelopes(ver ?? JsonValue.Null)),
          JsonField("value", orderWireEnvelopes(val ?? JsonValue.Null))
        ]));
      } else {
        JsonValue.Object(JsonObject.of([for (entry in obj)
          JsonField(entry.name, orderWireEnvelopes(entry.value))]));
      }
    case _:
      value;
  };

  public static function fromJson(value:JsonValue):Null<Any>
    return materia.project.CanonicalJson.fromJson(value);

  /**
   * `document` as the JSON object `encode` writes. Its identity is `materia.project.CanonicalJson.digest` of this value,
   * which does not depend on how a JSON writer orders or spells it.
   */
  public static function record(document:Document, ?registry:FeatureTypeRegistry):JsonObject {
    final encodedFeatures:Array<JsonValue> = [];
    for (index in 0...document.featureCount()) {
      final feature = document.featureAt(index);
      final fields = encodeFeatureFields(feature, registry);
      fields.push(JsonField("active", JsonValue.Bool(feature.active)));
      if (feature.label != "") fields.push(JsonField("label", JsonValue.Text(feature.label)));
      if (feature.group != "") fields.push(JsonField("group", JsonValue.Text(feature.group)));
      if (feature.name != "") fields.push(JsonField("name", JsonValue.Text(feature.name)));
      encodedFeatures.push(JsonValue.Object(JsonObject.of(fields)));
    }
    final encodedParameters:Array<JsonValue> = [];
    for (parameter in document.namedParameters()) {
      final bindings:Array<JsonValue> = [];
      for (binding in parameter.bindings()) {
        bindings.push(JsonValue.Object(JsonObject.of([
          JsonField("feature", JsonValue.Integer(Int64.ofInt(binding.ownerFeature().id.toInt()))),
          JsonField("parameter", JsonValue.Text(binding.name))
        ])));
      }
      final paramFields:Array<JsonField> = [
        JsonField("name", JsonValue.Text(parameter.name)),
        JsonField("value", JsonValue.Number(parameter.valueIn(parameter.unit))),
        JsonField("kind", JsonValue.Text(parameter.kind)),
        JsonField("unit", JsonValue.Text(parameter.unit)),
        JsonField("expression",
          parameter.expression == null ? JsonValue.Null : JsonValue.Text(parameter.expression.source)),
        JsonField("bindings", JsonValue.List(bindings))
      ];
      // Role metadata only when it says something: editable is the default, an expression is always derived.
      if (parameter.expression == null
        && parameter.role != ParameterRole.Editable) {
        paramFields.push(JsonField("role",
          JsonValue.Text(parameter.role)));
      }
      if (parameter.basis != "") paramFields.push(JsonField("basis", JsonValue.Text(parameter.basis)));
      if (parameter.note != "") paramFields.push(JsonField("note", JsonValue.Text(parameter.note)));
      encodedParameters.push(JsonValue.Object(JsonObject.of(paramFields)));
    }
    final encodedElements:Array<JsonValue> = [];
    for (element in document.allElements()) {
      final placement = JsonValue.Object(encodePlacement(element.localPlacement));
      final parent = element.placementParent == null ? JsonValue.Null
        : JsonValue.Object(encodeElementReference(element.placementParent));
      final properties = JsonValue.List(encodeProperties(element.properties()));
      if (element.kind == "geometry") {
        final geometry = element.output
          ?? throw ParametricError("geometry element has no output: " + element.id.value);
        encodedElements.push(JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(element.id.value)),
          JsonField("name", JsonValue.Text(element.name)),
          JsonField("kind", JsonValue.Text(element.kind)),
          JsonField("output", JsonValue.Integer(Int64.ofInt(geometry.id.toInt()))),
          JsonField("placement", placement),
          JsonField("parent", parent),
          JsonField("properties", properties)
        ])));
      } else if (element is InstanceElement) {
        final overrides:Array<JsonValue> = [];
        for (name in element.overrideNames()) {
          overrides.push(JsonValue.Object(JsonObject.of([
            JsonField("name", JsonValue.Text(name)),
            JsonField("value", toJsonValue(element.typedOverrideValue(name)))
          ])));
        }
        encodedElements.push(JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(element.id.value)),
          JsonField("name", JsonValue.Text(element.name)),
          JsonField("kind", JsonValue.Text(element.kind)),
          JsonField("definition", JsonValue.Text(element.definitionId.value)),
          JsonField("overrides", JsonValue.List(overrides)),
          JsonField("placement", placement),
          JsonField("parent", parent),
          JsonField("properties", properties)
        ])));
      } else if (element is LevelElement) {
        encodedElements.push(JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(element.id.value)),
          JsonField("name", JsonValue.Text(element.name)),
          JsonField("kind", JsonValue.Text(element.kind)),
          JsonField("elevation", JsonValue.Number(element.elevation)),
          JsonField("offset", JsonValue.Number(element.offset)),
          JsonField("relativeTo",
            element.relativeTo == null ? JsonValue.Null : JsonValue.Object(encodeElementReference(element.relativeTo))),
          JsonField("placement", placement),
          JsonField("parent", parent),
          JsonField("properties", properties)
        ])));
      } else if (element is ReferencePlaneElement) {
        encodedElements.push(JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(element.id.value)),
          JsonField("name", JsonValue.Text(element.name)),
          JsonField("kind", JsonValue.Text(element.kind)),
          JsonField("plane", JsonValue.Object(JsonObject.of([
            JsonField("origin", JsonValue.Object(encodeVector(element.plane.origin))),
            JsonField("xDirection", JsonValue.Object(encodeVector(element.plane.xDirection))),
            JsonField("normal", JsonValue.Object(encodeVector(element.plane.normal)))
          ]))),
          JsonField("placement", placement),
          JsonField("parent", parent),
          JsonField("properties", properties)
        ])));
      } else if (element.kind == ElementKind.Object) {
        encodedElements.push(JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(element.id.value)),
          JsonField("name", JsonValue.Text(element.name)),
          JsonField("kind", JsonValue.Text(element.kind)),
          JsonField("placement", placement),
          JsonField("parent", parent),
          JsonField("properties", properties)
        ])));
      } else {
        throw ParametricError("unsupported structural element kind: " + element.kind);
      }
    }
    final encodedDefinitions:Array<JsonValue> = [];
    for (definition in document.allDefinitions()) {
      final inputs:Array<JsonValue> = [];
      for (input in definition.inputs()) {
        inputs.push(JsonValue.Object(JsonObject.of([
          JsonField("name", JsonValue.Text(input.name)),
          JsonField("kind", JsonValue.Text(input.kind)),
          JsonField("unit", JsonValue.Text(input.unit)),
          JsonField("value", toJsonValue(input.authoredValue())),
          JsonField("allowedValues", input.allowedValues == null ? JsonValue.Null
            : JsonValue.List([for (allowed in input.allowedValues) JsonValue.Text(allowed)])),
          JsonField("editedByUser", JsonValue.Bool(input.editedByUser))
        ])));
      }
      final outputs:Array<JsonValue> = [];
      for (output in definition.outputs()) {
        outputs.push(JsonValue.Object(JsonObject.of([
          JsonField("name", JsonValue.Text(output.name)),
          JsonField("purpose", JsonValue.Text(output.purpose))
        ])));
      }
      var subgraph:JsonValue = JsonValue.Null;
      final graphPayload = definition.subgraph;
      if (graphPayload != null) {
        final inputBindings:Array<JsonValue> = [];
        for (input in definition.inputs()) {
          inputBindings.push(JsonValue.Object(JsonObject.of([
            JsonField("input", JsonValue.Text(input.name)),
            JsonField("parameter", JsonValue.Text(graphPayload.parameterName(input.name)))
          ])));
        }
        final outputFeatures:Array<JsonValue> = [];
        for (output in definition.outputs()) {
          outputFeatures.push(JsonValue.Object(JsonObject.of([
            JsonField("output", JsonValue.Text(output.name)),
            JsonField("feature", JsonValue.Integer(Int64.ofInt(graphPayload.featureId(output.name))))
          ])));
        }
        subgraph = JsonValue.Object(JsonObject.of([
          JsonField("graph", JsonValue.Text(graphPayload.graph)),
          JsonField("inputBindings", JsonValue.List(inputBindings)),
          JsonField("outputFeatures", JsonValue.List(outputFeatures))
        ]));
      }
      encodedDefinitions.push(JsonValue.Object(JsonObject.of([
        JsonField("id", JsonValue.Text(definition.id.value)),
        JsonField("name", JsonValue.Text(definition.name)),
        JsonField("recipe", JsonValue.Text(definition.recipe)),
        JsonField("revision", JsonValue.Integer(Int64.ofInt(definition.revision))),
        JsonField("inputs", JsonValue.List(inputs)),
        JsonField("outputs", JsonValue.List(outputs)),
        JsonField("subgraph", subgraph),
        JsonField("properties", JsonValue.List(encodeProperties(definition.properties())))
      ])));
    }
    final output = document.outputFeatureOrNull();
    final encodedRelationships:Array<JsonValue> = [];
    for (relationship in document.allRelationships()) {
      encodedRelationships.push(JsonValue.Object(JsonObject.of([
        JsonField("id", JsonValue.Text(relationship.id.value)),
        JsonField("type", JsonValue.Text(relationship.typeName)),
        JsonField("source", JsonValue.Object(encodeElementReference(relationship.source))),
        JsonField("target", JsonValue.Object(encodeElementReference(relationship.target))),
        JsonField("properties", JsonValue.List(encodeProperties(relationship.properties())))
      ])));
    }
    return JsonObject.of([
      JsonField("format", JsonValue.Text(FORMAT)),
      JsonField("version", JsonValue.Integer(Int64.ofInt(VERSION))),
      JsonField("lengthUnit", JsonValue.Text(document.lengthUnit)),
      JsonField("documentId", JsonValue.Text(document.id.value)),
      JsonField("implicitOutput", JsonValue.Bool(document.implicitOutputEnabled)),
      JsonField("features", JsonValue.List(encodedFeatures)),
      JsonField("parameters", JsonValue.List(encodedParameters)),
      JsonField("definitions", JsonValue.List(encodedDefinitions)),
      JsonField("elements", JsonValue.List(encodedElements)),
      JsonField("relationships", JsonValue.List(encodedRelationships)),
      JsonField("output", output == null ? JsonValue.Null : JsonValue.Integer(Int64.ofInt(output.id.toInt())))
    ]);
  }

  /** The recipes of a document's definitions evaluated through the registry (not subgraphs), so a host can provide them before decoding. */
  public static function definitionRecipes(text:String):Array<String> {
    final root = JsonText.parse(text, "document").asObject();
    if (root == null) throw ParametricError("document root must be an object");
    final records = requiredList(root, "definitions");
    final recipes:Array<String> = [];
    for (recordValue in records) {
      final record = recordValue.asObject();
      if (record == null) throw ParametricError("document definition must be an object");
      final sub = record.field("subgraph");
      if (sub != null && sub != JsonValue.Null) continue;
      final recipe = stringField(record, "recipe");
      if (!recipes.contains(recipe)) recipes.push(recipe);
    }
    return recipes;
  }

  /** `configure` runs on the new, still empty document, so a host can bind its evaluators before evaluation. */
  public static function decode(text:String, clone:Bool = false, evaluate:Bool = true,
      ?configure:(Document) -> Void, ?registry:FeatureTypeRegistry):Document
    return unwrapDecode(tryDecode(text, clone, evaluate, configure, registry));

  private static function unwrapDecode(result:Result<Document, DocumentCodecError>):Document
    return switch result {
      case Ok(document): document;
      case Err(InvalidJson(reason)): throw ParametricError('invalid document JSON: $reason');
      case Err(error): throw ParametricError("document decode failed: " + DocumentCodecErrors.format(error));
    };

  /** Non-throwing variant of `decode`, returning a typed `DocumentCodecError` on failure. */
  public static function tryDecode(text:String, clone:Bool = false,
      evaluate:Bool = true, ?configure:(Document) -> Void,
      ?registry:FeatureTypeRegistry):Result<Document, DocumentCodecError> {
    AssemblyMemberEvaluator.register();
    final root = switch Json.parse(text) {
      case Ok(value): value.asObject();
      case Err(error): return Err(InvalidJson('$error'));
    };
    var document:Null<Document> = null;
    try {
      if (root == null) return Err(InvalidStructure("document root must be an object"));
      final format = stringField(root, "format");
      if (format != FORMAT) return Err(UnsupportedFormat(format));
      final version = intField(root, "version");
      if (version != VERSION) return Err(UnsupportedVersion(version, VERSION));
      final implicitOutput = optionalBool(root, "implicitOutput", true);
      final lengthUnit = stringField(root, "lengthUnit");

      final records = requiredList(root, "features");
      final sourceDocumentId = optionalString(root, "documentId");
      final targetDocument:Document = clone ? Document(null, implicitOutput,
        lengthUnit) : Document(DocumentId(stringField(root, "documentId")),
        implicitOutput,
        lengthUnit);
      document = targetDocument;
      if (configure != null) configure(targetDocument);
      final decodeElementReferenceInDocument = (value:JsonValue) -> {
        final reference = decodeElementReference(value);
        if (clone
          && sourceDocumentId != null
          && reference.documentId.value == sourceDocumentId) {
          return ElementReference(targetDocument.id,
            reference.elementId);
        }
        return reference;
      };
      final remapDocumentId = (value:String) -> {
        return clone && sourceDocumentId != null && value == sourceDocumentId ? targetDocument.id.value : value;
      };
      final pendingReferences:Array<{feature:Feature, references:Array<JsonValue>}> = [];
      for (recordValue in records) {
        final record = recordValue.asObject();
        if (record == null) throw ParametricError("document feature must be an object");
        final featureId = intField(record, "id");
        final featureType = stringField(record, "type");
        final codec = FeatureTypeRegistry.resolveOrDefault(featureType, registry);
        if (codec == null) throw ParametricError("unsupported feature type: " + featureType);
        final feature = document.add(codec.decode(requiredObject(record, "data"),
          FeatureCodecContext(document, remapDocumentId)));
        if (feature.serializationType() != featureType)
          throw ParametricError('registered feature decoded as ${feature.serializationType()}, not $featureType');

        if (feature.id.toInt() != featureId) throw ParametricError("feature IDs must be contiguous and ordered");
        if (!optionalBool(record, "active", true)) feature.restoreActive(false);
        final savedLabel = optionalString(record, "label");
        if (savedLabel != null) feature.label = savedLabel;
        final savedGroup = optionalString(record, "group");
        if (savedGroup != null) feature.group = savedGroup;
        final savedName = optionalString(record, "name");
        if (savedName != null) document.nameFeature(feature, savedName);
        final rawReferences = requiredList(record, "references");
        pendingReferences.push({feature: feature, references: rawReferences});
      }

      for (pending in pendingReferences) {
        for (reference in pending.references) decodeReference(pending.feature, reference);
      }

      final rawParameterRecords = optionalList(root, "parameters");
      for (recordValue in rawParameterRecords) {
        final record = recordValue.asObject();
        if (record == null) throw ParametricError("document parameter must be an object");
        final rawKind = record.field("kind");
        if (rawKind == null || rawKind == JsonValue.Null) {
          document.defineParameter(stringField(record, "name"),
            numberField(record, "value"));
        }
        else {
          document.defineTypedParameter(stringField(record, "name"),
            numberField(record, "value"),
            stringField(record, "kind"),
            stringField(record, "unit"));
        }
      }
      for (recordValue in rawParameterRecords) {
        final record = recordValue.asObject();
        if (record == null) continue;
        final rawExpression = record.field("expression");
        if (rawExpression != null && rawExpression != JsonValue.Null) {
          final expr = rawExpression.asText();
          if (expr == null) throw ParametricError("document field is not a string: expression");
          document.installExpression(stringField(record, "name"), expr);
        }
      }
      for (recordValue in rawParameterRecords) {
        final record = recordValue.asObject();
        if (record == null) continue;
        final role = optionalString(record, "role");
        final basis = optionalString(record, "basis");
        final note = optionalString(record, "note");
        if (role != null || basis != null || note != null) {
          final described = document.parameter(stringField(record, "name"));
          described.describe(role ?? described.role, basis ?? "",
            note ?? "");
        }
      }
      for (recordValue in rawParameterRecords) {
        final record = recordValue.asObject();
        if (record == null) continue;
        final named = document.parameter(stringField(record, "name"));
        final bindings = requiredList(record, "bindings");
        for (bindingValue in bindings) {
          final binding = bindingValue.asObject();
          if (binding == null) throw ParametricError("document binding must be an object");
          final feature = requiredFeature(document, intField(binding, "feature"));
          named.bind(feature.parameter(stringField(binding, "parameter")));
        }
      }
      final rawOutput = root.field("output");
      if (rawOutput != null && rawOutput != JsonValue.Null) {
        final outNum = rawOutput.asNumber();
        if (outNum == null) throw ParametricError("document field is not an integer: output");
        document.setOutput(requiredFeature(document, integerValue(outNum, "output")));
      }
      final definitionRecords = requiredList(root, "definitions");
      for (definitionValue in definitionRecords) {
        final definitionRecord = definitionValue.asObject();
        if (definitionRecord == null) throw ParametricError("document definition must be an object");
        final inputRecords = requiredList(definitionRecord, "inputs");
        final inputs:Array<DefinitionInput> = [];
        for (inputValue in inputRecords) {
          final inputRecord = inputValue.asObject();
          if (inputRecord == null) throw ParametricError("document definition input must be an object");
          final kind = stringField(inputRecord, "kind");
          final value = DefinitionValue.fromJson(requiredField(inputRecord, "value"));
          final rawAllowed = inputRecord.field("allowedValues");
          var allowed:Null<Array<String>> = null;
          if (rawAllowed != null && rawAllowed != JsonValue.Null) {
            final allowedList = rawAllowed.asList();
            if (allowedList == null) throw ParametricError("document allowedValues is not an array");
            allowed = [for (a in allowedList) a.asText() ?? ""];
          }
          inputs.push(DefinitionInput(stringField(inputRecord, "name"),
            kind,
            stringField(inputRecord, "unit"),
            value,
            allowed,
            optionalBool(inputRecord, "editedByUser", false)));
        }
        final outputRecords = requiredList(definitionRecord, "outputs");
        final outputs:Array<DefinitionOutput> = [];
        for (outputValue in outputRecords) {
          final outputRecord = outputValue.asObject();
          if (outputRecord == null) throw ParametricError("document definition output must be an object");
          final purpose = stringField(outputRecord, "purpose");
          outputs.push(DefinitionOutput(stringField(outputRecord, "name"), purpose));
        }
        var subgraph:Null<DefinitionSubgraph> = null;
        final rawSubgraphValue = definitionRecord.field("subgraph");
        if (rawSubgraphValue != null && rawSubgraphValue != JsonValue.Null) {
          final rawSubgraph = rawSubgraphValue.asObject();
          if (rawSubgraph == null) throw ParametricError("document subgraph must be an object");
          final inputBindings = Map<String, String>();
          for (bindingValue in requiredList(rawSubgraph, "inputBindings")) {
            final binding = bindingValue.asObject();
            if (binding == null) throw ParametricError("document subgraph input binding must be an object");
            final inputName = stringField(binding, "input");
            if (inputBindings.exists(inputName)) {
              throw ParametricError("duplicate subgraph input binding: "
                + inputName);
            }
            inputBindings.set(inputName, stringField(binding, "parameter"));
          }
          final outputFeatures = Map<String, Int>();
          for (outputValue in requiredList(rawSubgraph, "outputFeatures")) {
            final output = outputValue.asObject();
            if (output == null) throw ParametricError("document subgraph output binding must be an object");
            final outputName = stringField(output, "output");
            if (outputFeatures.exists(outputName)) {
              throw ParametricError("duplicate subgraph output binding: "
                + outputName);
            }
            outputFeatures.set(outputName, intField(output, "feature"));
          }
          subgraph = DefinitionSubgraph(stringField(rawSubgraph, "graph"), inputBindings, outputFeatures);
        }
        final definition = document.installDefinition(DefinitionId(stringField(definitionRecord, "id")),
          stringField(definitionRecord, "name"),
          stringField(definitionRecord, "recipe"),
          inputs,
          outputs,
          subgraph);
        definition.restoreRevision(intField(definitionRecord, "revision"));
        for (propertyRecord in optionalPropertyRecords(definitionRecord)) {
          final property = decodeTypedProperty(propertyRecord, remapDocumentId);
          definition.restoreProperty(property.name, property);
        }
      }
      final elementRecords = requiredList(root, "elements");
      for (elementValue in elementRecords) {
        final elementRecord = elementValue.asObject();
        if (elementRecord == null) throw ParametricError("document element must be an object");
        final kind = stringField(elementRecord, "kind");
        final eid = ElementId(stringField(elementRecord, "id"));
        final ename = stringField(elementRecord, "name");
        if (kind == "geometry") {
          document.installElement(ename,
            requiredFeature(document, intField(elementRecord, "output")),
            eid);
        }
        else if (kind == "instance") {
          final overrideRecords = requiredList(elementRecord, "overrides");
          final overrides = Map<String, JsonValue>();
          for (overrideValue in overrideRecords) {
            final overrideRecord = overrideValue.asObject();
            if (overrideRecord == null) throw ParametricError("document override must be an object");
            overrides.set(stringField(overrideRecord, "name"), requiredField(overrideRecord, "value"));
          }
          document.installInstance(ename, eid, DefinitionId(stringField(elementRecord, "definition")), overrides);
        } else if (kind == "level") {
          final relative = elementRecord.field("relativeTo");
          document.installLevel(ename,
            eid,
            numberField(elementRecord, "elevation"),
            numberField(elementRecord, "offset"),
            relative == null || relative == JsonValue.Null ? null : decodeElementReferenceInDocument(relative));
        } else if (kind == "reference-plane") {
          final p = requiredObject(elementRecord, "plane");
          document.installReferencePlane(ename,
            eid,
            Plane(decodeVector(requiredField(p, "origin")),
            decodeVector(requiredField(p, "xDirection")),
            decodeVector(requiredField(p, "normal"))));
        } else if (kind == ElementKind.Object) {
          document.installObject(ename, eid);
        } else {
          throw ParametricError("unsupported element kind: " + kind);
        }
      }
      for (elementValue in elementRecords) {
        final elementRecord = elementValue.asObject();
        if (elementRecord == null) continue;
        final loaded = document.element(ElementId(stringField(elementRecord, "id")));
        final rawParent = elementRecord.field("parent");
        document.restoreElementPlacement(loaded,
          decodePlacement(requiredField(elementRecord, "placement")),
          rawParent == null || rawParent == JsonValue.Null ? null : decodeElementReferenceInDocument(rawParent));
        for (propertyRecord in optionalPropertyRecords(elementRecord)) {
          final property = decodeTypedProperty(propertyRecord, remapDocumentId);
          loaded.restoreProperty(property.name, property);
        }
        document.worldPlacement(loaded);
      }
      final rawRelationshipValue = root.field("relationships");
      var relationshipRecords:Array<JsonValue> = [];
      if (rawRelationshipValue != null && rawRelationshipValue != JsonValue.Null) {
        final relList = rawRelationshipValue.asList();
        if (relList == null) throw ParametricError("document relationships field is not an array");
        relationshipRecords = relList;
      }
      for (relationshipValue in relationshipRecords) {
        final relationshipRecord = relationshipValue.asObject();
        if (relationshipRecord == null) throw ParametricError("document relationship must be an object");
        final relationship = document.installRelationship(RelationshipId(stringField(relationshipRecord, "id")),
          stringField(relationshipRecord, "type"),
          decodeElementReferenceInDocument(requiredField(relationshipRecord, "source")),
          decodeElementReferenceInDocument(requiredField(relationshipRecord, "target")));
        for (propertyRecord in optionalPropertyRecords(relationshipRecord)) {
          final property = decodeTypedProperty(propertyRecord, remapDocumentId);
          relationship.restoreProperty(property.name, property);
        }
      }
      document.validatePersistentReferences();

      if (evaluate) {
        switch document.tryRecompute() {
          case Ok(_):
          case Err(FeatureFailed(error)):
            document.close();
            return Err(RecomputeFailed(error));
          case Err(Cancelled(error)):
            document.close();
            return Err(Cancelled(error));
          case Err(InvalidDocument(error)):
            document.close();
            return Err(InvalidStructure(error.message));
          case Err(ObserverFailed(error)):
            document.close();
            return Err(InvalidStructure(error.message));
        }
      }
      return Ok(document);
    } catch (error:Exception) {
      document?.close();
      return Err(InvalidStructure(error.message));
    }
  }

  private static function encodeFeatureFields(feature:Feature, ?registry:FeatureTypeRegistry):Array<JsonField> {
    final featureType = feature.serializationType();
    // Every feature type is saved by its registered codec; the references it keeps itself are not saved again.
    final registered = FeatureTypeRegistry.resolveOrDefault(featureType, registry);
    if (registered == null) throw ParametricError("unsupported feature type: " + featureType);
    final excluded = registered.ownedReferences(feature);

    final references:Array<JsonValue> = [];
    for (index in 0...feature.topologyReferenceCount()) {
      final reference = feature.topologyReferenceAt(index);
      if (reference.state != ReferenceState.Closed && !containsReference(excluded,
        reference)) {
        references.push(JsonValue.Object(encodeReference(reference)));
      }
    }

    final doc = feature.document;
    if (doc == null) throw ParametricError("registered feature is not attached: " + featureType);
    return [
      JsonField("id", JsonValue.Integer(Int64.ofInt(feature.id.toInt()))),
      JsonField("type", JsonValue.Text(featureType)),
      JsonField("data", JsonValue.Object(registered.encode(feature, FeatureCodecContext(doc)))),
      JsonField("references", JsonValue.List(references))
    ];
  }

  private static function encodeElementReference(value:ElementReference):JsonObject
    return JsonObject.of([
      JsonField("document", JsonValue.Text(value.documentId.value)),
      JsonField("element", JsonValue.Text(value.elementId.value))
    ]);

  private static function decodeElementReference(value:JsonValue):ElementReference {
    final obj = value.asObject();
    if (obj == null) throw ParametricError("document element reference must be an object");
    return ElementReference(DocumentId(stringField(obj, "document")),
      ElementId(stringField(obj, "element")));
  }

  private static function encodePlacement(value:Placement):JsonObject {
    final p = value.location.plane;
    return JsonObject.of([
      JsonField("origin", JsonValue.Object(encodeVector(p.origin))),
      JsonField("xDirection", JsonValue.Object(encodeVector(p.xDirection))),
      JsonField("normal", JsonValue.Object(encodeVector(p.normal)))
    ]);
  }

  private static function decodePlacement(value:JsonValue):Placement {
    final obj = value.asObject();
    if (obj == null) throw ParametricError("document placement must be an object");
    return Placement(Plane(decodeVector(requiredField(obj, "origin")),
      decodeVector(requiredField(obj, "xDirection")),
      decodeVector(requiredField(obj, "normal"))));
  }

  private static function encodeProperties(values:Array<TypedProperty>):Array<JsonValue> {
    final result:Array<JsonValue> = [];
    for (property in values) {
      final encoded:JsonValue = if (property.value is PersistentReference) {
        final reference = property.value;
        JsonValue.Object(JsonObject.of([
          JsonField("document", JsonValue.Text(reference.documentId)),
          JsonField("targetType", JsonValue.Text(reference.targetType)),
          JsonField("targetId", JsonValue.Text(reference.targetId))
        ]));
      } else if ((property.value is Placement)) {
        JsonValue.Object(encodePlacement(property.value));
      } else {
        toJsonValue(property.value);
      };
      result.push(JsonValue.Object(JsonObject.of([
        JsonField("name", JsonValue.Text(property.name)),
        JsonField("type", JsonValue.Text(property.type)),
        JsonField("unit", property.unit == null ? JsonValue.Null : JsonValue.Text(property.unit)),
        JsonField("tokenDomain",
          property.tokenDomain == null ? JsonValue.Null : JsonValue.Text(property.tokenDomain)),
        JsonField("metadata", toJsonValue(property.metadata)),
        JsonField("value", encoded)
      ])));
    }
    return result;
  }

  private static function optionalPropertyRecords(record:JsonObject):Array<JsonObject> {
    final raw = record.field("properties");
    if (raw == null || raw == JsonValue.Null) return [];
    final list = raw.asList();
    if (list == null) throw ParametricError("document properties field is not an array");
    final result:Array<JsonObject> = [];
    for (item in list) {
      final obj = item.asObject();
      if (obj == null) throw ParametricError("document property record must be an object");
      result.push(obj);
    }
    return result;
  }

  private static function decodeTypedProperty(record:JsonObject, remapDocumentId:(String) -> String):TypedProperty {
    final name = stringField(record, "name");
    final type = stringField(record, "type");
    final unit = optionalString(record, "unit");
    final tokenDomain = optionalString(record, "tokenDomain");
    final metadataField = record.field("metadata");
    final metadata:Null<JsonValue> = metadataField;
    if (!record.has("value")) throw ParametricError("property record has no value field: " + name);
    final rawValue = record.field("value");
    if (rawValue == null) throw ParametricError("property record has no value field: " + name);
    final value:TypedPropertyValue = switch type {
      case TypedProperty.TypeBoolean:
        final flag = rawValue.asBool();
        if (flag == null) throw ParametricError("boolean property value is malformed: " + name);
        flag;
      case TypedProperty.TypeInteger:
        final num = rawValue.asNumber();
        if (num == null) throw ParametricError("document field is not an integer: " + name);
        integerValue(num, name);
      case TypedProperty.TypeText, TypedProperty.TypeToken:
        final text = rawValue.asText();
        if (text == null) throw ParametricError("text property value is malformed: " + name);
        text;
      case QuantityKind.Scalar, QuantityKind.Length, QuantityKind.Angle, QuantityKind.Area, QuantityKind.Volume:
        final num = rawValue.asNumber();
        if (num == null) throw ParametricError("document field is not finite: " + name);
        finiteNumber(num, name);
      case TypedProperty.TypeElementReference,
        TypedProperty.TypeDefinitionReference, TypedProperty.TypeFeatureReference:
        final targetType = switch type {
          case TypedProperty.TypeElementReference:
            PersistentReference.ElementTarget;
          case TypedProperty.TypeDefinitionReference:
            PersistentReference.DefinitionTarget;
          default:
            PersistentReference.FeatureTarget;
        };
        final refObj = rawValue.asObject();
        if (refObj == null) throw ParametricError("property reference value must be an object: " + name);
        if (stringField(refObj, "targetType")
          != targetType) {
          throw ParametricError("property reference target type does not match its property type: "
            + name);
        }
        PersistentReference(remapDocumentId(stringField(refObj, "document")),
          targetType,
          stringField(refObj, "targetId"));
      case TypedProperty.TypePlacement:
        decodePlacement(rawValue);
      default:
        rawValue;
    };
    return TypedProperty(name, type, value, unit, tokenDomain, metadata);
  }

  /**
    A record's name, if today's naming rules made it. A name from other rules could equal a different element's
    name now, so it is dropped: the reference resolves by geometry and takes its current name (TN-D13).
   */
  private static function currentName(record:JsonObject):Null<String> {
    final name = optionalString(record, "name");
    final scheme = record.number("naming");
    if (name == null || scheme == null) return null;
    if (scheme.toInt() != materia.cad.Shape.namingScheme()) return null;
    return name;
  }

  private static function optionalString(record:JsonObject, name:String):Null<String> {
    final value = record.field(name);
    if (value == null || value == JsonValue.Null) return null;
    final text = value.asText();
    if (text == null) throw ParametricError("document field is not a string: " + name);
    return text;
  }

  private static function optionalBool(record:JsonObject, name:String, fallback:Bool):Bool {
    final value = record.field(name);
    if (value == null || value == JsonValue.Null) return fallback;
    final flag = value.asBool();
    if (flag == null) throw ParametricError("document field is not a boolean: " + name);
    return flag;
  }

  private static function encodeReference(reference:TopologyReference):JsonObject
    return JsonObject.of([
      JsonField("kind", JsonValue.Text(shapeKindName(reference.kind))),
      JsonField("fingerprint", encodeFingerprint(reference.fingerprintData()))
    ]);

  private static function containsReference(references:Array<TopologyReference>, candidate:TopologyReference):Bool {
    for (reference in references) {
      if (reference == candidate) return true;
    }
    return false;
  }

  private static function decodeReference(feature:Feature, recordValue:JsonValue):Void {
    final record = recordValue.asObject();
    if (record == null) throw ParametricError("document reference must be an object");
    final fingerprintRecord = requiredField(record, "fingerprint");
    final kind = shapeKind(stringField(record, "kind"));
    final fingerprint = decodeFingerprint(fingerprintRecord, kind);
    TopologyReference.fromFingerprint(feature, kind, fingerprint);
  }

  public static function encodeFingerprint(fingerprint:Null<TopologyFingerprint>):JsonValue {
    if (fingerprint == null) return JsonValue.Null;
    final fields:Array<JsonField> = [
      JsonField("surface", JsonValue.Text(surfaceKindName(fingerprint.surfaceKind))),
      JsonField("curve", JsonValue.Text(curveKindName(fingerprint.curveKind))),
      JsonField("x", JsonValue.Number(fingerprint.x)),
      JsonField("y", JsonValue.Number(fingerprint.y)),
      JsonField("z", JsonValue.Number(fingerprint.z)),
      JsonField("dx", JsonValue.Number(fingerprint.dx)),
      JsonField("dy", JsonValue.Number(fingerprint.dy)),
      JsonField("dz", JsonValue.Number(fingerprint.dz)),
      JsonField("measure", JsonValue.Number(fingerprint.measure))
    ];
    // Where the edge position was taken.
    if (fingerprint.kind == CadKit.ShapeKind.Edge) {
      fields.push(JsonField("anchor",
        JsonValue.Text(fingerprint.midpoint ? "midpoint" : "start")));
    }
    // The element's topological name and the naming rules that made it (TN-D13).
    if (fingerprint.name != null) {
      fields.push(JsonField("name", JsonValue.Text(fingerprint.name)));
      fields.push(JsonField("naming", JsonValue.Integer(Int64.ofInt(materia.cad.Shape.namingScheme()))));
    }
    return JsonValue.Object(JsonObject.of(fields));
  }

  public static function decodeFingerprint(record:JsonValue, kind:CadKit.ShapeKind):TopologyFingerprint {
    final obj = record.asObject();
    if (obj == null) throw ParametricError("document fingerprint must be an object");
    final anchor = obj.string("anchor");
    if (kind == CadKit.ShapeKind.Edge && anchor != "midpoint" && anchor != "start")
      throw ParametricError("Edge fingerprint requires a stated anchor");
    return TopologyFingerprint.fromData({
      kind: kind,
      surfaceKind: surfaceKind(stringField(obj, "surface")),
      curveKind: curveKind(stringField(obj, "curve")),
      x: numberField(obj, "x"),
      y: numberField(obj, "y"),
      z: numberField(obj, "z"),
      dx: numberField(obj, "dx"),
      dy: numberField(obj, "dy"),
      dz: numberField(obj, "dz"),
      measure: numberField(obj, "measure"),
      midpoint: anchor == "midpoint",
      name: currentName(obj)
    });
  }

  private static function encodeVector(value:Vector):JsonObject
    return JsonObject.of([
      JsonField("x", JsonValue.Number(value.x)),
      JsonField("y", JsonValue.Number(value.y)),
      JsonField("z", JsonValue.Number(value.z))
    ]);

  private static function decodeVector(value:JsonValue):Vector {
    final obj = value.asObject();
    if (obj == null) throw ParametricError("document vector must be an object");
    return Vector(numberField(obj, "x"), numberField(obj, "y"), numberField(obj, "z"));
  }

  @:borrowed private static function requiredFeature(document:Document, featureId:Int):Feature {
    final feature = document.featureById(featureId);
    if (feature == null) throw ParametricError("feature dependency is missing: " + featureId);
    return feature;
  }

  private static function requiredField(value:JsonObject, name:String):JsonValue {
    final result = value.field(name);
    if (result == null || result == JsonValue.Null) throw ParametricError("document field is missing: " + name);
    return result;
  }

  private static function requiredObject(value:JsonObject, name:String):JsonObject {
    final result = requiredField(value, name).asObject();
    if (result == null) throw ParametricError("document field is not an object: " + name);
    return result;
  }

  private static function requiredList(value:JsonObject, name:String):Array<JsonValue> {
    final result = requiredField(value, name).asList();
    if (result == null) throw ParametricError("document field is not an array: " + name);
    return result;
  }

  private static function optionalList(value:JsonObject, name:String):Array<JsonValue> {
    final raw = value.field(name);
    if (raw == null || raw == JsonValue.Null) return [];
    final result = raw.asList();
    if (result == null) throw ParametricError("document field is not an array: " + name);
    return result;
  }

  private static function stringField(value:JsonObject, name:String):String {
    final result = requiredField(value, name).asText();
    if (result == null) throw ParametricError("document field is not a string: " + name);
    return result;
  }

  private static function numberField(value:JsonObject, name:String):Float {
    final result = requiredField(value, name).asNumber();
    if (result == null || !Math.isFinite(result)) throw ParametricError("document field is not finite: " + name);
    return result;
  }

  private static function finiteNumber(result:Float, name:String):Float {
    if (!Math.isFinite(result)) throw ParametricError("document field is not finite: " + name);
    return result;
  }

  private static function intField(value:JsonObject, name:String):Int {
    final result = numberField(value, name);
    return integerValue(result, name);
  }

  private static function integerValue(result:Float, name:String):Int {
    if (!Math.isFinite(result)) throw ParametricError("document field is not finite: " + name);
    final integer = result.toInt();
    if (result != integer) throw ParametricError("document field is not an integer: " + name);
    return integer;
  }

  /** Internal helper converting a `TopologyFingerprint` into a typed `@:wire` record. */
  public static function toFingerprintRecord(fingerprint:Null<TopologyFingerprint>):Null<SolidFingerprintRecord> {
    if (fingerprint == null) return null;
    final anchor:Null<String> = if (fingerprint.kind == CadKit.ShapeKind.Edge)
      (if (fingerprint.midpoint) "midpoint" else "start") else null;
    final name:Null<String> = fingerprint.name;
    final naming:Null<Int> = name == null ? null : materia.cad.Shape.namingScheme();
    return {
      surface: surfaceKindName(fingerprint.surfaceKind),
      curve: curveKindName(fingerprint.curveKind),
      x: fingerprint.x,
      y: fingerprint.y,
      z: fingerprint.z,
      dx: fingerprint.dx,
      dy: fingerprint.dy,
      dz: fingerprint.dz,
      measure: fingerprint.measure,
      anchor: anchor,
      name: name,
      naming: naming
    };
  }

  /** Internal helper converting a typed `@:wire` record back into a `TopologyFingerprint`. */
  public static function fromFingerprintRecord(record:SolidFingerprintRecord,
      kind:CadKit.ShapeKind):TopologyFingerprint {
    if (kind == CadKit.ShapeKind.Edge && record.anchor != "midpoint" && record.anchor != "start")
      throw ParametricError("Edge fingerprint requires a stated anchor");
    final validName =
      (record.name != null && record.naming != null && record.naming == materia.cad.Shape.namingScheme())
      ? record.name : null;
    return TopologyFingerprint.fromData({
      kind: kind,
      surfaceKind: surfaceKind(record.surface),
      curveKind: curveKind(record.curve),
      x: record.x,
      y: record.y,
      z: record.z,
      dx: record.dx,
      dy: record.dy,
      dz: record.dz,
      measure: record.measure,
      midpoint: record.anchor == "midpoint",
      name: validName
    });
  }

  private static function shapeKindName(kind:CadKit.ShapeKind):String {
    if (kind == CadKit.ShapeKind.Face) return "face";
    if (kind == CadKit.ShapeKind.Edge) return "edge";
    if (kind == CadKit.ShapeKind.Vertex) return "vertex";
    throw ParametricError("unsupported topology reference kind");
  }

  private static function shapeKind(name:String):CadKit.ShapeKind {
    if (name == "face") return CadKit.ShapeKind.Face;
    if (name == "edge") return CadKit.ShapeKind.Edge;
    if (name == "vertex") return CadKit.ShapeKind.Vertex;
    throw ParametricError("unsupported topology reference kind: " + name);
  }

  private static function surfaceKindName(kind:CadKit.SurfaceKind):String {
    if (kind == CadKit.SurfaceKind.Unknown) return "unknown";
    if (kind == CadKit.SurfaceKind.Plane) return "plane";
    if (kind == CadKit.SurfaceKind.Cylinder) return "cylinder";
    if (kind == CadKit.SurfaceKind.Cone) return "cone";
    if (kind == CadKit.SurfaceKind.Sphere) return "sphere";
    if (kind == CadKit.SurfaceKind.Torus) return "torus";
    if (kind == CadKit.SurfaceKind.Bezier) return "bezier";
    if (kind == CadKit.SurfaceKind.BSpline) return "bspline";
    throw ParametricError("unsupported surface kind");
  }

  private static function surfaceKind(name:String):CadKit.SurfaceKind {
    if (name == "unknown") return CadKit.SurfaceKind.Unknown;
    if (name == "plane") return CadKit.SurfaceKind.Plane;
    if (name == "cylinder") return CadKit.SurfaceKind.Cylinder;
    if (name == "cone") return CadKit.SurfaceKind.Cone;
    if (name == "sphere") return CadKit.SurfaceKind.Sphere;
    if (name == "torus") return CadKit.SurfaceKind.Torus;
    if (name == "bezier") return CadKit.SurfaceKind.Bezier;
    if (name == "bspline") return CadKit.SurfaceKind.BSpline;
    throw ParametricError("unsupported surface kind: " + name);
  }

  private static function curveKindName(kind:CadKit.CurveKind):String {
    if (kind == CadKit.CurveKind.Unknown) return "unknown";
    if (kind == CadKit.CurveKind.Line) return "line";
    if (kind == CadKit.CurveKind.Circle) return "circle";
    if (kind == CadKit.CurveKind.Ellipse) return "ellipse";
    if (kind == CadKit.CurveKind.Hyperbola) return "hyperbola";
    if (kind == CadKit.CurveKind.Parabola) return "parabola";
    if (kind == CadKit.CurveKind.Bezier) return "bezier";
    if (kind == CadKit.CurveKind.BSpline) return "bspline";
    if (kind == CadKit.CurveKind.Offset) return "offset";
    throw ParametricError("unsupported curve kind");
  }

  private static function curveKind(name:String):CadKit.CurveKind {
    if (name == "unknown") return CadKit.CurveKind.Unknown;
    if (name == "line") return CadKit.CurveKind.Line;
    if (name == "circle") return CadKit.CurveKind.Circle;
    if (name == "ellipse") return CadKit.CurveKind.Ellipse;
    if (name == "hyperbola") return CadKit.CurveKind.Hyperbola;
    if (name == "parabola") return CadKit.CurveKind.Parabola;
    if (name == "bezier") return CadKit.CurveKind.Bezier;
    if (name == "bspline") return CadKit.CurveKind.BSpline;
    if (name == "offset") return CadKit.CurveKind.Offset;
    throw ParametricError("unsupported curve kind: " + name);
  }
}
