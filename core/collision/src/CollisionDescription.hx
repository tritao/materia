package materia.collision;

import materia.collision.DescribedObject.DescribedObjectOptions;
import materia.spatial.Transform3;

private struct DescriptionPairMargin {
  public final first:Int;
  public final second:Int;
  public final air:Float;
  public final contact:Float;
}

private struct HeldMarginBase {
  public final body:Int;
  public final first:Int;
  public final second:Int;
  public final authored:Null<DescriptionPairMargin>;
}

/**
 * A cell's collision description (COLLISION.md CL3): bodies with their
 * groups and poses, shapes on them, rules with their reasons, the
 * articulations and their reference configurations, and the assumptions the
 * geometry makes (CL-D8). Geometry sources (RobotKit, CadKit through
 * cadbridge, terrain) add to it; `build` turns it into a `CollisionWorld`.
 * It is plain data, so the same description can feed other consumers (the
 * simulation, CL3b).
 */
class CollisionDescription {
  /** Air and process margins belong to the same description as its pair rules. */
  public var margins:CollisionMargins {
    get return marginTable(false);
  }
  public var contactMargins:CollisionMargins {
    get return marginTable(true);
  }
  public final defaultMargin:Float;
  var groups:Int = 1;
  final pairMargins:Map<String, DescriptionPairMargin> = Map();
  final objectMargins:Map<String, DescriptionPairMargin> = Map();
  final heldMarginBases:Map<String, HeldMarginBase> = Map();
  var airTable:Null<CollisionMargins> = null;
  var contactTable:Null<CollisionMargins> = null;
  public final bodies:Array<DescribedBody> = [];
  public final objects:Array<DescribedObject> = [];
  final bodyRuleIndex:Map<String, Int> = Map();
  final objectRuleIndex:Map<String, Int> = Map();
  public final bodyRules:Array<DescribedRule> = [];
  public final objectRules:Array<DescribedRule> = [];
  public final articulations:Array<DescribedArticulation> = [];
  /** What the geometry approximates or ignores, once each, in the order noted. */
  public final assumptions:Array<String> = [];

  public function new(margin:Float = 0.0) {
    defaultMargin = margin;
    if (!Math.isFinite(margin) || margin < 0) throw "Collision description needs a finite nonnegative margin";
  }

  /** Appends another scene, remapping its body/object references and rules. */
  public function append(other:CollisionDescription):Void {
    if (other == this) throw "Cannot append a collision description to itself";
    final bodyIds = [for (body in other.bodies) addBody(body.name, body.group, body.fixed, body.pose)];
    final objectIds = [for (object in other.objects) addObject(object.name,
      object.body < 0 ? -1 : bodyIds[object.body],
      object.offset,
      object.geometry,
      {
        inflation: object.inflation,
        source: object.source,
        member: object.member,
        tool: object.tool
      })];
    for (rule in other.bodyRules) {
      setBodyRule(rule.a < 0 ? -1 : bodyIds[rule.a],
        rule.b < 0 ? -1 : bodyIds[rule.b],
        rule.rule,
        rule.reason);
    }
    for (rule in other.objectRules) setObjectRule(objectIds[rule.a], objectIds[rule.b], rule.rule, rule.reason);
    for (articulation in other.articulations) {
      addArticulation(articulation.name,
        [for (body in articulation.bodies) bodyIds[body]],
        articulation.reference);
    }
    for (margin in other.pairMargins) setGroupMargins(margin.first, margin.second, margin.air, margin.contact);
    // Stored sides are -1 where unset; a contact-only margin must stay contact-only.
    for (margin in other.objectMargins) {
      setObjectMargins(objectIds[margin.first],
        objectIds[margin.second],
        margin.air < 0 ? null : margin.air,
        margin.contact < 0 ? null : margin.contact);
    }
    for (base in other.heldMarginBases) {
      final a = objectIds[base.first];
      final b = objectIds[base.second];
      final original = base.authored;
      heldMarginBases.set(pairKey(a, b),
        HeldMarginBase(body: bodyIds[base.body],
        first: a,
        second: b,
        authored: original == null ? null : original with {first: a, second: b}));
    }
    for (assumption in other.assumptions) note(assumption);
  }

  public function copy():CollisionDescription {
    final result = CollisionDescription(defaultMargin);
    result.append(this);
    return result;
  }

  /** Adds a body; `pose` is where it starts (an articulation's bodies start at its reference). */
  public function addBody(name:String, group:Int, fixed:Bool, ?pose:Transform3):Int {
    if (group < 0) throw 'Collision body "$name" needs a group from 0';
    if (group >= groups) {
      groups = group + 1;
      airTable = null;
      contactTable = null;
    }
    bodies.push(DescribedBody(name, group, fixed, pose ?? Transform3.identity()));
    return bodies.length - 1;
  }

  /** Adds a shape on `body` (-1: the world) at `offset`; `options.source` says what it approximates. */
  public function addObject(name:String,
      body:Int,
      offset:Transform3,
      geometry:CollisionGeometry,
      ?options:DescribedObjectOptions):Int {
    final inflation = options?.inflation ?? 0.0;
    if (body < -1 || body >= bodies.length) throw 'Collision object "$name" is on an unknown body $body';
    if (!Math.isFinite(inflation)
      || inflation < 0) {
      throw 'Collision object "$name" needs a finite, nonnegative inflation';
    }
    objects.push(DescribedObject(name, body, offset, geometry, options));
    return objects.length - 1;
  }

  /** Adds a fixed body at `pose` with one shape on it; returns the object. */
  public function addFixed(name:String,
      pose:Transform3,
      geometry:CollisionGeometry,
      group:Int,
      inflation:Float = 0.0,
      source:String = "primitive"):Int {
    final body = addBody(name, group, true, pose);
    return addObject(name, body, Transform3.identity(), geometry, {inflation: inflation, source: source});
  }

  public function setBodyRule(a:Int, b:Int, rule:CollisionPairRule, reason:CollisionPairStatus):Void {
    if (a == b || a < -1 || b < -1 || a >= bodies.length || b >= bodies.length) throw 'Bad body rule $a-$b';
    final key = pairKey(a, b);
    final index = bodyRuleIndex.get(key);
    final value = DescribedRule(a, b, rule, reason);
    if (index != null) {
      bodyRules[index] = value;
    }
    else {
      bodyRuleIndex.set(key, bodyRules.length);
      bodyRules.push(value);
    }
  }

  public function setObjectRule(a:Int, b:Int, rule:CollisionPairRule, reason:CollisionPairStatus):Void {
    if (a == b || a < 0 || b < 0 || a >= objects.length || b >= objects.length) throw 'Bad object rule $a-$b';
    final key = pairKey(a, b);
    final index = objectRuleIndex.get(key);
    final value = DescribedRule(a, b, rule, reason);
    if (index != null) {
      objectRules[index] = value;
    }
    else {
      objectRuleIndex.set(key, objectRules.length);
      objectRules.push(value);
    }
  }

  /** An absent margin is valid; a given one must be finite and nonnegative. */
  static function validMargin(value:Null<Float>):Bool return value == null || (Math.isFinite(value) && value >= 0);

  static function pairKey(a:Int, b:Int):String return a < b ? '$a\n$b' : '$b\n$a';

  /** Replaces a described body's state, e.g. a new frame after a transfer. */
  public function replaceBody(body:Int, value:DescribedBody):Void {
    if (body < 0 || body >= bodies.length) throw "Replacing a body needs a described body";
    bodies[body] = value;
  }

  /** Replaces a described object, keeping its id. */
  public function replaceObject(object:Int, value:DescribedObject):Void {
    if (object < 0 || object >= objects.length) throw "Replacing an object needs a described object";
    objects[object] = value;
  }

  public function bodyRule(a:Int, b:Int):Null<DescribedRule> {
    final index = bodyRuleIndex.get(pairKey(a, b));
    return index == null ? null : bodyRules[index];
  }

  public function objectRule(a:Int, b:Int):Null<DescribedRule> {
    final index = objectRuleIndex.get(pairKey(a, b));
    return index == null ? null : objectRules[index];
  }

  /** Release restores authored seat/contact policy instead of a carried part's exclusions. */
  public function restoreBodyPolicy(body:Int, authored:CollisionDescription):Void {
    if (authored == null || authored.bodies.length != bodies.length || authored.objects.length
      != objects.length) {
      throw "Release needs the original description with stable geometry ids";
    }
    restoreHeldMargins(body);
    for (other in -1...bodies.length) {
      if (other != body) {
        final rule = authored.bodyRule(body, other);
        setBodyRule(body,
          other,
          rule?.rule ?? CollisionPairRule.Default,
          rule?.reason ?? CollisionPairStatus.Checked);
      }
    }
    for (a in 0...objects.length) {
      if (objects[a].body
        == body) {
        for (b in 0...objects.length) {
          if (objects[b].body != body) {
            final rule = authored.objectRule(a, b);
            setObjectRule(a,
              b,
              rule?.rule ?? CollisionPairRule.Default,
              rule?.reason ?? CollisionPairStatus.Checked);
            final key = pairKey(a, b);
            final margin = authored.objectMargins.get(key);
            if (margin == null) objectMargins.remove(key);
            else objectMargins.set(key, margin);
          }
        }
      }
    }
  }

  /** Carried stock checks every outside shape except its explicitly named contact surfaces. */
  public function setHeldContacts(body:Int,
      contacts:Array<Int>,
      contactRule:CollisionPairRule = CollisionPairRule.Allow,
      contactReason:CollisionPairStatus = CollisionPairStatus.ProcessContact,
      ?margin:Float):Void {
    if (body < 0 || body >= bodies.length) throw "Held stock needs a described body";
    for (contact in contacts) {
      if (contact < 0 || contact >= objects.length
        || objects[contact].body == body) {
        throw "Held contacts must name outside described objects";
      }
    }
    if (!validMargin(margin)) throw "Held contact margin must be finite and nonnegative";
    restoreHeldMargins(body);
    final contactIds:Map<Int, Bool> = Map();
    for (contact in contacts) contactIds.set(contact, true);
    for (other in -1...bodies.length) {
      if (other != body) {
        setBodyRule(body,
          other,
          CollisionPairRule.Check,
          CollisionPairStatus.Checked);
      }
    }
    // The body rules already check every outside shape. Revoke only existing
    // object exemptions, then author the actual contact exceptions. Expanding
    // the default Check into every hull/environment pair is quadratic for a
    // populated panel and adds no collision information.
    final count = objectRules.length;
    for (index in 0...count) {
      final rule = objectRules[index];
      final a = objects[rule.a].body == body;
      final b = objects[rule.b].body == body;
      if (a != b) setObjectRule(rule.a, rule.b, CollisionPairRule.Check, CollisionPairStatus.Checked);
    }
    for (i in 0...objects.length) {
      if (objects[i].body == body) {
        for (j in contactIds.keys()) {
          if (margin != null) {
            final key = pairKey(i, j);
            heldMarginBases.set(key, HeldMarginBase(body, i, j, objectMargins.get(key)));
            setObjectMargins(i, j, margin, margin);
          }
          setObjectRule(i, j, contactRule, contactReason);
        }
      }
    }
  }

  /** Replacing grasp contacts restores only margins introduced by that grasp. */
  function restoreHeldMargins(body:Int):Void {
    final keys = [for (key in heldMarginBases.keys()) key];
    for (key in keys) {
      final base = heldMarginBases.get(key);
      if (base == null || base.body != body) continue;
      if (base.authored == null) objectMargins.remove(key);
      else objectMargins.set(key, base.authored);
      heldMarginBases.remove(key);
    }
  }

  /** Exact object-pair margins do not alter any other object in the same margin class. */
  public function setObjectMargins(a:Int, b:Int, ?air:Float, ?contact:Float):Void {
    if (a < 0 || b < 0 || a >= objects.length || b >= objects.length) throw "Collision margins need described objects";
    if (!validMargin(air) || !validMargin(contact)) throw "Object margins must be finite and nonnegative";
    if (air == null && contact == null) return;
    final key = pairKey(a, b);
    final previous = objectMargins.get(key);
    objectMargins.set(key,
      DescriptionPairMargin(first: a,
      second: b,
      air: air ?? (if (previous == null) -1.0 else previous.air),
      contact: contact ?? (if (air == null)(if (previous == null) -1.0 else previous.contact) else air)));
  }

  /** Restore only this described pair's sparse margins, without rewriting the class table. */
  public function applyObjectMargins(world:CollisionWorld, ids:Array<Int>, a:Int, b:Int):Void {
    final value = objectMargins.get(pairKey(a, b));
    world.setObjectMargins(ids[a],
      ids[b],
      value == null || value.air < 0 ? null : value.air,
      value == null || value.contact < 0 ? null : value.contact);
  }

  /** The authored object override, excluding body/group defaults. */
  public function objectMargin(a:Int, b:Int, contact:Bool = false):Null<Float> {
    if (a < 0 || b < 0 || a >= objects.length || b >= objects.length) throw "Margins need described object ids";
    final pair = objectMargins.get(pairKey(a, b));
    final value = if (pair == null) -1.0 else if (contact) pair.contact else pair.air;
    return value < 0 ? null : value;
  }

  public function marginBetweenObjects(a:Int, b:Int, contact:Bool = false):Float {
    if (a < 0 || b < 0 || a >= objects.length || b >= objects.length) throw "Margins need described object ids";
    final pair = objectMargins.get(pairKey(a, b));
    final exact = if (pair == null) -1.0 else if (contact) pair.contact else pair.air;
    if (exact >= 0) return exact;
    final first = objects[a].body;
    final second = objects[b].body;
    return (contact ? contactMargins : margins).between(first < 0 ? 0 : bodies[first].group,
      second < 0 ? 0 : bodies[second].group);
  }

  /** Margin classes are explicit groups, shared by as many objects as belong to that class. */
  public function setGroupMargins(g:Int, h:Int, ?air:Float, ?contact:Float):Void {
    if (g < 0 || h < 0) throw "Collision margin classes must be nonnegative";
    if (g >= groups || h >= groups) groups = Math.max(g, h).toInt() + 1;
    if (!validMargin(air) || !validMargin(contact)) throw "Collision pair margins must be finite and nonnegative";
    final key = pairKey(g, h);
    final previous = pairMargins.get(key);
    final normal = air ?? (if (previous == null) defaultMargin else previous.air);
    final process = contact ?? (if (air != null) air else if (previous == null) defaultMargin else previous.contact);
    pairMargins.set(key, DescriptionPairMargin(g, h, normal, process));
    airTable = null;
    contactTable = null;
  }

  public function groupCount():Int return groups;

  function marginTable(contact:Bool):CollisionMargins {
    final cached = contact ? contactTable : airTable;
    if (cached != null) return cached;
    final result = CollisionMargins(groups, defaultMargin, contact);
    for (pair in pairMargins) result.set(pair.first, pair.second, contact ? pair.contact : pair.air);
    if (contact) contactTable = result;
    else airTable = result;
    return result;
  }

  /** Declares an articulation: its bodies, posed at the named reference configuration. */
  public function addArticulation(name:String, bodies:Array<Int>, reference:String):Int {
    for (body in bodies) {
      if (body < 0
        || body >= this.bodies.length) {
        throw 'Articulation "$name" has an unknown body $body';
      }
    }
    articulations.push(DescribedArticulation(name, bodies.copy(), reference));
    note('Articulation "$name" checks its own overlaps at its reference configuration ($reference)');
    return articulations.length - 1;
  }

  /**
   * The radius of a body's objects about its frame: no point of them is
   * farther from the body's origin (inflation included). Motion bounds use
   * it (CL-D5). Height fields and half-spaces have no finite radius.
   */
  public function bodyRadius(body:Int):Float {
    var radius = 0.0;
    for (object in objects) {
      if (object.body == body) {
        final o = object.offset;
        final centre = Math.sqrt(o.x * o.x + o.y * o.y + o.z * o.z);
        // Rotations keep distances from the offset's origin, so local extents add to the offset's length.
        final extent = CollisionBounds.reach(object.geometry);
        radius = Math.max(radius, centre + extent + object.inflation);
      }
    }
    return radius;
  }

  /** Records an assumption once. */
  public function note(text:String):Void {
    if (!assumptions.contains(text)) assumptions.push(text);
  }

  /**
   * Adds everything to `world`, poses each body where the description has
   * it, marks each articulation's overlaps at its reference, and reports as
   * layout errors the pairs colliding there between an articulation's body
   * and anything outside it. The world is left posed at the references.
   */
  public function build(world:CollisionWorld):CollisionBuild {
    final bodyIds = [for (body in bodies) world.addBody(body.group)];
    for (i in 0...bodies.length) {
      if (bodies[i].fixed) world.setBodyStatic(bodyIds[i], true);
      world.setBodyPose(bodyIds[i], bodies[i].pose);
    }
    function bodyId(body:Int):Int return body < 0 ? -1 : bodyIds[body];
    final objectIds:Array<Int> = [];
    for (object in objects) {
      final id = world.add(bodyId(object.body), object.offset, object.geometry);
      if (object.inflation > 0) world.setInflation(id, object.inflation);
      objectIds.push(id);
    }
    for (rule in bodyRules) world.setBodyRule(bodyId(rule.a), bodyId(rule.b), rule.rule, rule.reason);
    for (rule in objectRules) world.setObjectRule(objectIds[rule.a], objectIds[rule.b], rule.rule, rule.reason);
    for (pair in objectMargins) applyObjectMargins(world, objectIds, pair.first, pair.second);
    var overlaps = 0;
    final articulated = Map<Int, Int>();
    for (index in 0...articulations.length) {
      final articulation = articulations[index];
      for (body in articulation.bodies) articulated.set(bodyIds[body], index);
      overlaps += world.allowOverlapping([for (body in articulation.bodies) bodyIds[body]]);
    }
    final errors:Array<CollisionPair> = [];
    for (pair in world.colliding(0.0)) {
      final a = articulated.get(pair.bodyA);
      final b = articulated.get(pair.bodyB);
      if (a == null && b == null) continue;
      errors.push(pair);
    }
    return CollisionBuild(world, bodyIds, objectIds, overlaps, errors, this);
  }
}
