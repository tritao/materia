import TendingCyclePlan.TendingTransferDoor;
import TendingCyclePlan.TendingTransferRequest;
import TendingCyclePlan.TendingTransferRole;
import TendingPoses.TendingSite;
import TendingReach.TendingReachPose;
import TendingReach.TendingReachResult;
import TendingReach.TendingReachTransfer;
import TendingReach.TendingTrayLayout;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.robotics.CobotClass;
import materia.project.SceneArtifact;
import materia.robot.collision.CollisionClearance;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.crypto.Sha256;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

/** A generated Haxe module: its class name and its text. */
typedef TendingReachModule = {module:String, source:String};

/**
 * The tending cell's certified reach layout, kept as data instead of solved on every cell build.
 *
 * `TendingReach.study` searches for the arm placement, poses and complete joint paths; that takes
 * minutes, and every build of the cell, its controllers and its mission used to repeat it. The
 * result is stored in `TendingReachCertificate`, which joins the modules holding its poses and
 * transfers, together with a fingerprint of everything the study reads: the loaded mill and arm
 * assemblies as scene artifacts, the production's transfer requests and the study's clearance
 * constants. A cell build checks that fingerprint and uses the stored layout; when the inputs
 * change it refuses and names the command that solves and stores it again. Live planning still
 * checks every executed edge against the actual scene.
 * Regeneration first revalidates saved poses and complete paths against current geometry and physical
 * states. Invalid routes are repaired. Changed layout or pose constraints restart the coupled study.
 * `--store --search` reruns optimization with the saved placement first; `--store --fresh` also resets
 * the placement order. Neither option trusts saved collision answers.
 */
class TendingReachLayout {
  /** Bump when the study's acceptance rules change without any of its fingerprinted inputs changing. */
  public static inline final STUDY_VERSION:Int = 4;
  public static inline final FORMAT:String = "materia.tending-reach";
  public static inline final REGENERATE:String =
    "./haxeon/scripts/haxeon run --project=manufacturing/machine/tests/machine-tending/haxeon.toml -- --store";

  /** The stored layout for `production`, after checking that the study's inputs are unchanged. */
  public static function certified(production:TendingCyclePlan):TendingReachResult {
    final root = materia.cad.parametric.DocumentCodec.parseJsonObject(TendingReachCertificate.JSON);
    final storedFingerprint = text(root, "fingerprint");
    final current = fingerprint(production);
    if (storedFingerprint != current) {
      throw 'The tending reach layout was certified for other cell inputs ($storedFingerprint, now $current); '
        + 'solve and store it again with `$REGENERATE`';
    }
    return decode(TendingReachCertificate.JSON).result;
  }

  /** A digest of every input `TendingReach.study` reads for `production`. */
  public static function fingerprint(production:TendingCyclePlan, ?inputs:TendingReachInputs):String {
    if (inputs == null) inputs = TendingReachInputs(null, true);
    final buffer = BytesBuffer();
    function text(value:String):Void {
      final bytes = Bytes.ofString(value);
      buffer.addInt32(bytes.length);
      buffer.add(bytes);
    }
    text(FORMAT + "/" + STUDY_VERSION);
    // The study reads the loaded reference mill, whatever the cell's own vise holds.
    // As content identities, so a JSON writer's key order or spelling of absent fields does not change the fingerprint.
    text(SceneArtifact.digest(inputs.millScene));
    text(SceneArtifact.digest(inputs.armScene));
    text('${production.rows}x${production.columns}@${production.firstSlot}');
    for (request in production.transferRequests()) text(requestKey(request));
    text('margin=${CollisionClearance.MARGIN} ' + TendingReach.studyConstants());
    final digest = Sha256.digest(buffer.getBytes());
    final hex = StringBuilder();
    for (index in 0...digest.length) hex.append(std.text.Format.hex(digest.get(index), 2));
    return hex.toString();
  }

  public static function encode(result:TendingReachResult, fingerprint:String):String {
    final document = {
      format: FORMAT,
      fingerprint: fingerprint,
      cls: '${result.cls}',
      riser: result.riser,
      armPlacement: frame(result.armPlacement),
      armBaseFlange: frame(result.armBaseFlange),
      jointMargin: result.jointMargin,
      wristSine: result.wristSine,
      handlingApproachMm: result.handlingApproachMm,
      parkPose: result.parkPose,
      trayClearanceMm: result.trayClearanceMm,
      grasp: frame(result.grasp),
      poses: [
        for (pose in result.poses) {
          name: TendingPoses.name(pose.pose),
          tool: pose.tool,
          position: pose.position,
          target: frame(pose.target),
          toolYaw: pose.toolYaw
        }
      ],
      transfers: [
        for (transfer in result.transfers) {
          role: '${transfer.request.role}',
          site: siteName(transfer.request.site),
          tool: transfer.request.tool,
          fromTool: transfer.request.fromTool,
          fromPose: TendingPoses.name(transfer.request.from),
          toPose: TendingPoses.name(transfer.request.to),
          door: '${transfer.request.door}',
          positions: transfer.positions
        }
      ],
      trays: [
        for (tray in result.trays) {
          id: tray.id,
          frame: frame(tray.frame),
          slots: [
            for (slot in tray.slots) {
              row: slot.row,
              column: slot.column,
              frame: frame(slot.frame)
            }
          ],
          pitchX: tray.pitchX,
          pitchY: tray.pitchY,
          width: tray.width,
          depth: tray.depth
        }
      ],
      tableFrame: frame(result.tableFrame),
      tableOffset: result.tableOffset,
      tableWidth: result.tableWidth,
      tableDepth: result.tableDepth,
      tableTop: result.tableTop
    };
    return std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(document), "\t");
  }

  public static function decode(json:String):{fingerprint:String, result:TendingReachResult} {
    final root = materia.cad.parametric.DocumentCodec.parseJsonObject(json);
    if (text(root, "format") != FORMAT) throw "Tending reach certificate has the wrong format";
    final result:TendingReachResult = {cls: cobotClass(text(root, "cls")),
      riser: number(root, "riser"),
      armPlacement: frameOf(field(root, "armPlacement")),
      armBaseFlange: frameOf(field(root, "armBaseFlange")),
      jointMargin: number(root, "jointMargin"),
      wristSine: number(root, "wristSine"),
      handlingApproachMm: number(root, "handlingApproachMm"),
      parkPose: numbers(field(root, "parkPose")),
      trayClearanceMm: number(root, "trayClearanceMm"),
      grasp: frameOf(field(root, "grasp")),
      poses: [for (entry in list(root, "poses")) {
        final pose = asObject(entry, "pose");
        final parsedPose = TendingPoses.parse(text(pose, "name"));
        ({
          pose: parsedPose,
          name: TendingPoses.name(parsedPose),
          tool: text(pose, "tool"),
          position: numbers(field(pose, "position")),
          target: frameOf(field(pose, "target")),
          toolYaw: number(pose, "toolYaw")
        }:TendingReachPose);
      }],
        transfers: [for (entry in list(root, "transfers")) {
      final transfer = asObject(entry, "transfer");
      ({
        request: {
          role: role(text(transfer, "role")),
          site: site(text(transfer, "site")),
          tool: text(transfer, "tool"),
          fromTool: text(transfer, "fromTool"),
          from: TendingPoses.parse(text(transfer, "fromPose")),
          to: TendingPoses.parse(text(transfer, "toPose")),
          door: door(text(transfer, "door"))
        },
        positions: [for (position in list(transfer, "positions")) numbers(position)]
      }:TendingReachTransfer);
    }],
      trays: [for (entry in list(root, "trays")) {
      final tray = asObject(entry, "tray");
      ({id: text(tray, "id"),
        frame: frameOf(field(tray, "frame")),
        slots: [for (slotEntry in list(tray, "slots")) {
          final slot = asObject(slotEntry, "slot");
          final row = integer(slot, "row"), column = integer(slot, "column");
          {
            name: 'slot-$row-$column',
            row: row,
            column: column,
            frame: frameOf(field(slot, "frame"))
          };
        }],
          pitchX: number(tray, "pitchX"),
          pitchY: number(tray, "pitchY"),
          width: number(tray, "width"),
          depth: number(tray, "depth")}:TendingTrayLayout);
    }],
      tableFrame: frameOf(field(root, "tableFrame")),
      tableOffset: number(root, "tableOffset"),
      tableWidth: number(root, "tableWidth"),
      tableDepth: number(root, "tableDepth"),
      tableTop: number(root, "tableTop")};
    final fingerprint = text(root, "fingerprint");
    return {fingerprint: fingerprint, result: result};
  }

  /**
   * The certificate modules for `result`, `TendingReachCertificate` last: string constants, so every build compiles the
   * layout in. The certificate joins its own text with the poses and transfers, which have modules of their own.
   */
  public static function certificateSources(result:TendingReachResult, fingerprint:String):Array<TendingReachModule> {
    final json = encode(result, fingerprint);
    if (json.contains("'") || json.contains("$")) throw "Tending reach certificate cannot quote its JSON";
    final poses = after(json, '\n\t"poses": [', json.startIndex());
    final posesEnd = before(json, "\n\t]", poses);
    final transfers = after(json, '\n\t"transfers": [', posesEnd);
    final transfersEnd = before(json, "\n\t]", transfers);
    var otherTools = poses;
    for (pose in result.poses) {
      if (pose.tool != result.poses[0].tool) break;
      otherTools = after(json, "\n\t\t}", otherTools);
      if (!otherTools.equals(json.endIndex()) && json.codePointAt(otherTools) == ",".code)
        otherTools = json.indexAfter(otherTools);
    }
    return [
      part("TendingReachFirstToolPoses", json.slice(poses, otherTools)),
      part("TendingReachOtherToolPoses", json.slice(otherTools, posesEnd)),
      part("TendingReachTransferPaths", json.slice(transfers, transfersEnd)),
      certificateModule("TendingReachCertificate",
        "public static final JSON:String = '" + json.slice(json.startIndex(), poses)
        + "' + TendingReachFirstToolPoses.JSON + TendingReachOtherToolPoses.JSON + '"
        + json.slice(posesEnd, transfers) + "' + TendingReachTransferPaths.JSON + '" + json.slice(transfersEnd)
        + "'")
    ];
  }

  static function part(module:String, json:String):TendingReachModule return certificateModule(module,
    "public static inline final JSON:String = '" + json + "'");

  static function certificateModule(module:String, constant:String):TendingReachModule return {
    module: module,
    source: "/** Generated by `" + REGENERATE + "`; see TendingReachLayout. Do not edit. */\n" + "class " + module
      + " {\n  " + constant + ";\n}\n"
  };

  static function before(json:String, marker:String, from:std.text.TextIndex):std.text.TextIndex {
    final at = json.find(marker, from);
    if (at == null) throw 'Tending reach certificate JSON has no "$marker"';
    return at;
  }

  static function after(json:String, marker:String, from:std.text.TextIndex):std.text.TextIndex {
    var cursor = before(json, marker, from);
    for (_ in marker.codePoints()) cursor = json.indexAfter(cursor);
    return cursor;
  }

  static function requestKey(request:TendingTransferRequest):String
    return '${request.role}|${siteName(request.site)}|${request.tool}|${request.fromTool}|${TendingPoses.name(request.from)}|'
      + '${TendingPoses.name(request.to)}|${request.door}';

  /** A transfer's stored site: its name, or empty for the exchange, which serves no one site. */
  static function siteName(site:Null<TendingSite>):String return site == null ? "" : TendingPoses.siteName(site);

  static function site(name:String):Null<TendingSite> return name == "" ? null : TendingPoses.parseSite(name);

  static function frame(value:AssemblyFrame):Array<Float> return [
    value.x,
    value.y,
    value.z,
    value.qx,
    value.qy,
    value.qz,
    value.qw
  ];

  static function frameOf(value:JsonValue):AssemblyFrame {
    final values = numbers(value);
    if (values.length != 7) throw "Tending reach certificate has a malformed frame";
    return AssemblyFrame(values[0], values[1], values[2], values[3], values[4], values[5], values[6]);
  }

  static function cobotClass(name:String):CobotClass {
    for (value in [Reach500, Reach850, Reach900, Reach1300]) {
      if ('$value' == name) return value;
    }
    throw 'Tending reach certificate names an unknown cobot class "$name"';
  }

  static function door(name:String):TendingTransferDoor {
    for (value in [TendingTransferDoor.Open, TendingTransferDoor.Closed]) {
      if ('$value' == name) return value;
    }
    throw 'Tending reach certificate names an unknown door state "$name"';
  }

  static function role(name:String):TendingTransferRole {
    for (value in [Inventory, TrayApproach, Startup, ViseEntry, Exchange, TrayLook, Calibration, Reorientation]) {
      if ('$value' == name) return value;
    }
    throw 'Tending reach certificate names an unknown transfer role "$name"';
  }

  static function asObject(value:JsonValue, what:String):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw 'Tending reach certificate $what is not an object';
    return obj;
  }

  static function field(record:JsonObject, name:String):JsonValue {
    final value = record.field(name);
    if (value == null) throw 'Tending reach certificate lacks "$name"';
    return value;
  }

  static function text(record:JsonObject, name:String):String return switch field(record, name) {
    case Text(value): value;
    case _: throw 'Tending reach certificate field "$name" is not a string';
  }

  static function list(record:JsonObject, name:String):Array<JsonValue> return switch field(record, name) {
    case List(values): values;
    case _: throw 'Tending reach certificate field "$name" is not a list';
  }

  static function integer(record:JsonObject, name:String):Int return switch field(record, name) {
    case Integer(value): std.Int64.toInt(value);
    case _: throw 'Tending reach certificate field "$name" is not an integer';
  }

  static function number(record:JsonObject, name:String):Float return switch field(record, name) {
    case Integer(value): std.Int64.toFloat(value);
    case Number(value): value;
    case _: throw 'Tending reach certificate field "$name" is not a number';
  }

  static function numbers(value:JsonValue):Array<Float> return switch value {
    case List(values): [for (entry in values) switch entry {
        case Integer(v): std.Int64.toFloat(v);
        case Number(v): v;
        case _: throw "Tending reach certificate has a malformed number list";
      }];
    case _: throw "Tending reach certificate has a malformed number list";
  }
}
