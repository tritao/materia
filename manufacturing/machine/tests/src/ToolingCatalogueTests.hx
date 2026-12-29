import materia.machine.pressbrake.PunchKind;
import materia.machine.pressbrake.PunchProfile;
import materia.machine.pressbrake.ToolingCatalogue;
import std.test.Expect;

/** The rows of `tooling.hxon` are exactly the values the catalogue stated in code. */
function checkPunch(punch:PunchProfile, id:String, angle:Float, height:Float, body:Array<Array<Float>>):Void {
  Expect.equal(punch.id, id);
  Expect.equal(punch.includedAngle, angle);
  Expect.equal(punch.tipRadius, 0.6);
  Expect.equal(punch.height, height);
  final z = 0.6 * (1 - Math.sin(angle / 2));
  final y = 0.6 * Math.cos(angle / 2);
  final shoulder = y + (15 - z) * Math.tan(angle / 2);
  final expected = [[-y, z], [y, z], [shoulder, 15.0]];
  for (point in body) expected.push(point);
  expected.push([-shoulder, 15.0]);
  final points = punch.upperSection.points();
  Expect.equal(points.length, expected.length);
  for (i in 0...points.length) {
    Expect.equal(points[i].y, expected[i][0]);
    Expect.equal(points[i].z, expected[i][1]);
  }
}

@:test function embedsThePressBrakeTooling():Void {
  final tall = [[8.0, 30.0], [8.0, 100.0], [-8.0, 100.0], [-8.0, 30.0]];
  checkPunch(ToolingCatalogue.straight(), "reference-straight-88-r06", 88 * Math.PI / 180, 100, tall);
  checkPunch(ToolingCatalogue.acute(), "reference-acute-30-r06", Math.PI / 6, 100, tall);
  checkPunch(ToolingCatalogue.gooseneck(), "reference-gooseneck-88-r06", 88 * Math.PI / 180, 120, [
    [20.0, 25.0], [
      -5.0,
      35.0
    ], [
      -5.0,
      65.0
    ], [
      8.0,
      80.0
    ], [
      8.0,
      120.0
    ], [
      -8.0,
      120.0
    ], [
      -20.0,
      80.0
    ], [
      -20.0,
      25.0
    ]
  ]);
  final kinds = [PunchKind.Straight, PunchKind.Gooseneck, PunchKind.Acute];
  Expect.equal(ToolingCatalogue.punches().length, 3);
  for (i in 0...3) Expect.that(ToolingCatalogue.punches()[i].kind == kinds[i]);

  final dies = ToolingCatalogue.dies();
  final openings = [8.0, 12.0, 16.0, 22.0];
  Expect.equal(dies.length, 4);
  for (i in 0...4) {
    Expect.equal(dies[i].id, 'reference-v${Math.round(openings[i])}-88-r1');
    Expect.equal(dies[i].groove.vWidth, openings[i]);
    Expect.equal(dies[i].groove.includedAngle, 88 * Math.PI / 180);
    Expect.equal(dies[i].groove.shoulderRadius, 1.0);
    Expect.equal(dies[i].width, 40.0);
    Expect.equal(dies[i].height, 30.0);
    final face = ToolingCatalogue.fourV().groove(i);
    Expect.equal(face.vWidth, openings[i]);
    Expect.equal(face.includedAngle, 88 * Math.PI / 180);
    Expect.equal(face.shoulderRadius, 1.0);
  }
  Expect.equal(ToolingCatalogue.fourV().id, "reference-four-v-8-12-16-22");
  Expect.equal(ToolingCatalogue.fourV().size, 60.0);
  final raised = ToolingCatalogue.raisedV12();
  Expect.equal(raised.id, "reference-v12-raised-88-r1");
  Expect.equal(raised.groove.vWidth, 12.0);
  Expect.equal(raised.height, 50.0);
}
