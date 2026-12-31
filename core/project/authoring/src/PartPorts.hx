package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import std.expression.Value;
import std.schema.BlockHeader;
import std.schema.Quantity;

/** One `port` block of a `.part.hxon` document. */
struct PartPortInput {
  public final header:BlockHeader;
  public final kind:String;
  public final anchor:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final axis:Null<Array<Float>>;
  public final x_axis:Null<Array<Float>>;
  public final body:Null<String>;
  public final feature:Null<String>;
  public final selector:Null<String>;
}

/** The ports a `.part.hxon` document declares, as blueprint ports. */
class PartPorts {
  /** Port metadata key naming the body a port is on, for a port that says so. */
  public static inline final BODY = "body";

  public static function extract(ports:Array<PartPortInput>):Result<Array<BlueprintPort>, String> {
    final result:Array<BlueprintPort> = [];
    final seen = Map<String, Bool>();
    for (port in ports) {
      final name = headerLabel(port.header);
      if (seen.exists(name)) return Err('Duplicate port "$name"');
      seen.set(name, true);
      result.push(try buildPort({
        name: name,
        kind: port.kind,
        anchor: port.anchor,
        ox: port.x.amount,
        oy: port.y.amount,
        oz: port.z.amount,
        axis: port.axis,
        xAxis: port.x_axis,
        body: port.body,
        feature: port.feature,
        selector: port.selector
      }));
    }
    return Ok(result);
  }

  static function buildPort(spec:PortSpec):Result<BlueprintPort, String> {
    final metadata = Map<String, Value>();
    if (spec.body != null) metadata.set(BODY, Text(try Blueprint.parseBodyName(spec.body)));
    return switch spec.anchor {
      case "datum":
        final pose = try datumPose(spec.name, spec.ox, spec.oy, spec.oz, spec.axis, spec.xAxis);
        Ok(BlueprintPort.datum(spec.name, spec.kind, pose, metadata));
      case "face", "edge", "axis":
        final selector = spec.selector;
        if (selector == null || selector.trim() == "")
          return Err('Topology port "${spec.name}" requires a non-empty selector');
        final topoKind = switch spec.anchor {
          case "face": TopologyKind.Face;
          case "edge": TopologyKind.Edge;
          default: TopologyKind.Axis;
        };
        Ok(BlueprintPort.topology(spec.name, spec.kind, spec.feature ?? "", topoKind, selector.trim(), metadata));
      default:
        Err('Port "${spec.name}" has unsupported anchor "${spec.anchor}"');
    };
  }

  public static function datumPose(portName:String, ox:Float, oy:Float, oz:Float, axisList:Null<Array<Float>>,
      xAxisList:Null<Array<Float>>):Result<BlueprintPose, String> {
    final z = axisList == null ? [0.0, 0.0, 1.0] : try parseUnitVec(axisList, 'port "$portName" axis');
    var x:Array<Float>;
    if (xAxisList != null) {
      final rawX = try parseUnitVec(xAxisList, 'port "$portName" x_axis');
      final d = dot3(rawX, z);
      final proj = [rawX[0] - z[0] * d, rawX[1] - z[1] * d, rawX[2] - z[2] * d];
      final len = len3(proj);
      if (len < 1e-6) return Err('port "$portName" x_axis must not be parallel to axis');
      x = [proj[0] / len, proj[1] / len, proj[2] / len];
    } else if (axisList == null) {
      x = [1.0, 0.0, 0.0];
    } else {
      final ax = Math.abs(z[0]);
      final ay = Math.abs(z[1]);
      final az = Math.abs(z[2]);
      final seed = if (ax <= ay && ax <= az) [1.0, 0.0, 0.0] else if (ay <= az) [0.0, 1.0, 0.0] else [0.0, 0.0, 1.0];
      final d = dot3(seed, z);
      final proj = [seed[0] - z[0] * d, seed[1] - z[1] * d, seed[2] - z[2] * d];
      final len = len3(proj);
      x = [proj[0] / len, proj[1] / len, proj[2] / len];
    }
    final rawY = cross3(z, x);
    final yLen = len3(rawY);
    final y = [rawY[0] / yLen, rawY[1] / yLen, rawY[2] / yLen];
    final pose = BlueprintPose(ox, oy, oz, x[0], x[1], x[2], y[0], y[1], y[2], z[0], z[1], z[2]);
    if (!pose.isValid()) return Err('port "$portName" produced an invalid datum frame');
    return Ok(pose);
  }

  static function parseUnitVec(values:Array<Float>, owner:String):Result<Array<Float>, String> {
    if (values.length != 3) return Err('$owner requires exactly 3 components');
    for (v in values) {
      if (!Math.isFinite(v)) return Err('$owner components must be finite');
    }
    final len = len3(values);
    if (len < 1e-12) return Err('$owner must not be zero');
    return Ok([values[0] / len, values[1] / len, values[2] / len]);
  }

  static function dot3(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function len3(v:Array<Float>):Float return Math.sqrt(dot3(v, v));

  static function cross3(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

  public static function headerLabel(header:BlockHeader):String
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
}

private typedef PortSpec = {
  name:String,
  kind:String,
  anchor:String,
  ox:Float,
  oy:Float,
  oz:Float,
  axis:Null<Array<Float>>,
  xAxis:Null<Array<Float>>,
  body:Null<String>,
  feature:Null<String>,
  selector:Null<String>
}
