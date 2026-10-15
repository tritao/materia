package machinekit.component;

typedef CollisionBore = {x:Float, y:Float, radius:Float};
private typedef Point2 = {x:Float, y:Float};

/** Conservative convex solids for drilled stock. Units follow the component's CAD frame.
 * Bores use inscribed polygons; outer cylinders use circumscribed polygons. Thus the
 * approximation encloses the material, and its radial excess is bounded by `error`.
 * This preserves small holes deterministically without voxel decomposition or inflation.
 */
class DrilledCollision {
	public static function plate(width:Float, depth:Float, z0:Float, z1:Float,
			bores:Array<CollisionBore>, error:Float = 0.01):Array<Array<Float>> {
		positive(width); positive(depth); interval(z0, z1); positive(error);
		if (bores == null) throw "Drilled collision needs an explicit bore list";
		var polygons:Array<Array<Point2>> = [[{x: -width / 2, y: -depth / 2}, {x: width / 2, y: -depth / 2},
			{x: width / 2, y: depth / 2}, {x: -width / 2, y: depth / 2}]];
		for (bore in bores) {
			if (bore == null || !Math.isFinite(bore.x) || !Math.isFinite(bore.y)) throw "Invalid collision bore centre";
			positive(bore.radius);
			var n = segments(bore.radius, error), hole = circle(bore.x, bore.y, bore.radius, n);
			var next:Array<Array<Point2>> = [];
			for (polygon in polygons) {
				if (!overlaps(polygon, bore)) {next.push(polygon); continue;}
				// Partition P minus the convex hole into disjoint convex outside pieces.
				var inside = polygon;
				for (i in 0...n) {
					var a = hole[i], b = hole[(i + 1) % n];
					var outside = clip(inside, a, b, false);
					if (area(outside) > 1e-12) next.push(outside);
					inside = clip(inside, a, b, true);
					if (area(inside) <= 1e-12) break;
				}
			}
			polygons = next;
		}
		var result:Array<Array<Float>> = [];
		for (polygon in polygons) {
			// Native convex shapes support at most 64 vertices, including both end faces.
			if (polygon.length <= 32) result.push(extrude(polygon, z0, z1));
			else for (i in 1...polygon.length - 1) result.push(extrude([polygon[0], polygon[i], polygon[i + 1]], z0, z1));
		}
		if (result.length == 0) throw "Bores removed the entire collision plate";
		return result;
	}

	public static function tube(outer:Float, inner:Float, z0:Float, z1:Float,
			error:Float = 0.01):Array<Array<Float>> {
		positive(outer); positive(inner); positive(error); interval(z0, z1);
		if (inner >= outer) throw "Collision tube needs positive wall thickness";
		var n = segments(outer, error), radius = outer / Math.cos(Math.PI / n);
		var outside = circle(0, 0, radius, n), inside = circle(0, 0, inner, n);
		return [for (i in 0...n) extrude([inside[i], outside[i], outside[(i + 1) % n], inside[(i + 1) % n]], z0, z1)];
	}

	static function segments(radius:Float, error:Float):Int {
		// Bound both the inscribed hole's deficit and a circumscribed cylinder's excess.
		var count = Math.ceil(Math.PI / Math.acos(radius / (radius + error)));
		if (!Math.isFinite(count) || count > 4096) throw "Collision radial error requires more than 4096 segments";
		var n = Std.int(count);
		if (n < 8) n = 8;
		if (n > 4096) throw "Collision radial error requires more than 4096 segments";
		return Std.int(Math.ceil(n / 4.0)) * 4;
	}
	static function circle(x:Float, y:Float, radius:Float, n:Int):Array<Point2>
		return [for (i in 0...n) {x: x + radius * Math.cos(2 * Math.PI * i / n), y: y + radius * Math.sin(2 * Math.PI * i / n)}];
	static function extrude(polygon:Array<Point2>, z0:Float, z1:Float):Array<Float> {
		var result:Array<Float> = [];
		for (z in [z0, z1]) for (p in polygon) {result.push(p.x); result.push(p.y); result.push(z);}
		return result;
	}
	static function clip(polygon:Array<Point2>, a:Point2, b:Point2, left:Bool):Array<Point2> {
		var result:Array<Point2> = [];
		if (polygon.length == 0) return result;
		var p = polygon[polygon.length - 1], pd = cross(a, b, p) * (left ? 1 : -1);
		for (q in polygon) {
			var qd = cross(a, b, q) * (left ? 1 : -1);
			if ((pd >= 0) != (qd >= 0)) {
				var t = pd / (pd - qd);
				pushDistinct(result, {x: p.x + t * (q.x - p.x), y: p.y + t * (q.y - p.y)});
			}
			if (qd >= 0) pushDistinct(result, q);
			p = q; pd = qd;
		}
		if (result.length > 1 && same(result[0], result[result.length - 1])) result.pop();
		return result;
	}
	static function pushDistinct(points:Array<Point2>, p:Point2):Void {
		if (points.length == 0 || !same(points[points.length - 1], p)) points.push(p);
	}
	static function same(a:Point2, b:Point2):Bool return Math.abs(a.x - b.x) < 1e-10 && Math.abs(a.y - b.y) < 1e-10;
	static function cross(a:Point2, b:Point2, p:Point2):Float return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
	static function area(polygon:Array<Point2>):Float {
		var sum = 0.0;
		for (i in 0...polygon.length) {var p = polygon[i], q = polygon[(i + 1) % polygon.length]; sum += p.x * q.y - p.y * q.x;}
		return Math.abs(sum) / 2;
	}
	static function overlaps(points:Array<Point2>, bore:CollisionBore):Bool {
		var xmin = Math.POSITIVE_INFINITY, ymin = xmin, xmax = Math.NEGATIVE_INFINITY, ymax = xmax;
		for (p in points) {xmin = Math.min(xmin, p.x); xmax = Math.max(xmax, p.x); ymin = Math.min(ymin, p.y); ymax = Math.max(ymax, p.y);}
		return xmin < bore.x + bore.radius && xmax > bore.x - bore.radius && ymin < bore.y + bore.radius && ymax > bore.y - bore.radius;
	}
	static function positive(value:Float):Void {if (!Math.isFinite(value) || value <= 0) throw "Collision dimensions must be finite and positive";}
	static function interval(z0:Float, z1:Float):Void {if (!Math.isFinite(z0) || !Math.isFinite(z1) || z0 >= z1) throw "Collision extrusion needs increasing finite heights";}
}
