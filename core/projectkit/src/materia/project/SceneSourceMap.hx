package materia.project;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.SceneArtifact.SceneArtifactData;
import std.collections.ReadonlyArray;
import std.json.JsonObject;
import std.json.JsonValue;

/** Producer-declared source links; IDs are opaque and never inferred from labels. */
@:wire typedef SceneSourceMap = {
  @:id(1) var features:Array<SceneSourceFeature>;
  @:id(2) var members:Array<SceneSourceMember>;
}
@:wire typedef SceneSourceFeature = {
  @:id(1) var id:String;
  @:id(2) var label:String;
  @:id(3) var occurrence:String;
  @:id(4) var faces:Array<Int>;
  @:id(5) var whole:Bool;
}
@:wire typedef SceneSourceMember = {
  @:id(1) var occurrence:String;
  @:id(2) var sources:Array<String>;
  @:id(3) var shared:Bool;
}
@:wire typedef SceneNavigation = {
  @:id(1) var occurrence:String;
  @:id(2) var label:String;
  @:id(3) var variant:String;
  @:id(4) var target:String;
}

class SceneSourceMaps {
  public static function decode(raw:JsonValue):SceneSourceMap return decodeJson(raw);

  public static function decodeNavigation(raw:JsonValue):Array<SceneNavigation> return decodeNavigationJson(raw);

  static function jsonFields(raw:Null<JsonValue>, names:Array<String>):JsonObject {
    final obj = raw?.asObject();
    if (obj == null) throw "Invalid scene source record";
    for (entry in obj) {
      if (!names.contains(entry.name)) throw "Unknown scene source field: " + entry.name;
    }
    for (name in names) {
      if (!obj.has(name)) throw "Missing scene source field: " + name;
    }
    return obj;
  }

  static function jsonArray(raw:Null<JsonValue>):Array<JsonValue> {
    final values = raw?.asList();
    if (values == null) throw "Scene source field must be an array";
    if (values.length > 100000) throw "Scene source array is too large";
    return values;
  }

  static function jsonString(raw:Null<JsonValue>):String {
    final value = raw?.asText();
    if (value == null) throw "Scene source field must be text";
    text(value);
    return value;
  }

  public static function decodeJson(raw:JsonValue):SceneSourceMap {
    final obj = jsonFields(raw, ["features", "members"]);
    return {features: [for (featureValue in jsonArray(obj.field("features"))) {
      final feature = jsonFields(featureValue, ["id", "label", "occurrence", "faces", "whole"]);
      final whole = feature.bool("whole");
      if (whole == null) throw "Whole source flag must be boolean";
      final faces:Array<Int> = [];
      for (face in jsonArray(feature.field("faces"))) {
        switch face {
          case Integer(v) if (v >= -2147483648 && v <= 2147483647): faces.push(v.toInt());
          case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && Math.floor(v) == v): faces.push(v.toInt());
          case _: throw "Source face must be an integer";
        }
      }
      {
        id: jsonString(feature.field("id")),
        label: jsonString(feature.field("label")),
        occurrence: jsonString(feature.field("occurrence")),
        faces: faces,
        whole: (whole: Bool)
      };
    }],
      members: [for (memberValue in jsonArray(obj.field("members"))) {
      final member = jsonFields(memberValue, ["occurrence", "sources", "shared"]);
      final shared = member.bool("shared");
      if (shared == null) throw "Shared source flag must be boolean";
      {
        occurrence: jsonString(member.field("occurrence")),
        shared: (shared: Bool),
        sources: [for (source in jsonArray(member.field("sources"))) jsonString(source)]
      };
    }]};
  }

  public static function decodeNavigationJson(raw:JsonValue):Array<SceneNavigation> {
    return [for (linkValue in jsonArray(raw)) {
      final link = jsonFields(linkValue, ["occurrence", "label", "variant", "target"]);
      {
        occurrence: jsonString(link.field("occurrence")),
        label: jsonString(link.field("label")),
        variant: jsonString(link.field("variant")),
        target: jsonString(link.field("target"))
      };
    }];
  }

  public static function validate(map:SceneSourceMap, data:SceneArtifactData):Void {
    if (data.assemblyDefinition == null) throw "Source links require assembly occurrences";
    final flat = AssemblyDefinitionFlattener.flattenView(data.assemblyDefinition);
    final occurrences = [for (item in flat.occurrences) item.id => item.definition];
    final parts = [for (part in data.parts) part.id => part];
    final sources = Map<String, Bool>();
    for (feature in map.features) {
      text(feature.id);
      text(feature.label);
      if (sources.exists(feature.id)) throw "Duplicate scene source: " + feature.id;
      sources.set(feature.id, true);
      final defId = occurrences.get(feature.occurrence);
      final part = defId == null ? null : parts.get(defId);
      if (part == null) throw "Unknown scene source occurrence: " + feature.occurrence;
      if (feature.whole && feature.faces.length > 0) throw "Whole source surface cannot also name faces";
      final faces = [for (range in part.faceRanges) range.faceIndex => true];
      final seen = Map<Int, Bool>();
      for (face in feature.faces) {
        if (!faces.exists(face) || seen.exists(face)) throw "Invalid source face: " + feature.id;
        seen.set(face, true);
      }
    }
    final seen = Map<String, Bool>();
    for (member in map.members) {
      if (!occurrences.exists(member.occurrence)
        || seen.exists(member.occurrence)) {
        throw "Invalid source member: " + member.occurrence;
      }
      seen.set(member.occurrence, true);
      if ((member.sources.length
        == 0) != member.shared) {
        throw "Source member needs source IDs or shared-hardware declaration";
      }
      final ids = Map<String, Bool>();
      for (id in member.sources) {
        if (!sources.exists(id) || ids.exists(id)) throw "Invalid member source: " + id;
        ids.set(id, true);
      }
    }
  }
  public static function tooling(map:SceneSourceMap, id:String):Array<String> return [for (member in map.members)
    if (member.sources.contains(id)) member.occurrence];
  public static function sources(map:SceneSourceMap, id:String):ReadonlyArray<String> {
    for (member in map.members) {
      if (member.occurrence == id) return member.sources;
    }
    return [];
  }
  public static function text(value:String):Void {
    if (value == null || value.trim() == "" || value.byteLength() > 4096) throw "Invalid scene source text";
    final bytes = value.utf8Bytes();
    for (index in 0...bytes.length) {
      if (bytes.get(index) == 0) throw "Invalid scene source text";
    }
  }
}
