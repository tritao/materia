package materia.component;

import materia.component.Blueprint;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.document.Block;
import std.document.Document;
import std.expression.Expression;
import std.expression.Value;
import std.json.Json;
import std.text.StringBuilder;

/** Canonical SHA-256 content hash for blueprints. Detects any generator output change
    without relying on hand-bumped integer versions. */
class BlueprintHash {
  public static function digest(blueprint:Blueprint):String
    return Sha256.digest(Bytes.ofString(canonical(blueprint))).toHex();

  public static function canonical(blueprint:Blueprint):String {
    final out = StringBuilder();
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
    if (blueprint.assets.length > 0) {
      final sortedAssets = [for (a in blueprint.assets) a];
      sortedAssets.sort((a, b) -> {
        final cmpSha = std.Comparison.compare(a.sha256, b.sha256);
        if (cmpSha != 0) return cmpSha;
        final cmpAsset = std.Comparison.compare(a.asset, b.asset);
        return cmpAsset != 0 ? cmpAsset : std.Comparison.compare(a.format, b.format);
      });
      out.append("|assets=[");
      for (i in 0...sortedAssets.length) {
        if (i > 0) out.append(",");
        final a = sortedAssets[i];
        out.append("{a=");
        appendText(out, a.asset);
        out.append(",s=");
        appendText(out, a.sha256);
        out.append(",f=");
        appendText(out, a.format);
        out.append("}");
      }
      out.append("]");
    }
    if (blueprint.patterns.length > 0) {
      final sortedPatterns = [for (p in blueprint.patterns) p];
      sortedPatterns.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      out.append("|patterns=[");
      for (i in 0...sortedPatterns.length) {
        if (i > 0) out.append(",");
        appendPattern(out, sortedPatterns[i]);
      }
      out.append("]");
    }
    return out.toString();
  }

  static function appendPattern(out:StringBuilder, p:BlueprintPattern):Void {
    out.append("{id=");
    appendText(out, p.id);
    out.append(",k=");
    out.append(switch p.kind {
      case Linear: "linear";
      case Circular: "circular";
      case Mirror: "mirror";
    });
    out.append(",src=");
    appendText(out, p.source);
    if (p.label != "") {
      out.append(",l=");
      appendText(out, p.label);
    }
    out.append(",n=");
    out.append('${p.count}');
    out.append(",sp=");
    out.append(canonicalFloat(p.spacing));
    out.append(",ax=(");
    out.append(canonicalFloat(p.axisX));
    out.append(",");
    out.append(canonicalFloat(p.axisY));
    out.append(",");
    out.append(canonicalFloat(p.axisZ));
    out.append(")");
    if (p.count2 > 1) {
      out.append(",n2=");
      out.append('${p.count2}');
      out.append(",sp2=");
      out.append(canonicalFloat(p.spacing2));
      out.append(",ax2=(");
      out.append(canonicalFloat(p.axis2X));
      out.append(",");
      out.append(canonicalFloat(p.axis2Y));
      out.append(",");
      out.append(canonicalFloat(p.axis2Z));
      out.append(")");
    }
    if (p.kind == Circular) {
      out.append(",ctr=(");
      out.append(canonicalFloat(p.centerX));
      out.append(",");
      out.append(canonicalFloat(p.centerY));
      out.append(",");
      out.append(canonicalFloat(p.centerZ));
      out.append(")");
      if (p.hasAngleStep) {
        out.append(",step=");
        out.append(canonicalFloat(p.angleStepDeg));
      } else {
        out.append(",tot=");
        out.append(canonicalFloat(p.totalAngleDeg));
      }
      out.append(p.rotateInstances ? ",rot=1" : ",rot=0");
    } else if (p.kind == Mirror) {
      out.append(",po=(");
      out.append(canonicalFloat(p.planeOriginX));
      out.append(",");
      out.append(canonicalFloat(p.planeOriginY));
      out.append(",");
      out.append(canonicalFloat(p.planeOriginZ));
      out.append("),pn=(");
      out.append(canonicalFloat(p.planeNormalX));
      out.append(",");
      out.append(canonicalFloat(p.planeNormalY));
      out.append(",");
      out.append(canonicalFloat(p.planeNormalZ));
      out.append(")");
    }
    if (p.skip.length > 0) {
      final sortedSkip = [for (idx in p.skip) idx];
      sortedSkip.sort((a, b) -> {
        if (a < b) return -1;
        return a > b ? 1 : 0;
      });
      out.append(",skip=[");
      for (i in 0...sortedSkip.length) {
        if (i > 0) out.append(",");
        out.append('${sortedSkip[i]}');
      }
      out.append("]");
    }
    out.append("}");
  }

  static function appendBody(out:StringBuilder, body:BlueprintBody):Void {
    switch body {
      case Part(source):
        appendPartSource(out, source);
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
          if (c.flexible) out.append(",flex=1");
          if (c.jointOverrides != null) {
            final jKeys = [for (k in c.jointOverrides.keys()) k];
            if (jKeys.length > 0) {
              jKeys.sort((a, b) -> std.Comparison.compare(a, b));
              out.append(",jo={");
              for (ji in 0...jKeys.length) {
                if (ji > 0) out.append(",");
                appendText(out, jKeys[ji]);
                out.append(":");
                final jv = c.jointOverrides.get(jKeys[ji]);
                out.append(jv == null ? "nil" : canonicalFloat(jv));
              }
              out.append("}");
            }
          }
          out.append("}");
        }
        out.append("]");
    }
  }

  static function appendPartSource(out:StringBuilder, source:PartBodySource):Void {
    switch source {
      case Features(features):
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
      case HxonSource(documentId, src, params, bodyName):
        out.append("hxonPart{doc=");
        appendText(out, documentId);
        out.append(",src=");
        appendHxonSource(out, src);
        out.append(",p=");
        appendMap(out, params);
        // Written only for a named body, so the digest of every whole part stays what it was.
        if (bodyName != null) {
          out.append(",body=");
          appendText(out, bodyName);
        }
        out.append("}");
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
    final out = StringBuilder();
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

  static function appendHxonSource(out:StringBuilder, source:String):Void {
    switch Document.parse(source) {
      case Ok(doc):
        out.append("ast{im=[");
        for (i in 0...doc.imports.length) {
          if (i > 0) out.append(",");
          appendText(out, doc.imports[i].target);
        }
        out.append("],def=[");
        final topDefaults = doc.files.length > 0 ? doc.files[0].defaultBlocks() : [];
        for (i in 0...topDefaults.length) {
          if (i > 0) out.append(",");
          appendBlock(out, topDefaults[i]);
        }
        out.append("],roots=[");
        for (i in 0...doc.roots.length) {
          if (i > 0) out.append(",");
          appendBlock(out, doc.roots[i]);
        }
        out.append("]}");
      case Err(_):
        out.append("raw:");
        appendText(out, source);
    }
  }

  static function appendBlock(out:StringBuilder, block:Block):Void {
    out.append("{k=");
    appendText(out, block.kind);
    out.append(",l=[");
    for (i in 0...block.labels.length) {
      if (i > 0) out.append(",");
      appendText(out, block.labels[i]);
    }
    out.append("],id=");
    if (block.id == null) out.append("nil") else appendText(out, block.id);
    final sortedFields = [for (f in block.fields) f];
    sortedFields.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    out.append(",f={");
    for (i in 0...sortedFields.length) {
      if (i > 0) out.append(",");
      appendText(out, sortedFields[i].name);
      out.append(":");
      appendExpression(out, sortedFields[i].expression);
    }
    out.append("},def=[");
    for (i in 0...block.defaults.length) {
      if (i > 0) out.append(",");
      appendBlock(out, block.defaults[i]);
    }
    out.append("],ch=[");
    for (i in 0...block.children.length) {
      if (i > 0) out.append(",");
      appendBlock(out, block.children[i]);
    }
    out.append("]}");
  }

  static function appendExpression(out:StringBuilder, expr:Expression):Void {
    switch expr {
      case Decimal(spelling, suffix):
        out.append("D(");
        appendText(out, spelling);
        out.append(",");
        appendText(out, suffix);
        out.append(")");
      case Text(value):
        out.append("T(");
        appendText(out, value);
        out.append(")");
      case Boolean(value):
        out.append(value ? "B(1)" : "B(0)");
      case Nil:
        out.append("Nil");
      case Path(parts):
        out.append("P[");
        for (i in 0...parts.length) {
          if (i > 0) out.append(",");
          appendText(out, parts[i]);
        }
        out.append("]");
      case Reference(id):
        out.append("Ref(");
        appendText(out, id);
        out.append(")");
      case ReferencePath(id, parts):
        out.append("RefP(");
        appendText(out, id);
        out.append(",[");
        for (i in 0...parts.length) {
          if (i > 0) out.append(",");
          appendText(out, parts[i]);
        }
        out.append("])");
      case Items(values):
        out.append("I[");
        for (i in 0...values.length) {
          if (i > 0) out.append(",");
          appendExpression(out, values[i]);
        }
        out.append("]");
      case Record(fields):
        final keys = [for (k in fields.keys()) k];
        keys.sort((a, b) -> std.Comparison.compare(a, b));
        out.append("R{");
        for (i in 0...keys.length) {
          if (i > 0) out.append(",");
          final key = keys[i];
          appendText(out, key);
          out.append(":");
          final val = fields.get(key);
          if (val == null) out.append("nil") else appendExpression(out, val);
        }
        out.append("}");
      case Call(name, arguments):
        out.append("C(");
        appendText(out, name);
        out.append(",[");
        for (i in 0...arguments.length) {
          if (i > 0) out.append(",");
          appendExpression(out, arguments[i]);
        }
        out.append("])");
      case Negative(operand):
        out.append("Neg(");
        appendExpression(out, operand);
        out.append(")");
      case Not(operand):
        out.append("Not(");
        appendExpression(out, operand);
        out.append(")");
      case Binary(op, left, right):
        out.append("Bin(");
        appendText(out, op);
        out.append(",");
        appendExpression(out, left);
        out.append(",");
        appendExpression(out, right);
        out.append(")");
      case Conditional(condition, thenExpr, otherwiseExpr):
        out.append("If(");
        appendExpression(out, condition);
        out.append(",");
        appendExpression(out, thenExpr);
        out.append(",");
        appendExpression(out, otherwiseExpr);
        out.append(")");
    }
  }

  static function appendText(out:StringBuilder, value:String):Void
    out.append(Json.print(Text(value)));
}
