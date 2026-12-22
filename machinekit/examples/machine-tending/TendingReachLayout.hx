import TendingCyclePlan.TendingTransferDoor;
import TendingCyclePlan.TendingTransferRequest;
import TendingCyclePlan.TendingTransferRole;
import TendingPoses.TendingSite;
import TendingReach.TendingReachPose;
import TendingReach.TendingReachResult;
import TendingReach.TendingReachTransfer;
import TendingReach.TendingTrayLayout;
import machinekit.robotics.CobotClass;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import robotkit.collision.CollisionClearance;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.crypto.Sha256;
import std.text.StringBuilder;

/**
 * The tending cell's certified reach layout, kept as data instead of solved on every cell build.
 *
 * `TendingReach.study` searches for the arm placement, poses and complete joint paths; that takes
 * minutes, and every build of the cell, its controllers and its mission used to repeat it. The
 * result is stored in `TendingReachCertificate` together with a fingerprint of everything the study
 * reads: the loaded mill and arm assemblies as scene artifacts, the production's transfer requests
 * and the study's clearance constants. A cell build checks that fingerprint and uses the stored
 * layout; when the inputs change it refuses and names the command that solves and stores it again.
 * Live planning still checks every executed edge against the actual scene.
 * Regeneration first revalidates saved poses and complete paths against current geometry and physical
 * states. Invalid routes are repaired. Changed layout or pose constraints restart the coupled study.
 * `--store --search` reruns optimization with the saved placement first; `--store --fresh` also resets
 * the placement order. Neither option trusts saved collision answers.
 */
class TendingReachLayout {
  /** Bump when the study's acceptance rules change without any of its fingerprinted inputs changing. */
  public static inline var STUDY_VERSION:Int = 4;
  public static inline var FORMAT:String = "materia.tending-reach";
  public static inline var REGENERATE:String =
    "./haxeon/scripts/haxeon run --project=machinekit/examples/machine-tending/haxeon.json -- --store";

  /** The stored layout for `production`, after checking that the study's inputs are unchanged. */
  public static function certified(production:TendingCyclePlan):TendingReachResult {
    var root:Dynamic = cadkit.parametric.DocumentCodec.parseJson(TendingReachCertificate.JSON);
    var storedFingerprint:String = field(root, "fingerprint"), current = fingerprint(production);
    if (storedFingerprint != current)
      throw 'The tending reach layout was certified for other cell inputs ($storedFingerprint, now $current); '
        + 'solve and store it again with `$REGENERATE`';
    return decode(TendingReachCertificate.JSON).result;
  }

  /** A digest of every input `TendingReach.study` reads for `production`. */
  public static function fingerprint(production:TendingCyclePlan, ?inputs:TendingReachInputs):String {
    if (inputs == null) inputs = new TendingReachInputs(null, true);
    var buffer = new BytesBuffer();
    function text(value:String):Void {
      var bytes = Bytes.ofString(value);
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
    var digest = Sha256.digest(buffer.getBytes()), hex = new StringBuilder();
    for (index in 0...digest.length) hex.append(std.text.Format.hex(digest.get(index), 2));
    return hex.toString();
  }

  public static function encode(result:TendingReachResult, fingerprint:String):String {
    var document = {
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
    return std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(document), "\t");
  }

  public static function decode(json:String):{fingerprint:String, result:TendingReachResult} {
    var root:Dynamic = cadkit.parametric.DocumentCodec.parseJson(json);
    if (field(root, "format") != FORMAT) throw "Tending reach certificate has the wrong format";
    var result:TendingReachResult = {cls: cobotClass(field(root, "cls")),
      riser: number(root, "riser"),
      armPlacement: frameOf(field(root, "armPlacement")),
      armBaseFlange: frameOf(field(root, "armBaseFlange")),
      jointMargin: number(root, "jointMargin"),
      wristSine: number(root, "wristSine"),
      handlingApproachMm: number(root, "handlingApproachMm"),
      parkPose: numbers(field(root, "parkPose")),
      trayClearanceMm: number(root, "trayClearanceMm"),
      grasp: frameOf(field(root, "grasp")),
      poses: [for (pose in list(root, "poses")) {
        var parsedPose = TendingPoses.parse(field(pose, "name"));
        ({
          pose: parsedPose,
          name: TendingPoses.name(parsedPose),
          tool: field(pose, "tool"),
          position: numbers(field(pose, "position")),
          target: frameOf(field(pose, "target")),
          toolYaw: number(pose, "toolYaw")
        }:TendingReachPose);
      }],
        transfers: [
          for (transfer in list(root, "transfers"))({
            request: {
              role: role(field(transfer, "role")),
              site: site(field(transfer, "site")),
              tool: field(transfer, "tool"),
              fromTool: field(transfer, "fromTool"),
              from: TendingPoses.parse(field(transfer, "fromPose")),
              to: TendingPoses.parse(field(transfer, "toPose")),
              door: door(field(transfer, "door"))
            },
            positions: [for (position in (field(transfer, "positions"): Array<Dynamic>)) numbers(position)]
          }: TendingReachTransfer)
        ],
        trays: [for (tray in list(root, "trays"))({id: field(tray, "id"),
        frame: frameOf(field(tray, "frame")),
        slots: [for (slot in (field(tray, "slots"): Array<Dynamic>)) {
          var row = integer(slot, "row"), column = integer(slot, "column");
          {
            name:'slot-$row-$column', row:row, column:column, frame:frameOf(field(slot, "frame"))
          };
        }],
          pitchX: number(tray, "pitchX"),
          pitchY: number(tray, "pitchY"),
          width: number(tray, "width"),
          depth: number(tray, "depth")}: TendingTrayLayout)],
          tableFrame: frameOf(field(root, "tableFrame")),
          tableOffset: number(root, "tableOffset"),
          tableWidth: number(root, "tableWidth"),
          tableDepth: number(root, "tableDepth"),
          tableTop: number(root, "tableTop")};
    var fingerprint:String = field(root, "fingerprint");
    return {fingerprint: fingerprint, result: result};
  }

  /** The certificate source for `result`: one string constant, so every build compiles the layout in. */
  public static function certificateSource(result:TendingReachResult, fingerprint:String):String {
    var json = encode(result, fingerprint);
    if (json.indexOf("'") >= 0 || json.indexOf("$") >= 0) throw "Tending reach certificate cannot quote its JSON";
    return "/** Generated by `" + REGENERATE + "`; see TendingReachLayout. Do not edit. */\n"
      + "class TendingReachCertificate {\n  public static final JSON:String = '" + json + "';\n}\n";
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

  static function frameOf(value:Dynamic):AssemblyFrame {
    var values = numbers(value);
    if (values.length != 7) throw "Tending reach certificate has a malformed frame";
    return {x: values[0], y: values[1], z: values[2], qx: values[3], qy: values[4], qz: values[5], qw: values[6]};
  }

  static function cobotClass(name:String):CobotClass {
    for (value in [Reach500, Reach850, Reach900, Reach1300]) if ('$value' == name) return value;
    throw 'Tending reach certificate names an unknown cobot class "$name"';
  }

  static function door(name:String):TendingTransferDoor {
    for (value in [TendingTransferDoor.Open, TendingTransferDoor.Closed]) if ('$value' == name) return value;
    throw 'Tending reach certificate names an unknown door state "$name"';
  }

  static function role(name:String):TendingTransferRole {
    for (value in [Inventory, TrayApproach, Startup, ViseEntry, Exchange, TrayLook, Calibration, Reorientation])
      if ('$value' == name) return value;
    throw 'Tending reach certificate names an unknown transfer role "$name"';
  }

  static function field(record:Dynamic, name:String):Dynamic {
    var obj = materia.project.CanonicalJson.toJsonValue(record).asObject();
    if (obj == null || !obj.has(name)) throw 'Tending reach certificate lacks "$name"';
    var value = obj.field(name);
    return value == null ? null : cadkit.parametric.DocumentCodec.fromJson(value);
  }

  static function list(record:Dynamic, name:String):Array<Dynamic> {
    var value:Dynamic = field(record, name);
    if (!(value is Array)) throw 'Tending reach certificate field "$name" is not a list';
    return value;
  }

  static function integer(record:Dynamic, name:String):Int {
    var value:Dynamic = field(record, name);
    if (!(value is Int)) throw 'Tending reach certificate field "$name" is not an integer';
    return value;
  }

  static function number(record:Dynamic, name:String):Float {
    var value:Dynamic = field(record, name);
    if (!((value is Float) || (value is Int)))
      throw 'Tending reach certificate field "$name" is not a number';
    return value;
  }

  static function numbers(value:Dynamic):Array<Float> {
    if (!(value is Array)) throw "Tending reach certificate has a malformed number list";
    return [
      for (entry in (value:Array<Dynamic>)) if ((entry is Float) || (entry is Int))
        (entry:Float) else throw "Tending reach certificate has a malformed number list"
    ];
  }
}
