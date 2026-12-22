#pragma once

#include "stock.hpp"
#include <cmath>

namespace stockkit {

struct FractionInterval { double from, to; };
struct PendingWire {
    SweptVolume sweep;
    uint32_t triangle_work;
    PendingWire(const Profile &profile, const Motion &motion) : sweep(profile,motion),
        triangle_work(2*uint32_t(wire_piece_count(motion))) {}
};

/** Coverage by the selected grid's square material columns, within a Euclidean
    radius of a segment. This is a read-only query of remaining dexel material.
    The dominant available axis minimizes the transverse search footprint. */
inline bool segment_exposure(const Stock &stock, const double a[3], const double b[3],
        double radius, uint32_t budget, uint32_t &axis, uint32_t &work,
        double &grid_margin, std::vector<FractionInterval> &result,
        const std::vector<PendingWire> &pending = {}, uint32_t initial_work = 0) {
    work = initial_work; result.clear(); axis = 2;
    double direction[3];
    for (uint32_t k=0;k<3;++k) direction[k]=b[k]-a[k];
    for (uint32_t k=0;k<3;++k) if (stock.grid(k) &&
            std::abs(direction[k]) > std::abs(direction[axis])) axis=k;
    const auto &rays = *stock.grid(axis); const auto &grid = rays.grid();
    const uint32_t u=grid.u_axis(), v=grid.v_axis();
    grid_margin=grid.spacing/std::sqrt(2.0);
    uint32_t first[2], last[2];
    for (uint32_t k=0;k<2;++k) {
        const auto coordinate=k==0?u:v;
        const double low=(std::min(a[coordinate],b[coordinate])-radius-grid.spacing/2-grid.origin[k])/grid.spacing;
        const double high=(std::max(a[coordinate],b[coordinate])+radius+grid.spacing/2-grid.origin[k])/grid.spacing;
        if (high<0 || low>double(grid.count[k]-1)) return true;
        first[k]=uint32_t(std::ceil(std::max(0.0,low)));
        last[k]=uint32_t(std::floor(std::min(double(grid.count[k]-1),high)));
        if (last[k]<first[k]) return true;
    }
    if (uint64_t(last[1])-first[1]+1>budget) return false;

    // A line's squared distance to a box is quadratic between crossings of
    // the box planes. Solve those pieces rather than sampling a thin contact.
    auto clip = [&](const double low[3], const double high[3]) -> bool {
        std::array<long double,8> knots{0,1}; size_t knot_count=2;
        for (uint32_t k=0;k<3;++k) if (direction[k]!=0) for (double plane : {low[k],high[k]}) {
            const long double t=(static_cast<long double>(plane)-a[k])/direction[k];
            if (t>0 && t<1) knots[knot_count++]=t;
        }
        for (size_t i=1;i<knot_count;++i) {
            const auto value=knots[i]; size_t j=i;
            while (j>0 && value<knots[j-1]) {knots[j]=knots[j-1]; --j;}
            knots[j]=value;
        }
        for (size_t n=1;n<knot_count;++n) {
            const long double start=knots[n-1], end=knots[n], middle=(start+end)/2;
            if (end<=start) continue;
            long double aa=0, bb=0, cc=-static_cast<long double>(radius)*radius;
            long double offset[3]={},slope[3]={};
            for (uint32_t k=0;k<3;++k) {
                const long double point=static_cast<long double>(a[k])+middle*direction[k];
                if (point>=low[k] && point<=high[k]) continue;
                const long double d=point-(point<low[k]?low[k]:high[k]), velocity=direction[k];
                offset[k]=d; slope[k]=velocity;
                aa+=velocity*velocity; bb+=d*velocity; cc+=d*d;
            }
            long double from=start,to=end;
            if (aa==0) { if (cc>0) continue; }
            else {
                // Squared perpendicular distance from the origin to this
                // distance vector's line. Computing b*b-a*c would create
                // sqrt(epsilon)-wide false contacts on zero-radius faces.
                long double perpendicular=0;
                for (uint32_t k=0;k<3;++k) {
                    const uint32_t i=(k+1)%3,j=(k+2)%3;
                    const long double cross=std::fma(offset[i],slope[j],-offset[j]*slope[i]);
                    perpendicular+=cross*cross;
                }
                perpendicular/=aa;
                const long double room=static_cast<long double>(radius)*radius-perpendicular;
                if (!std::isfinite(room) || !std::isfinite(aa)) return false;
                if (room<0) continue;
                const long double center=middle-bb/aa, half=std::sqrt(room/aa);
                from=std::max(from,center-half); to=std::min(to,center+half);
            }
            if (to>from) result.push_back({double(from),double(to)});
        }
        return true;
    };
    auto consume = [&]() { if (work==budget) return false; ++work; return true; };
    std::vector<Interval> material, remaining;
    std::vector<Span> cuts;
    for (uint32_t j=first[1];j<=last[1];++j) {
        if (work==budget) return false;
        ++work;
        // Restrict each row to the projected wire's footprint. A long tilted
        // wire visits a narrow strip rather than its whole transverse box.
        double from=0,to=1;
        if (direction[v]!=0) {
            const double p=(rays.ray_v(j)-grid.spacing/2-radius-a[v])/direction[v];
            const double q=(rays.ray_v(j)+grid.spacing/2+radius-a[v])/direction[v];
            from=std::max(0.0,std::min(p,q)); to=std::min(1.0,std::max(p,q));
            if (to<from) continue;
        }
        const double p=a[u]+from*direction[u],q=a[u]+to*direction[u];
        const double left=(std::min(p,q)-radius-grid.spacing/2-grid.origin[0])/grid.spacing;
        const double right=(std::max(p,q)+radius+grid.spacing/2-grid.origin[0])/grid.spacing;
        if (right<double(first[0]) || left>double(last[0])) continue;
        const uint32_t begin=uint32_t(std::ceil(std::max(double(first[0]),left)));
        const uint32_t end=uint32_t(std::floor(std::min(double(last[0]),right)));
        for (uint32_t i=begin;i<=end;++i) {
            if (work==budget) return false;
            ++work;
            const auto ray=rays.view(i,j);
            double low[3],high[3];
            low[u]=rays.ray_u(i)-grid.spacing/2; high[u]=low[u]+grid.spacing;
            low[v]=rays.ray_v(j)-grid.spacing/2; high[v]=low[v]+grid.spacing;
            if (pending.empty()) {
                for (uint32_t n=0;n<ray.count;++n) {
                    if (!consume()) return false;
                    low[axis]=ray.lo[n]; high[axis]=ray.hi[n];
                    if (!clip(low,high)) return false;
                }
            } else if (ray.count) {
                // Charge the copy before allocating scratch for a fragmented ray.
                if (ray.count>budget-work) return false;
                work+=ray.count; rays.read(i,j,material);
                for (const auto &wire:pending) {
                    if (material.empty()) break;
                    if (!consume()) return false;
                    const auto &bounds=wire.sweep.bounds();
                    if (rays.ray_u(i)<bounds.min[u] || rays.ray_u(i)>bounds.max[u] ||
                        rays.ray_v(j)<bounds.min[v] || rays.ray_v(j)>bounds.max[v] ||
                        material.back().hi<=bounds.min[axis] || material.front().lo>=bounds.max[axis]) continue;
                    if (wire.triangle_work>budget-work) return false;
                    work+=wire.triangle_work;
                    wire.sweep.intersect(axis,rays.ray_u(i),rays.ray_v(j),cuts);
                    if (cuts.empty()) continue;
                    remaining.clear(); RayCutChange change;
                    for (const auto &piece:material)
                        if (!subtract_spans(piece,cuts,0,remaining,change,consume)) return false;
                    material.swap(remaining);
                }
                for (const auto &piece:material) {
                    if (!consume()) return false;
                    low[axis]=piece.lo; high[axis]=piece.hi;
                    if (!clip(low,high)) return false;
                }
            }
        }
    }
    std::sort(result.begin(),result.end(),[](const auto &x,const auto &y) {
        return x.from<y.from || (x.from==y.from && x.to<y.to);
    });
    size_t count=0;
    for (const auto &span:result) {
        if (count && span.from<=result[count-1].to) result[count-1].to=std::max(result[count-1].to,span.to);
        else result[count++]=span;
    }
    result.resize(count);
    return true;
}
}
