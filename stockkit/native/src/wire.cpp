#include "sweep.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

namespace stockkit {
namespace {
using V = std::array<double, 3>;
V read(const double *p) { return {p[0], p[1], p[2]}; }
V sub(V a, V b) { return {a[0]-b[0], a[1]-b[1], a[2]-b[2]}; }
V add(V a, V b) { return {a[0]+b[0], a[1]+b[1], a[2]+b[2]}; }
V mul(V a, double s) { return {a[0]*s, a[1]*s, a[2]*s}; }
double dot(V a, V b) { return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]; }
V cross(V a, V b) { return {a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]}; }
double norm(V a) { return std::sqrt(dot(a,a)); }
V lerp(V a, V b, double t) { return add(a, mul(sub(b,a),t)); }

struct Hit {
    double lo = -std::numeric_limits<double>::infinity();
    double hi = std::numeric_limits<double>::infinity();
    V ln{}, hn{};
    // Clip dot(n, p) <= d, p = o + t e. Normals face into the solid.
    bool plane(V o, V e, V n, double d) {
        double a = dot(n,e), b = d-dot(n,o);
        if (a == 0) return b >= 0;
        double t = b/a;
        if (a > 0) { if (t < hi) { hi=t; hn=mul(n,-1); } }
        else { if (t > lo) { lo=t; ln=mul(n,-1); } }
        return hi > lo;
    }
    void emit(std::vector<Span> &out) const {
        if (!(hi > lo) || !std::isfinite(lo) || !std::isfinite(hi)) return;
        Span s{}; s.lo=lo; s.hi=hi;
        for (int k=0;k<3;++k) { s.lo_normal[k]=float(ln[k]); s.hi_normal[k]=float(hn[k]); }
        out.push_back(s);
    }
};

// A finite cylinder and its spherical caps. These overlap inside the capsule,
// so their union is exact, including stationary and zero-length wire pieces.
void capsule(V o, V e, V a, V b, V w, double length, double r, std::vector<Span> &out) {
    for (V c : {a,b}) {
        V q=sub(o,c);
        double t=-dot(q,e);
        V closest=add(q,mul(e,t));
        double disc=r*r-dot(closest,closest);
        if (disc <= 0) continue;
        Hit h; double d=std::sqrt(disc); h.lo=t-d; h.hi=t+d;
        h.ln=mul(add(q,mul(e,h.lo)),-1/r);
        h.hn=mul(add(q,mul(e,h.hi)),-1/r);
        h.emit(out);
    }
    if (length == 0) return;
    V q=sub(o,a), ep=sub(e,mul(w,dot(e,w))), qp=sub(q,mul(w,dot(q,w)));
    double aa=dot(ep,ep), bb=dot(ep,qp), cc=dot(qp,qp)-r*r;
    Hit h;
    if (aa > 0) {
        double t=-bb/aa;
        V closest=add(qp,mul(ep,t));
        double disc=r*r-dot(closest,closest);
        if (disc <= 0) return;
        double d=std::sqrt(disc/aa);
        h.lo=t-d; h.hi=t+d;
        h.ln=mul(add(qp,mul(ep,h.lo)),-1/r);
        h.hn=mul(add(qp,mul(ep,h.hi)),-1/r);
    } else if (cc > 0) return;
    // Use coordinates relative to a to avoid cancellation in long-travel jobs.
    if (!h.plane(q,e,w,length) || !h.plane(q,e,mul(w,-1),0)) return;
    h.emit(out);
}
}

double wire_piece_count(const Motion &motion) {
    V a=read(motion.p0), b=read(motion.b0), c=read(motion.p1), d=read(motion.b1);
    V twist=sub(sub(d,c),sub(b,a));
    double error=norm(twist)/4;
    // A convex planar quad has exactly the same image as its two triangles,
    // even when the bilinear parameterisation is non-affine.
    V n=cross(sub(b,a),sub(c,a)); double nn=norm(n);
    if (nn==0) { n=cross(sub(b,a),sub(d,a)); nn=norm(n); }
    if (nn==0) { n=cross(sub(c,a),sub(d,a)); nn=norm(n); }
    bool convex=true; // A collinear patch has the same image as its triangles.
    if (nn>0) {
        n=mul(n,1/nn);
        double scale=std::max({norm(sub(b,a)),norm(sub(c,a)),norm(sub(d,a))});
        convex=std::fabs(dot(sub(d,a),n)) <= 32*std::numeric_limits<double>::epsilon()*scale;
        V p[4]={a,b,d,c};
        for (int k=0;k<4;++k)
            convex=convex && dot(cross(sub(p[(k+1)%4],p[k]),sub(p[(k+2)%4],p[(k+1)%4])),n)>=0;
    }
    return convex ? 1 : std::max(1.0, std::ceil(error/motion.wire_tolerance));
}

void SweptVolume::build_wire() {
    V a=read(motion_.p0), b=read(motion_.b0), c=read(motion_.p1), d=read(motion_.b1);
    uint32_t pieces=uint32_t(wire_piece_count(motion_));
    triangles_.reserve(2*pieces);
    auto triangle=[&](V p, V q, V r) {
        Triangle t{};
        for (int k=0;k<3;++k) { t.p[0][k]=p[k]; t.p[1][k]=q[k]; t.p[2][k]=r[k]; }
        // Geometry is invariant across ray queries. Preserve the original
        // arithmetic here rather than rebuilding each plane and capsule for
        // every material ray through the same swept triangle.
        V points[3]={p,q,r},n=cross(sub(q,p),sub(r,p));double length=norm(n);
        t.face=length>0;
        if(t.face) {
            n=mul(n,1/length);std::copy(n.begin(),n.end(),t.normal);
            for(int k=0;k<3;++k) {
                V side=cross(sub(points[(k+1)%3],points[k]),n);double sl=norm(side);
                t.side_valid[k]=sl>0;
                if(sl>0) {
                    side=mul(side,1/sl);std::copy(side.begin(),side.end(),t.side[k]);
                    t.side_offset[k]=dot(side,sub(points[k],p));
                }
            }
        }
        for(int k=0;k<3;++k) {
            V edge=sub(points[(k+1)%3],points[k]);t.edge_length[k]=norm(edge);
            if(t.edge_length[k]!=0) {edge=mul(edge,1/t.edge_length[k]);std::copy(edge.begin(),edge.end(),t.edge_direction[k]);}
        }
        triangles_.push_back(t);
    };
    for (uint32_t i=0;i<pieces;++i) {
        double s0=double(i)/pieces, s1=double(i+1)/pieces;
        V p=lerp(a,b,s0), q=lerp(a,b,s1), r=lerp(c,d,s0), s=lerp(c,d,s1);
        triangle(p,q,s); triangle(p,s,r);
    }
    for (int k=0;k<3;++k) {
        bounds_.min[k]=std::min({a[k],b[k],c[k],d[k]})-motion_.wire_radius;
        bounds_.max[k]=std::max({a[k],b[k],c[k],d[k]})+motion_.wire_radius;
    }
}

void SweptVolume::intersect_wire(uint32_t axis, double u, double v, std::vector<Span> &out) const {
    out.clear();
    uint32_t ua=axis==0?1:0, va=axis==2?1:2;
    if (u<bounds_.min[ua] || u>bounds_.max[ua] || v<bounds_.min[va] || v>bounds_.max[va]) return;
    V o{}, e{}; o[ua]=u; o[va]=v; e[axis]=1;
    double radius=motion_.wire_radius;
    for (const auto &triangle:triangles_) {
        V p[3]={read(triangle.p[0]),read(triangle.p[1]),read(triangle.p[2])};
        if (triangle.face) {
            V n=read(triangle.normal);
            Hit h;
            // Prism over the triangle; rounded edges and vertices follow.
            V q=sub(o,p[0]);
            bool hit=h.plane(q,e,n,radius) && h.plane(q,e,mul(n,-1),radius);
            for (int k=0;k<3 && hit;++k) {
                if (triangle.side_valid[k]) hit=h.plane(q,e,read(triangle.side[k]),triangle.side_offset[k]);
            }
            if (hit) h.emit(out);
        }
        for (int k=0;k<3;++k) capsule(o,e,p[k],p[(k+1)%3],read(triangle.edge_direction[k]),triangle.edge_length[k],radius,out);
    }
    std::sort(out.begin(),out.end(),[](const Span &a,const Span &b){return a.lo<b.lo;});
    size_t count=0;
    for (const Span &s:out) {
        if (count && s.lo<=out[count-1].hi) {
            if (s.hi>out[count-1].hi) {
                out[count-1].hi=s.hi;
                std::copy(s.hi_normal,s.hi_normal+3,out[count-1].hi_normal);
            }
        } else out[count++]=s;
    }
    out.resize(count);
}
} // namespace stockkit
