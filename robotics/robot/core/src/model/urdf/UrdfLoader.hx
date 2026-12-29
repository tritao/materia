package materia.robot.model.urdf;

import materia.collision.CollisionGeometry;
import materia.robot.model.CollisionShape;
import materia.robot.model.Transmission;
import std.text.StringBuilder;
import std.text.TextCursor;

/** Minimal XML element tree for expanded URDF documents. */
private class UrdfElement {
  public final children:Array<UrdfElement> = [];
  public final texts:Array<String> = [];

  public function new(public final nodeName:String, final attributes:Map<String, String>) {}

  public function get(name:String):Null<String> return attributes.get(name);

  public function exists(name:String):Bool return attributes.exists(name);

  public function firstElement():Null<UrdfElement> return children.length > 0 ? children[0] : null;

  public function elementsNamed(name:String):Array<UrdfElement>
    return [for (child in children) if (child.nodeName == name) child];

  public static function parse(source:String):UrdfElement {
    final parser = UrdfXmlParser(source);
    return parser.parseDocument();
  }
}

private class UrdfXmlParser {
  var cursor:TextCursor;

  public function new(final source:String) {
    cursor = TextCursor(source);
  }

  public function parseDocument():UrdfElement {
    final root = UrdfElement("#document", Map());
    parseChildren(root, null);
    return root;
  }

  function readUntil(delimiter:String, error:String):String {
    final start = cursor.index();
    final end = source.find(delimiter, start);
    if (end == null) throw error;
    final content = source.slice(start, end);
    final next = TextCursor(source, end);
    next.skipText(delimiter);
    cursor = next;
    return content;
  }

  function parseChildren(parent:UrdfElement, closingTag:Null<String>):Void {
    while (!cursor.atEnd()) {
      final current = cursor.index();
      final lt = source.find("<", current);
      if (lt == null) {
        if (current.isBefore(source.endIndex())) parent.texts.push(unescape(source.slice(current)));
        cursor = TextCursor(source, source.endIndex());
        break;
      }
      if (current.isBefore(lt)) parent.texts.push(unescape(source.slice(current, lt)));
      cursor = TextCursor(source, lt);
      if (cursor.skipText("<!--")) {
        readUntil("-->", "Unterminated XML comment");
      } else if (cursor.skipText("<![CDATA[")) {
        parent.texts.push(readUntil("]]>", "Unterminated XML CDATA"));
      } else if (cursor.skipText("<?")) {
        readUntil("?>", "Unterminated XML processing instruction");
      } else if (cursor.skipText("<!")) {
        readUntil(">", "Unterminated XML declaration");
      } else if (cursor.skipText("</")) {
        final name = readName();
        skipSpace();
        if (!cursor.skip(">".code)) throw 'Expected ">" closing </$name>';
        if (closingTag != null
          && name != closingTag) {
          throw 'Mismatched XML closing tag </$name>, expected </$closingTag>';
        }
        return;
      } else {
        cursor.advance();
        final name = readName();
        if (name == "") throw "Expected XML element name";
        final attributes = Map<String, String>();
        var selfClosing = false;
        while (true) {
          skipSpace();
          if (cursor.atEnd()) throw 'Unterminated XML start tag <$name>';
          if (cursor.skip(">".code)) break;
          if (cursor.skipText("/>")) {
            selfClosing = true;
            break;
          }
          final attrName = readName();
          if (attrName == "") throw 'Expected XML attribute name in <$name>';
          skipSpace();
          if (!cursor.skip("=".code)) throw 'Expected "=" after attribute "$attrName"';
          skipSpace();
          if (cursor.atEnd()) throw 'Expected attribute value for "$attrName"';
          final quote = cursor.peek();
          if (quote != '"'.code && quote != "'".code) throw 'Expected quoted attribute value for "$attrName"';
          cursor.advance();
          final start = cursor.index();
          cursor.skipWhile(c -> c != quote);
          if (cursor.atEnd()) throw 'Unterminated attribute value for "$attrName"';
          attributes.set(attrName, unescape(cursor.sliceFrom(start)));
          cursor.advance();
        }
        final element = UrdfElement(name, attributes);
        parent.children.push(element);
        if (!selfClosing) parseChildren(element, name);
      }
    }
    if (closingTag != null) throw 'Unclosed XML element <$closingTag>';
  }

  function skipSpace():Void {
    cursor.skipWhile(c -> c == " ".code || c == "\t".code || c == "\n".code || c == "\r".code);
  }

  function readName():String {
    final start = cursor.index();
    cursor.skipWhile(c -> c != " ".code && c != "\t".code && c != "\n".code && c != "\r".code && c != ">".code
      && c != "/".code && c != "=".code);
    return cursor.sliceFrom(start);
  }

  static function unescape(text:String):String {
    if (!text.contains("&")) return text;
    final out = StringBuilder();
    var cursor = TextCursor(text);
    while (!cursor.atEnd()) {
      if (cursor.peek() == "&".code) {
        final amp = cursor.index();
        final afterAmp = text.indexAfter(amp);
        final semi = text.find(";", afterAmp);
        if (semi != null) {
          final entity = text.slice(afterAmp, semi);
          final decoded:Null<String> = switch entity {
            case "lt": "<";
            case "gt": ">";
            case "amp": "&";
            case "quot": '"';
            case "apos": "'";
            case _:
              if (entity.startsWith("#x") || entity.startsWith("#X")) {
                final rest = entity.startsWith("#x") ? entity.removePrefix("#x") : entity.removePrefix("#X");
                final code = (switch Int.parse(rest.trim(), 16) {
                  case Ok(v): v;
                  case Err(_): null;
                });
                code != null ? String.fromCharCode(code) : null;
              } else if (entity.startsWith("#")) {
                final code = (switch Int.parse(entity.removePrefix("#").trim()) {
                  case Ok(v): v;
                  case Err(_): null;
                });
                code != null ? String.fromCharCode(code) : null;
              } else {
                null;
              }
          };
          if (decoded != null) {
            out.append(decoded);
            cursor = TextCursor(text, text.indexAfter(semi));
            continue;
          }
        }
      }
      out.appendChar(cursor.advance());
    }
    return out.toString();
  }
}

/** A loaded URDF robot and what the loader could not carry over. */
class UrdfImport {
  /** Human-readable notes on elements that were skipped or approximated. */
  public final warnings:Array<String>;

  public function new(public final model:RobotModel, warnings:Array<String>) {
    this.warnings = warnings;
  }
}

/**
 * Loads an expanded URDF document into a RobotModel (robot/plans/HUMANOID.md,
 * HU-D2). `xacro` must be expanded beforehand.
 *
 * URDF places each joint frame at its child link's origin: `origin` is the
 * child frame in the parent, `axis` is in the joint (child) frame, and inertia
 * is given in the `inertial` frame. A root link named `world` is dropped: a
 * floating joint from it sets `floatingBase`, a fixed one leaves the robot
 * fixed. Box, cylinder and sphere collision geometry becomes collision shapes;
 * mesh references are kept as geometry references. `dynamics` damping and
 * friction become joint damping and friction loss, `mimic` a joint coupling,
 * and a simple `transmission` an actuator.
 */
class UrdfLoader {
  /** Mass given to a link without an `inertial`, which the runtime requires to be positive. */
  public static inline final PLACEHOLDER_MASS = 1e-3;

  public static function load(source:String):UrdfImport {
    final document = UrdfElement.parse(source);
    final robot = document.firstElement();
    if (robot == null || robot.nodeName != "robot") throw "URDF root element must be <robot>";
    final name = robot.get("name");
    final model = RobotModel(name == null || name == "" ? "urdf-robot" : name);
    model.collisionApproximation = CollisionApproximation.None;
    final warnings:Array<String> = [];

    final linkElements:Array<UrdfElement> = robot.elementsNamed("link");
    final jointElements:Array<UrdfElement> = robot.elementsNamed("joint");
    final childLinks = Map<String, Bool>();
    for (joint in jointElements) childLinks.set(required(child(joint, "child"), "link"), true);

    // A `world` root only anchors the robot; it is not a body.
    var world:Null<String> = null;
    for (link in linkElements) {
      final linkName = required(link, "name");
      if (linkName == "world" && !childLinks.exists(linkName)) world = linkName;
    }

    final links = Map<String, Link>();
    for (element in linkElements) {
      final linkName = required(element, "name");
      if (linkName == world) continue;
      if (links.exists(linkName)) throw 'Duplicate URDF link $linkName';
      final link = model.addLink(Link(linkName, "link/" + linkName));
      links.set(linkName, link);
      readInertial(element, link, warnings);
      final visual = element.elementsNamed("visual");
      var visualCount = 0;
      for (visualElement in visual) {
        visualCount++;
        final mesh = meshFile(visualElement);
        if (mesh != null && link.visualGeometry == null) link.visualGeometry = mesh;
      }
      if (visualCount > 1) warnings.push('link $linkName: kept the first of $visualCount visual meshes');
      for (collision in element.elementsNamed("collision")) readCollision(collision, link, warnings);
    }

    final joints = Map<String, Joint>();
    final mimics:Array<{follower:String, leader:String, ratio:Float, offset:Float}> = [];
    for (element in jointElements) {
      final jointName = required(element, "name");
      final type = required(element, "type");
      final parentName = required(child(element, "parent"), "link");
      final childName = required(child(element, "child"), "link");
      if (parentName == world) {
        switch type {
          case "floating":
            model.floatingBase = true;
          case "fixed":
          case _:
            throw 'URDF joint $jointName attaches to world with unsupported type $type';
        }
        continue;
      }
      final parent = links.get(parentName);
      final childLink = links.get(childName);
      if (parent == null || childLink == null) throw 'URDF joint $jointName references an unknown link';
      final jointType = switch type {
        case "revolute":
          JointType.Revolute;
        case "continuous":
          JointType.Continuous;
        case "prismatic":
          JointType.Prismatic;
        case "fixed":
          JointType.Fixed;
        case _:
          throw 'URDF joint $jointName has unsupported type $type';
      };
      if (joints.exists(jointName)) throw 'Duplicate URDF joint $jointName';
      final joint = model.addJoint(Joint(jointName, jointType, parent, childLink, "joint/" + jointName));
      joints.set(jointName, joint);
      final origin = readOrigin(element);
      joint.parentFramePosition = origin.position;
      joint.parentFrameRotation = origin.rotation;
      joint.childFramePosition = [0.0, 0.0, 0.0];
      joint.childFrameRotation = [0.0, 0.0, 0.0, 1.0];
      final axis = child(element, "axis");
      joint.axis = axis == null ? [1.0, 0.0, 0.0] : normalize(vector(axis, "xyz", 3), jointName);
      final limit = child(element, "limit");
      final limits = JointLimits();
      if (limit != null) {
        final effort = limit.exists("effort") ? Math.abs(number(limit, "effort", 0.0)) : 0.0;
        // URDF exporters use zero when no effort rating is supplied.
        limits.effort = effort > 0.0 ? effort : null;
        limits.velocity = limit.exists("velocity") ? Math.abs(number(limit, "velocity", 0.0)) : null;
        if (jointType == JointType.Revolute || jointType == JointType.Prismatic) {
          limits.lower = number(limit, "lower", 0.0);
          limits.upper = number(limit, "upper", 0.0);
        }
      } else if (jointType == JointType.Revolute
        || jointType == JointType.Prismatic) {
        throw 'URDF joint $jointName needs <limit>';
      }
      joint.limits = limits;
      final dynamics = child(element, "dynamics");
      if (dynamics != null) {
        joint.damping = Math.abs(number(dynamics, "damping", 0.0));
        joint.frictionLoss = Math.abs(number(dynamics, "friction", 0.0));
      }
      final mimic = child(element, "mimic");
      if (mimic != null) {
        mimics.push({
          follower: jointName,
          leader: required(mimic, "joint"),
          ratio: number(mimic, "multiplier", 1.0),
          offset: number(mimic, "offset", 0.0)
        });
      }
    }
    for (mimic in mimics) {
      final leader = joints.get(mimic.leader);
      final follower = joints.get(mimic.follower);
      if (leader == null || follower == null) throw 'URDF joint ${mimic.follower} mimics unknown joint ${mimic.leader}';
      model.addCoupling(JointCoupling("coupling/" + mimic.follower,
        leader.id,
        follower.id,
        mimic.ratio,
        mimic.offset));
    }

    for (element in robot.elementsNamed("transmission")) {
      final jointElement = child(element, "joint");
      final actuatorElement = child(element, "actuator");
      if (jointElement == null || actuatorElement == null) {
        warnings.push('transmission ${element.get("name")}: needs one joint and one actuator');
        continue;
      }
      final joint = joints.get(required(jointElement, "name"));
      if (joint == null) throw 'URDF transmission references unknown joint ${jointElement.get("name")}';
      var reduction = 1.0;
      var reductionElement = child(actuatorElement, "mechanicalReduction");
      if (reductionElement == null) reductionElement = child(element, "mechanicalReduction");
      if (reductionElement != null) reduction = parseNumber(text(reductionElement), "mechanicalReduction");
      if (reduction == 0.0) throw 'URDF transmission for ${joint.name} has zero reduction';
      final effort:Null<Float> = joint.limits.effort == null ? null : joint.limits.effort / Math.abs(reduction);
      model.addActuator(Actuator("actuator/" + required(actuatorElement, "name"),
        effort,
        null,
        SimpleTransmission(joint.id, reduction, 0.0)));
    }
    return UrdfImport(model, warnings);
  }

  static function readInertial(element:UrdfElement, link:Link, warnings:Array<String>):Void {
    final inertial = child(element, "inertial");
    if (inertial == null) {
      link.mass = PLACEHOLDER_MASS;
      link.inertiaTensor = [1e-6, 0.0, 0.0, 0.0, 1e-6, 0.0, 0.0, 0.0, 1e-6];
      warnings.push('link ${link.name}: no <inertial>; given a ${PLACEHOLDER_MASS} kg placeholder mass');
      return;
    }
    final massElement = child(inertial, "mass");
    if (massElement == null) throw 'URDF link ${link.name} inertial needs <mass>';
    link.mass = number(massElement, "value", 0.0);
    final origin = readOrigin(inertial);
    link.centerOfMass = origin.position;
    final inertia = child(inertial, "inertia");
    if (inertia == null) throw 'URDF link ${link.name} inertial needs <inertia>';
    final ixx = number(inertia,
      "ixx", 0.0);
    final ixy = number(inertia, "ixy", 0.0);
    final ixz = number(inertia, "ixz", 0.0);
    final iyy = number(inertia,
      "iyy",
      0.0);
    final iyz = number(inertia,
      "iyz",
      0.0);
    final izz = number(inertia,
      "izz",
      0.0);
    final local = [ixx, ixy, ixz, ixy, iyy, iyz, ixz, iyz, izz];
    // Inertia is given in the inertial frame; the model keeps it in link axes: R I R^T.
    final r = rotationMatrix(origin.rotation);
    final result = [for (_ in 0...9) 0.0];
    for (row in 0...3) {
      for (column in 0...3) {
        var sum = 0.0;
        for (a in 0...3) {
          for (b in 0...3) sum += r[row * 3 + a] * local[a * 3 + b] * r[column * 3 + b];
        }
        result[row * 3 + column] = sum;
      }
    }
    link.inertiaTensor = result;
  }

  static function readCollision(element:UrdfElement, link:Link, warnings:Array<String>):Void {
    final geometry = child(element, "geometry");
    if (geometry == null) throw 'URDF link ${link.name} collision needs <geometry>';
    final shape = geometry.firstElement();
    if (shape == null) throw 'URDF link ${link.name} collision geometry is empty';
    final origin = readOrigin(element);
    final primitive:Null<CollisionGeometry> = switch shape.nodeName {
      case "box":
        final size = vector(shape, "size", 3);
        CollisionGeometry.Box(size[0] / 2, size[1] / 2, size[2] / 2);
      case "sphere":
        CollisionGeometry.Sphere(number(shape, "radius", 0.0));
      case "cylinder":
        CollisionGeometry.Cylinder(number(shape, "radius", 0.0), number(shape, "length", 0.0) / 2);
      case "mesh":
        if (link.collisionGeometry == null) link.collisionGeometry = required(shape, "filename");
        warnings.push('link ${link.name}: collision mesh ${shape.get("filename")} is kept as a reference, not a collision shape');
        null;
      case other:
        throw 'URDF link ${link.name} has unsupported collision geometry $other';
    };
    if (primitive != null) link.collisionShapes.push(CollisionShape(primitive, origin.position, origin.rotation));
  }

  static function meshFile(element:UrdfElement):Null<String> {
    final geometry = child(element, "geometry");
    final mesh = geometry == null ? null : child(geometry, "mesh");
    return mesh?.get("filename");
  }

  static function readOrigin(element:UrdfElement):{position:Array<Float>, rotation:Array<Float>} {
    final origin = child(element, "origin");
    if (origin == null) return {position: [0.0, 0.0, 0.0], rotation: [0.0, 0.0, 0.0, 1.0]};
    final position = origin.exists("xyz") ? vector(origin, "xyz", 3) : [0.0, 0.0, 0.0];
    final rpy = origin.exists("rpy") ? vector(origin, "rpy", 3) : [0.0, 0.0, 0.0];
    return {position: position, rotation: fromRollPitchYaw(rpy[0], rpy[1], rpy[2])};
  }

  /** URDF rpy turns about the fixed X, then Y, then Z axes: q = qz * qy * qx, in x, y, z, w order. */
  static function fromRollPitchYaw(roll:Float, pitch:Float, yaw:Float):Array<Float> {
    final cr = Math.cos(roll / 2);
    final sr = Math.sin(roll / 2);
    final cp = Math.cos(pitch / 2);
    final sp = Math.sin(pitch / 2);
    final cy = Math.cos(yaw / 2);
    final sy = Math.sin(yaw / 2);
    return [
      sr * cp * cy - cr * sp * sy,
      cr * sp * cy + sr * cp * sy,
      cr * cp * sy - sr * sp * cy,
      cr * cp * cy + sr * sp * sy
    ];
  }

  static function rotationMatrix(q:Array<Float>):Array<Float> {
    final x = q[0];
    final y = q[1];
    final z = q[2];
    final w = q[3];
    return [
      1 - 2 * (y * y + z * z),
      2 * (x * y - z * w),
      2 * (x * z + y * w),
      2 * (x * y + z * w),
      1 - 2 * (x * x + z * z),
      2 * (y * z - x * w),
      2 * (x * z - y * w),
      2 * (y * z + x * w),
      1 - 2 * (x * x + y * y)
    ];
  }

  static function normalize(values:Array<Float>, jointName:String):Array<Float> {
    final length = Math.sqrt(values[0] * values[0] + values[1] * values[1] + values[2] * values[2]);
    if (!(length > 0.0)) throw 'URDF joint $jointName has a zero axis';
    return [for (value in values) value / length];
  }

  static function child(element:UrdfElement, name:String):Null<UrdfElement> {
    for (found in element.elementsNamed(name)) return found;
    return null;
  }

  static function required(element:Null<UrdfElement>, attribute:String):String {
    if (element == null) throw 'URDF element is missing where "$attribute" is required';
    final value = element.get(attribute);
    if (value == null || value == "") throw 'URDF <${element.nodeName}> needs attribute "$attribute"';
    return value;
  }

  static function number(element:UrdfElement, attribute:String, fallback:Float):Float {
    final value = element.get(attribute);
    return value == null ? fallback : parseNumber(value, attribute);
  }

  static function vector(element:UrdfElement, attribute:String, length:Int):Array<Float> {
    final parts = [for (part in required(element, attribute).trim().split(" ")) if (part != "") part];
    if (parts.length != length) throw 'URDF attribute "$attribute" needs $length numbers';
    return [for (part in parts) parseNumber(part, attribute)];
  }

  static function text(element:UrdfElement):String return element.texts.join("").trim();

  static function parseNumber(text:String, what:String):Float {
    final value = Float.parse(text.trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(value)) throw 'URDF value "$text" for $what is not a number';
    return value;
  }
}
