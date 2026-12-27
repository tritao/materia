package cadkit.parametric;

import cadkit.parametric.GeometricConnectors.GeometricConnectorError;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyExposedConnector;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblySubdefinition;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.JsonText;
import std.wire.JsonWire;
import std.wire.WireFailure;

private class AssemblyDocumentScope {
  public final definitions:Array<AssemblyComponentDefinition> = [];
  public final occurrences:Array<AssemblyComponentOccurrence> = [];
  public final joints:Array<KinematicJoint> = [];
  public final couplings:Array<AssemblyJointCoupling> = [];
  public final mates:Array<AssemblyMate> = [];
  public var hasCouplings:Bool = false;

  public function new() {}
}

typedef AssemblyDefinitionResolver = (String,
  AssemblyComponentOccurrence, Null<AssemblyComponentDefinition>) -> Null<Definition>;

/** An owned relationship whose document endpoint has been removed. */
class AssemblyDocumentDiagnostic extends Exception {
  public final severity:String = "error";
  public final code:String;
  public final subject:String;

  public function new(code:String, subject:String, message:String) {
    this.code = code;
    this.subject = subject;
    super(message);
  }

  override public function toString():String return '$code: $subject: $message';
}

/** Maps mechanical definitions to persistent CadKit document objects and relationships. */
class AssemblyDocuments {
  public static inline final JOINT:String = "cadkit.joint";
  public static inline final COUPLING:String = "cadkit.coupling";
  public static inline final MATE:String = "cadkit.mate";
  static inline final PREFIX:String = "cadkit.assembly.";

  public static function fromDefinition(document:Document,
      definition:AssemblyDefinition,
      ?resolve:AssemblyDefinitionResolver):Element {
    AssemblyDefinitionCodec.validate(definition);
    try GeometricConnectors.checkMates(definition) catch (error:GeometricConnectorError)
      throw new AssemblyDocumentDiagnostic("assembly." + error.code,
      error.connector,
      error.message);
    var ownTransaction = !document.hasActiveTransaction();
    var transaction = ownTransaction ? document.beginTransaction() : null;
    try {
      var result = writeDefinition(document, definition, resolve);
      transaction?.commit();
      return result;
    } catch (error:Exception) {
      transaction?.cancel();
      throw error;
    }
  }

  static function writeDefinition(document:Document,
      definition:AssemblyDefinition,
      resolve:Null<AssemblyDefinitionResolver>):Element {
    AssemblyMemberEvaluator.register();
    for (existing in document.allElements()) {
      if (readOrNull(existing,
        "kind") == "root" && readOrNull(existing, "id") == definition.id) {
        removeAssembly(document,
          existing);
      }
    }
    var root = document.createObject(definition.id);
    put(root, "kind", "root");
    put(root, "id", definition.id);
    root.setProperty(TypedProperty.integer(PREFIX + "schemaVersion", definition.schemaVersion));
    root.setProperty(TypedProperty.boolean(PREFIX + "hasAssemblies", definition.assemblies != null));
    if (definition.lengthUnit != null) put(root, "lengthUnit", definition.lengthUnit);
    if (definition.exposedConnectors != null) put(root, "exposed", JsonWire.encode(definition.exposedConnectors));
    var rootMembers = writeScope(document,
      root,
      "",
      root,
      definition.definitions,
      definition.occurrences,
      definition.couplings,
      definition.exposedConnectors,
      resolve,
      "");
    var scopes = new Map<String, Map<String, Element>>();
    scopes.set("", rootMembers);
    var scopePaths = new Map<String, String>();
    if (definition.assemblies != null) {
      var byId = new Map<String, AssemblySubdefinition>();
      for (nested in definition.assemblies) byId.set(nested.id, nested);
      collectScopePaths(definition.occurrences, byId, "", scopePaths);
    }
    if (definition.assemblies != null) {
      for (nested in definition.assemblies) {
        var holder = document.createObject(nested.id);
        put(holder, "kind", "subdefinition");
        putOwner(holder, root);
        put(holder, "scope", nested.id);
        scopes.set(nested.id,
          writeScope(document,
          root,
          nested.id,
          holder,
          nested.definitions,
          nested.occurrences,
          nested.couplings,
          nested.exposedConnectors,
          resolve,
          scopePaths.get(nested.id)));
      }
    }
    writeJoints(document, root, "", definition.joints, definition.couplings, rootMembers, definition.mates);
    if (definition.assemblies != null) {
      for (nested in definition.assemblies) {
        var nestedMembers = scopes.get(nested.id);
        if (nestedMembers == null) throw 'Unknown nested assembly "${nested.id}"';
        writeJoints(document,
          root,
          nested.id,
          nested.joints,
          nested.couplings,
          nestedMembers,
          nested.mates);
      }
    }
    return root;
  }

  static function collectScopePaths(occurrences:Array<AssemblyComponentOccurrence>,
      byId:Map<String, AssemblySubdefinition>,
      prefix:String,
      paths:Map<String, String>):Void {
    for (occurrence in occurrences) {
      if (occurrence.assembly != null) {
        var nested = byId.get(occurrence.assembly);
        if (nested == null) throw 'Unknown nested assembly "${occurrence.assembly}"';
        var path = prefix + occurrence.id + "/";
        if (!paths.exists(nested.id)) paths.set(nested.id, path);
        collectScopePaths(nested.occurrences, byId, path, paths);
      }
    }
  }

  static function removeAssembly(document:Document, root:Element):Void {
    var owned = [for (element in document.allElements()) if (belongsTo(element, root)) element];
    var ownedIds:Map<String, Bool> = [];
    ownedIds.set(root.id.value, true);
    for (element in owned) ownedIds.set(element.id.value, true);
    for (relationship in document.allRelationships()) {
      if (ownedIds.exists(relationship.source.elementId.value)
        || ownedIds.exists(relationship.target.elementId.value)) {
        document.removeRelationship(relationship.id);
      }
    }
    for (element in owned) document.removeElement(element.id);
    document.removeElement(root.id);
  }

  public static function toDefinition(root:Element):AssemblyDefinition {
    if (root == null || read(root, "kind") != "root") throw "Element is not an assembly root";
    var document = root.document;
    var scopes = new Map<String, AssemblyDocumentScope>();
    var rootScope = new AssemblyDocumentScope();
    rootScope.hasCouplings = bool(root, "hasCouplings");
    scopes.set("", rootScope);
    var subdefinitions:Array<AssemblySubdefinition> = [];
    var nestedScopes:Array<{nested:AssemblySubdefinition, scope:AssemblyDocumentScope}> = [];
    for (element in document.allElements()) {
      if (belongsTo(element, root) && read(element, "kind") == "subdefinition") {
        var scope = read(element, "scope");
        if (scopes.exists(scope)) throw 'Duplicate assembly scope "$scope"';
        var data = new AssemblyDocumentScope();
        data.hasCouplings = bool(element, "hasCouplings");
        scopes.set(scope, data);
        var exposure = readOrNull(element, "exposed");
        var nested:AssemblySubdefinition = {
          id: scope,
          definitions: data.definitions,
          occurrences: data.occurrences,
          joints: data.joints,
          couplings: data.hasCouplings || data.couplings.length > 0 ? data.couplings : null,
          exposedConnectors: exposure != null ? decodeExposed(exposure) : null
        };
        nestedScopes.push({nested: nested, scope: data});
        subdefinitions.push(nested);
      }
    }
    var byElement = new Map<String, {scope:String, id:String}>();
    var seenDefinitions:Map<String, Bool> = [];
    for (element in document.allElements()) {
      if (belongsTo(element, root)) {
        var kind = read(element, "kind");
        if (kind != "component" && kind != "occurrence") continue;
        var scopeName = read(element, "scope"), scope = scopes.get(scopeName);
        if (scope == null) throw 'Unknown assembly scope "$scopeName"';
        if (kind == "component") {
          var record:AssemblyComponentDefinition = switch JsonWire.decode<AssemblyComponentDefinition>(read(element,
            "record")) {
              case Ok(value): value;
              case Err(error): throw new WireFailure(error);
            };
          scope.definitions.push(record);
        } else {
          var recordText = readOrNull(element, "record");
          if (recordText != null) {
            var record:AssemblyComponentDefinition = switch JsonWire.decode<AssemblyComponentDefinition>(recordText) {
              case Ok(value): value;
              case Err(error): throw new WireFailure(error);
            };
            var key = scopeName + "/" + record.id;
            if (!seenDefinitions.exists(key)) {
              scope.definitions.push(record);
              seenDefinitions.set(key, true);
            }
          }
          var assembly = readOrNull(element, "assembly");
          var includePath = readOrNull(element, "includePath"), visible = readOrNull(element, "visible");
          var groupPath = readOrNull(element, "groupPath"), kinds = readOrNull(element, "selectionKinds");
          var includeFolder = readOrNull(element, "includeFolder");
          var selectionKinds:Null<Array<String>> = null;
          if (kinds != null) {
            var parsedKinds = JsonText.parse(kinds, "selectionKinds").asList();
            if (parsedKinds == null) throw "expected selectionKinds array";
            selectionKinds = [for (entry in parsedKinds) {
              var text = entry.asText();
              text ?? std.json.Json.print(entry);
            }];
          }
          var occurrence:AssemblyComponentOccurrence = {
            id: read(element, "id"),
            definition: read(element, "definition"),
            initialPose: element.kind
              == "instance" ? PlacementFrames.toAssemblyFrame(element.localPlacement) : decodeFrame(read(element,
              "initialPose")),
            assembly: assembly,
            grounded: readOrNull(element, "grounded") == "true" ? true : null,
            includePath: includePath,
            visible: visible != null ? visible == "true" : null,
            groupPath: groupPath,
            selectionKinds: selectionKinds,
            includeFolder: includeFolder != null ? includeFolder == "true" : null
          };
          scope.occurrences.push(occurrence);
          byElement.set(element.id.value, {scope: scopeName, id: occurrence.id});
        }
      }
    }
    for (relationship in document.allRelationships()) {
      if (relationship.typeName == JOINT) {
        var parent = byElement.get(relationship.source.elementId.value);
        var child = byElement.get(relationship.target.elementId.value);
        if (parent == null || child == null) {
          if (readRelationshipOrNull(relationship, "owner") == root.id.value) {
            throw new AssemblyDocumentDiagnostic("assembly.missing-joint-endpoint",
              readRelationship(relationship, "id"),
              "Joint endpoint is missing");
          }
          continue;
        }
        var scopeName = readRelationship(relationship, "scope");
        if (parent.scope != scopeName || child.scope != scopeName) throw "Joint crosses assembly scopes";
        var scope = scopes.get(scopeName);
        if (scope == null) throw 'Unknown joint scope "$scopeName"';
        var axis:AssemblyVector = readAxis(relationship);
        var limits:AssemblyJointLimits = readLimits(relationship);
        var tolerance = relationship.property(PREFIX + "closureTolerance");
        var driven = relationship.property(PREFIX + "driven");
        var drivenFlag:Null<Bool> = driven != null && driven.value.asBool() ? true : null;
        var joint:KinematicJoint = {
          id: readRelationship(relationship, "id"),
          type: readRelationship(relationship, "type"),
          role: readRelationship(relationship, "role"),
          parent: parent.id,
          parentConnector: readRelationship(relationship, "parentConnector"),
          child: child.id,
          childConnector: readRelationship(relationship, "childConnector"),
          axis: axis,
          limits: limits,
          defaultValue: number(relationship, "defaultValue"),
          closureTolerance: tolerance?.value?.asFloat(),
          driven: drivenFlag
        };
        scope.joints.push(joint);
      }
    }
    for (relationship in document.allRelationships()) {
      if (relationship.typeName == COUPLING) {
        var source = byElement.get(relationship.source.elementId.value);
        var target = byElement.get(relationship.target.elementId.value);
        if (source == null || target == null) {
          if (readRelationshipOrNull(relationship, "owner") == root.id.value) {
            throw new AssemblyDocumentDiagnostic("assembly.missing-coupling-endpoint",
              readRelationship(relationship, "id"),
              "Coupling endpoint is missing");
          }
          continue;
        }
        var scopeName = readRelationship(relationship, "scope"), scope = scopes.get(scopeName);
        if (scope == null) throw 'Unknown coupling scope "$scopeName"';
        if (source.scope != scopeName || target.scope != scopeName) throw "Coupling crosses assembly scopes";
        scope.couplings.push({
          id: readRelationship(relationship, "id"),
          source: drivingJoint(scope.joints, source.id),
          target: drivingJoint(scope.joints, target.id),
          ratio: number(relationship, "ratio"),
          offset: number(relationship, "offset")
        });
      }
    }
    for (relationship in document.allRelationships()) {
      if (relationship.typeName == MATE) {
        var first = byElement.get(relationship.source.elementId.value);
        var second = byElement.get(relationship.target.elementId.value);
        if (first == null || second == null) {
          if (readRelationshipOrNull(relationship, "owner") == root.id.value) {
            throw new AssemblyDocumentDiagnostic("assembly.missing-mate-endpoint",
              readRelationship(relationship, "id"),
              "Mate endpoint is missing");
          }
          continue;
        }
        var scopeName = readRelationship(relationship, "scope"), scope = scopes.get(scopeName);
        if (scope == null) throw 'Unknown mate scope "$scopeName"';
        if (first.scope != scopeName || second.scope != scopeName) throw "Mate crosses assembly scopes";
        var value = optionalNumber(relationship, "value");
        var mate:AssemblyMate = {
          id: readRelationship(relationship, "id"),
          kind: readRelationship(relationship, "kind"),
          first: first.id,
          firstConnector: readRelationship(relationship, "firstConnector"),
          second: second.id,
          secondConnector: readRelationship(relationship, "secondConnector"),
          axis: readAxis(relationship),
          value: value
        };
        scope.mates.push(mate);
      }
    }
    var updatedSubdefinitions:Array<AssemblySubdefinition> = [];
    for (entry in nestedScopes) {
      var n = entry.nested;
      updatedSubdefinitions.push(entry.scope.mates.length > 0 ? {
        id: n.id,
        definitions: n.definitions,
        occurrences: n.occurrences,
        joints: n.joints,
        couplings: n.couplings,
        exposedConnectors: n.exposedConnectors,
        mates: entry.scope.mates,
        actuators: n.actuators,
        encoders: n.encoders,
        elasticNetworks: n.elasticNetworks,
        sensors: n.sensors,
        switches: n.switches
      } : n);
    }
    subdefinitions = updatedSubdefinitions;
    var unit = readOrNull(root, "lengthUnit");
    var exposed = readOrNull(root, "exposed");
    var definition:AssemblyDefinition = {
      schemaVersion: integer(root, "schemaVersion"),
      id: read(root, "id"),
      definitions: rootScope.definitions,
      occurrences: rootScope.occurrences,
      joints: rootScope.joints,
      couplings: rootScope.hasCouplings || rootScope.couplings.length > 0 ? rootScope.couplings : null,
      mates: rootScope.mates.length > 0 ? rootScope.mates : null,
      assemblies: bool(root, "hasAssemblies") || subdefinitions.length > 0 ? subdefinitions : null,
      lengthUnit: unit,
      exposedConnectors: exposed != null ? decodeExposed(exposed) : null
    };
    sortScope(rootScope);
    for (scope in scopes) {
      if (scope != rootScope) sortScope(scope);
    }
    subdefinitions.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    AssemblyDefinitionCodec.validate(definition);
    return definition;
  }

  /**
    `toDefinition(root)` with its geometric connectors (see `GeometricConnectors`) framed again from the
    current geometry of each component's occurrences, and its mates checked against them. Throws
    `AssemblyDocumentDiagnostic` ("assembly." + the `GeometricConnectorError` code) when a connector's face
    or edge is lost or ambiguous, occurrences of one component place it differently, or a mate asks it for
    what it does not define.
   */
  public static function reframe(root:Element):AssemblyDefinition {
    var definition = toDefinition(root);
    var document = root.document;
    var instances = new Map<String, Array<InstanceElement>>();
    for (element in document.allElements()) {
      if (belongsTo(element, root) && element is InstanceElement
        && read(element, "kind") == "occurrence" && readOrNull(element,
        "assembly") == null) {
        var key = read(element, "scope") + "/" + read(element, "definition");
        var list = instances.get(key);
        if (list == null) {
          list = [];
          instances.set(key, list);
        }
        list.push(element);
      }
    }
    try {
      return GeometricConnectors.reframe(definition,
        (scope, component) -> {
          var list = instances.get(scope + "/" + component);
          if (list == null) return [];
          return [for (instance in list)
            GeometricConnectors.GeometricCandidates.ofShape(document.definitionOutput(instance,
            document.definition(instance.definitionId).primaryGeometryOutput().name))];
        });
    } catch (error:GeometricConnectorError) {
      throw new AssemblyDocumentDiagnostic("assembly." + error.code, error.connector, error.message);
    }
  }

  static function writeScope(document:Document,
      root:Element,
      scope:String,
      holder:Element,
      definitions:Array<AssemblyComponentDefinition>,
      occurrences:Array<AssemblyComponentOccurrence>,
      couplings:Null<Array<AssemblyJointCoupling>>,
      exposed:Null<Array<AssemblyExposedConnector>>,
      resolve:Null<AssemblyDefinitionResolver>,
      path:Null<String>):Map<String, Element> {
    holder.setProperty(TypedProperty.boolean(PREFIX + "hasCouplings", couplings != null));
    if (scope != "" && exposed != null) put(holder, "exposed", JsonWire.encode(exposed));
    var definitionsById = new Map<String, AssemblyComponentDefinition>();
    var fallback = new Map<String, Definition>();
    for (definition in definitions) {
      definitionsById.set(definition.id, definition);
    }
    var members = new Map<String, Element>();
    for (occurrence in occurrences) {
      var component = occurrence.assembly == null ? definitionsById.get(occurrence.definition) : null;
      var instanceDefinition = resolve == null ? null : resolve(path ?? "", occurrence, component);
      if (instanceDefinition == null) {
        instanceDefinition = fallback.get(occurrence.definition);
        if (instanceDefinition == null) {
          instanceDefinition = document.createDefinition(occurrence.definition,
            occurrence.assembly == null ? AssemblyMemberEvaluator.RECIPE : AssemblyMemberEvaluator.NESTED_RECIPE,
            [],
            [new DefinitionOutput("body", DefinitionOutput.Geometry)]);
          var noConnectors:Array<materia.assembly.AssemblyRecord.AssemblyConnector> = [];
          instanceDefinition.setProperty(TypedProperty.text(PREFIX + "connectors",
            JsonWire.encode(component?.connectors ?? noConnectors)));
          if (occurrence.assembly != null) {
            instanceDefinition.setProperty(TypedProperty.text(PREFIX + "subdefinition",
              occurrence.assembly));
          }
          fallback.set(occurrence.definition, instanceDefinition);
        }
      }
      var element = document.createInstance(occurrence.id, instanceDefinition,
        PlacementFrames.fromAssemblyFrame(occurrence.initialPose));
      put(element, "kind", "occurrence");
      putOwner(element, root);
      put(element, "scope", scope);
      if (path != null) put(element, "path", path + occurrence.id);
      put(element, "id", occurrence.id);
      put(element, "definition", occurrence.definition);
      if (component != null) put(element, "record", JsonWire.encode(component));
      if (occurrence.assembly != null) put(element, "assembly", occurrence.assembly);
      if (occurrence.grounded == true) put(element, "grounded", "true");
      // The occurrence's optional fields round-trip with it: include, visibility, functional group, selection kinds.
      if (occurrence.includePath != null) put(element, "includePath", occurrence.includePath);
      if (occurrence.visible != null) put(element, "visible", occurrence.visible ? "true" : "false");
      if (occurrence.groupPath != null) put(element, "groupPath", occurrence.groupPath);
      if (occurrence.selectionKinds != null) {
        put(element, "selectionKinds",
          std.json.Json.print(std.json.JsonValue.List([for (kind in occurrence.selectionKinds)
          std.json.JsonValue.Text(kind)])));
      }
      if (occurrence.includeFolder != null) put(element, "includeFolder", occurrence.includeFolder ? "true" : "false");
      members.set(occurrence.id, element);
    }
    return members;
  }

  static function writeJoints(document:Document,
      root:Element,
      scope:String,
      joints:Array<KinematicJoint>,
      couplings:Null<Array<AssemblyJointCoupling>>,
      members:Map<String, Element>,
      ?mates:Array<AssemblyMate>):Void {
    var children = new Map<String, Element>();
    for (joint in joints) {
      var relationship = document.createRelationship(JOINT,
        reference(document, members.get(joint.parent)),
        reference(document, members.get(joint.child)));
      putRelationship(relationship, "owner", root.id.value);
      putRelationship(relationship, "scope", scope);
      putRelationship(relationship, "id", joint.id);
      putRelationship(relationship, "type", joint.type);
      putRelationship(relationship, "role", joint.role);
      putRelationship(relationship, "parentConnector", joint.parentConnector);
      putRelationship(relationship, "childConnector", joint.childConnector);
      quantity(relationship, "axisX", joint.axis.x);
      quantity(relationship, "axisY", joint.axis.y);
      quantity(relationship, "axisZ", joint.axis.z);
      if (joint.limits.lower != null) quantity(relationship, "limitLower", joint.limits.lower);
      if (joint.limits.upper != null) quantity(relationship, "limitUpper", joint.limits.upper);
      if (joint.limits.velocity != null) quantity(relationship, "limitVelocity", joint.limits.velocity);
      if (joint.limits.effort != null) quantity(relationship, "limitEffort", joint.limits.effort);
      if (joint.limits.overtravel != null) quantity(relationship, "limitOvertravel", joint.limits.overtravel);
      if (joint.limits.acceleration != null) quantity(relationship, "limitAcceleration", joint.limits.acceleration);
      relationship.setProperty(TypedProperty.quantity(PREFIX + "defaultValue",
        QuantityKind.Scalar,
        joint.defaultValue,
        "1"));
      if (joint.closureTolerance != null) {
        relationship.setProperty(TypedProperty.quantity(PREFIX + "closureTolerance",
          QuantityKind.Scalar,
          joint.closureTolerance,
          "1"));
      }
      if (joint.driven == true) relationship.setProperty(TypedProperty.boolean(PREFIX + "driven", true));
      var childElement = members.get(joint.child);
      if (childElement == null) throw "Assembly relationship has a missing occurrence";
      children.set(joint.id, childElement);
    }
    if (couplings != null) {
      for (coupling in couplings) {
        var relationship = document.createRelationship(COUPLING,
          reference(document, children.get(coupling.source)),
          reference(document, children.get(coupling.target)));
        putRelationship(relationship, "owner", root.id.value);
        putRelationship(relationship, "scope", scope);
        putRelationship(relationship, "id", coupling.id);
        relationship.setProperty(TypedProperty.quantity(PREFIX + "ratio", QuantityKind.Scalar, coupling.ratio, "1"));
        relationship.setProperty(TypedProperty.quantity(PREFIX + "offset", QuantityKind.Scalar, coupling.offset, "1"));
      }
    }
    if (mates != null) {
      for (mate in mates) {
        var relationship = document.createRelationship(MATE,
          reference(document, members.get(mate.first)),
          reference(document, members.get(mate.second)));
        putRelationship(relationship, "owner", root.id.value);
        putRelationship(relationship, "scope", scope);
        putRelationship(relationship, "id", mate.id);
        putRelationship(relationship, "kind", mate.kind);
        putRelationship(relationship, "firstConnector", mate.firstConnector);
        putRelationship(relationship, "secondConnector", mate.secondConnector);
        quantity(relationship, "axisX", mate.axis.x);
        quantity(relationship, "axisY", mate.axis.y);
        quantity(relationship, "axisZ", mate.axis.z);
        if (mate.value != null) quantity(relationship, "value", mate.value);
      }
    }
  }

  static function reference(document:Document, element:Null<Element>):ElementReference {
    if (element == null) throw "Assembly relationship has a missing occurrence";
    return new ElementReference(document.id, element.id);
  }

  static function drivingJoint(joints:Array<KinematicJoint>, child:String):String {
    for (joint in joints) {
      if (joint.child == child
        && joint.role == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree
        && AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
        return joint.id;
      }
    }
    throw 'Coupling endpoint "$child" has no driving joint';
  }

  static function decodeExposed(value:String):Array<AssemblyExposedConnector> return switch JsonWire.decode<Array<AssemblyExposedConnector>>(value) {
    case Ok(decoded): decoded;
    case Err(error): throw new WireFailure(error);
  };

  static function decodeFrame(value:String):AssemblyFrame return switch JsonWire.decode<AssemblyFrame>(value) {
    case Ok(decoded): decoded;
    case Err(error): throw new WireFailure(error);
  };

  static function quantity(relationship:Relationship,
      name:String, value:Float):Void relationship.setProperty(TypedProperty.quantity(PREFIX + name,
    QuantityKind.Scalar,
    value,
    "1"));

  static function optionalNumber(relationship:Relationship, name:String):Null<Float> {
    var property = relationship.property(PREFIX + name);
    return property?.value?.asFloat();
  }

  static function readAxis(relationship:Relationship):AssemblyVector {
    if (relationship.property(PREFIX + "axisX") == null) {
      return switch JsonWire.decode<AssemblyVector>(readRelationship(relationship, "axis")) {
        case Ok(value): value;
        case Err(error): throw new WireFailure(error);
      };
    }
    return new AssemblyVector(number(relationship, "axisX"), number(relationship, "axisY"),
      number(relationship, "axisZ"));
  }

  static function readLimits(relationship:Relationship):AssemblyJointLimits {
    if (relationship.property(PREFIX + "axisX") == null) {
      return switch JsonWire.decode<AssemblyJointLimits>(readRelationship(relationship,
        "limits")) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        };
    }
    return {
      lower: optionalNumber(relationship, "limitLower"),
      upper: optionalNumber(relationship, "limitUpper"),
      velocity: optionalNumber(relationship, "limitVelocity"),
      effort: optionalNumber(relationship, "limitEffort"),
      overtravel: optionalNumber(relationship, "limitOvertravel"),
      acceleration: optionalNumber(relationship, "limitAcceleration")
    };
  }

  static function sortScope(scope:AssemblyDocumentScope):Void {
    scope.definitions.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    scope.occurrences.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    scope.joints.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    scope.couplings.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    scope.mates.sort((a, b) -> std.Comparison.compare(a.id, b.id));
  }

  static function put(element:Element, name:String,
      value:String):Void element.setProperty(TypedProperty.text(PREFIX + name,
    value));

  static function putOwner(element:Element,
      root:Element):Void element.setProperty(TypedProperty.elementReference(PREFIX + "owner",
    new ElementReference(root.document.id, root.id)));

  static function belongsTo(element:Element, root:Element):Bool {
    var property = element.property(PREFIX + "owner");
    if (property == null || property.type != TypedProperty.TypeElementReference) return false;
    var reference = property.value.asReference();
    return reference.documentId == root.document.id.value && reference.targetId == root.id.value;
  }

  static function putRelationship(relationship:Relationship,
      name:String, value:String):Void relationship.setProperty(TypedProperty.text(PREFIX + name,
    value));

  static function read(element:Element, name:String):String {
    var property = element.property(PREFIX + name);
    if (property == null) throw 'Missing assembly property "$name"';
    return property.value.asString();
  }

  static function readRelationship(relationship:Relationship, name:String):String {
    var property = relationship.property(PREFIX + name);
    if (property == null) throw 'Missing assembly relationship property "$name"';
    return property.value.asString();
  }

  static function readRelationshipOrNull(relationship:Relationship, name:String):Null<String> {
    var property = relationship.property(PREFIX + name);
    return property?.value?.asString();
  }

  static function readOrNull(element:Element, name:String):Null<String> {
    var property = element.property(PREFIX + name);
    return property?.value?.asString();
  }

  static function bool(element:Element, name:String):Bool {
    var property = element.property(PREFIX + name);
    return property != null && property.value == true;
  }

  static function integer(element:Element, name:String):Int {
    var property = element.property(PREFIX + name);
    if (property == null) throw 'Missing assembly integer property "$name"';
    return property.value.asInt();
  }

  static function number(relationship:Relationship, name:String):Float {
    var property = relationship.property(PREFIX + name);
    if (property == null) throw 'Missing assembly numeric property "$name"';
    return property.value.asFloat();
  }
}
