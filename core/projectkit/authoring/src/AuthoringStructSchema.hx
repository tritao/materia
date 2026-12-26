package projectkit.authoring;

import runtime.TypeInfo;
import runtime.TypeInfo.TypeInfoNode;
import std.schema.Schema;

/**
 * Shared struct-to-HXON schema derivation helper for `projectkit.authoring`.
 *
 * Applies keyword-safe field/child renames (such as `packages` -> `package` and
 * `method` -> `function`) before delegating directly to `Schema.fromStruct`.
 */
internal class AuthoringStructSchema {
  internal static function derive(info:TypeInfo, rootKind:String,
      ?renames:Map<String, String>):Result<Schema, String> {
    if (renames == null) return Schema.fromStruct(info, rootKind);
    final mapped:TypeInfo = {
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
      fields: [for (field in info.fields) renameNode(field, renames)],
      arguments: info.arguments,
      hash: info.hash
    };
    return Schema.fromStruct(mapped, rootKind);
  }

  static function renameNode(node:TypeInfoNode, renames:Map<String, String>):TypeInfoNode {
    return {
      name: renames.get(node.name) ?? node.name,
      type: node.type,
      flat: node.flat,
      portable: node.portable,
      size: node.size,
      alignment: node.alignment,
      offset: node.offset,
      defaultValue: node.defaultValue,
      doc: node.doc,
      enumValues: node.enumValues,
      annotations: node.annotations,
      annotationValues: node.annotationValues,
      fields: [for (f in node.fields) renameNode(f, renames)],
      arguments: [for (a in node.arguments) renameNode(a, renames)],
      recursive: node.recursive,
      quantity: node.quantity
    };
  }
}
