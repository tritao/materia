package cadkit.parametric;

import CadKit;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DefinitionId;
import cadkit.parametric.DefinitionInput;
import cadkit.parametric.DefinitionOutput;
import cadkit.parametric.DocumentCodecError.DocumentCodecErrors;
import cadkit.parametric.DocumentId;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementKind;
import cadkit.parametric.ElementReference;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.LevelElement;
import cadkit.parametric.PersistentReference;
import cadkit.parametric.Placement;
import cadkit.parametric.ReferencePlaneElement;
import cadkit.parametric.RelationshipId;
import cadkit.parametric.SolidFeatureRecord.SolidFingerprintRecord;
import cadkit.parametric.TypedProperty;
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
  public static inline var FORMAT:String = "cadkit.document";
  public static inline var VERSION:Int = 19;

  public static function encode(document:Document):String return Json.print(JsonValue.Object(record(document)));

  /** Encode `document` as a typed `@:wire` MessagePack binary payload. */
  public static function encodeBytes(document:Document):Bytes {
    var envelope:DocumentWireEnvelope = {format: FORMAT, version: VERSION, json: encode(document)};
    return MessagePack.encode(envelope);
  }

  /** Decode a binary `@:wire` MessagePack document payload without throwing. */
  public static function tryDecodeBytes(bytes:Bytes, clone:Bool = false,
      evaluate:Bool = true):Result<Document, DocumentCodecError> {
    var envelope:DocumentWireEnvelope = switch MessagePack.decode<DocumentWireEnvelope>(bytes) {
      case Ok(value): value;
      case Err(error): return Err(InvalidStructure('invalid document MessagePack payload: $error'));
    };
    if (envelope.format != FORMAT) return Err(UnsupportedFormat(envelope.format));
    if (envelope.version != VERSION) return Err(UnsupportedVersion(envelope.version, VERSION));
    return tryDecode(envelope.json, clone, evaluate);
  }

  /** Decode a binary `@:wire` MessagePack document payload, throwing `ParametricError` on failure. */
  public static function decodeBytes(bytes:Bytes, clone:Bool = false, evaluate:Bool = true):Document
    return unwrapDecode(tryDecodeBytes(bytes, clone, evaluate));

  /** JSON `text` as plain values, for a caller that reads a record of its own shape; prefer `parseJsonValue`. */
  public static function parseJson(text:String):Null<Any> return fromJson(parseJsonValue(text));

  public static function parseJsonValue(text:String):JsonValue return switch Json.parse(text) {
    case Ok(value): value;
    case Err(error): throw new ParametricError('invalid JSON: $error');
  };

  public static function parseJsonObject(text:String):JsonObject {
    var obj = parseJsonValue(text).asObject();
    if (obj == null) throw new ParametricError("JSON payload must be an object");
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
        var fmt = obj.field("format"), ver = obj.field("version"), val = obj.field("value");
        JsonValue.Object(JsonObject.of([
          new JsonField("format", orderWireEnvelopes(fmt == null ? JsonValue.Null : fmt)),
          new JsonField("version", orderWireEnvelopes(ver == null ? JsonValue.Null : ver)),
          new JsonField("value", orderWireEnvelopes(val == null ? JsonValue.Null : val))
        ]));
      } else {
        JsonValue.Object(JsonObject.of([for (entry in obj)
          new JsonField(entry.name, orderWireEnvelopes(entry.value))]));
      }
    case _:
      value;
  };

  public static function fromJson(value:JsonValue):Null<Any> return switch value {
    case Null:
      null;
    case Bool(b):
      b;
    case Integer(v):
      v >= -2147483648 && v <= 2147483647 ? v.toInt() : v.toFloat();
    case Number(v):
      v;
    case Text(s):
      s;
    case List(items):
      [for (item in items) fromJson(item)];
    case Object(obj):
      var result:Any = {};
      for (entry in obj) runtime.DynamicAccess.setField(result, entry.name, fromJson(entry.value));
      result;
  };

  /**
   * `document` as the JSON object `encode` writes. Its identity is `materia.project.CanonicalJson.digest` of this value,
   * which does not depend on how a JSON writer orders or spells it.
   */
  public static function record(document:Document):JsonObject {
    var encodedFeatures:Array<JsonValue> = [];
    for (index in 0...document.featureCount()) {
      var feature = document.featureAt(index);
      var fields = encodeFeatureFields(feature);
      fields.push(new JsonField("active", JsonValue.Bool(feature.active)));
      if (feature.label != "") fields.push(new JsonField("label", JsonValue.Text(feature.label)));
      if (feature.group != "") fields.push(new JsonField("group", JsonValue.Text(feature.group)));
      if (feature.name != "") fields.push(new JsonField("name", JsonValue.Text(feature.name)));
      encodedFeatures.push(JsonValue.Object(JsonObject.of(fields)));
    }
    var encodedParameters:Array<JsonValue> = [];
    for (parameter in document.namedParameters()) {
      var bindings:Array<JsonValue> = [];
      for (binding in parameter.bindings()) bindings.push(JsonValue.Object(JsonObject.of([
        new JsonField("feature", JsonValue.Integer(Int64.ofInt(binding.ownerFeature().id.toInt()))),
        new JsonField("parameter", JsonValue.Text(binding.name))
      ])));
      var paramFields:Array<JsonField> = [
        new JsonField("name", JsonValue.Text(parameter.name)),
        new JsonField("value", JsonValue.Number(parameter.valueIn(parameter.unit))),
        new JsonField("kind", JsonValue.Text(parameter.kind)),
        new JsonField("unit", JsonValue.Text(parameter.unit)),
        new JsonField("expression",
          parameter.expression == null ? JsonValue.Null : JsonValue.Text(parameter.expression.source)),
        new JsonField("bindings", JsonValue.List(bindings))
      ];
      // Role metadata only when it says something: editable is the default, an expression is always derived.
      if (parameter.expression == null
        && parameter.role != ParameterRole.Editable) paramFields.push(new JsonField("role",
        JsonValue.Text(parameter.role)));
      if (parameter.basis != "") paramFields.push(new JsonField("basis", JsonValue.Text(parameter.basis)));
      if (parameter.note != "") paramFields.push(new JsonField("note", JsonValue.Text(parameter.note)));
      encodedParameters.push(JsonValue.Object(JsonObject.of(paramFields)));
    }
    var encodedElements:Array<JsonValue> = [];
    for (element in document.allElements()) {
      var placement = JsonValue.Object(encodePlacement(element.localPlacement));
      var parent = element.placementParent == null ? JsonValue.Null
        : JsonValue.Object(encodeElementReference(element.placementParent));
      var properties = JsonValue.List(encodeProperties(element.properties()));
      if (element.kind == "geometry") {
        final geometry = element.output
          ?? throw new ParametricError("geometry element has no output: " + element.id.value);
        encodedElements.push(JsonValue.Object(JsonObject.of([
          new JsonField("id", JsonValue.Text(element.id.value)),
          new JsonField("name", JsonValue.Text(element.name)),
          new JsonField("kind", JsonValue.Text(element.kind)),
          new JsonField("output", JsonValue.Integer(Int64.ofInt(geometry.id.toInt()))),
          new JsonField("placement", placement),
          new JsonField("parent", parent),
          new JsonField("properties", properties)
        ])));
      } else if (element.kind == "instance") {
        var instance = cast(element, InstanceElement);
        var overrides:Array<JsonValue> = [];
        for (name in instance.overrideNames()) overrides.push(JsonValue.Object(JsonObject.of([
          new JsonField("name", JsonValue.Text(name)),
          new JsonField("value", toJsonValue(instance.typedOverrideValue(name)))
        ])));
        encodedElements.push(JsonValue.Object(JsonObject.of([
          new JsonField("id", JsonValue.Text(element.id.value)),
          new JsonField("name", JsonValue.Text(element.name)),
          new JsonField("kind", JsonValue.Text(element.kind)),
          new JsonField("definition", JsonValue.Text(instance.definitionId.value)),
          new JsonField("overrides", JsonValue.List(overrides)),
          new JsonField("placement", placement),
          new JsonField("parent", parent),
          new JsonField("properties", properties)
        ])));
      } else if (element.kind == "level") {
        var level = cast(element, LevelElement);
        encodedElements.push(JsonValue.Object(JsonObject.of([
          new JsonField("id", JsonValue.Text(element.id.value)),
          new JsonField("name", JsonValue.Text(element.name)),
          new JsonField("kind", JsonValue.Text(element.kind)),
          new JsonField("elevation", JsonValue.Number(level.elevation)),
          new JsonField("offset", JsonValue.Number(level.offset)),
          new JsonField("relativeTo",
            level.relativeTo == null ? JsonValue.Null : JsonValue.Object(encodeElementReference(level.relativeTo))),
          new JsonField("placement", placement),
          new JsonField("parent", parent),
          new JsonField("properties", properties)
        ])));
      } else if (element.kind == ElementKind.ReferencePlane) {
        var datum = cast(element, ReferencePlaneElement);
        encodedElements.push(JsonValue.Object(JsonObject.of([
          new JsonField("id", JsonValue.Text(element.id.value)),
          new JsonField("name", JsonValue.Text(element.name)),
          new JsonField("kind", JsonValue.Text(element.kind)),
          new JsonField("plane", JsonValue.Object(JsonObject.of([
            new JsonField("origin", JsonValue.Object(encodeVector(datum.plane.origin))),
            new JsonField("xDirection", JsonValue.Object(encodeVector(datum.plane.xDirection))),
            new JsonField("normal", JsonValue.Object(encodeVector(datum.plane.normal)))
          ]))),
          new JsonField("placement", placement),
          new JsonField("parent", parent),
          new JsonField("properties", properties)
        ])));
      } else if (element.kind == ElementKind.Object) {
        encodedElements.push(JsonValue.Object(JsonObject.of([
          new JsonField("id", JsonValue.Text(element.id.value)),
          new JsonField("name", JsonValue.Text(element.name)),
          new JsonField("kind", JsonValue.Text(element.kind)),
          new JsonField("placement", placement),
          new JsonField("parent", parent),
          new JsonField("properties", properties)
        ])));
      } else {
        throw new ParametricError("unsupported structural element kind: " + element.kind);
      }
    }
    var encodedDefinitions:Array<JsonValue> = [];
    for (definition in document.allDefinitions()) {
      var inputs:Array<JsonValue> = [];
      for (input in definition.inputs()) inputs.push(JsonValue.Object(JsonObject.of([
        new JsonField("name", JsonValue.Text(input.name)),
        new JsonField("kind", JsonValue.Text(input.kind)),
        new JsonField("unit", JsonValue.Text(input.unit)),
        new JsonField("value", toJsonValue(input.authoredValue())),
        new JsonField("allowedValues", input.allowedValues == null ? JsonValue.Null
          : JsonValue.List([for (allowed in input.allowedValues) JsonValue.Text(allowed)])),
        new JsonField("editedByUser", JsonValue.Bool(input.editedByUser))
      ])));
      var outputs:Array<JsonValue> = [];
      for (output in definition.outputs()) outputs.push(JsonValue.Object(JsonObject.of([
        new JsonField("name", JsonValue.Text(output.name)),
        new JsonField("purpose", JsonValue.Text(output.purpose))
      ])));
      var subgraph:JsonValue = JsonValue.Null;
      var graphPayload = definition.subgraph;
      if (graphPayload != null) {
        var inputBindings:Array<JsonValue> = [];
        for (input in definition.inputs()) inputBindings.push(JsonValue.Object(JsonObject.of([
          new JsonField("input", JsonValue.Text(input.name)),
          new JsonField("parameter", JsonValue.Text(graphPayload.parameterName(input.name)))
        ])));
        var outputFeatures:Array<JsonValue> = [];
        for (output in definition.outputs()) outputFeatures.push(JsonValue.Object(JsonObject.of([
          new JsonField("output", JsonValue.Text(output.name)),
          new JsonField("feature", JsonValue.Integer(Int64.ofInt(graphPayload.featureId(output.name))))
        ])));
        subgraph = JsonValue.Object(JsonObject.of([
          new JsonField("graph", JsonValue.Text(graphPayload.graph)),
          new JsonField("inputBindings", JsonValue.List(inputBindings)),
          new JsonField("outputFeatures", JsonValue.List(outputFeatures))
        ]));
      }
      encodedDefinitions.push(JsonValue.Object(JsonObject.of([
        new JsonField("id", JsonValue.Text(definition.id.value)),
        new JsonField("name", JsonValue.Text(definition.name)),
        new JsonField("recipe", JsonValue.Text(definition.recipe)),
        new JsonField("revision", JsonValue.Integer(Int64.ofInt(definition.revision))),
        new JsonField("inputs", JsonValue.List(inputs)),
        new JsonField("outputs", JsonValue.List(outputs)),
        new JsonField("subgraph", subgraph),
        new JsonField("properties", JsonValue.List(encodeProperties(definition.properties())))
      ])));
    }
    var output = document.outputFeatureOrNull();
    var encodedRelationships:Array<JsonValue> = [];
    for (relationship in document.allRelationships()) encodedRelationships.push(JsonValue.Object(JsonObject.of([
      new JsonField("id", JsonValue.Text(relationship.id.value)),
      new JsonField("type", JsonValue.Text(relationship.typeName)),
      new JsonField("source", JsonValue.Object(encodeElementReference(relationship.source))),
      new JsonField("target", JsonValue.Object(encodeElementReference(relationship.target))),
      new JsonField("properties", JsonValue.List(encodeProperties(relationship.properties())))
    ])));
    return JsonObject.of([
      new JsonField("format", JsonValue.Text(FORMAT)),
      new JsonField("version", JsonValue.Integer(Int64.ofInt(VERSION))),
      new JsonField("lengthUnit", JsonValue.Text(document.lengthUnit)),
      new JsonField("documentId", JsonValue.Text(document.id.value)),
      new JsonField("implicitOutput", JsonValue.Bool(document.implicitOutputEnabled)),
      new JsonField("features", JsonValue.List(encodedFeatures)),
      new JsonField("parameters", JsonValue.List(encodedParameters)),
      new JsonField("definitions", JsonValue.List(encodedDefinitions)),
      new JsonField("elements", JsonValue.List(encodedElements)),
      new JsonField("relationships", JsonValue.List(encodedRelationships)),
      new JsonField("output", output == null ? JsonValue.Null : JsonValue.Integer(Int64.ofInt(output.id.toInt())))
    ]);
  }

  /** The recipes of a document's definitions evaluated through the registry (not subgraphs), so a host can provide them before decoding. */
  public static function definitionRecipes(text:String):Array<String> {
    var root = JsonText.parse(text, "document").asObject();
    if (root == null) throw new ParametricError("document root must be an object");
    var records = requiredList(root, "definitions");
    var recipes:Array<String> = [];
    for (recordValue in records) {
      var record = recordValue.asObject();
      if (record == null) throw new ParametricError("document definition must be an object");
      var sub = record.field("subgraph");
      if (sub != null && sub != JsonValue.Null) continue;
      var recipe = stringField(record, "recipe");
      if (recipes.indexOf(recipe) < 0) recipes.push(recipe);
    }
    return recipes;
  }

  public static function decode(text:String, clone:Bool = false, evaluate:Bool = true):Document
    return unwrapDecode(tryDecode(text, clone, evaluate));

  private static function unwrapDecode(result:Result<Document, DocumentCodecError>):Document
    return switch result {
      case Ok(document): document;
      case Err(InvalidJson(reason)): throw new ParametricError('invalid document JSON: $reason');
      case Err(error): throw new ParametricError("document decode failed: " + DocumentCodecErrors.format(error));
    };

  /** Non-throwing variant of `decode`, returning a typed `DocumentCodecError` on failure. */
  public static function tryDecode(text:String, clone:Bool = false,
      evaluate:Bool = true):Result<Document, DocumentCodecError> {
    AssemblyMemberEvaluator.register();
    var root = switch Json.parse(text) {
      case Ok(value): value.asObject();
      case Err(error): return Err(InvalidJson('$error'));
    };
    var document:Null<Document> = null;
    try {
      if (root == null) return Err(InvalidStructure("document root must be an object"));
      var format = stringField(root, "format");
      if (format != FORMAT) return Err(UnsupportedFormat(format));
      var version = intField(root, "version");
      if (version != VERSION) return Err(UnsupportedVersion(version, VERSION));
      var implicitOutput = optionalBool(root, "implicitOutput", true);
      var lengthUnit = stringField(root, "lengthUnit");

      var records = requiredList(root, "features");
      var sourceDocumentId = optionalString(root, "documentId");
      var targetDocument:Document = clone ? new Document(null, implicitOutput,
        lengthUnit) : new Document(new DocumentId(stringField(root, "documentId")),
        implicitOutput,
        lengthUnit);
      document = targetDocument;
      var decodeElementReferenceInDocument = (value:JsonValue) -> {
        var reference = decodeElementReference(value);
        if (clone
          && sourceDocumentId != null
          && reference.documentId.value == sourceDocumentId) return new ElementReference(targetDocument.id,
          reference.elementId);
        return reference;
      };
      var remapDocumentId = (value:String) -> {
        return clone && sourceDocumentId != null && value == sourceDocumentId ? targetDocument.id.value : value;
      };
      var pendingReferences:Array<{feature:Feature, references:Array<JsonValue>}> = [];
      for (recordValue in records) {
        var record = recordValue.asObject();
        if (record == null) throw new ParametricError("document feature must be an object");
        var featureId = intField(record, "id");
        var featureType = stringField(record, "type");
        var codec = FeatureTypeRegistry.codec(featureType);
        if (codec == null) throw new ParametricError("unsupported feature type: " + featureType);
        var feature = document.add(codec.decode(requiredObject(record, "data"),
          new FeatureCodecContext(document, remapDocumentId)));
        if (feature.serializationType() != featureType)
          throw new ParametricError('registered feature decoded as ${feature.serializationType()}, not $featureType');

        if (feature.id.toInt() != featureId) throw new ParametricError("feature IDs must be contiguous and ordered");
        if (!optionalBool(record, "active", true)) feature.restoreActive(false);
        var savedLabel = optionalString(record, "label");
        if (savedLabel != null) feature.label = savedLabel;
        var savedGroup = optionalString(record, "group");
        if (savedGroup != null) feature.group = savedGroup;
        var savedName = optionalString(record, "name");
        if (savedName != null) document.nameFeature(feature, savedName);
        var rawReferences = requiredList(record, "references");
        pendingReferences.push({feature: feature, references: rawReferences});
      }

      for (pending in pendingReferences) {
        for (reference in pending.references) decodeReference(pending.feature, reference);
      }

      var rawParameterRecords = optionalList(root, "parameters");
      for (recordValue in rawParameterRecords) {
        var record = recordValue.asObject();
        if (record == null) throw new ParametricError("document parameter must be an object");
        var rawKind = record.field("kind");
        if (rawKind == null || rawKind == JsonValue.Null) document.defineParameter(stringField(record, "name"),
          numberField(record, "value"));
        else document.defineTypedParameter(stringField(record, "name"),
          numberField(record, "value"),
          stringField(record, "kind"),
          stringField(record, "unit"));
      }
      for (recordValue in rawParameterRecords) {
        var record = recordValue.asObject();
        if (record == null) continue;
        var rawExpression = record.field("expression");
        if (rawExpression != null && rawExpression != JsonValue.Null) {
          var expr = rawExpression.asText();
          if (expr == null) throw new ParametricError("document field is not a string: expression");
          document.installExpression(stringField(record, "name"), expr);
        }
      }
      for (recordValue in rawParameterRecords) {
        var record = recordValue.asObject();
        if (record == null) continue;
        var role = optionalString(record, "role"),
          basis = optionalString(record, "basis"),
          note = optionalString(record, "note");
        if (role != null || basis != null || note != null) {
          var described = document.parameter(stringField(record, "name"));
          described.describe(role == null ? described.role : role, basis == null ? "" : basis,
            note == null ? "" : note);
        }
      }
      for (recordValue in rawParameterRecords) {
        var record = recordValue.asObject();
        if (record == null) continue;
        var named = document.parameter(stringField(record, "name"));
        var bindings = requiredList(record, "bindings");
        for (bindingValue in bindings) {
          var binding = bindingValue.asObject();
          if (binding == null) throw new ParametricError("document binding must be an object");
          var feature = requiredFeature(document, intField(binding, "feature"));
          named.bind(feature.parameter(stringField(binding, "parameter")));
        }
      }
      var rawOutput = root.field("output");
      if (rawOutput != null && rawOutput != JsonValue.Null) {
        var outNum = rawOutput.asNumber();
        if (outNum == null) throw new ParametricError("document field is not an integer: output");
        document.setOutput(requiredFeature(document, integerValue(outNum, "output")));
      }
      var definitionRecords = requiredList(root, "definitions");
      for (definitionValue in definitionRecords) {
        var definitionRecord = definitionValue.asObject();
        if (definitionRecord == null) throw new ParametricError("document definition must be an object");
        var inputRecords = requiredList(definitionRecord, "inputs");
        var inputs:Array<DefinitionInput> = [];
        for (inputValue in inputRecords) {
          var inputRecord = inputValue.asObject();
          if (inputRecord == null) throw new ParametricError("document definition input must be an object");
          var kind = stringField(inputRecord, "kind");
          var value = DefinitionValue.fromJson(requiredField(inputRecord, "value"));
          var rawAllowed = inputRecord.field("allowedValues");
          var allowed:Null<Array<String>> = null;
          if (rawAllowed != null && rawAllowed != JsonValue.Null) {
            var allowedList = rawAllowed.asList();
            if (allowedList == null) throw new ParametricError("document allowedValues is not an array");
            allowed = [for (a in allowedList) a.asText() ?? ""];
          }
          inputs.push(new DefinitionInput(stringField(inputRecord, "name"),
            kind,
            stringField(inputRecord, "unit"),
            value,
            allowed,
            optionalBool(inputRecord, "editedByUser", false)));
        }
        var outputRecords = requiredList(definitionRecord, "outputs");
        var outputs:Array<DefinitionOutput> = [];
        for (outputValue in outputRecords) {
          var outputRecord = outputValue.asObject();
          if (outputRecord == null) throw new ParametricError("document definition output must be an object");
          var purpose = stringField(outputRecord, "purpose");
          outputs.push(new DefinitionOutput(stringField(outputRecord, "name"), purpose));
        }
        var subgraph:Null<DefinitionSubgraph> = null;
        var rawSubgraphValue = definitionRecord.field("subgraph");
        if (rawSubgraphValue != null && rawSubgraphValue != JsonValue.Null) {
          var rawSubgraph = rawSubgraphValue.asObject();
          if (rawSubgraph == null) throw new ParametricError("document subgraph must be an object");
          var inputBindings = new Map<String, String>();
          for (bindingValue in requiredList(rawSubgraph, "inputBindings")) {
            var binding = bindingValue.asObject();
            if (binding == null) throw new ParametricError("document subgraph input binding must be an object");
            var inputName = stringField(binding, "input");
            if (inputBindings.exists(inputName)) throw new ParametricError("duplicate subgraph input binding: "
              + inputName);
            inputBindings.set(inputName, stringField(binding, "parameter"));
          }
          var outputFeatures = new Map<String, Int>();
          for (outputValue in requiredList(rawSubgraph, "outputFeatures")) {
            var output = outputValue.asObject();
            if (output == null) throw new ParametricError("document subgraph output binding must be an object");
            var outputName = stringField(output, "output");
            if (outputFeatures.exists(outputName)) throw new ParametricError("duplicate subgraph output binding: "
              + outputName);
            outputFeatures.set(outputName, intField(output, "feature"));
          }
          subgraph = new DefinitionSubgraph(stringField(rawSubgraph, "graph"), inputBindings, outputFeatures);
        }
        var definition = document.installDefinition(new DefinitionId(stringField(definitionRecord, "id")),
          stringField(definitionRecord, "name"),
          stringField(definitionRecord, "recipe"),
          inputs,
          outputs,
          subgraph);
        definition.restoreRevision(intField(definitionRecord, "revision"));
        for (propertyRecord in optionalPropertyRecords(definitionRecord)) {
          var property = decodeTypedProperty(propertyRecord, remapDocumentId);
          definition.restoreProperty(property.name, property);
        }
      }
      var elementRecords = requiredList(root, "elements");
      for (elementValue in elementRecords) {
        var elementRecord = elementValue.asObject();
        if (elementRecord == null) throw new ParametricError("document element must be an object");
        var kind = stringField(elementRecord, "kind");
        var eid = new ElementId(stringField(elementRecord, "id"));
        var ename = stringField(elementRecord, "name");
        if (kind == "geometry") document.installElement(ename,
          requiredFeature(document, intField(elementRecord, "output")),
          eid);
        else if (kind == "instance") {
          var overrideRecords = requiredList(elementRecord, "overrides");
          var overrides = new Map<String, JsonValue>();
          for (overrideValue in overrideRecords) {
            var overrideRecord = overrideValue.asObject();
            if (overrideRecord == null) throw new ParametricError("document override must be an object");
            overrides.set(stringField(overrideRecord, "name"), requiredField(overrideRecord, "value"));
          }
          document.installInstance(ename, eid, new DefinitionId(stringField(elementRecord, "definition")), overrides);
        } else if (kind == "level") {
          var relative = elementRecord.field("relativeTo");
          document.installLevel(ename,
            eid,
            numberField(elementRecord, "elevation"),
            numberField(elementRecord, "offset"),
            relative == null || relative == JsonValue.Null ? null : decodeElementReferenceInDocument(relative));
        } else if (kind == "reference-plane") {
          var p = requiredObject(elementRecord, "plane");
          document.installReferencePlane(ename,
            eid,
            new Plane(decodeVector(requiredField(p, "origin")),
            decodeVector(requiredField(p, "xDirection")),
            decodeVector(requiredField(p, "normal"))));
        } else if (kind == ElementKind.Object) {
          document.installObject(ename, eid);
        } else throw new ParametricError("unsupported element kind: " + kind);
      }
      for (elementValue in elementRecords) {
        var elementRecord = elementValue.asObject();
        if (elementRecord == null) continue;
        var loaded = document.element(new ElementId(stringField(elementRecord, "id")));
        var rawParent = elementRecord.field("parent");
        document.restoreElementPlacement(loaded,
          decodePlacement(requiredField(elementRecord, "placement")),
          rawParent == null || rawParent == JsonValue.Null ? null : decodeElementReferenceInDocument(rawParent));
        for (propertyRecord in optionalPropertyRecords(elementRecord)) {
          var property = decodeTypedProperty(propertyRecord, remapDocumentId);
          loaded.restoreProperty(property.name, property);
        }
        document.worldPlacement(loaded);
      }
      var rawRelationshipValue = root.field("relationships");
      var relationshipRecords:Array<JsonValue> = [];
      if (rawRelationshipValue != null && rawRelationshipValue != JsonValue.Null) {
        var relList = rawRelationshipValue.asList();
        if (relList == null) throw new ParametricError("document relationships field is not an array");
        relationshipRecords = relList;
      }
      for (relationshipValue in relationshipRecords) {
        var relationshipRecord = relationshipValue.asObject();
        if (relationshipRecord == null) throw new ParametricError("document relationship must be an object");
        var relationship = document.installRelationship(new RelationshipId(stringField(relationshipRecord, "id")),
          stringField(relationshipRecord, "type"),
          decodeElementReferenceInDocument(requiredField(relationshipRecord, "source")),
          decodeElementReferenceInDocument(requiredField(relationshipRecord, "target")));
        for (propertyRecord in optionalPropertyRecords(relationshipRecord)) {
          var property = decodeTypedProperty(propertyRecord, remapDocumentId);
          relationship.restoreProperty(property.name, property);
        }
      }
      document.validatePersistentReferences();

      if (evaluate) switch document.tryRecompute() {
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
      return Ok(document);
    } catch (error:Exception) {
      if (document != null) document.close();
      var detail = (error is ParametricError) ? (cast error:ParametricError).message
        : (error is Exception) ? (cast error:Exception).message : '$error';
      return Err(InvalidStructure(detail));
    }
  }

  private static function encodeFeatureFields(feature:Feature):Array<JsonField> {
    var featureType = feature.serializationType();
    // Every feature type is saved by its registered codec; the references it keeps itself are not saved again.
    var registered = FeatureTypeRegistry.codec(featureType);
    if (registered == null) throw new ParametricError("unsupported feature type: " + featureType);
    var excluded = registered.ownedReferences(feature);

    var references:Array<JsonValue> = [];
    for (index in 0...feature.topologyReferenceCount()) {
      var reference = feature.topologyReferenceAt(index);
      if (reference.state != ReferenceState.Closed && !containsReference(excluded,
        reference)) references.push(JsonValue.Object(encodeReference(reference)));
    }

    var doc = feature.document;
    if (doc == null) throw new ParametricError("registered feature is not attached: " + featureType);
    return [
      new JsonField("id", JsonValue.Integer(Int64.ofInt(feature.id.toInt()))),
      new JsonField("type", JsonValue.Text(featureType)),
      new JsonField("data", JsonValue.Object(registered.encode(feature, new FeatureCodecContext(doc)))),
      new JsonField("references", JsonValue.List(references))
    ];
  }

  private static function encodeElementReference(value:ElementReference):JsonObject
    return JsonObject.of([
      new JsonField("document", JsonValue.Text(value.documentId.value)),
      new JsonField("element", JsonValue.Text(value.elementId.value))
    ]);

  private static function decodeElementReference(value:JsonValue):ElementReference {
    var obj = value.asObject();
    if (obj == null) throw new ParametricError("document element reference must be an object");
    return new ElementReference(new DocumentId(stringField(obj, "document")),
      new ElementId(stringField(obj, "element")));
  }

  private static function encodePlacement(value:Placement):JsonObject {
    var p = value.location.plane;
    return JsonObject.of([
      new JsonField("origin", JsonValue.Object(encodeVector(p.origin))),
      new JsonField("xDirection", JsonValue.Object(encodeVector(p.xDirection))),
      new JsonField("normal", JsonValue.Object(encodeVector(p.normal)))
    ]);
  }

  private static function decodePlacement(value:JsonValue):Placement {
    var obj = value.asObject();
    if (obj == null) throw new ParametricError("document placement must be an object");
    return new Placement(new Plane(decodeVector(requiredField(obj, "origin")),
      decodeVector(requiredField(obj, "xDirection")),
      decodeVector(requiredField(obj, "normal"))));
  }

  private static function encodeProperties(values:Array<TypedProperty>):Array<JsonValue> {
    var result:Array<JsonValue> = [];
    for (property in values) {
      var encoded:JsonValue = if ((property.value is PersistentReference)) {
        var reference = cast(property.value, PersistentReference);
        JsonValue.Object(JsonObject.of([
          new JsonField("document", JsonValue.Text(reference.documentId)),
          new JsonField("targetType", JsonValue.Text(reference.targetType)),
          new JsonField("targetId", JsonValue.Text(reference.targetId))
        ]));
      } else if ((property.value is Placement)) {
        JsonValue.Object(encodePlacement(cast(property.value, Placement)));
      } else {
        toJsonValue(property.value);
      };
      result.push(JsonValue.Object(JsonObject.of([
        new JsonField("name", JsonValue.Text(property.name)),
        new JsonField("type", JsonValue.Text(property.type)),
        new JsonField("unit", property.unit == null ? JsonValue.Null : JsonValue.Text(property.unit)),
        new JsonField("tokenDomain",
          property.tokenDomain == null ? JsonValue.Null : JsonValue.Text(property.tokenDomain)),
        new JsonField("metadata", toJsonValue(property.metadata)),
        new JsonField("value", encoded)
      ])));
    }
    return result;
  }

  private static function optionalPropertyRecords(record:JsonObject):Array<JsonObject> {
    var raw = record.field("properties");
    if (raw == null || raw == JsonValue.Null) return [];
    var list = raw.asList();
    if (list == null) throw new ParametricError("document properties field is not an array");
    var result:Array<JsonObject> = [];
    for (item in list) {
      var obj = item.asObject();
      if (obj == null) throw new ParametricError("document property record must be an object");
      result.push(obj);
    }
    return result;
  }

  private static function decodeTypedProperty(record:JsonObject, remapDocumentId:String->String):TypedProperty {
    var name = stringField(record, "name");
    var type = stringField(record, "type");
    var unit = optionalString(record, "unit");
    var tokenDomain = optionalString(record, "tokenDomain");
    var metadataField = record.field("metadata");
    var metadata:Null<JsonValue> = metadataField;
    if (!record.has("value")) throw new ParametricError("property record has no value field: " + name);
    var rawValue = record.field("value");
    if (rawValue == null) throw new ParametricError("property record has no value field: " + name);
    var value:TypedPropertyValue = switch type {
      case TypedProperty.TypeBoolean:
        var flag = rawValue.asBool();
        if (flag == null) throw new ParametricError("boolean property value is malformed: " + name);
        flag;
      case TypedProperty.TypeInteger:
        var num = rawValue.asNumber();
        if (num == null) throw new ParametricError("document field is not an integer: " + name);
        integerValue(num, name);
      case TypedProperty.TypeText, TypedProperty.TypeToken:
        var text = rawValue.asText();
        if (text == null) throw new ParametricError("text property value is malformed: " + name);
        text;
      case QuantityKind.Scalar, QuantityKind.Length, QuantityKind.Angle, QuantityKind.Area, QuantityKind.Volume:
        var num = rawValue.asNumber();
        if (num == null) throw new ParametricError("document field is not finite: " + name);
        finiteNumber(num, name);
      case TypedProperty.TypeElementReference,
        TypedProperty.TypeDefinitionReference, TypedProperty.TypeFeatureReference:
        var targetType = switch type {
          case TypedProperty.TypeElementReference:
            PersistentReference.ElementTarget;
          case TypedProperty.TypeDefinitionReference:
            PersistentReference.DefinitionTarget;
          default:
            PersistentReference.FeatureTarget;
        };
        var refObj = rawValue.asObject();
        if (refObj == null) throw new ParametricError("property reference value must be an object: " + name);
        if (stringField(refObj, "targetType")
          != targetType) throw new ParametricError("property reference target type does not match its property type: "
          + name);
        new PersistentReference(remapDocumentId(stringField(refObj, "document")),
          targetType,
          stringField(refObj, "targetId"));
      case TypedProperty.TypePlacement:
        decodePlacement(rawValue);
      default:
        rawValue;
    };
    return new TypedProperty(name, type, value, unit, tokenDomain, metadata);
  }

  /**
		A record's name, if today's naming rules made it. A name from other rules could equal a different element's
		name now, so it is dropped: the reference resolves by geometry and takes its current name (TN-D13).
	*/
  private static function currentName(record:JsonObject):Null<String> {
    var name = optionalString(record, "name");
    var scheme = record.number("naming");
    if (name == null || scheme == null) return null;
    if (scheme.toInt() != cadkit.Shape.namingScheme()) return null;
    return name;
  }

  private static function optionalString(record:JsonObject, name:String):Null<String> {
    var value = record.field(name);
    if (value == null || value == JsonValue.Null) return null;
    var text = value.asText();
    if (text == null) throw new ParametricError("document field is not a string: " + name);
    return text;
  }

  private static function optionalBool(record:JsonObject, name:String, fallback:Bool):Bool {
    var value = record.field(name);
    if (value == null || value == JsonValue.Null) return fallback;
    var flag = value.asBool();
    if (flag == null) throw new ParametricError("document field is not a boolean: " + name);
    return flag;
  }

  private static function encodeReference(reference:TopologyReference):JsonObject
    return JsonObject.of([
      new JsonField("kind", JsonValue.Text(shapeKindName(reference.kind))),
      new JsonField("fingerprint", encodeFingerprint(reference.fingerprintData()))
    ]);

  private static function containsReference(references:Array<TopologyReference>, candidate:TopologyReference):Bool {
    for (reference in references) if (reference == candidate) return true;
    return false;
  }

  private static function decodeReference(feature:Feature, recordValue:JsonValue):Void {
    var record = recordValue.asObject();
    if (record == null) throw new ParametricError("document reference must be an object");
    var fingerprintRecord = requiredField(record, "fingerprint");
    var kind = shapeKind(stringField(record, "kind"));
    var fingerprint = decodeFingerprint(fingerprintRecord, kind);
    TopologyReference.fromFingerprint(feature, kind, fingerprint);
  }

  public static function encodeFingerprint(fingerprint:Null<TopologyFingerprint>):JsonValue {
    if (fingerprint == null) return JsonValue.Null;
    var fields:Array<JsonField> = [
      new JsonField("surface", JsonValue.Text(surfaceKindName(fingerprint.surfaceKind))),
      new JsonField("curve", JsonValue.Text(curveKindName(fingerprint.curveKind))),
      new JsonField("x", JsonValue.Number(fingerprint.x)),
      new JsonField("y", JsonValue.Number(fingerprint.y)),
      new JsonField("z", JsonValue.Number(fingerprint.z)),
      new JsonField("dx", JsonValue.Number(fingerprint.dx)),
      new JsonField("dy", JsonValue.Number(fingerprint.dy)),
      new JsonField("dz", JsonValue.Number(fingerprint.dz)),
      new JsonField("measure", JsonValue.Number(fingerprint.measure))
    ];
    // Where the edge position was taken.
    if (fingerprint.kind == CadKit.ShapeKind.Edge) fields.push(new JsonField("anchor",
      JsonValue.Text(fingerprint.midpoint ? "midpoint" : "start")));
    // The element's topological name and the naming rules that made it (TN-D13).
    if (fingerprint.name != null) {
      fields.push(new JsonField("name", JsonValue.Text(fingerprint.name)));
      fields.push(new JsonField("naming", JsonValue.Integer(Int64.ofInt(cadkit.Shape.namingScheme()))));
    }
    return JsonValue.Object(JsonObject.of(fields));
  }

  public static function decodeFingerprint(record:JsonValue, kind:CadKit.ShapeKind):TopologyFingerprint {
    var obj = record.asObject();
    if (obj == null) throw new ParametricError("document fingerprint must be an object");
    var anchor = obj.string("anchor");
    if (kind == CadKit.ShapeKind.Edge && anchor != "midpoint" && anchor != "start")
      throw new ParametricError("Edge fingerprint requires a stated anchor");
    return TopologyFingerprint.fromData(kind,
      surfaceKind(stringField(obj, "surface")),
      curveKind(stringField(obj, "curve")),
      numberField(obj, "x"),
      numberField(obj, "y"),
      numberField(obj, "z"),
      numberField(obj, "dx"),
      numberField(obj, "dy"),
      numberField(obj, "dz"),
      numberField(obj, "measure"),
      anchor == "midpoint",
      currentName(obj));
  }

  private static function encodeVector(value:Vector):JsonObject
    return JsonObject.of([
      new JsonField("x", JsonValue.Number(value.x)),
      new JsonField("y", JsonValue.Number(value.y)),
      new JsonField("z", JsonValue.Number(value.z))
    ]);

  private static function decodeVector(value:JsonValue):Vector {
    var obj = value.asObject();
    if (obj == null) throw new ParametricError("document vector must be an object");
    return new Vector(numberField(obj, "x"), numberField(obj, "y"), numberField(obj, "z"));
  }

  @:borrowed private static function requiredFeature(document:Document, featureId:Int):Feature {
    var feature = document.featureById(featureId);
    if (feature == null) throw new ParametricError("feature dependency is missing: " + featureId);
    return feature;
  }

  private static function requiredField(value:JsonObject, name:String):JsonValue {
    var result = value.field(name);
    if (result == null || result == JsonValue.Null) throw new ParametricError("document field is missing: " + name);
    return result;
  }

  private static function requiredObject(value:JsonObject, name:String):JsonObject {
    var result = requiredField(value, name).asObject();
    if (result == null) throw new ParametricError("document field is not an object: " + name);
    return result;
  }

  private static function requiredList(value:JsonObject, name:String):Array<JsonValue> {
    var result = requiredField(value, name).asList();
    if (result == null) throw new ParametricError("document field is not an array: " + name);
    return result;
  }

  private static function optionalList(value:JsonObject, name:String):Array<JsonValue> {
    var raw = value.field(name);
    if (raw == null || raw == JsonValue.Null) return [];
    var result = raw.asList();
    if (result == null) throw new ParametricError("document field is not an array: " + name);
    return result;
  }

  private static function stringField(value:JsonObject, name:String):String {
    var result = requiredField(value, name).asText();
    if (result == null) throw new ParametricError("document field is not a string: " + name);
    return result;
  }

  private static function numberField(value:JsonObject, name:String):Float {
    var result = requiredField(value, name).asNumber();
    if (result == null || !Math.isFinite(result)) throw new ParametricError("document field is not finite: " + name);
    return result;
  }

  private static function finiteNumber(result:Float, name:String):Float {
    if (!Math.isFinite(result)) throw new ParametricError("document field is not finite: " + name);
    return result;
  }

  private static function intField(value:JsonObject, name:String):Int {
    var result = numberField(value, name);
    return integerValue(result, name);
  }

  private static function integerValue(result:Float, name:String):Int {
    if (!Math.isFinite(result)) throw new ParametricError("document field is not finite: " + name);
    var integer = result.toInt();
    if (result != integer) throw new ParametricError("document field is not an integer: " + name);
    return integer;
  }

  /** Internal helper converting a `TopologyFingerprint` into a typed `@:wire` record. */
  public static function toFingerprintRecord(fingerprint:Null<TopologyFingerprint>):Null<SolidFingerprintRecord> {
    if (fingerprint == null) return null;
    var anchor:Null<String> = fingerprint.kind == CadKit.ShapeKind.Edge
      ? (fingerprint.midpoint ? "midpoint" : "start") : null;
    var name:Null<String> = fingerprint.name;
    var naming:Null<Int> = name == null ? null : cadkit.Shape.namingScheme();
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
      throw new ParametricError("Edge fingerprint requires a stated anchor");
    var validName = (record.name != null && record.naming != null && record.naming == cadkit.Shape.namingScheme())
      ? record.name : null;
    return TopologyFingerprint.fromData(kind,
      surfaceKind(record.surface),
      curveKind(record.curve),
      record.x,
      record.y,
      record.z,
      record.dx,
      record.dy,
      record.dz,
      record.measure,
      record.anchor == "midpoint",
      validName);
  }

  private static function shapeKindName(kind:CadKit.ShapeKind):String {
    if (kind == CadKit.ShapeKind.Face) return "face";
    if (kind == CadKit.ShapeKind.Edge) return "edge";
    if (kind == CadKit.ShapeKind.Vertex) return "vertex";
    throw new ParametricError("unsupported topology reference kind");
  }

  private static function shapeKind(name:String):CadKit.ShapeKind {
    if (name == "face") return CadKit.ShapeKind.Face;
    if (name == "edge") return CadKit.ShapeKind.Edge;
    if (name == "vertex") return CadKit.ShapeKind.Vertex;
    throw new ParametricError("unsupported topology reference kind: " + name);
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
    throw new ParametricError("unsupported surface kind");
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
    throw new ParametricError("unsupported surface kind: " + name);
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
    throw new ParametricError("unsupported curve kind");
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
    throw new ParametricError("unsupported curve kind: " + name);
  }
}
