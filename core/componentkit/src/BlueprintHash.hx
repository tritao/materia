package componentkit;

import componentkit.Blueprint;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.expression.Value;
import std.json.Json;
import std.text.StringBuilder;

/** Canonical SHA-256 content hash for blueprints. Detects any generator output change
    without relying on hand-bumped integer versions. */
class BlueprintHash {
  public static function digest(blueprint:Blueprint):String
    return Sha256.digest(Bytes.ofString(canonical(blueprint))).toHex();

  public static function canonical(blueprint:Blueprint):String {
    final out = new StringBuilder();
    out.append("blueprint:v1|id=");
    appendText(out, blueprint.componentId);
    out.append("|ver=");
    appendText(out, blueprint.version);
    out.append("|body=");
    appendBody(out, blueprint.body);

    final sortedPorts = [for (p in blueprint.ports) p];
    sortedPorts.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    out.append("|ports=[");
    for (i in 0...sortedPorts.length) {
      if (i > 0) out.append(",");
      appendPort(out, sortedPorts[i]);
    }
    out.append("]");

    final encodedFacets = [for (f in blueprint.facets) encodeFacet(f)];
    encodedFacets.sort((a, b) -> std.Comparison.compare(a, b));
    out.append("|facets=[");
    for (i in 0...encodedFacets.length) {
      if (i > 0) out.append(",");
      out.append(encodedFacets[i]);
    }
    out.append("]");

    out.append("|findings=[");
    for (i in 0...blueprint.findings.length) {
      if (i > 0) out.append(",");
      final f = blueprint.findings[i];
      out.append("{c=");
      appendText(out, f.code);
      out.append(",i=");
      appendText(out, f.id);
      out.append(",s=");
      appendText(out, f.severity);
      out.append(",m=");
      appendText(out, f.message);
      out.append("}");
    }
    out.append("]");
    return out.toString();
  }

  static function appendBody(out:StringBuilder, body:BlueprintBody):Void {
    switch body {
      case FeatureGraph(features):
        out.append("features[");
        for (i in 0...features.length) {
          if (i > 0) out.append(",");
          final f = features[i];
          out.append("{id=");
          appendText(out, f.id);
          out.append(",k=");
          appendText(out, f.kind);
          out.append(",f=");
          appendMap(out, f.fields);
          out.append("}");
        }
        out.append("]");
      case HxonPart(documentId, source, params):
        out.append("hxonPart{doc=");
        appendText(out, documentId);
        out.append(",src=");
        appendText(out, source);
        out.append(",p=");
        appendMap(out, params);
        out.append("}");
      case PinnedAsset(path, sha256, format):
        out.append("asset{path=");
        appendText(out, path);
        out.append(",sha=");
        appendText(out, sha256);
        out.append(",fmt=");
        appendText(out, format);
        out.append("}");
      case SubAssembly(children):
        out.append("sub[");
        for (i in 0...children.length) {
          if (i > 0) out.append(",");
          final c = children[i];
          out.append("{id=");
          appendText(out, c.id);
          out.append(",cid=");
          appendText(out, c.componentId);
          out.append(",ver=");
          appendText(out, c.version);
          out.append(",in=");
          appendMap(out, c.inputs);
          out.append(",pose=");
          appendPose(out, c.pose);
          out.append("}");
        }
        out.append("]");
    }
  }

  static function appendPort(out:StringBuilder, port:BlueprintPort):Void {
    out.append("{n=");
    appendText(out, port.name);
    out.append(",k=");
    appendText(out, port.kind);
    out.append(",a=");
    switch port.anchor {
      case DatumFrame(pose):
        out.append("datum:");
        appendPose(out, pose);
      case TopologyAnchor(target):
        out.append("topo{f=");
        appendText(out, target.feature);
        out.append(",k=");
        out.append(switch target.kind {
          case Face: "face";
          case Edge: "edge";
          case Axis: "axis";
          case Vertex: "vertex";
          case Point: "point";
        });
        out.append(",s=");
        appendText(out, target.selector);
        out.append("}");
    }
    out.append(",m=");
    appendMap(out, port.metadata);
    out.append("}");
  }

  static function encodeFacet(facet:BlueprintFacet):String {
    final out = new StringBuilder();
    out.append("{k=");
    appendText(out, facet.kind);
    out.append(",f=");
    appendMap(out, facet.fields);
    out.append("}");
    return out.toString();
  }

  static function appendPose(out:StringBuilder, p:BlueprintPose):Void {
    out.append("(");
    final nums = [p.ox, p.oy, p.oz, p.xx, p.xy, p.xz, p.yx, p.yy, p.yz, p.zx, p.zy, p.zz];
    for (i in 0...nums.length) {
      if (i > 0) out.append(",");
      out.append(canonicalFloat(nums[i]));
    }
    out.append(")");
  }

  static function appendMap(out:StringBuilder, map:Map<String, Value>):Void {
    final keys = [for (k in map.keys()) k];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    out.append("{");
    for (i in 0...keys.length) {
      if (i > 0) out.append(",");
      final key = keys[i];
      appendText(out, key);
      out.append(":");
      final value = map.get(key);
      if (value == null) out.append("nil") else appendValue(out, value);
    }
    out.append("}");
  }

  static function appendValue(out:StringBuilder, value:Value):Void {
    switch value {
      case Number(amount, dimension):
        out.append("N(");
        out.append(canonicalFloat(amount));
        out.append(",");
        appendText(out, dimension);
        out.append(")");
      case Text(text):
        out.append("T(");
        appendText(out, text);
        out.append(")");
      case Boolean(v):
        out.append(v ? "B(1)" : "B(0)");
      case Nil:
        out.append("Nil");
      case List(items):
        out.append("L[");
        for (i in 0...items.length) {
          if (i > 0) out.append(",");
          appendValue(out, items[i]);
        }
        out.append("]");
      case Record(fields):
        out.append("R");
        appendMap(out, fields);
    }
  }

  static function canonicalFloat(v:Float):String {
    if (Math.isNaN(v)) return "NaN";
    if (!Math.isFinite(v)) return v > 0 ? "+Inf" : "-Inf";
    final normalized = v == 0.0 ? 0.0 : v;
    return '${normalized}';
  }

  static function appendText(out:StringBuilder, value:String):Void
    out.append(Json.print(Text(value)));
}
