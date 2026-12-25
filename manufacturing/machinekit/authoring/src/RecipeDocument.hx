package machinekit.authoring;

import cadkit.parametric.Placement;
import componentkit.ComponentContract;
import componentkit.ComponentContract.ParameterState;
import componentkit.ComponentDiagnostic;
import machinekit.assembly.MotorMountChecks;
import machinekit.assembly.MotorMountChecks.MotorBoltSeat;
import machinekit.assembly.MotorMountChecks.MotorScrewSeat;
import machinekit.assembly.MotorPlate;
import machinekit.authoring.CoaxialMate.CylinderPick;
import machinekit.authoring.CoaxialMate.Insertion;
import machinekit.authoring.FaceMate.FaceMateEdit;
import machinekit.authoring.RecipeContract.RecipeFamily;
import machinekit.component.ComponentRegistry;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.document.MachineKitDocuments;
import machinekit.document.MachineKitRecipes;
import machinekit.standard.SocketHeadCapScrew;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Value;
import std.json.Json;

/** Snapshots contain authoring intent. CAD output can be dropped, regenerated or exported independently. */
class RecipeDocument {
  public static inline final occurrenceProperty = "machinekit.occurrence";
  public final binding:RecipeContract;
  public final document:Document;
  final model:Evaluator;
  // Hand the validated graph to the first export only. History retains the
  // source and evaluator after projection, without a graph per undo entry.
  var pendingAssembly:Null<RecipeAssembly>;

  function new(binding:RecipeContract, document:Document, model:Evaluator) {
    this.binding = binding;
    this.document = document;
    this.model = model;
  }

  // Keep the original error strings for callers that do not collect diagnostics.
  static function report(issues:Null<Array<ComponentDiagnostic>>, issue:ComponentDiagnostic):String {
    if (issues != null) issues.push(issue);
    return issue.message;
  }

  static function capture<T>(issues:Null<Array<ComponentDiagnostic>>, code:String, id:String,
      result:Result<T, String>):Result<T, String> {
    return switch result {
      case Ok(_): result;
      case Err(reason): Err(report(issues, new ComponentDiagnostic(code, id, reason)));
    };
  }

  public static function load(binding:RecipeContract, source:String,
      ?issues:Array<ComponentDiagnostic>):Result<RecipeDocument, String> {
    final doc = switch Document.parse(source) {
      case Ok(value): value;
      case Err(problem): return Err(report(issues,
        new ComponentDiagnostic("document.parse", "", problem.describe(source), Error, problem.offset)));
    };
    return validate(binding, doc, issues);
  }

  /** IDs are scoped to this assembly's project, independent of occurrence IDs. */
  public function referencesPart(id:String):Bool return binding.partSources.exists(id);

  /** Snapshot an explicit host allowlist for this revision and its edits. CAD dispatch
      still requires registered types. Omitted registries retain built-in lookup. */
  public static function loadRegistered(doc:Document, ?parts:Map<String, String>,
      ?registry:ComponentRegistry):Result<RecipeDocument, String> {
    var resolve:String->Null<ComponentType> = MachineKitRecipes.typeOrNull;
    if (registry != null) {
      final approved:Map<String, ComponentType> = [for (type in registry.all()) type.id => type];
      resolve = id -> approved.get(id);
    }
    if (doc.roots.length != 1) return Err("Expected one recipe project root");
    final root = doc.roots[0];
    var binding:RecipeContract;
    if (root.kind == "components") {
      if (root.labels.length != 1) return Err("Expected one component recipe ID");
      final recipe = resolve(root.labels[0]);
      if (recipe == null) return Err("Unknown component recipe " + root.labels[0]);
      binding = try RecipeContract.compile(recipe);
    } else if (root.kind == "assembly") {
      final recipes = new Map<String, ComponentType>();
      for (block in root.children) if (block.kind == "recipe") {
        if (block.labels.length != 2) return Err("Expected a recipe alias and generator ID");
        final alias = block.labels[0];
        if (recipes.exists(alias)) return Err("Duplicate recipe " + alias);
        final recipe = resolve(block.labels[1]);
        if (recipe == null) return Err("Unknown assembly recipe " + block.labels[1]);
        recipes.set(alias, recipe);
      }
      final linked = root.children.exists(isLink);
      if (linked && parts == null) return Err("Open the project manifest to resolve linked parts");
      binding = try RecipeContract.compileAssembly(recipes, null, linked ? parts : null);
      binding.resolveRecipe = resolve;
    } else return Err("Unknown recipe root " + root.kind);
    return validate(binding, doc, null);
  }

  /** Whether the assembly places project documents, directly as parts or through linked assemblies. */
  public function hasLinkedParts():Bool return document.roots[0].children.exists(isLink);

  static function isLink(block:Block):Bool return block.kind == "linkedPart" || block.kind == NestedAssembly.KIND;

  internal function placement(id:String):Null<Block> {
    for (block in document.roots[0].children) if (block.kind == "placement") {
      switch model.resolve(ComponentContract.path(block) + ".member").unwrap() {
        case Text(member) if (member == id): return block;
        default:
      }
    }
    return null;
  }

  final seats = new Map<String, Result<Array<MotorScrewSeat>, String>>();

  /** The motor screw seats of occurrence `plate`, or why it has none. */
  public function screwSeats(plate:String):Result<Array<MotorScrewSeat>, String> {
    final known = seats.get(plate);
    if (known != null) return known;
    if (!isPlate(plate)) return Err("Screw placement supports motor plates only");
    final result:Result<Array<MotorScrewSeat>, String> = try MotorMountChecks.screwSeats(RecipeAssembly.build(this,
      model).machine, plate)
      catch (error:Exception) Err(error.message);
    seats.set(plate, result);
    return result;
  }

  /**
   * Seat one catalogue socket head cap screw head-first in a motor bolt hole. The result adds the screw, its fixed mate
   * and, where no compatible one exists, its recipe declaration and type. Existing source text is kept.
   */
  public function placeScrew(plate:String, connector:String, size:String,
      length:Float):Result<RecipeDocument, String> {
    final available = try screwSeats(plate);
    final seat = available.find(candidate -> candidate.connector == connector);
    if (seat == null) return Err('No screw seat "$connector" on #$plate');
    if (seat.occupant != null) return Err('Seat $connector already holds #${seat.occupant}');
    if (size != seat.size) return Err('Seat $connector takes ${seat.size} screws only');
    if (!seat.lengths.contains(length))
      return Err('Choose a ${seat.size} length of ${seat.lengths.join(", ")} mm');
    final insert = new HardwareInsert(this, plate);
    final alias = insert.recipe("screw", SocketHeadCapScrew.recipeType());
    final member = insert.screw(alias, size, length);
    insert.mate(plate, connector, member, "head");
    return insert.apply();
  }

  final boltSeatCache = new Map<String, Result<Array<MotorBoltSeat>, String>>();

  /** Whether `plate` sits on a drilled motor flange, so `boltSeats` applies rather than `screwSeats`. */
  public function throughBolted(plate:String):Bool
    return isPlate(plate) && MotorMountChecks.throughBolted(RecipeAssembly.build(this, model).machine, plate);

  /** The through bolt seats of occurrence `plate`, or why it has none. */
  public function boltSeats(plate:String):Result<Array<MotorBoltSeat>, String> {
    final known = boltSeatCache.get(plate);
    if (known != null) return known;
    if (!isPlate(plate)) return Err("Fastener placement supports motor plates only");
    final result:Result<Array<MotorBoltSeat>, String> = try MotorMountChecks.boltSeats(RecipeAssembly.build(this,
      model).machine, plate)
      catch (error:Exception) Err(error.message);
    boltSeatCache.set(plate, result);
    return result;
  }

  /**
   * Put one through bolt, its two washers and its nut in a drilled motor flange hole, with the derived size and length.
   * The result adds the four occurrences and fixed mates and any missing declarations. Existing source text is kept.
   */
  public function placeBoltStack(plate:String, connector:String):Result<RecipeDocument, String> {
    final available = try boltSeats(plate);
    final seat = available.find(candidate -> candidate.connector == connector);
    if (seat == null) return Err('No bolt seat "$connector" on #$plate');
    if (seat.occupant != null) return Err('Seat $connector already holds #${seat.occupant}');
    final hardware = seat.hardware;
    final insert = new HardwareInsert(this, plate);
    final washer = insert.recipe("washer", machinekit.standard.FlatWasher.recipeType());
    final screw = insert.recipe("screw", SocketHeadCapScrew.recipeType());
    final nut = insert.recipe("nut", machinekit.standard.HexNut.recipeType());
    final headWasher = insert.sized(washer, "Washer", "washer", hardware.size);
    insert.mate(plate, seat.connector, headWasher, "front");
    insert.mate(headWasher, "back", insert.screw(screw, hardware.size, hardware.length), "head");
    final nutWasher = insert.sized(washer, "Washer", "washer", hardware.size);
    insert.mate(plate, seat.nutConnector, nutWasher, "back");
    insert.mate(nutWasher, "front", insert.sized(nut, "Nut", "nut", hardware.size), "back");
    return insert.apply();
  }

  function isPlate(id:String):Bool {
    final block = document.byId(id);
    return document.roots[0].kind == "assembly" && block != null && binding.isMember(block.kind)
      && binding.family(block.kind)?.recipe == MotorPlate.recipeType();
  }

  var coaxial:Array<CoaxialMate> = [];
  public function coaxialMates():Array<CoaxialMate> return coaxial.copy();

  public function constrainCylinders(parent:CylinderPick, child:CylinderPick):Result<RecipeDocument, String> {
    if (parent.member == child.member || document.byId(parent.member) == null
      || document.byId(child.member)?.kind != "linkedPart")
      return Err("Choose a different linked part to move");
    if (!["x", "y", "z"].contains(parent.axis)) return Err("Invalid travel axis");
    var next = document;
    final placementId = placement(child.member)?.id;
    for (axis in ["x", "y", "z"]) if (axis != parent.axis) {
      if (placementValue(child.member, axis) == null)
        return Err('The $axis axis of #${child.member} is already driven');
      final field = placementId == null ? null : next.byId(placementId)?.field(axis);
      if (field != null) switch next.removeField(field) {
        case Ok(doc): next = doc;
        case Err(problem): return Err(problem.describe(next.source));
      }
    }
    var index = 1;
    while (next.byId("e" + index) != null) index++;
    final line =
      'coaxialMate #e$index {
  parent = "${parent.member}" child = "${child.member}" axis = "${parent.axis}"
  parentFace = ${Json.print(Text(parent.name))}
  childFace = ${Json.print(Text(child.name))}
}';
    return switch next.restructure([Insert(next.roots[0], line)], ComponentContract.path) {
      case Ok(doc): validate(binding, doc);
      case Err(problem): Err(problem.describe(next.source));
    };
  }

  function literalCoaxial(mate:CoaxialMate, key:String):Bool {
    if (!coaxial.contains(mate)) return false;
    final field = document.byId(mate.id)?.field(key);
    if (field == null) return true;
    return switch field.expression {
      case Decimal(_, _) | Negative(Decimal(_, _)): true;
      default: false;
    };
  }

  public function editableInsertion(mate:CoaxialMate, key:String):Bool {
    if (!coaxial.contains(mate) || Insertion.options(key).length == 0) return false;
    final field = document.byId(mate.id)?.field(key);
    if (field == null) return true;
    return switch field.expression {
      case Text(_): true;
      default: false;
    };
  }

  public function setInsertion(mate:CoaxialMate, key:String, value:String):Result<RecipeDocument, String> {
    final block = document.byId(mate.id);
    if (block == null || !coaxial.contains(mate)) return Err("Stale concentric mate");
    if (!Insertion.options(key).contains(value)) return Err("Invalid insertion choice for " + key);
    if (!editableInsertion(mate, key)) return Err('Edit the $key expression in HXON.');
    if (mate.insertion.value(key) == value) return Ok(this);
    return switch document.setField(block, key, Json.print(Text(value))) {
      case Ok(doc): validate(binding, doc);
      case Err(problem): Err(problem.describe(document.source));
    };
  }

  public function editableTwist(mate:CoaxialMate):Bool return literalCoaxial(mate, "twist");
  public function editableOffset(mate:CoaxialMate):Bool return literalCoaxial(mate, "offset")
    && (mate.offset != null || placementValue(mate.child, mate.axis) != null);

  /** Omission frees a coordinate. Explicit zero is a constraint. */
  public function setTwist(mate:CoaxialMate, degrees:Null<Float>):Result<RecipeDocument, String>
    return editCoaxial(mate, "twist", degrees);

  public function setOffset(mate:CoaxialMate, mm:Null<Float>, solved:Placement):Result<RecipeDocument, String> {
    final next = try editCoaxial(mate, "offset", mm);
    if (mm != null || mate.offset == null) return Ok(next);
    final origin = solved.location.plane.origin;
    return next.setPlacement(mate.child, mate.axis,
      mate.axis == "x" ? origin.x : mate.axis == "y" ? origin.y : origin.z);
  }

  function editCoaxial(mate:CoaxialMate, key:String, value:Null<Float>):Result<RecipeDocument, String> {
    if (!coaxial.contains(mate)) return Err("Stale concentric mate");
    if (!literalCoaxial(mate, key)) return Err('Edit the $key expression in HXON.');
    if (value != null && !Math.isFinite(value)) return Err('Enter a finite $key.');
    if (value == (key == "offset" ? mate.offset : mate.twist)) return Ok(this);
    var next = document;
    if (key == "offset" && mate.offset == null) {
      if (!editableOffset(mate)) return Err("Travel is already driven by a mate or expression.");
      final coordinate = placement(mate.child)?.field(mate.axis);
      if (coordinate != null) switch next.removeField(coordinate) {
        case Ok(doc): next = doc;
        case Err(problem): return Err(problem.describe(next.source));
      }
    }
    final block = next.byId(mate.id) ?? throw new Exception("Missing concentric mate");
    final change = if (value == null) {
      final field = block.field(key);
      if (field == null) return Ok(this);
      next.removeField(field);
    } else next.setField(block, key, value + (key == "offset" ? "mm" : "deg"));
    return switch change {
      case Ok(doc): validate(binding, doc);
      case Err(problem): Err(problem.describe(next.source));
    };
  }

  public function releaseCoaxial(mate:CoaxialMate, pose:Placement):Result<RecipeDocument, String> {
    final block = document.byId(mate.id);
    if (!coaxial.contains(mate) || block == null) return Err("Stale coaxial mate");
    var free = switch document.restructure([Delete(block)], ComponentContract.path) {
      case Err(problem): return Err(problem.describe(document.source));
      case Ok(doc): try validate(binding, doc);
    };
    final plane = pose.location.plane;
    final origin = [plane.origin.x, plane.origin.y, plane.origin.z];
    for (i => axis in ["x", "y", "z"]) if (mate.drives(axis)) free = try free.setPlacement(mate.child, axis, origin[i]);
    return free.withOrientation(mate.child, plane);
  }

  /** Roll, pitch and yaw in degrees of `plane`, as Rz(yaw) Ry(pitch) Rx(roll). At either pole roll is zero. */
  public static function orientationAngles(plane:cadkit.modeling.Plane):Array<Float> {
    final x = plane.xDirection, y = plane.yDirection, z = plane.normal;
    final horizontal = Math.sqrt(x.x * x.x + x.y * x.y);
    return [for (radians in [
      horizontal < 1e-10 ? 0.0 : Math.atan2(y.z, z.z),
      Math.atan2(-x.z, horizontal),
      horizontal < 1e-10 ? Math.atan2(-y.x, y.y) : Math.atan2(x.y, x.x)
    ]) radians * 180 / Math.PI];
  }

  /** Author the roll, pitch and yaw that reproduce `plane`. A formula that would have to change is refused. */
  function withOrientation(id:String, plane:cadkit.modeling.Plane):Result<RecipeDocument, String> {
    var free = this;
    final angles = orientationAngles(plane);
    for (i => key in ["roll", "pitch", "yaw"]) {
      final value = angles[i];
      final block = free.placement(id);
      final previous = block == null
        ? 0.0 : switch free.model.resolve(ComponentContract.path(block) + "." + key).unwrap() {
          case Number(n, _): n;
          default: return Err("Invalid placement angle");
        };
      if (Math.abs(value - previous) > 1e-9) free = try free.setPlacement(id, key, value);
    }
    return Ok(free);
  }

  final parents:Map<String, String> = [];

  public function placementParent(id:String):Null<String> return parents.get(id);

  /** A change of reference frame rewrites the entire pose. Protect expressions and independent drivers. */
  public function canReparentPlacement(id:String):Bool {
    if (document.byId(id)?.kind != "linkedPart" || LinkedPartSuppression.suppressed(this, id)
      || worldPatternSeeds.contains(id) || mates.exists(m -> m.child == id || m.parent == id)
      || coaxial.exists(m -> m.child == id || m.parent == id)) return false;
    final block = placement(id);
    if (block == null) return true;
    for (key in ["member", "parent"]) {
      final field = block.field(key);
      if (field != null && !field.expression.match(Text(_) | Reference(_))) return false;
    }
    return !LinkedAssemblyEdit.AXES.exists(key -> literalPlacement(id, key) == null);
  }

  /** Write a pose already expressed in the new frame. Only validate the complete edit. */
  public function reparentPlacement(id:String, parent:Null<String>, pose:Placement):Result<RecipeDocument, String> {
    if (!canReparentPlacement(id)) return Err("Placement is constrained or expression-driven");
    if (placementParent(id) == parent) return Ok(this);
    final original = placement(id);
    var next = document;
    var key = original?.id ?? "";
    function accept(change:Result<Document, std.document.Problem>):Result<Document, String> return switch change {
      case Ok(value): Ok(value);
      case Err(problem): Err(problem.describe(next.source));
    };
    if (original == null) {
      var index = 1;
      while (document.byId("d" + index) != null) index++;
      key = "d" + index;
      final line = 'placement #$key { member = ${Json.print(Text(id))} }';
      next = try accept(document.restructure([Insert(document.roots[0], line)], ComponentContract.path));
    }
    function block():Block return next.byId(key) ?? throw new Exception("Missing placement #" + key);
    if (parent == null) {
      final field = block().field("parent");
      if (field == null) return Err("Missing placement parent");
      next = try accept(next.removeField(field));
    } else next = try accept(next.setField(block(), "parent", Json.print(Text(parent))));
    final plane = pose.location.plane;
    final values = [plane.origin.x, plane.origin.y, plane.origin.z].concat(orientationAngles(plane));
    for (i => axis in LinkedAssemblyEdit.AXES) {
      final previous = literalPlacement(id, axis);
      if (previous != null && Math.abs(values[i] - previous) < 1e-10) continue;
      final value = Math.abs(values[i]) < 1e-10 ? 0.0 : values[i];
      next = try accept(next.setField(block(), axis, value + (i < 3 ? "mm" : "deg")));
    }
    return validate(binding, next);
  }

  var worldPatternSeeds:Array<String> = [];
  var joints:Array<PrismaticJoint> = [];
  public function prismaticJoints():Array<PrismaticJoint> return joints.copy();

  /** Why `mate` cannot become a prismatic joint, or null when `makePrismatic` supports it. */
  public function prismaticRefusal(mate:CoaxialMate):Null<String> {
    if (!coaxial.contains(mate)) return "Stale concentric mate";
    if (worldPatternSeeds.contains(mate.child))
      return "Use seed space for all patterns on this part before adding a joint";
    if (joints.exists(joint -> joint.mate.child == mate.child)) return '#${mate.child} already has a prismatic joint';
    return PrismaticJoint.refusal(mate, mates, coaxial);
  }

  /** Declare that the child of `mate` slides along it. Adds one block; no other source text or pose changes. */
  public function makePrismatic(mate:CoaxialMate):Result<RecipeDocument, String> {
    final refusal = prismaticRefusal(mate);
    if (refusal != null) return Err(refusal);
    return declareJoint("prismaticJoint", mate);
  }

  function declareJoint(kind:String, mate:CoaxialMate):Result<RecipeDocument, String> {
    var index = 1;
    while (document.byId("e" + index) != null) index++;
    final line = '$kind #e$index { mate = ${Json.print(Text(mate.id))} }';
    return switch document.restructure([Insert(document.roots[0], line)], ComponentContract.path) {
      case Ok(next): validate(binding, next);
      case Err(problem): Err(problem.describe(document.source));
    };
  }

  public function editableJointPosition(joint:PrismaticJoint):Bool
    return joints.contains(joint) && literalQuantity(joint.id, "position");

  /** A missing or literal field. Expressions are edited in HXON. */
  function literalQuantity(id:String, key:String):Bool {
    final field = document.byId(id)?.field(key);
    if (field == null) return true;
    return switch field.expression {
      case Decimal(_, _) | Negative(Decimal(_, _)): true;
      default: false;
    };
  }

  public function setJointPosition(joint:PrismaticJoint, mm:Float):Result<RecipeDocument, String> {
    final block = document.byId(joint.id);
    if (block == null || !joints.contains(joint)) return Err("Stale prismatic joint");
    if (!editableJointPosition(joint)) return Err("Edit the position expression in HXON.");
    if (!Math.isFinite(mm)) return Err("Enter a finite position.");
    if (mm == joint.position) return Ok(this);
    return switch document.setField(block, "position", mm + "mm") {
      case Ok(next): validate(binding, next);
      case Err(problem): Err(problem.describe(document.source));
    };
  }

  var turns:Array<RevoluteJoint> = [];
  public function revoluteJoints():Array<RevoluteJoint> return turns.copy();

  /** Why `mate` cannot become a revolute joint, or null when `makeRevolute` supports it. */
  public function revoluteRefusal(mate:CoaxialMate):Null<String> {
    if (!coaxial.contains(mate)) return "Stale concentric mate";
    if (worldPatternSeeds.contains(mate.child))
      return "Use seed space for all patterns on this part before adding a joint";
    if (turns.exists(joint -> joint.mate.child == mate.child)) return '#${mate.child} already has a revolute joint';
    return RevoluteJoint.refusal(mate, mates, coaxial);
  }

  /** Declare that the child of `mate` turns in it. Adds one block; no other source text or pose changes. */
  public function makeRevolute(mate:CoaxialMate):Result<RecipeDocument, String> {
    final refusal = revoluteRefusal(mate);
    return refusal != null ? Err(refusal) : declareJoint("revoluteJoint", mate);
  }

  public function editableJointAngle(joint:RevoluteJoint):Bool
    return turns.contains(joint) && literalQuantity(joint.id, "angle");

  public function setJointAngle(joint:RevoluteJoint, degrees:Float):Result<RecipeDocument, String> {
    final block = document.byId(joint.id);
    if (block == null || !turns.contains(joint)) return Err("Stale revolute joint");
    if (!editableJointAngle(joint)) return Err("Edit the angle expression in HXON.");
    if (!Math.isFinite(degrees)) return Err("Enter a finite angle.");
    if (degrees == joint.angle) return Ok(this);
    return switch document.setField(block, "angle", degrees + "deg") {
      case Ok(next): validate(binding, next);
      case Err(problem): Err(problem.describe(document.source));
    };
  }

  var mates:Array<FaceMate> = [];
  public function faceMates():Array<FaceMate> return mates.copy();

  public function editableMateField(mate:FaceMate, key:String):Bool {
    if (!mates.contains(mate)) return false;
    final field = document.byId(mate.id)?.field(key);
    if (field == null) return key == "gap";
    return switch field.expression {
      case Text(_): key == "axis" || key == "parent" || key == "side";
      case Decimal(_, _) | Negative(Decimal(_, _)): key == "gap";
      default: false;
    };
  }

  /** Change a single mate without renumbering it or replacing unrelated expressions. */
  public function editFace(mate:FaceMate, change:FaceMateEdit):Result<RecipeDocument, String> {
    if (!mates.contains(mate)) return Err("Stale face mate");
    var next = document;
    final key = switch change {
      case SetGap(_): "gap";
      case SetParent(_): "parent";
      case SetSide(_): "side";
      case SetAxis(_, _): "axis";
    };
    if (!editableMateField(mate, key)) return Err('Mate #${mate.id} uses an expression for $key. Edit it in HXON.');
    final text = switch change {
      case SetGap(value):
        if (!Math.isFinite(value) || value < 0) return Err("Enter a nonnegative gap in millimetres.");
        if (value == mate.gap) return Ok(this);
        value + "mm";
      case SetParent(id):
        if (id == mate.parent) return Ok(this);
        if (document.byId(id) == null || id == mate.child) return Err("Choose a different parent occurrence.");
        '"$id"';
      case SetSide(side):
        if (side != "min" && side != "max") return Err("Choose the minimum or maximum face.");
        if (side == (mate.sign > 0 ? "max" : "min")) return Ok(this);
        '"$side"';
      case SetAxis(axis, previous):
        if (axis == mate.axis) return Ok(this);
        if (!["x", "y", "z"].contains(axis) || !Math.isFinite(previous) || placementValue(mate.child, axis) == null)
          return Err('The $axis axis is already driven. Choose a free axis.');
        final field = placement(mate.child)?.field(axis);
        if (field != null) switch document.removeField(field) {
          case Ok(doc): next = doc;
          case Err(problem): return Err(problem.describe(document.source));
        }
        '"$axis"';
    };
    final block = next.byId(mate.id) ?? throw new Exception("Missing mate");
    final edited = switch next.setField(block, key, text) {
      case Ok(doc): try validate(binding, doc);
      case Err(problem): return Err(problem.describe(next.source));
    };
    return switch change {
      case SetAxis(_, previous): edited.setPlacement(mate.child, mate.axis, previous);
      default: Ok(edited);
    };
  }

  public function constrainFace(child:String, parent:String, axis:String, sign:Int,
      gap:Float):Result<RecipeDocument, String> {
    if (placementValue(child, axis) == null || !["x", "y", "z"].contains(axis) || document.byId(parent) == null
      || (sign != 1 && sign != -1) || !Math.isFinite(gap) || gap < 0) return Err("Invalid face alignment");
    var next = document;
    final field = placement(child)?.field(axis);
    if (field != null) switch document.removeField(field) {
      case Err(problem): return Err(problem.describe(document.source));
      case Ok(value): next = value;
    }
    var index = 1;
    while (next.byId("f" + index) != null) index++;
    final side = sign > 0 ? "max" : "min";
    final line =
      'faceMate #f$index { parent = "$parent" child = "$child" axis = "$axis" side = "$side" gap = ${gap}mm }';
    return switch next.restructure([Insert(next.roots[0], line)], ComponentContract.path) {
      case Err(problem): Err(problem.describe(next.source));
      case Ok(value): validate(binding, value);
    };
  }

  public function releaseFace(mate:FaceMate, coordinate:Float):Result<RecipeDocument, String> {
    final block = document.byId(mate.id);
    if (!mates.contains(mate) || block == null) return Err("Stale face mate");
    final free = switch document.restructure([Delete(block)], ComponentContract.path) {
      case Err(problem): return Err(problem.describe(document.source));
      case Ok(value): try validate(binding, value);
    };
    return free.setPlacement(mate.child, mate.axis, coordinate);
  }

  /** A free world coordinate. World-space mates must never overwrite a local offset. */
  public function placementValue(id:String, axis:String):Null<Float>
    return parents.exists(id) ? null : editablePlacementValue(id, axis);

  /** Literal coordinate in the authored frame, relative to the parent for a mounted part. */
  public function editablePlacementValue(id:String, axis:String):Null<Float> {
    if (document.byId(id)?.kind != "linkedPart" || !LinkedAssemblyEdit.AXES.contains(axis)) return null;
    // The placement of a jointed part is its joint zero; its position is what moves it.
    if (joints.exists(joint -> joint.mate.child == id) || turns.exists(joint -> joint.mate.child == id)) return null;
    return placementDriver(id, axis) == null ? literalPlacement(id, axis) : null;
  }

  /** The directed mate supplying this coordinate, independent of joint and expression ownership. */
  internal function placementDriver(id:String, axis:String):Null<String> {
    final rotation = ["yaw", "pitch", "roll"].contains(axis);
    if (!rotation) for (mate in mates) if (mate.child == id && mate.axis == axis) return mate.id;
    for (line in coaxial) if (line.child == id && (rotation ? line.twist != null : line.drives(axis))) return line.id;
    return null;
  }

  /** The placement field of `id` when it is absent or a literal, else null. Relations are not considered. */
  internal function literalPlacement(id:String, axis:String):Null<Float> {
    final block = placement(id);
    if (block == null) return 0;
    final field = block.field(axis);
    if (field == null) return 0;
    switch field.expression {
      case Decimal(_, _) | Negative(Decimal(_, _)):
      default: return null;
    }
    return switch model.resolve(ComponentContract.path(block) + "." + axis).unwrap() {
      case Number(value, _): value;
      default: null;
    };
  }

  public function setPlacement(id:String, axis:String, value:Float):Result<RecipeDocument, String> {
    if (parents.exists(id)) return Err("A mounted part has no independent world placement");
    return setEditablePlacement(id, axis, value);
  }

  public function setEditablePlacement(id:String, axis:String, value:Float):Result<RecipeDocument, String> {
    final initial = editablePlacementValue(id, axis);
    if (initial == null || !Math.isFinite(value)) return Err("Invalid or driven placement");
    return initial == value ? Ok(this) : writePlacement(id, axis, value);
  }

  internal function writePlacement(id:String, axis:String, value:Float):Result<RecipeDocument, String> {
    final block = placement(id);
    final text = value + (["x", "y", "z"].contains(axis) ? "mm" : "deg");
    final change = if (block != null) document.setField(block, axis, text) else {
      var index = 1;
      while (document.byId("d" + index) != null) index++;
      final line = 'placement #d$index { member = "$id" $axis = $text }';
      document.restructure([Insert(document.roots[0], line)], ComponentContract.path);
    };
    return switch change {
      case Err(problem): Err(problem.describe(document.source));
      case Ok(next): validate(binding, next);
    };
  }

  internal static function units():Context {
    final ctx = new Context();
    ctx.units.set("mm", {factor: 1.0, dimension: "length"});
    ctx.units.set("cm", {factor: 10.0, dimension: "length"});
    ctx.units.set("m", {factor: 1000.0, dimension: "length"});
    ctx.units.set("deg", {factor: 1.0, dimension: "angle"});
    return ctx;
  }

  static function validate(binding:RecipeContract, doc:Document,
      ?issues:Array<ComponentDiagnostic>):Result<RecipeDocument, String> {
    final ctx = units();
    // Check literal type links before schema defaults follow them. Otherwise a
    // missing type can surface as a failure on an unrelated dependent formula.
    if (doc.roots.length == 1) for (block in doc.roots[0].children) {
      final entry = binding.family(block.kind);
      if (entry == null || block.kind != entry.contract.family.instance) continue;
      final id = block.id ?? "";
      final parent = try capture(issues, "recipe.type", id, entry.contract.family.reference(block));
      if (doc.byId(parent)?.kind != entry.contract.family.definition)
        return Err(report(issues,
          new ComponentDiagnostic("recipe.type", id, 'Invalid type #$parent on #$id', Error, block.start)));
    }
    final model = try capture(issues, "document.schema", "", binding.schema.validate(doc, ctx, ComponentContract.path));
    _ = try checkBindings(binding, doc, model, issues);
    final snapshot = new RecipeDocument(binding, doc, model);
    final assembled = snapshot.hasAssembly();
    try {
      // The assembly builder constructs its occurrences. Validate unused types
      // and standalone parts here so each constructor runs once per validation.
      for (block in doc.roots[0].children) {
        final entry = binding.family(block.kind);
        if (entry == null || (assembled && binding.isMember(block.kind))) continue;
        snapshot.createComponent(block.id ?? throw new Exception("Missing component ID"));
      }
      if (assembled) {
        final assembly = RecipeAssembly.build(snapshot, model);
        _ = try assembly.validate(binding.validation, issues);
        for (link in assembly.attachments) snapshot.parents.set(link.child, link.parent);
        snapshot.mates = assembly.mates;
        snapshot.coaxial = assembly.coaxial;
        snapshot.worldPatternSeeds = [for (pattern in assembly.patterns) if (pattern.space == "world") pattern.seed];
        snapshot.joints = assembly.prismatic;
        snapshot.turns = assembly.revolute;
        snapshot.pendingAssembly = assembly;
      }
    } catch (failure:RecipeFailure) {
      return Err(report(issues, failure.issue));
    } catch (error:Exception) {
      return Err(report(issues, new ComponentDiagnostic("assembly.build", "", error.message)));
    }
    return Ok(snapshot);
  }

  static function checkBindings(binding:RecipeContract, doc:Document, model:Evaluator,
      issues:Null<Array<ComponentDiagnostic>>):Result<Void, String> {
    function reject(block:Block, code:String, message:String):Result<Void, String>
      return Err(report(issues, new ComponentDiagnostic(code, block.id ?? "", message, Error, block.start)));
    final root = doc.roots[0];
    function version(block:Block, expected:Int):Result<Void, String> {
      final value = try capture(issues, "recipe.version", block.id ?? "",
        model.resolve(ComponentContract.path(block) + ".version"));
      return switch value {
        case Number(n, _) if (n == expected): Ok();
        default: reject(block, "recipe.version", "Unsupported version for " + block.labels[0]);
      };
    }
    final declared = new Map<String, Bool>();
    if (binding.mixed) {
      _ = try version(root, 1);
      for (block in root.children) if (block.kind == "recipe") {
        final alias = block.labels[0];
        final entry = binding.family(alias);
        if (entry == null || !binding.isMember(alias) || entry.recipe.id != block.labels[1])
          return reject(block, "recipe.identity", "Unknown or mismatched recipe " + alias);
        if (declared.exists(alias)) return reject(block, "recipe.duplicate", "Duplicate recipe " + alias);
        _ = try version(block, entry.recipe.generatorVersion);
        declared.set(alias, true);
      }
    } else {
      if (root.labels[0] != binding.recipe.id) return reject(root, "recipe.identity", "Wrong component recipe");
      _ = try version(root, binding.recipe.generatorVersion);
      declared.set("component", true);
    }
    // Check all references and generator pins before invoking any constructors.
    for (block in root.children) {
      final id = block.id;
      if (id == null) return reject(block, "document.identity", "Missing persistent ID for " + block.kind);
      final entry = binding.family(block.kind);
      if (entry == null) continue;
      final family = entry.contract.family;
      if (!declared.exists(family.instance)) return reject(block, "recipe.missing",
        "Missing recipe " + family.instance);
    }
    return Ok();
  }

  internal function createComponent(id:String):MachineComponent {
    final entry = switch family(id) {
      case Ok(value): value;
      case Err(reason): throw new RecipeFailure("recipe.component", id, 'Component #$id: $reason');
    };
    final params = switch values(id) {
      case Ok(value): value;
      case Err(reason): throw new RecipeFailure("recipe.component", id, 'Component #$id: $reason');
    };
    try {
      return entry.recipe.create(params);
    } catch (error:Exception) {
      throw new RecipeFailure("recipe.component", id, 'Component #$id: ${error.message}');
    }
  }

  public function family(id:String, ?issues:Array<ComponentDiagnostic>):Result<RecipeFamily, String> {
    final block = document.byId(id);
    final entry = block == null ? null : binding.family(block.kind);
    return entry == null
      ? Err(report(issues, new ComponentDiagnostic("recipe.member", id, "Unknown component #" + id))) : Ok(entry);
  }

  public function inspect(id:String, key:String, ?issues:Array<ComponentDiagnostic>):Result<ParameterState, String> {
    final entry = try family(id, issues);
    return capture(issues, "recipe.inspect", id, entry.contract.inspect(document, model, id, key));
  }

  public function edit(id:String, changes:Map<String, Value>,
      ?issues:Array<ComponentDiagnostic>):Result<RecipeDocument, String> {
    final entry = try family(id, issues);
    final candidate = try capture(issues, "recipe.edit", id, entry.contract.edit(document, id, changes));
    return validate(binding, candidate, issues);
  }

  /** Members whose current parameter expressions depend on these fields.
      This preview excludes placement and validation effects of a future assembly. */
  public function affectedMembers(id:String, keys:Array<String>):Array<String> {
    final target = document.byId(id);
    if (target == null || keys.length == 0) return [];
    final affected = new Map<String, Bool>();
    for (key in keys) affected.set(ComponentContract.path(target) + "." + key, true);
    function depends(path:String):Bool {
      final known = affected.get(path);
      if (known != null) return known;
      final hit = model.dependencies(path).exists(depends);
      affected.set(path, hit);
      return hit;
    }
    final result:Array<String> = [];
    for (block in document.roots[0].children) {
      final entry = binding.family(block.kind);
      if (entry == null || block.kind != entry.contract.family.instance) continue;
      final prefix = ComponentContract.path(block) + ".";
      for (spec in entry.contract.parameters) if (depends(prefix + spec.key)) {
        result.push(block.id ?? throw new Exception("Missing member ID"));
        break;
      }
    }
    return result;
  }

  public function patch(id:String, changes:Map<String, Null<Value>>,
      ?issues:Array<ComponentDiagnostic>):Result<RecipeDocument, String> {
    final entry = try family(id, issues);
    final candidate = try capture(issues, "recipe.edit", id, entry.contract.patch(document, id, changes));
    return validate(binding, candidate, issues);
  }

  public function reset(id:String, key:String, ?issues:Array<ComponentDiagnostic>):Result<RecipeDocument, String> {
    final entry = try family(id, issues);
    final candidate = try capture(issues, "recipe.reset", id, entry.contract.reset(document, id, key));
    return validate(binding, candidate, issues);
  }

  public function makeUnique(id:String, typeId:String, label:String,
      ?issues:Array<ComponentDiagnostic>):Result<RecipeDocument, String> {
    final entry = try family(id, issues);
    final candidate = try capture(issues, "recipe.makeUnique", id,
      entry.contract.makeUnique(document, id, typeId, label));
    return validate(binding, candidate, issues);
  }

  /** A fresh value bag for the existing MachineKit API, never a writable mirror. */
  public function values(id:String, ?issues:Array<ComponentDiagnostic>):Result<ComponentValues, String> {
    final result = new ComponentValues();
    final entry = try family(id, issues);
    for (p in entry.recipe.parameters()) {
      final state = try capture(issues, "recipe.inspect", id, entry.contract.inspect(document, model, id, p.name));
      result.set(p.name, try capture(issues, "recipe.value", id, RecipeContract.decode(p, state.value)));
    }
    return Ok(result);
  }

  function hasAssembly():Bool {
    if (binding.mixed) return true;
    for (block in document.roots[0].children)
      if (block.kind == "placement" || block.kind == "fixedMate") return true;
    return false;
  }

  function takeAssembly():RecipeAssembly {
    // Drop the reference before writing so even a failed export retries from source.
    final prepared = pendingAssembly;
    pendingAssembly = null;
    return prepared ?? RecipeAssembly.build(this, model);
  }

  /** Caller owns the export. No changes to it flow back into the HXON source. */
  public function project(?issues:Array<ComponentDiagnostic>):Result<cadkit.parametric.Document, String>
    return switch export(false, issues) {
      case Ok(result): Ok(result.cad);
      case Err(reason): Err(reason);
    };

  /** `project` plus a read-only view of an `assembly` root. Component-only documents have none. */
  public function projectAssembly(?issues:Array<ComponentDiagnostic>):Result<{
    cad:cadkit.parametric.Document,
    assembly:Null<AssemblyView>
  }, String> return export(true, issues);

  function export(publish:Bool, issues:Null<Array<ComponentDiagnostic>>):Result<{
    cad:cadkit.parametric.Document,
    assembly:Null<AssemblyView>
  }, String> {
    if (!binding.mixed && MachineKitRecipes.typeOrNull(binding.recipe.id) != binding.recipe)
      return Err(report(issues,
        new ComponentDiagnostic("recipe.registration", "", "Projection requires a registered recipe")));
    final cad = new cadkit.parametric.Document();
    try {
      var view:Null<AssemblyView> = null;
      if (hasAssembly()) {
        final assembly = takeAssembly();
        RecipeAssembly.write(cad, assembly);
        if (publish && document.roots[0].kind == "assembly") view = AssemblyView.publish(this, assembly, cad);
      } else projectParts(cad);
      cad.clearHistory();
      return Ok({cad: cad, assembly: view});
    } catch (failure:RecipeFailure) {
      cad.close();
      return Err(report(issues, failure.issue));
    } catch (error:Exception) {
      cad.close();
      return Err(report(issues, new ComponentDiagnostic("recipe.projection", "", error.message)));
    }
  }

  function projectParts(cad:cadkit.parametric.Document):Void {
    final type = binding.recipe;
    final definitions = new Map<String, cadkit.parametric.Definition>();
    for (block in document.roots[0].children) if (binding.isMember(block.kind)) {
      final id = block.id ?? throw new Exception("Missing occurrence ID");
      final resolved = switch values(id) {
        case Ok(found): found;
        case Err(error): throw new Exception('Values of #$id: $error');
      };
      final key = type.key(resolved);
      var definition = definitions.get(key);
      if (definition == null) {
        definition = MachineKitDocuments.define(cad, type, resolved);
        definitions.set(key, definition);
      }
      final instance = cad.createInstance(block.labels[0], definition);
      instance.setProperty(cadkit.parametric.TypedProperty.text(occurrenceProperty, id));
    }
  }
}
