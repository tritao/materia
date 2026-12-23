import materia.casting.FoundationJoint;
import materia.casting.FoundationJoint.FoundationJoints as J;

class FoundationJointTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:Void->Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.indexOf(expected) >= 0, 'Expected "$expected", got "$message"');
  }
  static function example():FoundationJoint return {
    id: "column-base",
    lowerBody: "base/casting",
    upperBody: "column/casting",
    route: FoundationJointRoute.Grouted,
    gapMm: 2,
    gapToleranceMm: 0.1,
    seats: [{
      id: "front",
      lower: {member: "base/seat", feature: "seat"},
      upper: {member: "column/seat", feature: "seat"}
    }],
    jacks: [{
      id: "front",
      screw: "jack",
      bearing: {member: "column/seat", feature: "seat"},
      receiver: {member: "block", feature: "fixing"}
    }],
    anchors: [{
      id: "front",
      screw: "anchor",
      target: {member: "base/seat", feature: "fixing"},
      through: [{member: "column/seat", feature: "fixing"}]
    }],
    cureBeforeTorque: true
  };
  static function withJoint(j:FoundationJoint, ?upperBody:String, ?route:FoundationJointRoute, ?gapMm:Float,
      ?gapToleranceMm:Float, ?jacks:Array<FoundationJointJack>, ?cureBeforeTorque:Bool):FoundationJoint return {
        id: j.id,
        lowerBody: j.lowerBody,
        upperBody: upperBody != null ? upperBody : j.upperBody,
        route: route != null ? route : j.route,
        gapMm: gapMm != null ? gapMm : j.gapMm,
        gapToleranceMm: gapToleranceMm != null ? gapToleranceMm : j.gapToleranceMm,
        seats: j.seats,
        jacks: jacks != null ? jacks : j.jacks,
        anchors: j.anchors,
        cureBeforeTorque: cureBeforeTorque != null ? cureBeforeTorque : j.cureBeforeTorque
      };
  static function withSeatLower(seat:FoundationJointSeat, lower:FoundationJointReference):FoundationJointSeat return {
    id: seat.id,
    lower: lower,
    upper: seat.upper
  };
  static function withJack(jack:FoundationJointJack, ?id:String, ?screw:String,
      ?receiver:FoundationJointReference):FoundationJointJack return {
        id: id != null ? id : jack.id,
        screw: screw != null ? screw : jack.screw,
        bearing: jack.bearing,
        receiver: receiver != null ? receiver : jack.receiver
      };
  static function withAnchorThrough(anchor:FoundationJointAnchor,
      through:Array<FoundationJointReference>):FoundationJointAnchor return {
        id: anchor.id,
        screw: anchor.screw,
        target: anchor.target,
        through: through
      };
  public static function run():Void {
    var jv = materia.project.CanonicalJson.toJsonValue;
    var source = example(), saved = materia.project.CanonicalJson.write(J.snapshot(jv(source)));
    check(materia.project.CanonicalJson.write(J.snapshot(materia.casting.CastingRecordCodec.parseJsonValue(saved)))
      == saved,
      "joint records round trip without physical evidence placeholders");
    var copy = J.snapshot(jv(source));
    copy.seats[0] = withSeatLower(copy.seats[0], {member: "changed", feature: copy.seats[0].lower.feature});
    check(source.seats[0].lower.member == "base/seat", "joint snapshots own nested references");
    var mapped = J.remap(source, s -> "machine/" + s);
    check(mapped.id == source.id, "joint definition IDs are not instance paths");
    check(mapped.lowerBody == "machine/base/casting" && mapped.upperBody == "machine/column/casting",
      "both body paths are remapped");
    check(mapped.seats[0].lower.member == "machine/base/seat" && mapped.seats[0].upper.member == "machine/column/seat",
      "seat member paths are remapped");
    check(mapped.jacks[0].screw == "machine/jack"
      && mapped.jacks[0].receiver.member == "machine/block" && mapped.jacks[0].bearing.member == "machine/column/seat",
      "jack, receiver and bearing paths are remapped");
    check(mapped.anchors[0].screw == "machine/anchor" && mapped.anchors[0].target.member == "machine/base/seat"
      && mapped.anchors[0].through[0].member == "machine/column/seat",
      "anchor and every hole path are remapped");
    var ordered = example(), other = example();
    other.jacks[0] = withJack(other.jacks[0], "rear", "rear-jack");
    ordered.jacks.push(other.jacks[0]);
    var canonical = materia.project.CanonicalJson.write(J.snapshot(jv(ordered)));
    ordered.jacks.reverse();
    check(materia.project.CanonicalJson.write(J.snapshot(jv(ordered))) == canonical,
      "jack array order does not change the source encoding");
    var value = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.parseJsonValue(saved),
      "gapMm", null);
    rejects(() -> J.snapshot(value), "gapMm");
    source = withJoint(example(), null, null, 0);
    rejects(() -> J.snapshot(jv(source)), "positive gap");
    source = withJoint(example(), null, null, null, 2);
    rejects(() -> J.snapshot(jv(source)), "positive gap");
    source = withJoint(example(), null, null, null, -0.1);
    rejects(() -> J.snapshot(jv(source)), "positive gap");
    source = example();
    source = withJoint(source, source.lowerBody);
    rejects(() -> J.snapshot(jv(source)), "distinct casting bodies");
    source = withJoint(example(), null, null, null, null, null, false);
    rejects(() -> J.snapshot(jv(source)), "cure before final torque");
    value = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.parseJsonValue(saved),
      "cureBeforeTorque", "true");
    rejects(() -> J.snapshot(value), "cure before final torque");
    source = withJoint(example(), null, null, null, null, []);
    rejects(() -> J.snapshot(jv(source)), "requires seats, jacking screws and anchors");
    source = example();
    source.anchors[0] = withAnchorThrough(source.anchors[0], []);
    rejects(() -> J.snapshot(jv(source)), "source clearance holes");
    source = example();
    source.seats.push(source.seats[0]);
    rejects(() -> J.snapshot(jv(source)), "Duplicate foundation joint seat");
    source = example();
    source.anchors[0].through.push(source.anchors[0].target);
    rejects(() -> J.snapshot(jv(source)), "Duplicate foundation joint anchor hole");
    source = example();
    source.jacks[0] = withJack(source.jacks[0], null, null, {member: "../block", feature: "fixing"});
    rejects(() -> J.snapshot(jv(source)), "reference path");
    value = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.parseJsonValue(saved),
      "route", "bonded-ish");
    rejects(() -> J.snapshot(value), "Unknown foundation joint route");
    value = materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.parseJsonValue(saved),
      "jackingReference", "free-text");
    rejects(() -> J.snapshot(value), "Unexpected casting record fields");
    source = withJoint(example(), null, FoundationJointRoute.Replicated);
    check(J.snapshot(jv(source)).route == FoundationJointRoute.Replicated,
      "replication and grouting are explicit source routes");
    println('FoundationJointTests: $assertions assertions passed');
  }
}
