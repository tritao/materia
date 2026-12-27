package materia.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import std.text.StringBuilder;

/**
 * A rigid body of an assembly: the occurrences that fixed joints hold together. Moving joints
 * (revolute, continuous, prismatic) separate bodies, so a body is what actually moves as one piece.
 */
typedef AssemblyBody = {
  /** The occurrence at the body's root; it names the body. */
  var id:String;
  /** Every occurrence in the body: the root first, then the rest in definition order. */
  var occurrences:Array<String>;
  /** The body this one hangs from, or null for a body that no joint carries. */
  var parent:Null<String>;
  /** The moving joint that carries this body, or null when there is none. */
  var joint:Null<String>;
  var jointType:Null<AssemblyJointType>;
}

/** Groups an assembly's occurrences into rigid bodies, for hierarchy views and simulation links. */
class AssemblyBodies {
  /** Bodies in the order their first occurrence appears; only tree joints connect occurrences. */
  public static function of(definition:AssemblyDefinition):Array<AssemblyBody> {
    final incoming = Map<String, KinematicJoint>();
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) incoming.set(joint.child, joint);
    }
    final limit = definition.occurrences.length;
    function rootOf(id:String):String {
      var current = id;
      for (_ in 0...limit + 1) {
        final joint = incoming.get(current);
        if (joint == null || joint.type != AssemblyJointType.Fixed) return current;
        current = joint.parent;
      }
      throw 'Assembly joints form a cycle at "$id"';
    }
    final bodies:Array<AssemblyBody> = [];
    final byRoot = Map<String, AssemblyBody>();
    for (occurrence in definition.occurrences) {
      final root = rootOf(occurrence.id);
      var body = byRoot.get(root);
      if (body == null) {
        final carrier = incoming.get(root);
        body = {
          id: root,
          occurrences: [root],
          parent: carrier == null ? null : rootOf(carrier.parent),
          joint: carrier?.id,
          jointType: carrier?.type
        };
        byRoot.set(root, body);
        bodies.push(body);
      }
      if (occurrence.id != root) body.occurrences.push(occurrence.id);
    }
    return bodies;
  }

  /**
   * A readable name for an occurrence id: each path segment is split at capitals and digits and
   * capitalised, and segments are joined with " › " (`tool/suctionCup` reads `Tool › Suction cup`).
   */
  public static function displayName(id:String):String {
    final parts:Array<String> = [];
    for (segment in id.split("/")) {
      if (segment != "") parts.push(words(segment));
    }
    return parts.length == 0 ? id : parts.join(" › ");
  }

  /** Role labels for one sibling set. Suffixes distinguish spelling variants without exposing paths. */
  public static function occurrenceLabels(ids:Array<String>):Map<String, String> {
    final base = Map<String, String>();
    final counts = Map<String, Int>();
    for (id in ids) {
      final label = displayName(id.splitOnceLast("/")?.after ?? id);
      base.set(id, label);
      final count = counts.get(label);
      counts.set(label, count == null ? 1 : count + 1);
    }
    final ordered = ids.copy();
    std.Comparison.sort(ordered);
    final result = Map<String, String>();
    final used = Map<String, Bool>();
    for (id in ordered) {
      final label = base.get(id);
      if (label == null) throw 'Missing occurrence label "$id"';
      final count = counts.get(label);
      var shown = label;
      if (count != null && count > 1) {
        var index = 1;
        while (used.exists(label + " (" + index + ")") || counts.exists(label + " (" + index + ")")) index++;
        shown = label + " (" + index + ")";
      }
      used.set(shown, true);
      result.set(id, shown);
    }
    return result;
  }

  static function isDigit(c:String):Bool {
    final bytes = c.utf8Bytes();
    if (bytes.length != 1) return false;
    final code = bytes.get(0);
    return code >= 48 && code <= 57;
  }

  static function isUpper(c:String):Bool return c != c.toLowerCase();

  /** Splits at a capital after a lower-case letter and at every letter/digit change. */
  static function words(segment:String):String {
    final out = StringBuilder();
    var previous = "";
    final chars = [for (idx in segment.indices()) segment.slice(idx, segment.indexAfter(idx))];
    for (index in 0...chars.length) {
      final c = chars[index];
      if (c == "-" || c == "_") {
        out.append(" ");
        previous = " ";
        continue;
      }
      final next = index + 1 < chars.length ? chars[index + 1] : "";
      final boundary = previous != ""
        && previous != " "
        && ((isUpper(c) && (!isUpper(previous) || next != next.toUpperCase())) || isDigit(c) != isDigit(previous));
      if (boundary) out.append(" ");
      out.append(c.toLowerCase());
      previous = c;
    }
    final tokens = [for (token in out.toString().split(" ")) if (token != "")
      token == "x" || token == "y" || token == "z" ? token.toUpperCase() : token];
    final text = tokens.join(" ");
    if (text == "") return "";
    final afterFirst = text.indexAfter(text.startIndex());
    return text.slice(text.startIndex(), afterFirst).toUpperCase() + text.slice(afterFirst);
  }
}
