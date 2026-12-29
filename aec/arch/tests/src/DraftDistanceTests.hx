import materia.arch.DraftDistance;
import std.test.Expect;

@:test function preciseDistance():Void {
  for (input in ["2500", "2500mm", "2.5m", "2.500m", "2500.0mm"]) Expect.equal(DraftDistance.parse(input), 2500);
  Expect.equal(DraftDistance.parse(".001m"), 1);
  for (input in ["", "m", "0", "2.", "2.5", "2.5mm", ".0001m", "3..2m", "-50", "1e3", "2000000000m"])
    Expect.equal(DraftDistance.parse(input), -1);
  final offset = DraftDistance.project(-3, 4, 2500);
  Expect.that(offset != null && offset.x == -1500 && offset.y == 2000);
  Expect.that(DraftDistance.project(0, 0, 500) == null);
}

@:test function signedOffsets():Void {
  for (input in ["3000,-1500", "3m,-1.5m", "3000mm,-1.500m"]) {
    final p = DraftDistance.pair(input);
    Expect.that(p != null && p.x == 3000 && p.y == -1500);
  }
  final vertical = DraftDistance.pair("0,-2m");
  Expect.that(vertical != null && vertical.x == 0 && vertical.y == -2000);
  for (input in ["0,", "1,2,3", "m,2", "3,-", "--2,1", "2.5,0", ",0"]) Expect.that(DraftDistance.pair(input) == null);
}
