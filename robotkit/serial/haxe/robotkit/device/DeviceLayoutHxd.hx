package robotkit.device;

import robotkit.device.DeviceLayoutHxdSchema.HxdDeviceLayout;
import std.document.Block;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.json.JsonValue;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxdDocument;
import std.schema.Quantity;
import std.schema.Schema;

/** Board-level controller metadata compiled from a device layout HXD document. */
typedef DeviceBoardSpec = {
  final name:String;
  final stepTickHz:Null<Int>;
  final transport:Null<String>;
  final channelStart:Int;
  final channelCount:Int;
  final inputStart:Int;
  final inputCount:Int;
}

/** Encoder wiring metadata compiled from a device layout HXD document. */
typedef DeviceEncoderSpec = {
  final name:String;
  final board:String;
  final actuator:String;
  final countsPerRev:Null<Int>;
  final sampleRateHz:Null<Float>;
  final pinA:Null<String>;
  final pinB:Null<String>;
}

private typedef CompileOutput = {
  final name:String;
  final stepTickHz:Null<Int>;
  final layout:DeviceLayout;
  final boards:Array<DeviceBoardSpec>;
  final encoders:Array<DeviceEncoderSpec>;
}

/** Bound HXD device layout compiled to a validated DeviceLayout with lossless editing support. */
class DeviceLayoutHxd {
  public final document:HxdDocument<HxdDeviceLayout>;
  public final name:String;
  public final stepTickHz:Null<Int>;
  public final layout:DeviceLayout;
  public final boards:Array<DeviceBoardSpec>;
  public final encoders:Array<DeviceEncoderSpec>;

  function new(document:HxdDocument<HxdDeviceLayout>, compiled:CompileOutput) {
    this.document = document;
    this.name = compiled.name;
    this.stepTickHz = compiled.stepTickHz;
    this.layout = compiled.layout;
    this.boards = compiled.boards;
    this.encoders = compiled.encoders;
  }

  public var binding(get, never):Binding<HxdDeviceLayout>;

  function get_binding():Binding<HxdDeviceLayout> return document.binding;

  public var source(get, never):String;

  function get_source():String return document.source;

  public var data(get, never):HxdDeviceLayout;

  function get_data():HxdDeviceLayout return document.value;

  /** Parse an HXD device layout source string and compile it to a validated DeviceLayout. */
  public static function parse(source:String, ?schema:Schema, ?context:Context):Result<DeviceLayoutHxd, String> {
    final resolvedContext = context ?? Units.si();
    final doc = schema == null
      ? try DeviceLayoutHxdSchema.open(source, resolvedContext)
      : try HxdDocument.open<HxdDeviceLayout>(source, schema, resolvedContext);
    return fromDocument(doc);
  }

  /** Compile an already-bound `HxdDocument<HxdDeviceLayout>` into a validated DeviceLayout. */
  public static function fromDocument(document:HxdDocument<HxdDeviceLayout>):Result<DeviceLayoutHxd, String> {
    final compiled = try compile(document.value);
    return Ok(new DeviceLayoutHxd(document, compiled));
  }

  /** Load an HXD device layout file from disk and compile it to a validated DeviceLayout. */
  public static function loadFile(path:String, ?schema:Schema, ?context:Context):Result<DeviceLayoutHxd, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return parse(source, schema, context);
  }

  /** Look up an authored HXD block by its `#id`. */
  public function blockById(id:String):Null<Block> return document.blockById(id);

  /** Apply lossless literal field edits via `HxdDocument.edit` and recompile the DeviceLayout. */
  public function edit(changes:Array<{field:Field, value:Value}>):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.edit(changes));
  }

  /** Losslessly edit a single literal field by block `#id` and field name. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.editField(blockId, fieldName, value));
  }

  /** Losslessly insert or replace a field expression via `HxdDocument.setField` and recompile. */
  public function setField(blockId:String,
      fieldName:String,
      expressionText:String,
      ?replace:String):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.setField(blockId, fieldName, expressionText, replace));
  }

  /** Losslessly remove an optional field assignment via `HxdDocument.removeField` and recompile. */
  public function removeField(blockId:String, fieldName:String):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.removeField(blockId, fieldName));
  }

  /** Apply structural edits (`Rename`, `Move`, `Insert`, `Delete`) and recompile the DeviceLayout. */
  public function restructure(changes:Array<StructureEdit>):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.restructure(changes));
  }

  /** Rename a block's primary label losslessly and rewrite all references to its 2-segment path. */
  public function renameBlock(blockId:String, newLabel:String):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.renameBlock(blockId, newLabel));
  }

  /** Move a block (e.g. an axis or input) to a new parent board losslessly, preserving comments and formatting. */
  public function moveBlock(blockId:String, targetParentId:String):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.moveBlock(blockId, targetParentId));
  }

  /** Insert a child block fragment into `parentBlockId` losslessly and recompile. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.insertBlock(parentBlockId, blockSource));
  }

  /** Delete an unreferenced block losslessly and recompile. */
  public function deleteBlock(blockId:String):Result<DeviceLayoutHxd, String> {
    return fromDocument(try document.deleteBlock(blockId));
  }

  static function compile(doc:HxdDeviceLayout):Result<CompileOutput, String> {
    if (doc.version != DeviceLayout.VERSION)
      return Err('schema v${doc.version} is unsupported; expected v${DeviceLayout.VERSION}');

    final layoutName = labelOf(doc.header);
    final rootTickHz = switch resolveStepTickHz(doc.step_tick_rate, 'device_layout "$layoutName"') {
      case Ok(hz): hz;
      case Err(error): return Err(error);
    };

    final channels:Array<DeviceChannel> = [];
    final inputs:Array<DeviceInput> = [];
    final boards:Array<DeviceBoardSpec> = [];
    final encoders:Array<DeviceEncoderSpec> = [];
    final seenSwitches = new Map<String, Bool>();
    final seenPins = new Map<String, Bool>();

    for (board in doc.board) {
      final boardName = labelOf(board.header);
      final boardTickHz = switch resolveStepTickHz(board.step_tick_rate, 'board "$boardName"') {
        case Ok(hz): hz ?? rootTickHz;
        case Err(error): return Err(error);
      };
      final channelStart = channels.length;
      final inputStart = inputs.length;

      for (axis in board.axis) {
        final axisName = labelOf(axis.header);
        final expectedIndex = channels.length;
        final channelIndex = axis.channel ?? expectedIndex;
        if (channelIndex != expectedIndex)
          return Err('device layout axis "$axisName" channel $channelIndex is out of order: expected $expectedIndex');
        if (axis.actuator.trim().length == 0)
          return Err('device layout axis "$axisName" requires a non-empty actuator ID');
        if (axis.direction != 1 && axis.direction != -1)
          return Err('device layout channel $channelIndex direction must be 1 or -1');

        final setupTicks = switch resolveSetupTicks(axis.direction_setup_ticks,
          axis.direction_setup_time,
          boardTickHz,
          axisName) {
            case Ok(ticks): ticks;
            case Err(error): return Err(error);
          };

        final skewBound = switch resolveSkewBound(axis.skew_bound, axisName) {
          case Ok(value): value;
          case Err(error): return Err(error);
        };

        channels.push(new DeviceChannel(channelIndex, axis.actuator, axis.direction, setupTicks, skewBound));
      }

      for (enc in board.encoder) {
        final encName = labelOf(enc.header);
        if (enc.actuator.trim().length == 0)
          return Err('device layout encoder "$encName" requires a non-empty actuator ID');
        final cpr = enc.counts_per_rev;
        if (cpr != null && cpr <= 0)
          return Err('device layout encoder "$encName" counts_per_rev must be positive');
        final sampleRate = enc.sample_rate;
        if (sampleRate != null && (!Math.isFinite(sampleRate.amount) || sampleRate.amount <= 0.0))
          return Err('device layout encoder "$encName" sample_rate must be positive');
        encoders.push({
          name: encName,
          board: boardName,
          actuator: enc.actuator,
          countsPerRev: cpr,
          sampleRateHz: sampleRate == null ? null : sampleRate.amount,
          pinA: enc.pin_a,
          pinB: enc.pin_b
        });
      }

      for (inp in board.input) {
        final inputName = labelOf(inp.header);
        final expectedIndex = inputs.length;
        final inputIndex = inp.index ?? expectedIndex;
        if (inputIndex != expectedIndex)
          return Err('device layout input "$inputName" index $inputIndex is out of order: expected $expectedIndex');
        final switchId = inp.switch_id ?? inputName;
        if (switchId.trim().length == 0 || inp.actuator.trim().length == 0)
          return Err('device layout input "$inputName" requires non-empty switch_id and actuator ID');
        if (seenSwitches.exists(switchId)) return Err('robotd: duplicate switch input "$switchId"');
        if (inp.pin != "" && seenPins.exists(inp.pin)) return Err('robotd: duplicate input pin "${inp.pin}"');
        final debounce = inp.debounce;
        if (debounce != null && (!Math.isFinite(debounce.amount) || debounce.amount < 0.0))
          return Err('device layout input "$inputName" debounce must be finite and non-negative');
        seenSwitches.set(switchId, true);
        if (inp.pin != "") seenPins.set(inp.pin, true);
        inputs.push(new DeviceInput(inputIndex, switchId, inp.actuator, inp.active_high, inp.pin));
      }

      boards.push({
        name: boardName,
        stepTickHz: boardTickHz,
        transport: board.transport,
        channelStart: channelStart,
        channelCount: channels.length - channelStart,
        inputStart: inputStart,
        inputCount: inputs.length - inputStart
      });
    }

    if (channels.length > 64) return Err("robotd: device layout supports at most 64 channels");
    if (inputs.length > 64) return Err("robotd: device layout supports at most 64 inputs");

    return Ok({
      name: layoutName,
      stepTickHz: rootTickHz,
      layout: new DeviceLayout(channels, inputs),
      boards: boards,
      encoders: encoders
    });
  }

  static function resolveStepTickHz(rate:Null<std.schema.Quantity>, owner:String):Result<Null<Int>, String> {
    if (rate == null) return Ok(null);
    if (!Math.isFinite(rate.amount) || rate.amount <= 0.0) return Err('$owner step_tick_rate must be positive');
    final rounded = Math.round(rate.amount);
    if (Math.abs(rate.amount - rounded) > 1e-6 || rounded <= 0)
      return Err('$owner step_tick_rate must be a positive integer Hz value');
    return Ok(rounded);
  }

  static function resolveSetupTicks(ticks:Null<Int>,
      time:Null<std.schema.Quantity>,
      stepTickHz:Null<Int>,
      axisName:String):Result<Int, String> {
    if (ticks != null && time != null)
      return Err('device layout axis "$axisName" cannot set both direction_setup_ticks and direction_setup_time');
    if (ticks != null) {
      if (ticks < 0 || ticks > 65535)
        return Err('device layout axis "$axisName" direction_setup_ticks must be an integer from 0 to 65535');
      return Ok(ticks);
    }
    if (time != null) {
      if (!Math.isFinite(time.amount) || time.amount < 0.0)
        return Err('device layout axis "$axisName" direction_setup_time must be finite and non-negative');
      if (stepTickHz == null)
        return Err('device layout axis "$axisName" requires step_tick_rate to convert direction_setup_time to ticks');
      final raw = time.amount * stepTickHz;
      final computed = raw == 0.0 ? 0 : Math.ceil(raw - 1e-12);
      if (computed < 0 || computed > 65535)
        return Err('device layout axis "$axisName" direction_setup_time exceeds 65535 step ticks');
      return Ok(computed);
    }
    return Ok(0);
  }

  static function resolveSkewBound(raw:Null<JsonValue>, axisName:String):Result<Float, String> {
    if (raw == null) return Ok(0.0);
    final skew = switch raw {
      case Null: return Ok(0.0);
      case Object(_):
        final amount = raw.field("amount")?.asNumber();
        final dim = raw.field("dimension")?.asText();
        if (amount == null || dim == null || dim == "")
          return Err('device layout axis "$axisName" skew_bound must be a length or angle quantity');
        new Quantity(amount, dim);
      default:
        return Err('device layout axis "$axisName" skew_bound must be a length or angle quantity');
    };
    if (skew.dimension != Units.LENGTH && skew.dimension != Units.ANGLE)
      return Err('device layout axis "$axisName" skew_bound must be a length or angle quantity, got ${skew.dimension}');
    if (!Math.isFinite(skew.amount) || skew.amount < 0.0)
      return Err('device layout axis "$axisName" skew_bound must be finite and non-negative');
    return Ok(skew.amount);
  }

  static function labelOf(header:BlockHeader):String {
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
  }
}
