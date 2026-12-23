#include "rake.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

namespace stockkit {
namespace {
constexpr double tau=6.28318530717958647692;
constexpr size_t kMaxSlicePoints=16;
constexpr size_t kMaxSpans=32;
struct P2 { double x,y; };
inline double cross(P2 a,P2 b,P2 c) {return (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x);}
inline RakePoint minus(RakePoint a,RakePoint b) {return {a[0]-b[0],a[1]-b[1],a[2]-b[2]};}
inline RakePoint cross3(RakePoint a,RakePoint b) {return {a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]};}
inline double norm(RakePoint a) {return std::sqrt(a[0]*a[0]+a[1]*a[1]+a[2]*a[2]);}
// Exact strictly-monotonic diamond pseudo-angle bijection from S^1 -> [0, 4).
// Eliminates acos/atan2 completely from the inner circle-clipping loop;
// inverted back to radians via exact ray atan2 only on cache eviction/flush.
inline double unit_pseudo(double x,double y) {
    const double p=y/(std::abs(x)+std::abs(y));
    if(x>=0.0) {
        if(y>=0.0)return p;
        const double k=4.0+p;
        return k>=4.0?0.0:k;
    }
    return 2.0-p;
}
inline double pseudo_to_angle(double k) {
    double x,y;
    if(k<=1.0){x=1.0-k;y=k;}
    else if(k<=2.0){x=1.0-k;y=2.0-k;}
    else if(k<=3.0){x=k-3.0;y=2.0-k;}
    else{x=k-3.0;y=k-4.0;}
    double a=std::atan2(y,x);
    if(a<0.0)a+=tau;
    if(a>=tau)a-=tau;
    return a;
}
inline double unit_angle(double x,double y) {
    double a=std::atan2(y,x);
    if(a<0.0)a+=tau;
    if(a>=tau)a-=tau;
    return a;
}
using Arc=std::pair<double,double>;
struct CutArc { size_t bin; Arc arc; };

// 64-byte cache-line sized per-bin strict-overlap coalescer (no eps).
// Stores diamond pseudo-angle intervals in (0, 4) so hot-loop interval tests
// are two scalar FP compares with zero trig calls; converts to radians only
// when a slot is evicted or flushed. Output stays 100% deterministic across
// thread counts because strict-overlap union yields unique connected components.
struct HotBin {
    std::array<Arc,4> slots; // second < 0.0 marks an empty slot
    HotBin() : slots{{{1.0,-1.0},{1.0,-1.0},{1.0,-1.0},{1.0,-1.0}}} {}
};
struct WorkerOutput {
    std::vector<CutArc> spill;
    std::vector<HotBin> hot;
    bool use_hot=false;
    explicit WorkerOutput(size_t bins) : use_hot(bins<=4096) {
        spill.reserve(256);
        if(use_hot)hot.resize(bins);
    }
    inline void emit_angle(size_t bin,double lo,double hi) {
        if(lo<hi)spill.push_back({bin,{lo,hi}});
    }
    inline void flush_slot(size_t bin,const Arc &s) {
        const double lo=pseudo_to_angle(s.first);
        const double hi=pseudo_to_angle(s.second);
        if(lo<hi)spill.push_back({bin,{lo,hi}});
    }
    inline void emit_unit(size_t bin,double ax,double ay,double bx,double by) {
        const double lo=unit_pseudo(ax,ay);
        const double hi=unit_pseudo(bx,by);
        if(lo<=0.0||hi<=0.0||!(lo<hi)) {
            const double en=unit_angle(ax,ay);
            const double ex=unit_angle(bx,by);
            if(en<ex)spill.push_back({bin,{en,ex}});
            else if(en>ex) {
                if(ex>0.0)spill.push_back({bin,{0.0,ex}});
                if(en<tau)spill.push_back({bin,{en,tau}});
            }
            return;
        }
        if(use_hot) {
            auto &slots=hot[bin].slots;
            int empty=-1;
            for(int s=0;s<4;++s) {
                const double sh=slots[s].second;
                if(sh<0.0){if(empty<0)empty=s;continue;}
                const double sl=slots[s].first;
                if(lo<=sh&&sl<=hi) {
                    if(lo<sl)slots[s].first=lo;
                    if(hi>sh)slots[s].second=hi;
                    return;
                }
            }
            if(empty>=0){slots[empty]={lo,hi};return;}
            flush_slot(bin,slots[0]);
            slots[0]=slots[1];
            slots[1]=slots[2];
            slots[2]=slots[3];
            slots[3]={lo,hi};
            return;
        }
        const double en=pseudo_to_angle(lo);
        const double ex=pseudo_to_angle(hi);
        if(en<ex)spill.push_back({bin,{en,ex}});
    }
    void flush() {
        if(!use_hot)return;
        for(size_t b=0;b<hot.size();++b) {
            for(const auto &slot:hot[b].slots) {
                if(slot.second>=0.0)flush_slot(b,slot);
            }
        }
        std::vector<HotBin>().swap(hot);
    }
};

// Stack-based convex hull for at most 9 prism-slice intersection points.
inline size_t hull_stack(P2 *p,size_t n,P2 *h) {
    for(size_t i=1;i<n;++i) {
        const P2 key=p[i];
        size_t j=i;
        while(j>0&&(key.x<p[j-1].x||(key.x==p[j-1].x&&key.y<p[j-1].y))) {
            p[j]=p[j-1];
            --j;
        }
        p[j]=key;
    }
    size_t u=0;
    for(size_t i=0;i<n;++i) {
        if(u==0||p[i].x!=p[u-1].x||p[i].y!=p[u-1].y)p[u++]=p[i];
    }
    if(u<3)return 0;
    size_t hs=0;
    for(size_t i=0;i<u;++i) {
        while(hs>1&&cross(h[hs-2],h[hs-1],p[i])<=0)hs--;
        h[hs++]=p[i];
    }
    const size_t bottom=hs;
    for(size_t i=u-1;i-->0;) {
        while(hs>bottom&&cross(h[hs-2],h[hs-1],p[i])<=0)hs--;
        h[hs++]=p[i];
    }
    return hs-1;
}

struct CircleEdge {
    double s;           // signed distance from origin to line (positive => origin outside half-plane)
    double nxh,nyh;     // unit inward normal; unit tangent t_hat = (nyh, -nxh)
    double ua,ub;       // segment endpoints projected onto unit tangent
    double dmin2;       // min squared distance from origin to segment ab
    double dmax2;       // max squared distance from origin to segment ab
    double centre;      // atan2(nyh, nxh), lazily computed only for fallback/multi-crossing
    bool centre_ready;
};

struct CrossUnit {
    double ux,uy;
    int kind; // +1 enter, -1 exit
};

inline void circle_inside_fallback(CircleEdge *edges,size_t edge_count,double inv_r,
    size_t bin,WorkerOutput &out) {
    Arc spans[kMaxSpans],next[kMaxSpans];
    size_t span_count=1;
    spans[0]={0.0,tau};
    for(size_t e=0;e<edge_count;++e) {
        if(span_count==0)return;
        auto &edge=edges[e];
        const double d=edge.s*inv_r;
        if(d>=1.0)return;
        if(d<=-1.0)continue;
        if(!edge.centre_ready){edge.centre=std::atan2(edge.nyh,edge.nxh);edge.centre_ready=true;}
        const double half=std::acos(d);
        double lo=edge.centre-half,hi=edge.centre+half;
        while(lo<0.0){lo+=tau;hi+=tau;}
        while(lo>=tau){lo-=tau;hi-=tau;}
        Arc allowed[2];
        size_t acount;
        if(hi<=tau){allowed[0]={lo,hi};acount=1;}
        else {allowed[0]={0.0,hi-tau};allowed[1]={lo,tau};acount=2;}
        size_t next_count=0;
        for(size_t i=0;i<span_count;++i) {
            const auto span=spans[i];
            for(size_t j=0;j<acount;++j) {
                const double l=std::max(span.first,allowed[j].first);
                const double h=std::min(span.second,allowed[j].second);
                if(l<h&&next_count<kMaxSpans)next[next_count++]={l,h};
            }
        }
        span_count=next_count;
        for(size_t i=0;i<span_count;++i)spans[i]=next[i];
    }
    for(size_t i=0;i<span_count;++i)out.emit_angle(bin,spans[i].first,spans[i].second);
}

// Clip a convex CCW polygon against all sampled circles in [r0, r1].
// Fast path computes exact unit-vector crossing points directly from
// p = s * n_hat ± sqrt(r^2 - s^2) * t_hat without acos or atan2, merging
// them in WorkerOutput; exact half-plane fallback handles vertex/tangent hits.
inline void clip_polygon_circles(const P2 *polygon,size_t m,size_t z_offset,
    const sk_ring_grid &g,double dr,double inv_dr,WorkerOutput &out) {
    double rmax2=0.0,rmin2=std::numeric_limits<double>::infinity();
    bool contains=true;
    double v2[kMaxSlicePoints];
    CircleEdge edges[kMaxSlicePoints];
    size_t edge_count=0;
    for(size_t k=0;k<m;++k) {
        const P2 a=polygon[k],b=polygon[k+1==m?0:k+1];
        const double va2=a.x*a.x+a.y*a.y;
        v2[k]=va2;
        if(va2>rmax2)rmax2=va2;
        const double dx=b.x-a.x,dy=b.y-a.y;
        const double len2=dx*dx+dy*dy;
        const double t=len2>0.0?std::clamp(-(a.x*dx+a.y*dy)/len2,0.0,1.0):0.0;
        const double px=a.x+t*dx,py=a.y+t*dy;
        const double d2=px*px+py*py;
        if(d2<rmin2)rmin2=d2;
        if(cross(a,b,{0.0,0.0})<0.0)contains=false;
        if(len2>0.0) {
            const double inv_len=1.0/std::sqrt(len2);
            const double nxh=-dy*inv_len,nyh=dx*inv_len;
            const double txh=dx*inv_len,tyh=dy*inv_len;
            const double s=nxh*a.x+nyh*a.y;
            const double ua=a.x*txh+a.y*tyh;
            const double ub=b.x*txh+b.y*tyh;
            const double vb2=b.x*b.x+b.y*b.y;
            const double dmax2=va2>vb2?va2:vb2;
            const double dmin2=(ua<=0.0&&ub>=0.0)?s*s:(va2<vb2?va2:vb2);
            edges[edge_count++]={s,nxh,nyh,ua,ub,dmin2,dmax2,0.0,false};
        } else {
            edges[edge_count++]={0.0,0.0,0.0,0.0,0.0,va2,va2,0.0,false};
        }
    }
    const double rmax=std::sqrt(rmax2),rmin=contains?0.0:std::sqrt(rmin2);
    const int r0=int(std::clamp(std::ceil((rmin-g.radius_min)*inv_dr-0.5),0.0,double(g.radial_count)));
    const int r1=int(std::clamp(std::floor((rmax-g.radius_min)*inv_dr-0.5),-1.0,double(g.radial_count)-1));
    if(r0>r1)return;
    const double rad_lo=g.radius_min+(r0+0.5)*dr;
    const double rad_hi=g.radius_min+(r1+0.5)*dr;
    const double rad_lo2=rad_lo*rad_lo;
    const double rad_hi2=rad_hi*rad_hi;
    for(size_t e=0;e<edge_count;++e) {
        if(edges[e].s>=rad_hi)return;
    }
    size_t active_edges=0;
    for(size_t e=0;e<edge_count;++e) {
        if(edges[e].s<=-rad_hi)continue;
        edges[active_edges++]=edges[e];
    }
    size_t cross_idx[kMaxSlicePoints];
    size_t cross_count=0;
    for(size_t e=0;e<active_edges;++e) {
        if(edges[e].dmax2>=rad_lo2&&edges[e].dmin2<=rad_hi2)cross_idx[cross_count++]=e;
    }
    double near_v2[kMaxSlicePoints];
    size_t near_v_count=0;
    const double vlo_pad=rad_lo2*(1.0-1e-11);
    const double vhi_pad=rad_hi2*(1.0+1e-11);
    for(size_t k=0;k<m;++k) {
        if(v2[k]>=vlo_pad&&v2[k]<=vhi_pad)near_v2[near_v_count++]=v2[k];
    }
    for(int r=r0;r<=r1;++r) {
        const double rad=g.radius_min+(r+0.5)*dr;
        const double rad2=rad*rad;
        const size_t bin=z_offset+size_t(r);
        const double vtol=1e-12*rad2;
        bool clean=true;
        for(size_t k=0;k<near_v_count;++k) {
            if(std::abs(near_v2[k]-rad2)<=vtol){clean=false;break;}
        }
        if(clean) {
            CrossUnit events[2*kMaxSlicePoints];
            size_t ev_count=0;
            int enter_count=0,exit_count=0;
            for(size_t ci=0;ci<cross_count;++ci) {
                const auto &e=edges[cross_idx[ci]];
                if(rad2<e.dmin2||rad2>e.dmax2)continue;
                const double w2=rad2-e.s*e.s;
                if(w2<=vtol){clean=false;break;}
                const double w=std::sqrt(w2);
                const bool hit_pos=(w>e.ua&&w<e.ub);
                const bool hit_neg=(-w>e.ua&&-w<e.ub);
                if(!hit_pos&&!hit_neg)continue;
                // t_hat = (nyh, -nxh), so p(±w) = s * n_hat ± w * t_hat.
                const double snx=e.s*e.nxh,sny=e.s*e.nyh;
                const double wtx=w*e.nyh,wty=-w*e.nxh;
                if(hit_pos){events[ev_count++]={snx+wtx,sny+wty,+1};++enter_count;}
                if(hit_neg){events[ev_count++]={snx-wtx,sny-wty,-1};++exit_count;}
            }
            if(clean&&enter_count==exit_count) {
                if(ev_count==0) {
                    if(contains&&rad2<rmin2){out.emit_angle(bin,0.0,tau);continue;}
                    if(rad2<=rmin2||rad2>=rmax2)continue;
                } else if(ev_count==2) {
                    const auto &en=(events[0].kind==+1)?events[0]:events[1];
                    const auto &ex=(events[0].kind==-1)?events[0]:events[1];
                    const double cr=en.ux*ex.uy-en.uy*ex.ux;
                    const double dt=en.ux*ex.ux+en.uy*ex.uy;
                    // Reject near-coincident or nearly antipodal-coincident crossings.
                    if(std::abs(cr)>1e-12*rad2||dt<0.0) {
                        out.emit_unit(bin,en.ux,en.uy,ex.ux,ex.uy);
                        continue;
                    }
                } else {
                    // Multi-arc case (rare: <0.001%): fall back to exact half-plane clipping
                    // to keep the common path ultra-tight.
                    double angles[2*kMaxSlicePoints];
                    int kinds[2*kMaxSlicePoints];
                    for(size_t i=0;i<ev_count;++i) {
                        angles[i]=unit_angle(events[i].ux,events[i].uy);
                        kinds[i]=events[i].kind;
                    }
                    for(size_t i=1;i<ev_count;++i) {
                        const double ka=angles[i];
                        const int kk=kinds[i];
                        size_t j=i;
                        while(j>0&&ka<angles[j-1]){angles[j]=angles[j-1];kinds[j]=kinds[j-1];--j;}
                        angles[j]=ka;kinds[j]=kk;
                    }
                    bool ok=true;
                    for(size_t i=1;i<ev_count;++i) {
                        if(kinds[i]==kinds[i-1]||angles[i]-angles[i-1]<=1e-12){ok=false;break;}
                    }
                    if(ok&&(angles[0]+tau-angles[ev_count-1])>1e-12) {
                        if(kinds[0]==-1) {
                            out.emit_angle(bin,0.0,angles[0]);
                            for(size_t i=1;i+1<ev_count;i+=2)out.emit_angle(bin,angles[i],angles[i+1]);
                            out.emit_angle(bin,angles[ev_count-1],tau);
                        } else {
                            for(size_t i=0;i+1<ev_count;i+=2)out.emit_angle(bin,angles[i],angles[i+1]);
                        }
                        continue;
                    }
                }
            }
        }
        circle_inside_fallback(edges,active_edges,1.0/rad,bin,out);
    }
}

inline void slice_prism_domain(const std::array<RakePoint,6> &p,double minx,double maxx,double miny,double maxy,
    double minz,double maxz,double close2,double far2,double rmin_sq,double rmax_sq,
    const sk_ring_grid &g,double dr,double dz,double inv_dr,double inv_dz,WorkerOutput &out) {
    if(minx>g.radius_max||maxx<-g.radius_max||miny>g.radius_max||maxy<-g.radius_max||minz>g.z_max||maxz<g.z_min)return;
    if(close2>rmax_sq||far2<rmin_sq)return;
    const int z0=int(std::clamp(std::ceil((minz-g.z_min)*inv_dz-0.5),0.0,double(g.axial_count)));
    const int z1=int(std::clamp(std::floor((maxz-g.z_min)*inv_dz-0.5),-1.0,double(g.axial_count)-1));
    if(z0>z1)return;
    P2 intersections[kMaxSlicePoints],polygon[kMaxSlicePoints];
    for(int z=z0;z<=z1;++z) {
        const double height=g.z_min+(z+0.5)*dz;
        uint8_t below[6],above[6];
        size_t nb=0,na=0,npts=0;
        for(uint8_t a=0;a<6;++a) {
            const double pz=p[a][2];
            if(pz<height)below[nb++]=a;
            else if(pz>height)above[na++]=a;
            else intersections[npts++]={p[a][0],p[a][1]};
        }
        if((nb==0||na==0)&&npts<3)continue;
        if(nb>0&&na>0) {
            for(size_t i=0;i<nb;++i) {
                const auto &pa=p[below[i]];
                const double dz_a=height-pa[2];
                for(size_t j=0;j<na;++j) {
                    const auto &pb=p[above[j]];
                    const double t=dz_a/(pb[2]-pa[2]);
                    intersections[npts++]={pa[0]+t*(pb[0]-pa[0]),pa[1]+t*(pb[1]-pa[1])};
                }
            }
        }
        if(npts<3)continue;
        const size_t poly_n=hull_stack(intersections,npts,polygon);
        if(poly_n<3)continue;
        clip_polygon_circles(polygon,poly_n,size_t(z)*g.radial_count,g,dr,inv_dr,out);
    }
}

void merge_and_cut(RingStock &stock,std::vector<WorkerOutput>& results,uint32_t gash,uint32_t pass) {
    const auto &g=stock.grid;
    const size_t bins=size_t(g.radial_count)*g.axial_count;
    std::vector<size_t> offsets(bins+1,0);
    size_t total=0;
    for(const auto &result:results) {
        total+=result.spill.size();
        for(const auto &cut:result.spill)offsets[cut.bin+1]++;
    }
    if(total==0)return;
    for(size_t b=0;b<bins;++b)offsets[b+1]+=offsets[b];
    std::vector<size_t> cursor(offsets.begin(),offsets.begin()+bins);
    std::vector<Arc> flat(total);
    for(auto &result:results) {
        for(const auto &cut:result.spill)flat[cursor[cut.bin]++]=cut.arc;
        std::vector<CutArc>().swap(result.spill);
    }
    auto sort_bin=[&](size_t b) {
        const size_t begin=offsets[b],end=offsets[b+1];
        const size_t n=end-begin;
        if(n<=1)return;
        if(n<=16) {
            for(size_t i=begin+1;i<end;++i) {
                const Arc key=flat[i];
                size_t j=i;
                while(j>begin&&key<flat[j-1]){flat[j]=flat[j-1];--j;}
                flat[j]=key;
            }
        } else {
            std::sort(flat.begin()+begin,flat.begin()+end);
        }
    };
    const unsigned sort_jobs=(total>4096&&stock.pool.size()>1)?std::min<unsigned>(stock.pool.size(),unsigned(bins)):1u;
    if(sort_jobs>1) {
        stock.pool.run(sort_jobs,[&](unsigned job) {
            for(size_t b=job;b<bins;b+=sort_jobs)sort_bin(b);
        });
    } else {
        for(size_t b=0;b<bins;++b)sort_bin(b);
    }
    std::vector<sk_ring_cut> cuts;
    cuts.reserve(std::min(total,bins*2));
    const double eps=32*std::numeric_limits<double>::epsilon();
    for(uint32_t z=0;z<g.axial_count;++z)for(uint32_t r=0;r<g.radial_count;++r) {
        const size_t b=size_t(z)*g.radial_count+r;
        const size_t begin=offsets[b],end=offsets[b+1];
        if(begin==end)continue;
        double lo=flat[begin].first,hi=flat[begin].second;
        auto emit=[&](){cuts.push_back({sizeof(sk_ring_cut),r,z,1,lo,hi-lo,gash,pass});};
        for(size_t k=begin+1;k<end;++k) {
            if(flat[k].first<=hi+eps*std::max(1.0,std::abs(hi)))hi=std::max(hi,flat[k].second);
            else {emit();lo=flat[k].first;hi=flat[k].second;}
        }
        emit();
    }
    stock.cut(cuts.data(),uint32_t(cuts.size()));
}
}

bool build_rake_tool(const double *vertices,uint32_t vertex_count,const sk_rake_region *regions,
    uint32_t region_count,uint32_t gashes,RakeTool &out) {
    if(!vertices||!regions||!region_count||gashes<2||gashes>256||vertex_count<3)return false;
    out.gashes.resize(gashes);
    for(uint32_t region=0;region<region_count;++region) {
        const auto &r=regions[region];
        if(r.struct_size!=sizeof(r)||r.gash>=gashes||r.count<3||r.first>vertex_count||r.count>vertex_count-r.first)return false;
        std::vector<RakePoint> points;
        for(uint32_t k=0;k<r.count;++k) {
            auto i=3ull*(r.first+k);RakePoint p{vertices[i],vertices[i+1],vertices[i+2]};
            for(double v:p)if(!std::isfinite(v))return false;
            if(points.empty()||norm(minus(p,points.back()))>1e-12)points.push_back(p);
        }
        if(points.size()>2&&norm(minus(points.front(),points.back()))<1e-12)points.pop_back();
        if(points.size()<3)return false;
        RakePoint n{};
        for(size_t k=1;k+1<points.size();++k) {
            auto candidate=cross3(minus(points[k],points[0]),minus(points[k+1],points[0]));
            if(norm(candidate)>norm(n))n=candidate;
        }
        double magnitude=norm(n);if(!std::isfinite(magnitude)||magnitude<=1e-14)return false;
        for(auto p:points) {
            auto d=minus(p,points[0]);
            if(std::abs(d[0]*n[0]+d[1]*n[1]+d[2]*n[2])/magnitude>1e-8)return false;
        }
        int drop=0;for(int k=1;k<3;++k)if(std::abs(n[k])>std::abs(n[drop]))drop=k;
        int u=(drop+1)%3,v=(drop+2)%3;
        std::vector<P2> p;for(auto q:points)p.push_back({q[u],q[v]});
        double area=0;for(size_t k=0;k<p.size();++k)area+=p[k].x*p[(k+1)%p.size()].y-p[k].y*p[(k+1)%p.size()].x;
        if(!std::isfinite(area)||area==0)return false;
        std::vector<uint32_t> remaining;for(uint32_t k=0;k<p.size();++k)remaining.push_back(k);
        if(area<0)std::reverse(remaining.begin(),remaining.end());
        auto &mesh=out.gashes[r.gash];
        const uint32_t base=uint32_t(mesh.vertices.size());
        const uint32_t tbase=uint32_t(mesh.triangles.size());
        mesh.vertices.insert(mesh.vertices.end(),points.begin(),points.end());
        while(remaining.size()>2) {
            bool ear=false;
            for(size_t k=0;k<remaining.size();++k) {
                uint32_t a=remaining[(k+remaining.size()-1)%remaining.size()],b=remaining[k],c=remaining[(k+1)%remaining.size()];
                if(cross(p[a],p[b],p[c])<=1e-16)continue;
                bool inside=false;
                for(auto q:remaining)if(q!=a&&q!=b&&q!=c&&cross(p[a],p[b],p[q])>=-1e-16&&cross(p[b],p[c],p[q])>=-1e-16&&cross(p[c],p[a],p[q])>=-1e-16){inside=true;break;}
                if(inside)continue;
                mesh.triangles.push_back({base+a,base+b,base+c});
                remaining.erase(remaining.begin()+k);ear=true;break;
            }
            if(!ear)return false;
        }
        RakePoint bmin=points[0],bmax=points[0];
        for(size_t k=1;k<points.size();++k) {
            for(int i=0;i<3;++i) {
                if(points[k][i]<bmin[i])bmin[i]=points[k][i];
                if(points[k][i]>bmax[i])bmax[i]=points[k][i];
            }
        }
        const RakePoint center{0.5*(bmin[0]+bmax[0]),0.5*(bmin[1]+bmax[1]),0.5*(bmin[2]+bmax[2])};
        const RakePoint half_ext{0.5*(bmax[0]-bmin[0]),0.5*(bmax[1]-bmin[1]),0.5*(bmax[2]-bmin[2])};
        double radius=0.0;
        for(const auto &pt:points) {
            const double d=norm(minus(pt,center));
            if(d>radius)radius=d;
        }
        mesh.regions.push_back({base,uint32_t(mesh.vertices.size()),tbase,uint32_t(mesh.triangles.size()),center,radius,half_ext});
    }
    return std::all_of(out.gashes.begin(),out.gashes.end(),[](const RakeMesh &m){return !m.triangles.empty();});
}

namespace {
struct RegionPoseBox {
    double cx,cy,cz,ex,ey,ez;
    bool xy_ready;
};
inline RegionPoseBox region_z_box(const RakeRegion &R,const sk_rake_pose &pose,const double ar[9],double pad) {
    const double cz=pose.translation[2]+pose.rotation[6]*R.center[0]+pose.rotation[7]*R.center[1]+pose.rotation[8]*R.center[2];
    const double ez=std::min(R.radius,ar[6]*R.half_ext[0]+ar[7]*R.half_ext[1]+ar[8]*R.half_ext[2])+pad;
    return {0.0,0.0,cz,0.0,0.0,ez,false};
}
inline void ensure_region_xy(const RakeRegion &R,const sk_rake_pose &pose,const double ar[9],double pad,RegionPoseBox &b) {
    if(b.xy_ready)return;
    b.cx=pose.translation[0]+pose.rotation[0]*R.center[0]+pose.rotation[1]*R.center[1]+pose.rotation[2]*R.center[2];
    b.cy=pose.translation[1]+pose.rotation[3]*R.center[0]+pose.rotation[4]*R.center[1]+pose.rotation[5]*R.center[2];
    b.ex=std::min(R.radius,ar[0]*R.half_ext[0]+ar[1]*R.half_ext[1]+ar[2]*R.half_ext[2])+pad;
    b.ey=std::min(R.radius,ar[3]*R.half_ext[0]+ar[4]*R.half_ext[1]+ar[5]*R.half_ext[2])+pad;
    b.xy_ready=true;
}
inline void abs_rotation(const sk_rake_pose &pose,double ar[9]) {
    for(int i=0;i<9;++i)ar[i]=std::abs(pose.rotation[i]);
}
inline void transform_region_vertices(const RakeMesh &mesh,const RakeRegion &R,const sk_rake_pose &pose,RakePoint *dst) {
    const double r0=pose.rotation[0],r1=pose.rotation[1],r2=pose.rotation[2];
    const double r3=pose.rotation[3],r4=pose.rotation[4],r5=pose.rotation[5];
    const double r6=pose.rotation[6],r7=pose.rotation[7],r8=pose.rotation[8];
    const double tx=pose.translation[0],ty=pose.translation[1],tz=pose.translation[2];
    for(uint32_t k=R.v_begin;k<R.v_end;++k) {
        const auto &v=mesh.vertices[k];
        dst[k]={tx+r0*v[0]+r1*v[1]+r2*v[2],ty+r3*v[0]+r4*v[1]+r5*v[2],tz+r6*v[0]+r7*v[1]+r8*v[2]};
    }
}
inline uint8_t fill_region_flags(const RakeRegion &R,const RakePoint *prev,const RakePoint *curr,
    double z_lo,double z_hi,double rmax,uint8_t *flags) {
    uint8_t all_f=0;
    for(uint32_t k=R.v_begin;k<R.v_end;++k) {
        const auto &pv=prev[k];
        const auto &cv=curr[k];
        const double maxz=pv[2]>cv[2]?pv[2]:cv[2];
        const double minz=pv[2]<cv[2]?pv[2]:cv[2];
        const double maxx=pv[0]>cv[0]?pv[0]:cv[0];
        const double minx=pv[0]<cv[0]?pv[0]:cv[0];
        const double maxy=pv[1]>cv[1]?pv[1]:cv[1];
        const double miny=pv[1]<cv[1]?pv[1]:cv[1];
        const uint8_t f=uint8_t(
            (maxz>=z_lo?1:0)|
            (minz<=z_hi?2:0)|
            (maxx>=-rmax?4:0)|
            (minx<=rmax?8:0)|
            (maxy>=-rmax?16:0)|
            (miny<=rmax?32:0));
        flags[k]=f;
        all_f|=f;
    }
    return all_f;
}
}

void sweep_rake(RingStock &stock,const RakeTool &tool,uint32_t gash,uint32_t pass,
    const sk_rake_pose *poses,uint32_t pose_count) {
    const auto &mesh=tool.gashes[gash];const auto &g=stock.grid;
    const double dr=(g.radius_max-g.radius_min)/g.radial_count,dz=(g.z_max-g.z_min)/g.axial_count;
    const double inv_dr=1.0/dr,inv_dz=1.0/dz;
    const double rmax_sq=g.radius_max*g.radius_max,rmin_sq=g.radius_min*g.radius_min;
    const double z_pad=1e-12*dz;
    const double z_sample_min=g.z_min+0.5*dz-z_pad;
    const double z_sample_max=g.z_min+(double(g.axial_count)-0.5)*dz+z_pad;
    const size_t bins=size_t(g.radial_count)*g.axial_count;
    if(pose_count<2)return;
    // A worker owns a contiguous range of pose segments, including all transforms,
    // region OBB culling, circle intersections, and strict-overlap coalescing.
    // Every resulting arc is sorted by the existing union below, so chunk order
    // cannot change endpoints or gash/pass provenance.
    const unsigned jobs=std::min<unsigned>(stock.pool.size(),pose_count-1);
    std::vector<WorkerOutput> results;
    results.reserve(jobs);
    for(unsigned j=0;j<jobs;++j)results.emplace_back(bins);
    const size_t nverts=mesh.vertices.size();
    const size_t nregions=mesh.regions.size();
    stock.pool.run(jobs,[&](unsigned job) {
    const uint32_t first=1+uint64_t(pose_count-1)*job/jobs;
    const uint32_t last=1+uint64_t(pose_count-1)*(job+1)/jobs;
    auto &result=results[job];
    std::array<std::vector<RakePoint>,2> bufs;
    bufs[0].resize(nverts);
    bufs[1].resize(nverts);
    std::vector<uint8_t> flags(nverts);
    std::vector<uint8_t> curr_slot(nregions,0);
    std::vector<uint32_t> curr_pose(nregions,std::numeric_limits<uint32_t>::max());
    std::vector<RegionPoseBox> rprev(nregions),rcurr(nregions);
    double ar_prev[9],ar_curr[9];
    abs_rotation(poses[first-1],ar_curr);
    for(size_t ri=0;ri<nregions;++ri) {
        const auto &R=mesh.regions[ri];
        rcurr[ri]=region_z_box(R,poses[first-1],ar_curr,1e-9*(R.radius+1.0));
    }
    for(uint32_t pose=first;pose<last;++pose) {
        rprev.swap(rcurr);
        for(int i=0;i<9;++i)ar_prev[i]=ar_curr[i];
        const auto &p_prev=poses[pose-1];
        const auto &p_curr=poses[pose];
        abs_rotation(p_curr,ar_curr);
        for(size_t ri=0;ri<nregions;++ri) {
            const auto &R=mesh.regions[ri];
            const double pad=1e-9*(R.radius+1.0);
            RegionPoseBox bc=region_z_box(R,p_curr,ar_curr,pad);
            rcurr[ri]=bc;
            const auto &bp=rprev[ri];
            const double rminz=std::min(bp.cz-bp.ez,bc.cz-bc.ez);
            const double rmaxz=std::max(bp.cz+bp.ez,bc.cz+bc.ez);
            if(rminz>z_sample_max||rmaxz<z_sample_min)continue;
            RegionPoseBox bp_xy=bp;
            ensure_region_xy(R,p_prev,ar_prev,pad,bp_xy);
            rprev[ri]=bp_xy;
            ensure_region_xy(R,p_curr,ar_curr,pad,rcurr[ri]);
            const auto &bc_xy=rcurr[ri];
            const double rminx=std::min(bp_xy.cx-bp_xy.ex,bc_xy.cx-bc_xy.ex);
            const double rmaxx=std::max(bp_xy.cx+bp_xy.ex,bc_xy.cx+bc_xy.ex);
            const double rminy=std::min(bp_xy.cy-bp_xy.ey,bc_xy.cy-bc_xy.ey);
            const double rmaxy=std::max(bp_xy.cy+bp_xy.ey,bc_xy.cy+bc_xy.ey);
            if(rminx>g.radius_max||rmaxx<-g.radius_max||rminy>g.radius_max||rmaxy<-g.radius_max)continue;
            const double rcloseX=std::clamp(0.0,rminx,rmaxx),rcloseY=std::clamp(0.0,rminy,rmaxy);
            const double rfarX=std::max(std::abs(rminx),std::abs(rmaxx)),rfarY=std::max(std::abs(rminy),std::abs(rmaxy));
            if(rcloseX*rcloseX+rcloseY*rcloseY>rmax_sq||rfarX*rfarX+rfarY*rfarY<rmin_sq)continue;
            const RakePoint *prev_v=nullptr,*curr_v=nullptr;
            if(curr_pose[ri]==pose-1) {
                const uint8_t ps=curr_slot[ri];
                const uint8_t cs=uint8_t(ps^1);
                transform_region_vertices(mesh,R,p_curr,bufs[cs].data());
                prev_v=bufs[ps].data();
                curr_v=bufs[cs].data();
                curr_slot[ri]=cs;
            } else {
                transform_region_vertices(mesh,R,p_prev,bufs[0].data());
                transform_region_vertices(mesh,R,p_curr,bufs[1].data());
                prev_v=bufs[0].data();
                curr_v=bufs[1].data();
                curr_slot[ri]=1;
            }
            curr_pose[ri]=pose;
            if(fill_region_flags(R,prev_v,curr_v,z_sample_min,z_sample_max,g.radius_max,flags.data())!=63)continue;
            for(uint32_t ti=R.t_begin;ti<R.t_end;++ti) {
                const auto &tri=mesh.triangles[ti];
                if((flags[tri[0]]|flags[tri[1]]|flags[tri[2]])!=63)continue;
                const std::array<RakePoint,6> p{prev_v[tri[0]],prev_v[tri[1]],prev_v[tri[2]],curr_v[tri[0]],curr_v[tri[1]],curr_v[tri[2]]};
                double minz=p[0][2],maxz=minz,minx=p[0][0],maxx=minx,miny=p[0][1],maxy=miny;
                for(size_t k=1;k<6;++k) {
                    const auto &v=p[k];
                    if(v[0]<minx)minx=v[0];else if(v[0]>maxx)maxx=v[0];
                    if(v[1]<miny)miny=v[1];else if(v[1]>maxy)maxy=v[1];
                    if(v[2]<minz)minz=v[2];else if(v[2]>maxz)maxz=v[2];
                }
                if(minz>z_sample_max||maxz<z_sample_min||minx>g.radius_max||maxx<-g.radius_max||miny>g.radius_max||maxy<-g.radius_max)continue;
                const double closeX=std::clamp(0.0,minx,maxx),closeY=std::clamp(0.0,miny,maxy);
                const double farX=std::max(std::abs(minx),std::abs(maxx)),farY=std::max(std::abs(miny),std::abs(maxy));
                const double close2=closeX*closeX+closeY*closeY,far2=farX*farX+farY*farY;
                if(close2>rmax_sq||far2<rmin_sq)continue;
                const auto planeNormal=cross3(minus(p[1],p[0]),minus(p[2],p[0]));
                double thickness=0.0;
                for(size_t k=3;k<6;++k) {
                    const auto d=minus(p[k],p[0]);
                    const double t=std::abs(d[0]*planeNormal[0]+d[1]*planeNormal[1]+d[2]*planeNormal[2]);
                    if(t>thickness)thickness=t;
                }
                if(thickness==0.0)continue; // a stationary or in-plane moving face sweeps no volume
                slice_prism_domain(p,minx,maxx,miny,maxy,minz,maxz,close2,far2,rmin_sq,rmax_sq,g,dr,dz,inv_dr,inv_dz,result);
            }
        }
    }
    result.flush();
    });
    merge_and_cut(stock,results,gash,pass);
}
// Share transforms and prism bounds, preserving the single-domain clipping
// arithmetic and deterministic interval union separately for each domain.
void sweep_rake_pair(RingStock &left,RingStock &right,const RakeTool &tool,uint32_t gash,uint32_t pass,
    const sk_rake_pose *poses,uint32_t pose_count) {
    const auto &mesh=tool.gashes[gash];RingStock *stocks[]={&left,&right};
    if(pose_count<2)return;
    const unsigned jobs=std::min<unsigned>(left.pool.size(),pose_count-1);
    std::array<std::vector<WorkerOutput>,2> results;
    const std::array<size_t,2> bins{
        size_t(left.grid.radial_count)*left.grid.axial_count,
        size_t(right.grid.radial_count)*right.grid.axial_count
    };
    for(unsigned d=0;d<2;++d) {
        results[d].reserve(jobs);
        for(unsigned j=0;j<jobs;++j)results[d].emplace_back(bins[d]);
    }
    const std::array<double,2> drs{
        (left.grid.radius_max-left.grid.radius_min)/left.grid.radial_count,
        (right.grid.radius_max-right.grid.radius_min)/right.grid.radial_count
    };
    const std::array<double,2> dzs{
        (left.grid.z_max-left.grid.z_min)/left.grid.axial_count,
        (right.grid.z_max-right.grid.z_min)/right.grid.axial_count
    };
    const std::array<double,2> inv_drs{1.0/drs[0],1.0/drs[1]};
    const std::array<double,2> inv_dzs{1.0/dzs[0],1.0/dzs[1]};
    const std::array<double,2> rmax_sqs{left.grid.radius_max*left.grid.radius_max,right.grid.radius_max*right.grid.radius_max};
    const std::array<double,2> rmin_sqs{left.grid.radius_min*left.grid.radius_min,right.grid.radius_min*right.grid.radius_min};
    const double union_z_min=std::min(left.grid.z_min+0.5*dzs[0]-1e-12*dzs[0],
        right.grid.z_min+0.5*dzs[1]-1e-12*dzs[1]);
    const double union_z_max=std::max(left.grid.z_min+(double(left.grid.axial_count)-0.5)*dzs[0]+1e-12*dzs[0],
        right.grid.z_min+(double(right.grid.axial_count)-0.5)*dzs[1]+1e-12*dzs[1]);
    const double union_rmax=std::max(left.grid.radius_max,right.grid.radius_max);
    const double union_rmax_sq=union_rmax*union_rmax;
    const double union_rmin_sq=std::min(rmin_sqs[0],rmin_sqs[1]);
    const size_t nverts=mesh.vertices.size();
    const size_t nregions=mesh.regions.size();
    left.pool.run(jobs,[&](unsigned job) {
    const uint32_t first=1+uint64_t(pose_count-1)*job/jobs;
    const uint32_t last=1+uint64_t(pose_count-1)*(job+1)/jobs;
    std::array<std::vector<RakePoint>,2> bufs;
    bufs[0].resize(nverts);
    bufs[1].resize(nverts);
    std::vector<uint8_t> flags(nverts);
    std::vector<uint8_t> curr_slot(nregions,0);
    std::vector<uint32_t> curr_pose(nregions,std::numeric_limits<uint32_t>::max());
    std::vector<RegionPoseBox> rprev(nregions),rcurr(nregions);
    double ar_prev[9],ar_curr[9];
    abs_rotation(poses[first-1],ar_curr);
    for(size_t ri=0;ri<nregions;++ri) {
        const auto &R=mesh.regions[ri];
        rcurr[ri]=region_z_box(R,poses[first-1],ar_curr,1e-9*(R.radius+1.0));
    }
    for(uint32_t pose=first;pose<last;++pose) {
        rprev.swap(rcurr);
        for(int i=0;i<9;++i)ar_prev[i]=ar_curr[i];
        const auto &p_prev=poses[pose-1];
        const auto &p_curr=poses[pose];
        abs_rotation(p_curr,ar_curr);
        for(size_t ri=0;ri<nregions;++ri) {
            const auto &R=mesh.regions[ri];
            const double pad=1e-9*(R.radius+1.0);
            RegionPoseBox bc=region_z_box(R,p_curr,ar_curr,pad);
            rcurr[ri]=bc;
            const auto &bp=rprev[ri];
            const double rminz=std::min(bp.cz-bp.ez,bc.cz-bc.ez);
            const double rmaxz=std::max(bp.cz+bp.ez,bc.cz+bc.ez);
            if(rminz>union_z_max||rmaxz<union_z_min)continue;
            RegionPoseBox bp_xy=bp;
            ensure_region_xy(R,p_prev,ar_prev,pad,bp_xy);
            rprev[ri]=bp_xy;
            ensure_region_xy(R,p_curr,ar_curr,pad,rcurr[ri]);
            const auto &bc_xy=rcurr[ri];
            const double rminx=std::min(bp_xy.cx-bp_xy.ex,bc_xy.cx-bc_xy.ex);
            const double rmaxx=std::max(bp_xy.cx+bp_xy.ex,bc_xy.cx+bc_xy.ex);
            const double rminy=std::min(bp_xy.cy-bp_xy.ey,bc_xy.cy-bc_xy.ey);
            const double rmaxy=std::max(bp_xy.cy+bp_xy.ey,bc_xy.cy+bc_xy.ey);
            if(rminx>union_rmax||rmaxx<-union_rmax||rminy>union_rmax||rmaxy<-union_rmax)continue;
            const double rcloseX=std::clamp(0.0,rminx,rmaxx),rcloseY=std::clamp(0.0,rminy,rmaxy);
            const double rfarX=std::max(std::abs(rminx),std::abs(rmaxx)),rfarY=std::max(std::abs(rminy),std::abs(rmaxy));
            if(rcloseX*rcloseX+rcloseY*rcloseY>union_rmax_sq||rfarX*rfarX+rfarY*rfarY<union_rmin_sq)continue;
            const RakePoint *prev_v=nullptr,*curr_v=nullptr;
            if(curr_pose[ri]==pose-1) {
                const uint8_t ps=curr_slot[ri];
                const uint8_t cs=uint8_t(ps^1);
                transform_region_vertices(mesh,R,p_curr,bufs[cs].data());
                prev_v=bufs[ps].data();
                curr_v=bufs[cs].data();
                curr_slot[ri]=cs;
            } else {
                transform_region_vertices(mesh,R,p_prev,bufs[0].data());
                transform_region_vertices(mesh,R,p_curr,bufs[1].data());
                prev_v=bufs[0].data();
                curr_v=bufs[1].data();
                curr_slot[ri]=1;
            }
            curr_pose[ri]=pose;
            if(fill_region_flags(R,prev_v,curr_v,union_z_min,union_z_max,union_rmax,flags.data())!=63)continue;
            for(uint32_t ti=R.t_begin;ti<R.t_end;++ti) {
                const auto &tri=mesh.triangles[ti];
                if((flags[tri[0]]|flags[tri[1]]|flags[tri[2]])!=63)continue;
                const std::array<RakePoint,6> p{prev_v[tri[0]],prev_v[tri[1]],prev_v[tri[2]],curr_v[tri[0]],curr_v[tri[1]],curr_v[tri[2]]};
                double minz=p[0][2],maxz=minz,minx=p[0][0],maxx=minx,miny=p[0][1],maxy=miny;
                for(size_t k=1;k<6;++k) {
                    const auto &v=p[k];
                    if(v[0]<minx)minx=v[0];else if(v[0]>maxx)maxx=v[0];
                    if(v[1]<miny)miny=v[1];else if(v[1]>maxy)maxy=v[1];
                    if(v[2]<minz)minz=v[2];else if(v[2]>maxz)maxz=v[2];
                }
                if(minz>union_z_max||maxz<union_z_min)continue;
                const double closeX=std::clamp(0.0,minx,maxx),closeY=std::clamp(0.0,miny,maxy);
                const double farX=std::max(std::abs(minx),std::abs(maxx)),farY=std::max(std::abs(miny),std::abs(maxy));
                const double close2=closeX*closeX+closeY*closeY,far2=farX*farX+farY*farY;
                const auto planeNormal=cross3(minus(p[1],p[0]),minus(p[2],p[0]));
                double thickness=0.0;
                for(size_t k=3;k<6;++k) {
                    const auto d=minus(p[k],p[0]);
                    const double t=std::abs(d[0]*planeNormal[0]+d[1]*planeNormal[1]+d[2]*planeNormal[2]);
                    if(t>thickness)thickness=t;
                }
                if(thickness==0.0)continue; // a stationary or in-plane moving face sweeps no volume
                for(unsigned domain=0;domain<2;++domain) {
                    slice_prism_domain(p,minx,maxx,miny,maxy,minz,maxz,close2,far2,rmin_sqs[domain],rmax_sqs[domain],
                        stocks[domain]->grid,drs[domain],dzs[domain],inv_drs[domain],inv_dzs[domain],results[domain][job]);
                }
            }
        }
    }
    results[0][job].flush();
    results[1][job].flush();
    });
    for(unsigned domain=0;domain<2;++domain)merge_and_cut(*stocks[domain],results[domain],gash,pass);
}
}
