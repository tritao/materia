package projectkit.authoring;

import runtime.TypeInfo;
import runtime.TypeInfo.TypeInfoNode;
import std.schema.Schema;

/**
 * Shared struct-to-HXON schema derivation helper for `projectkit.authoring`.
 *
 * Propagates `@:Labels(...)` annotations declared on nested child struct `header:BlockHeader`
 * fields up onto their owning child block nodes (since `TypeInfo` attaches struct-level metadata
 * only to the root descriptor) and applies optional keyword-safe field/child renames (such as
 * `packages` -> `package` and `method` -> `function`).
 */
internal class AuthoringStructSchema {
  internal static function derive(info:TypeInfo, rootKind:String,
      ?renames:Map<String, String>):Result<Schema, String> {
    final enriched:TypeInfo = {
      version: info.version,
      name: info.name,
      type: info.type,
      sourceKind: info.sourceKind,
      interfaces: info.interfaces,
      flat: info.flat,
      portable: info.portable,
      size: info.size,
      alignment: info.alignment,
      annotations: info.annotations,
      annotationValues: info.annotationValues,
      fields: [for (field in info.fields) transformNode(field, renames)],
      arguments: info.arguments,
      hash: info.hash
    };
    return Schema.fromStruct(enriched, rootKind);
  }

  static function transformNode(node:TypeInfoNode, renames:Null<Map<String, String>>):TypeInfoNode {
    final fields = [for (f in node.fields) transformNode(f, renames)];
    final arguments = [for (a in node.arguments) transformNode(a, renames)];
    var annotations = node.annotations;
    var annotationValues = node.annotationValues;
    if (annotationValues.length == 0) {
      for (f in fields) {
        if (f.name == "header"
          && (f.type == "class:std.schema.BlockHeader<>" || f.type == "class:BlockHeader<>")
          && f.annotationValues.length > 0) {
          annotations = f.annotations;
          annotationValues = f.annotationValues;
          break;
        }
      }
    }
    final mappedName = renames?.get(node.name) ?? node.name;
    final mappedType = (node.type == "enum:std.json.JsonValue<>" || node.type == "enum:JsonValue<>") ? "Any"
      : node.type;
    return {
      name: mappedName,
      type: mappedType,
      flat: node.flat,
      portable: node.portable,
      size: node.size,
      alignment: node.alignment,
      offset: node.offset,
      defaultValue: node.defaultValue,
      annotations: annotations,
      annotationValues: annotationValues,
      fields: fields,
      arguments: arguments,
      recursive: node.recursive,
      quantity: node.quantity
    };
  }
}
