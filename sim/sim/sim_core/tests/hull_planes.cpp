#include "../src/hull_plane_cache.hpp"

#include <bit>
#include <cstdint>
#include <cstdlib>
#include <numbers>
#include <random>
#include <thread>

using namespace nksim::geometry;
using Planes = HullPlaneCache::Planes;

static void require(bool condition) { if (!condition) std::abort(); }

static bool identical(const Planes &a, const Planes &b) {
    if (a.size() != b.size()) return false;
    for (std::size_t i = 0; i < a.size(); ++i)
        for (std::size_t j = 0; j < 4; ++j)
            if (std::bit_cast<std::uint64_t>(a[i][j]) != std::bit_cast<std::uint64_t>(b[i][j])) return false;
    return true;
}

// The definition, without a shortcut: every triple against every point and every plane found so far.
static Planes exhaustive(const std::vector<double> &coordinates) {
    std::vector<Point> points;
    for (std::size_t i = 0; i < coordinates.size(); i += 3)
        points.push_back({coordinates[i], coordinates[i + 1], coordinates[i + 2]});
    Planes planes;
    for (std::size_t a = 0; a < points.size(); ++a)
        for (std::size_t b = a + 1; b < points.size(); ++b)
            for (std::size_t c = b + 1; c < points.size(); ++c) {
                const auto u = subtract(points[b], points[a]), v = subtract(points[c], points[a]);
                Point normal{u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]};
                const double length = std::sqrt(dot(normal, normal));
                if (length <= 1e-14) continue;
                for (double &value : normal) value /= length;
                double offset = dot(normal, points[a]);
                bool positive = false, negative = false;
                for (const auto &point : points) {
                    const double side = dot(normal, point) - offset;
                    positive = positive || side > 1e-10;
                    negative = negative || side < -1e-10;
                }
                if (positive == negative) continue;
                if (positive) {for (double &value : normal) value = -value; offset = -offset;}
                bool duplicate = false;
                for (const auto &plane : planes)
                    duplicate = duplicate || (std::abs(plane[0] - normal[0]) < 1e-10 &&
                        std::abs(plane[1] - normal[1]) < 1e-10 && std::abs(plane[2] - normal[2]) < 1e-10 &&
                        std::abs(plane[3] - offset) < 1e-10);
                if (!duplicate) planes.push_back({normal[0], normal[1], normal[2], offset});
            }
    return planes;
}

static std::vector<double> prism(int sides, double radius, double height) {
    std::vector<double> result;
    for (int i = 0; i < sides; ++i) {
        const double angle = 2.0 * std::numbers::pi * i / sides;
        for (double z : {0.0, height})
            result.insert(result.end(), {radius * std::cos(angle), radius * std::sin(angle), z});
    }
    return result;
}

int main() {
    std::vector<std::vector<double>> hulls;
    for (int sides : {3, 4, 6, 12, 31, 32}) hulls.push_back(prism(sides, 0.004, 0.02));
    require(exhaustive(hulls[1]).size() == 6);
    std::mt19937 random(7);
    std::uniform_real_distribution<double> unit(-1.0, 1.0);
    for (int count = 4; count <= 64; count += 4) {
        std::vector<double> cloud, ball, flat, rounded, sliver, distant;
        for (int i = 0; i < count; ++i) {
            const double x = unit(random), y = unit(random), z = unit(random);
            const double length = std::sqrt(x * x + y * y + z * z);
            cloud.insert(cloud.end(), {x, y, z});                         // some points are inside the hull
            ball.insert(ball.end(), {x / length, y / length, z / length}); // all are on it
            flat.insert(flat.end(), {x, y, 0.25});
            sliver.insert(sliver.end(), {x, y, z * 2e-10}); // as thin as the tolerance
            distant.insert(distant.end(), {800.0 + x * 0.01, -350.0 + y * 0.01, z * 0.01});
            // CAD vertices come through float, so faces are flat only to about a nanometre.
            for (double value : {std::round(x * 2) / 2, std::round(y * 2) / 2, std::round(z * 2) / 2})
                rounded.push_back(double(float(value * 0.0137)));
        }
        hulls.push_back(cloud);
        hulls.push_back(ball);
        hulls.push_back(rounded);
        hulls.push_back(sliver);
        hulls.push_back(distant);
        for (double scale : {1e-6, 1e-3, 1e3}) {
            auto scaled = rounded;
            for (double &value : scaled) value *= scale;
            hulls.push_back(scaled);
        }
        require(hull_planes(flat).empty());
        hulls.push_back(flat);
    }
    hulls.push_back({});
    hulls.push_back({1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3});
    HullPlaneCache cache;
    for (const auto &hull : hulls) {
        const auto expected = exhaustive(hull);
        require(identical(hull_planes(hull), expected));
        require(identical(cache.planes(hull), expected));
        require(identical(cache.planes(hull), expected));
    }
    require(cache.size() == hulls.size());

    // The key is the coordinates themselves, so the smallest change is another hull.
    auto moved = hulls[0];
    moved[0] = std::nextafter(moved[0], 1.0);
    require(identical(cache.planes(moved), exhaustive(moved)) && cache.size() == hulls.size() + 1);

    // It stays bounded, and a hull dropped from it is found again.
    std::vector<double> tetrahedron{0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1};
    for (std::size_t i = 0; i < HullPlaneCache::most_hulls + 100; ++i) {
        tetrahedron[3] = 1.0 + double(i);
        require(cache.planes(tetrahedron).size() == 4);
    }
    require(cache.size() == HullPlaneCache::most_hulls);
    require(identical(cache.planes(hulls[3]), exhaustive(hulls[3])));

    std::vector<Planes> expected;
    for (const auto &hull : hulls) expected.push_back(hull_planes(hull));
    std::vector<std::thread> threads;
    for (int worker = 0; worker < 4; ++worker) threads.emplace_back([&] {
        for (int round = 0; round < 20; ++round)
            for (std::size_t i = 0; i < hulls.size(); ++i)
                require(identical(HullPlaneCache::shared().planes(hulls[i]), expected[i]));
    });
    for (auto &thread : threads) thread.join();
    require(HullPlaneCache::shared().size() == hulls.size());
}
