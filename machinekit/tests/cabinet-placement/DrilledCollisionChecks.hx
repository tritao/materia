import machinekit.component.DrilledCollision;
import machinekit.component.CollisionHullFacet;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionPose;
import collisionkit.native.NativeCollisionWorld;

/** Checks actual solid queries, not just the existence of hole-labelled geometry. */
class DrilledCollisionChecks {
	static function check(ok:Bool, message:String):Void {if (!ok) throw message;}
	static function rejects(action:Void->Void):Void {
		var rejected = false; try action() catch (_:Dynamic) rejected = true;
		check(rejected, "Malformed drilled stock must be rejected");
	}
	public static function run():Void {
		var bores = [{x: -3.0, y: 0.0, radius: 1.7}, {x: 3.0, y: 0.0, radius: 1.7}];
		var pieces = DrilledCollision.plate(20, 12, 0, 3, bores);
		var expected = (20 * 12 - 2 * Math.PI * 1.7 * 1.7) * 3;
		check(volume(pieces) >= expected - 1e-8 && volume(pieces) < expected + 2 * 2 * Math.PI * 1.7 * 0.01 * 3,
			"Plate pieces must conservatively enclose CAD within the radial approximation bound");
		probe(pieces, -3, 0, 1.5, 1.5, 2.0);
		// Overlapping bores form their union; subtracting both areas would be incorrect.
		var overlapping = DrilledCollision.plate(20, 12, 0, 3,
			[{x: -0.5, y: 0.0, radius: 1.7}, {x: 0.5, y: 0.0, radius: 1.7}]);
		var overlap = 2 * 1.7 * 1.7 * Math.acos(1 / 3.4) - 0.5 * Math.sqrt(4 * 1.7 * 1.7 - 1);
		var unionVolume = (20 * 12 - 2 * Math.PI * 1.7 * 1.7 + overlap) * 3;
		check(volume(overlapping) >= unionVolume - 1e-8 && volume(overlapping) < unionVolume + 1,
			"Overlapping hole subtraction must preserve the material union");
		// Sample material independently of the partition: analytic circles give
		// definite occupied/empty points outside the radial approximation band.
		// This includes seams, overlapping/contained bores and clipped stock edges.
		for (holes in [bores,
			[{x:-0.5,y:0.0,radius:1.7},{x:0.5,y:0.0,radius:1.7}],
			[{x:-3.0,y:0.0,radius:1.7},{x:-3.0,y:0.0,radius:1.7}],
			[{x:-10.0,y:0.0,radius:1.7},{x:15.0,y:0.0,radius:1.7}],
			[{x:0.0,y:0.0,radius:4.0},{x:0.0,y:0.0,radius:1.0}]])
			materialGrid(holes);
		var tube = DrilledCollision.tube(4, 1.25, 0, 10);
		check(volume(tube) >= Math.PI * (16 - 1.25 * 1.25) * 10,
			"Tube pieces must enclose both outer wall and inner bore boundary conservatively");
		probe(tube, 0, 0, 5, 1.0, 2.0);
		var product = new CabinetProduct();
		var module = CollisionHullFacet.of(product.member("controller").component);
		var plate = CollisionHullFacet.of(product.plate);
		var spacer = CollisionHullFacet.of(product.member("controller-support1").component);
		var shell = CollisionHullFacet.of(product.enclosure);
		if (module == null || plate == null || spacer == null || shell == null) throw "Cabinet parts need authored solid collisions";
		probe(module.hulls, -40, 0, 1.5, 1.5, 2.0);
		probe(plate.hulls, -130, 65, 1.5, 1.0, 2.0);
		probe(spacer.hulls, 0, 0, 5, 1.0, 2.0);
		// The complete cabinet cavity remains open, while the side wall remains solid.
		probe(shell.hulls, 0, 0, 60, 5, 189);
		rejects(() -> DrilledCollision.plate(0, 10, 0, 3, []));
		rejects(() -> DrilledCollision.plate(10, 10, 0, 3, [{x: 0.0, y: 0.0, radius: Math.NaN}]));
		rejects(() -> DrilledCollision.plate(10, 10, 0, 3, [], 0));
		rejects(() -> DrilledCollision.plate(1, 1, 0, 3, [{x: 0.0, y: 0.0, radius: 10.0}]));
		rejects(() -> DrilledCollision.tube(1, 2, 0, 3));
		Sys.println('Drilled solid collision: bores pass gauge probes, shifted probes collide, enclosure cavity open (${plate.hulls.length} backplate pieces).');
	}

	static function probe(pieces:Array<Array<Float>>, x:Float, y:Float, z:Float, radius:Float, shift:Float):Void {
		var world = new NativeCollisionWorld();
		try {
			for (hull in pieces) world.add(-1, CollisionPose.identity(), Convex([for (value in hull) value * 0.001]));
			var body = world.addBody(0);
			world.add(body, CollisionPose.identity(), Sphere(radius * 0.001));
			world.setBodyPose(body, CollisionPose.translation(x * 0.001, y * 0.001, z * 0.001));
			check(world.colliding(0).length == 0, "Gauge must pass through the authored bore/cavity");
			world.setBodyPose(body, CollisionPose.translation((x + shift) * 0.001, y * 0.001, z * 0.001));
			check(world.colliding(0).length > 0, "Gauge moved into surrounding material must collide");
			world.dispose();
		} catch (error:Dynamic) {world.dispose(); throw error;}
	}
	static function materialGrid(bores:Array<machinekit.component.DrilledCollision.CollisionBore>):Void {
		var world = new NativeCollisionWorld();
		try {
			for (hull in DrilledCollision.plate(20,12,0,3,bores))
				world.add(-1,CollisionPose.identity(),Convex([for (value in hull) value*0.001]));
			var body = world.addBody(0);
			world.add(body,CollisionPose.identity(),Sphere(0.000005));
			for (ix in 0...53) for (iy in 0...29) {
				var x = -9.62+ix*0.37, y = -5.74+iy*0.41, empty = false, uncertain = false;
				for (bore in bores) {
					var dx = x-bore.x, dy = y-bore.y, distance = Math.sqrt(dx*dx+dy*dy);
					if (distance < bore.radius-0.02) empty = true;
					if (Math.abs(distance-bore.radius) <= 0.02) uncertain = true;
				}
				if (uncertain) continue;
				world.setBodyPose(body,CollisionPose.translation(x*0.001,y*0.001,0.0015));
				var hits = world.colliding(0).length;
				check((hits > 0) != empty,
					'Partition must preserve drilled material at ($x,$y): empty=$empty hits=$hits bores=${haxe.Json.stringify(bores)}');
			}
			world.dispose();
		} catch (error:Dynamic) {world.dispose(); throw error;}
	}
	static function volume(pieces:Array<Array<Float>>):Float {
		var total = 0.0;
		for (hull in pieces) {
			check(hull.length >= 12 && hull.length <= 192 && hull.length % 6 == 0, "Extruded solids must fit native hull capacity");
			var count = Std.int(hull.length / 6), sum = 0.0;
			for (i in 0...count) {var j = (i + 1) % count; sum += hull[3 * i] * hull[3 * j + 1] - hull[3 * j] * hull[3 * i + 1];}
			total += Math.abs(sum) / 2 * (hull[3 * count + 2] - hull[2]);
		}
		return total;
	}
}
