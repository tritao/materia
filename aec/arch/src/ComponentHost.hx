package materia.arch;

import materia.arch.BuildingRoomInput.ComponentInput;
import materia.arch.BuildingRoomInput.UseInput;
import materia.bim.core.Building;
import materia.bim.core.Storey;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import std.expression.Value;
import std.json.JsonValue;

typedef PlacedComponentIdentity = {
  id:String,
  label:String,
  useId:String,
  componentId:String,
  version:String
}

typedef PlacedComponentHost = {
  containerId:String,
  levelId:Null<String>,
  spaceId:Null<String>,
  wallId:Null<String>,
  face:String
}

typedef PlacedComponentPose = {
  x:Float,
  y:Float,
  z:Float,
  yaw:Float
}

typedef PlacedComponentPayload = {
  inputs:Map<String, Value>,
  hostInputs:Map<String, Value>,
  blueprint:Blueprint,
  diagnostics:Array<ComponentDiagnostic>
}

/** Evaluated ADR-006 component snapshot hosted inside a Building, level, or space. */
class PlacedComponent {
  public final id:String;
  public final label:String;
  public final useId:String;
  public final componentId:String;
  public final version:String;
  public final containerId:String;
  public final levelId:Null<String>;
  public final spaceId:Null<String>;
  public final wallId:Null<String>;
  public final face:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final yaw:Float;
  public final inputs:Map<String, Value>;
  public final hostInputs:Map<String, Value>;
  public final blueprint:Blueprint;
  public final diagnostics:Array<ComponentDiagnostic>;

  public function new(identity:PlacedComponentIdentity, host:PlacedComponentHost, pose:PlacedComponentPose,
      payload:PlacedComponentPayload) {
    this.id = identity.id;
    this.label = identity.label;
    this.useId = identity.useId;
    this.componentId = identity.componentId;
    this.version = identity.version;
    this.containerId = host.containerId;
    this.levelId = host.levelId;
    this.spaceId = host.spaceId;
    this.wallId = host.wallId;
    this.face = host.face;
    this.x = pose.x;
    this.y = pose.y;
    this.z = pose.z;
    this.yaw = pose.yaw;
    this.inputs = payload.inputs;
    this.hostInputs = payload.hostInputs;
    this.blueprint = payload.blueprint;
    this.diagnostics = payload.diagnostics;
  }
}

/** Resolves ADR-006 `use` and `component` blocks inside a Building against `AecComponentRegistry`. */
class ComponentHost {
  public static function resolve(building:Building, input:BuildingInput,
      ?registry:ComponentRegistry):Result<Array<PlacedComponent>, String> {
    final uses:Map<String, UseInput> = [];
    for (u in input.use) {
      final id = try Plan.identity(u.header);
      if (u.component.trim() == "") return Err('Use #$id requires a component ID');
      uses.set(id, u);
    }

    final activeRegistry = registry ?? AecComponentRegistry.create();
    final placed:Array<PlacedComponent> = [];

    function place(c:ComponentInput, containerId:String, levelId:Null<String>,
        spaceId:Null<String>):Result<Void, String> {
      final id = try Plan.identity(c.header);
      final use = uses.get(c.of);
      if (use == null) return Err('Component #$id references unknown use #${c.of}');
      final descriptor = try activeRegistry.resolve(use.component, use.version);

      final inputs:Map<String, Value> = [];
      for (s in c.set) {
        final name = s.header.labels[0].trim();
        if (name == "") return Err('Empty set label on component #$id');
        if (inputs.exists(name)) return Err('Duplicate set "$name" on component #$id');
        inputs.set(name, try jsonToValue(s.value));
      }

      final authoredHost:Map<String, Value> = [];
      for (h in c.host) {
        final name = h.header.labels[0].trim();
        if (name == "") return Err('Empty host label on component #$id');
        if (authoredHost.exists(name)) return Err('Duplicate host "$name" on component #$id');
        authoredHost.set(name, try jsonToValue(h.value));
      }

      final hostInputs:Map<String, Value> = [];
      var wx = 0.0;
      var wy = 0.0;
      var wz = 0.0;
      var yaw = c.yaw.amount;
      var wallId:Null<String> = null;

      if (c.face != "") {
        if (spaceId == null)
          return Err('Component #$id with face "${c.face}" must be placed inside a space');
        if (c.x.amount != 0 || c.y.amount != 0)
          return Err('Component #$id cannot mix x/y with face');
        if (c.along != null && c.fromEnd != null)
          return Err('Component #$id cannot specify both along and fromEnd');
        final alongMm = c.along == null ? null : try Plan.mm(c.along, id);
        final fromEndMm = c.fromEnd == null ? null : try Plan.mm(c.fromEnd, id);
        final spanMm = nominalWidth(inputs, descriptor);
        final hosted = try WallFace.onSpaceFace(building.storeys, spaceId, c.face, alongMm, fromEndMm, spanMm, id);
        final wall = hosted.wall;
        final storey = hosted.level;
        wallId = wall.id;
        final wf = WallFace.of(wall);
        final side = wall.owner == spaceId ? wf.side : -wf.side;
        final pt = wf.at(hosted.along, side, 0.0);
        wx = pt.x;
        wy = pt.y;
        final elevOffset = c.height != null ? (try Plan.mm(c.height, id)) : (try Plan.mm(c.z, id));
        wz = storey.elevation * 1.0 + elevOffset;
        if (yaw == 0.0) yaw = faceYaw(c.face);
        populateWallHost(descriptor, hostInputs, wall.assembly.thickness, c.face, wall.span(), storey.clearHeight);
      } else {
        if (c.along != null || c.fromEnd != null)
          return Err('Component #$id requires a face to use along or fromEnd');
        final dx = try Plan.mm(c.x, id);
        final dy = try Plan.mm(c.y, id);
        final dz = c.height != null ? (try Plan.mm(c.height, id)) : (try Plan.mm(c.z, id));
        if (spaceId != null && levelId != null) {
          final storey = findStorey(building, levelId);
          final room = storey?.spaces?.find(s -> s.id == spaceId);
          if (storey == null || room == null) return Err('Unknown space #$spaceId for component #$id');
          final primary = room.parts[0];
          wx = primary.x * 1.0 + dx;
          wy = primary.y * 1.0 + dy;
          wz = storey.elevation * 1.0 + dz;
          populateStoreyHost(descriptor, hostInputs, storey.clearHeight);
        } else if (levelId != null) {
          final storey = findStorey(building, levelId);
          if (storey == null) return Err('Unknown level #$levelId for component #$id');
          wx = dx * 1.0;
          wy = dy * 1.0;
          wz = storey.elevation * 1.0 + dz;
          populateStoreyHost(descriptor, hostInputs, storey.clearHeight);
        } else {
          wx = dx * 1.0;
          wy = dy * 1.0;
          wz = dz * 1.0;
        }
      }

      // Explicit `host` blocks always override automatic host context.
      for (name => value in authoredHost) hostInputs.set(name, value);

      final blueprint = try AecComponentRegistry.buildWith(activeRegistry, use.component, inputs, hostInputs,
        use.version);
      final diagnostics = [for (d in blueprint.findings) d];
      for (diag in diagnostics) {
        if (diag.severity == Error) return Err('Component #$id (${use.component}): ${diag.message}');
      }

      placed.push(PlacedComponent({
        id: id,
        label: c.header.labels[0],
        useId: c.of,
        componentId: blueprint.componentId,
        version: blueprint.version
      }, {
        containerId: containerId,
        levelId: levelId,
        spaceId: spaceId,
        wallId: wallId,
        face: c.face
      }, {
        x: wx,
        y: wy,
        z: wz,
        yaw: yaw
      }, {
        inputs: inputs,
        hostInputs: hostInputs,
        blueprint: blueprint,
        diagnostics: diagnostics
      }));
      return Ok();
    }

    for (c in input.component) try place(c, building.id, null, null);
    for (l in input.level) {
      final levelId = try Plan.identity(l.header);
      for (c in l.component) try place(c, levelId, levelId, null);
      for (s in l.space) {
        final spaceId = try Plan.identity(s.header);
        for (c in s.component) try place(c, spaceId, levelId, spaceId);
      }
    }
    return Ok(placed);
  }

  static function findStorey(building:Building, levelId:String):Null<Storey>
    return building.storeys.find(s -> s.id == levelId);

  static function nominalWidth(inputs:Map<String, Value>, descriptor:ComponentDescriptor):Int {
    final authored:Null<Value> = inputs.get("width") ?? descriptor.input("width")?.defaultValue;
    return switch authored {
      case Number(n, _) if (Math.isFinite(n) && n > 0): Math.round(n);
      default: 0;
    };
  }

  static function faceYaw(face:String):Float return switch face {
    case "south": 0.0;
    case "west": 90.0;
    case "north": 180.0;
    case "east": 270.0;
    default: 0.0;
  };

  static function acceptsHost(descriptor:ComponentDescriptor, name:String):Bool {
    for (spec in descriptor.hostInputs) {
      if (spec.name == name) return true;
    }
    return false;
  }

  static function populateWallHost(descriptor:ComponentDescriptor, host:Map<String, Value>, wallDepth:Float,
      wallFace:String, wallSpan:Float, clearHeight:Int):Void {
    if (acceptsHost(descriptor, "wallDepth")) host.set("wallDepth", Number(wallDepth, "length"));
    if (acceptsHost(descriptor, "wallFace")) host.set("wallFace", Text(wallFace));
    if (acceptsHost(descriptor, "wallOpeningWidth")) host.set("wallOpeningWidth", Number(wallSpan, "length"));
    if (acceptsHost(descriptor, "wallOpeningHeight")) {
      host.set("wallOpeningHeight",
        Number(clearHeight * 1.0, "length"));
    }
  }

  static function populateStoreyHost(descriptor:ComponentDescriptor, host:Map<String, Value>, clearHeight:Int):Void {
    if (acceptsHost(descriptor, "wallOpeningHeight")) {
      host.set("wallOpeningHeight",
        Number(clearHeight * 1.0, "length"));
    }
  }

  static function jsonToValue(json:JsonValue):Result<Value, String> {
    return switch json {
      case Null: Ok(Nil);
      case Bool(b): Ok(Boolean(b));
      case Text(s): Ok(Text(s));
      case Integer(i): Ok(Number(i.toFloat(), ""));
      case Number(n): Ok(Number(n, ""));
      case List(items):
        final values:Array<Value> = [];
        for (item in items) values.push(try jsonToValue(item));
        Ok(List(values));
      case Object(fields):
        final amount = json.field("amount");
        final dimension = json.field("dimension");
        var count = 0;
        for (_ in fields) count++;
        if (count == 2 && amount != null && dimension != null) {
          final n = amount.asNumber();
          final d = dimension.asText();
          if (n != null && d != null) return Ok(Number(n, d));
        }
        final map:Map<String, Value> = [];
        for (entry in fields) map.set(entry.name, try jsonToValue(entry.value));
        Ok(Record(map));
    };
  }
}
