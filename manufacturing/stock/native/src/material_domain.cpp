#include "material_domain.hpp"
#include "mesh.hpp"
#include <algorithm>
#include <cmath>
#include <numeric>

namespace stockkit {
namespace {
struct Vector {
    double x,y,z;
    Vector operator-(const Vector &o) const {return {x-o.x,y-o.y,z-o.z};}
    Vector operator+(const Vector &o) const {return {x+o.x,y+o.y,z+o.z};}
    Vector operator*(double s) const {return {x*s,y*s,z*s};}
};
Vector vector(const double p[3]) {return {p[0],p[1],p[2]};}
double dot(const Vector &a,const Vector &b) {return a.x*b.x+a.y*b.y+a.z*b.z;}
Vector cross(const Vector &a,const Vector &b) {return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x};}
double length(const Vector &a) {return std::sqrt(dot(a,a));}

double segment_distance(const Vector &p,const Vector &q,const Vector &a,const Vector &b) {
    const Vector d=q-p,e=b-a,r=p-a;
    const double dd=dot(d,d),ee=dot(e,e),de=dot(d,e),dr=dot(d,r),er=dot(e,r);
    const auto along=[](double top,double bottom) {return bottom>0?std::clamp(top/bottom,0.0,1.0):0.0;};
    const double bottom=dd*ee-de*de;
    double s=along(de*er-dr*ee,bottom);
    const double t=along(de*s+er,ee);
    s=along(de*t-dr,dd);
    return length((p+d*s)-(a+e*t));
}
/** The distance from a segment to a triangle, less at most `slack` where the triangle is a sliver. */
double triangle_distance(const Vector &p,const Vector &q,const Vector (&t)[3],double slack) {
    double nearest=std::min({segment_distance(p,q,t[0],t[1]),segment_distance(p,q,t[1],t[2]),segment_distance(p,q,t[2],t[0])});
    const Vector normal=cross(t[1]-t[0],t[2]-t[0]);
    const double doubled=length(normal);
    const double longest=std::max({length(t[1]-t[0]),length(t[2]-t[1]),length(t[0]-t[2])});
    // No point of a triangle is farther from its edges than its height.
    if(!(doubled>longest*slack)) return std::max(0.0,nearest-slack);
    const Vector unit=normal*(1/doubled);
    const auto above=[&](const Vector &point) {
        for(int k=0;k<3;++k) if(dot(cross(t[(k+1)%3]-t[k],point-t[k]),unit)<0) return false;
        return true;
    };
    const double hp=dot(p-t[0],unit),hq=dot(q-t[0],unit);
    if((hp<0)!=(hq<0) && above(p+(q-p)*(hp/(hp-hq)))) return 0;
    if(above(p)) nearest=std::min(nearest,std::fabs(hp));
    if(above(q)) nearest=std::min(nearest,std::fabs(hq));
    return nearest;
}
}
MaterialTrace::~MaterialTrace() {
    // A long program can have many small batches. Tear down unshared tails
    // iteratively instead of recursing once per batch through shared_ptr.
    while(previous && previous.use_count()==1) {
        auto tail=std::move(previous);previous=std::move(tail->previous);
    }
}
void Stock::source_box(const Bounds &box) {
    auto source=std::make_shared<MaterialSource>();source->box=box;
    material_source_=std::move(source);material_trace_.reset();
}
void Stock::source_mesh(const double *positions,uint32_t np,const uint32_t *indices,uint32_t ni) {
    auto source=std::make_shared<MaterialSource>();source->mesh=true;
    if(np) source->positions.assign(positions,positions+np);
    if(ni) source->indices.assign(indices,indices+ni);
    material_source_=std::move(source);material_trace_.reset();
}
void Stock::record_cuts(const std::vector<MoveSweep> &moves) {
    if(!material_source_ || moves.empty()) return;
    for(const auto &move:moves) if(!move.motion.wire) {
        material_source_.reset();material_trace_.reset();return;
    }
    auto trace=std::make_shared<MaterialTrace>();trace->previous=material_trace_;
    trace->cuts.reserve(moves.size());for(const auto &move:moves) trace->cuts.push_back(move.motion);
    trace->bytes=sizeof(MaterialTrace)+trace->cuts.capacity()*sizeof(Motion)+(trace->previous?trace->previous->bytes:0);
    // Publish before changing grids: even a partial failed cut can only leave
    // MORE material than this conservative source-minus-all-cuts certificate.
    material_trace_=std::move(trace);
}
void Stock::record_discarded(std::array<std::shared_ptr<const DexelGrid>,3> grids) {
    if(!material_source_) return;
    auto trace=std::make_shared<MaterialTrace>();trace->previous=material_trace_;
    trace->discarded=std::move(grids);
    trace->bytes=sizeof(MaterialTrace)+(trace->previous?trace->previous->bytes:0);
    for(const auto &grid:trace->discarded) if(grid) trace->bytes+=grid->bytes();
    material_trace_=std::move(trace);
}
uint64_t Stock::domain_bytes() const {
    uint64_t bytes=0;
    if(material_source_) bytes=sizeof(MaterialSource)+material_source_->positions.capacity()*sizeof(double)+
        material_source_->indices.capacity()*sizeof(uint32_t);
    if(material_trace_) bytes+=material_trace_->bytes;
    return bytes;
}
MaterialWitness::MaterialWitness(const Stock &stock,WitnessBudget &budget):stock_(stock),budget_(budget) {
    const auto &source=*stock.material_source();double scale=1;
    Bounds source_bounds{};
    for(int k=0;k<3;++k) {source_bounds.min[k]=INFINITY;source_bounds.max[k]=-INFINITY;}
    if(source.mesh) {
        budget_.take(source.positions.size());
        for(size_t i=0;i+2<source.positions.size();i+=3) for(int k=0;k<3;++k) {
            double value=source.positions[i+k];
            scale=std::max(scale,std::fabs(value));
            source_bounds.min[k]=std::min(source_bounds.min[k],value);
            source_bounds.max[k]=std::max(source_bounds.max[k],value);
        }
    } else {
        source_bounds=source.box;
        for(int k=0;k<3;++k) scale=std::max({scale,std::fabs(source.box.min[k]),std::fabs(source.box.max[k])});
    }
    // Include absolute-coordinate arithmetic uncertainty as well as the exact
    // bilinear-to-triangle geometric bound. A failed proof never adds an edge.
    for(auto trace=stock.material_trace();trace;trace=trace->previous) {
        budget_.take();
        for(const auto &motion:trace->cuts) {
            budget_.take();
            for(int k=0;k<3;++k) scale=std::max({scale,std::fabs(motion.p0[k]),std::fabs(motion.p1[k]),
                std::fabs(motion.b0[k]),std::fabs(motion.b1[k])});
        }
    }
    margin_=64*std::numeric_limits<double>::epsilon()*scale;
    slack_=std::max(1e-9,1024*margin_);
    known_=stock.proofs();
    if(known_ && (known_->source!=stock.material_source() || known_->margin!=margin_)) known_.reset();
    bool shared=known_ && !known_->trace;
    if(shared) later_sweeps_=later_masks_=UINT32_MAX;
    for(auto trace=stock.material_trace();trace;trace=trace->previous) {
        if(known_ && trace==known_->trace) {
            shared=true;later_sweeps_=uint32_t(sweeps_.size());later_masks_=uint32_t(masks_.size());
        }
        budget_.take();
        for(const auto &grid:trace->discarded) if(grid) {budget_.take();masks_.push_back(grid.get());}
        for(const auto &original:trace->cuts) {
            budget_.take();double n=wire_piece_count(original);
            double twist[3];for(int k=0;k<3;++k) twist[k]=(original.b1[k]-original.p1[k])-(original.b0[k]-original.p0[k]);
            double twist_norm=std::hypot(twist[0],twist[1],twist[2]);
            double deviation=twist_norm/(4*n);
            double inflated=std::nextafter(original.wire_radius+deviation+margin_,INFINITY);
            bool outside=false;
            Bounds bounds{};
            for(int k=0;k<3;++k) {
                double lo=std::min({original.p0[k],original.b0[k],original.p1[k],original.b1[k]})-inflated;
                double hi=std::max({original.p0[k],original.b0[k],original.p1[k],original.b1[k]})+inflated;
                bounds.min[k]=lo;bounds.max[k]=hi;
                if(hi<source_bounds.min[k]-margin_ || lo>source_bounds.max[k]+margin_) {outside=true;break;}
            }
            if(outside) continue;
            sweeps_.push_back({nullptr,original,bounds,uint64_t(n),inflated,twist_norm,deviation});
        }
    }
    if(!shared) known_.reset(); // Another history, such as one a restore left behind.
    later_sweeps_=std::min(later_sweeps_,uint32_t(sweeps_.size()));later_masks_=std::min(later_masks_,uint32_t(masks_.size()));
    for(int k=0;k<3;++k) {later_bounds_.min[k]=INFINITY;later_bounds_.max[k]=-INFINITY;}
    for(uint32_t i=0;i<later_sweeps_;++i) for(int k=0;k<3;++k) {
        later_bounds_.min[k]=std::min(later_bounds_.min[k],sweeps_[i].bounds.min[k]);
        later_bounds_.max[k]=std::max(later_bounds_.max[k],sweeps_[i].bounds.max[k]);
    }
    proofs_->source=stock.material_source();proofs_->trace=stock.material_trace();proofs_->margin=margin_;
    budget_.take(sweeps_.size());order_.resize(sweeps_.size());std::iota(order_.begin(),order_.end(),0);
    if(!order_.empty()) build(0,uint32_t(order_.size()));
}
SweptVolume &MaterialWitness::solid_of(Sweep &sweep) {
    if(!sweep.solid) {
        budget_.take(sweep.strips*2);
        Motion motion=sweep.motion;
        motion.wire_radius=sweep.inflated;
        sweep.solid=std::make_unique<SweptVolume>(profile_,motion);
    }
    return *sweep.solid;
}
uint32_t MaterialWitness::build(uint32_t begin,uint32_t end) {
    budget_.take();Node node;node.begin=begin;node.end=end;
    double center_min[3],center_max[3];
    for(int k=0;k<3;++k) {node.bounds.min[k]=center_min[k]=INFINITY;node.bounds.max[k]=center_max[k]=-INFINITY;}
    for(uint32_t i=begin;i<end;++i) {
        budget_.take();const auto &bounds=sweeps_[order_[i]].bounds;
        for(int k=0;k<3;++k) {
            node.bounds.min[k]=std::min(node.bounds.min[k],bounds.min[k]);node.bounds.max[k]=std::max(node.bounds.max[k],bounds.max[k]);
            double center=bounds.min[k]/2+bounds.max[k]/2;
            center_min[k]=std::min(center_min[k],center);center_max[k]=std::max(center_max[k],center);
        }
    }
    uint32_t id=uint32_t(nodes_.size());nodes_.push_back(node);
    if(end-begin>4) {
        // Long wires span the entire stock. Split by centroid spread rather
        // than their shared long dimension, which cannot prune any queries.
        uint32_t axis=0;for(uint32_t k=1;k<3;++k) if(center_max[k]-center_min[k]>center_max[axis]-center_min[axis]) axis=k;
        uint32_t middle=begin+(end-begin)/2;
        std::nth_element(order_.begin()+begin,order_.begin()+middle,order_.begin()+end,[&](uint32_t a,uint32_t b) {
            budget_.take();const auto &x=sweeps_[a].bounds,&y=sweeps_[b].bounds;
            return x.min[axis]/2+x.max[axis]/2<y.min[axis]/2+y.max[axis]/2;
        });
        nodes_[id].left=build(begin,middle);nodes_[id].right=build(middle,end);
    }
    return id;
}
bool MaterialWitness::refine_hit(const Sweep &sweep,uint32_t axis,const double low[3],const double high[3]) {
    if(sweep.deviation<=margin_) return true;
    const Motion &m=sweep.motion;
    uint32_t u=axis==0?1:0,v=axis==2?1:2;
    std::vector<Span> spans;
    auto overlaps=[&]() {
        for(const auto &span:spans) {
            budget_.take();
            if(span.lo<=high[axis] && span.hi>=low[axis]) return true;
        }
        return false;
    };
    auto eval=[&](double s,double t,double out[3]) {
        double a0=1.0-s,b0=1.0-t;
        for(int k=0;k<3;++k)
            out[k]=a0*b0*m.p0[k]+s*b0*m.b0[k]+a0*t*m.p1[k]+s*t*m.b1[k];
    };
    auto visit=[&](auto &self,double s0,double s1,double t0,double t1,uint32_t depth) -> bool {
        budget_.take();
        double p00[3],p10[3],p01[3],p11[3];
        eval(s0,t0,p00);eval(s1,t0,p10);eval(s0,t1,p01);eval(s1,t1,p11);
        double sub_dev=(s1-s0)*(t1-t0)*sweep.twist_norm/4.0;
        double outer_r=std::nextafter(m.wire_radius+sub_dev+margin_,INFINITY);
        for(int k=0;k<3;++k) {
            double bmin=std::min({p00[k],p10[k],p01[k],p11[k]})-outer_r;
            double bmax=std::max({p00[k],p10[k],p01[k],p11[k]})+outer_r;
            if(low[k]>bmax || high[k]<bmin) return false;
        }
        Motion sub=m;
        std::copy_n(p00,3,sub.p0);std::copy_n(p10,3,sub.b0);
        std::copy_n(p01,3,sub.p1);std::copy_n(p11,3,sub.b1);
        sub.wire_tolerance=std::max(1.0,sub_dev*2.0);
        if(depth>0) {
            sub.wire_radius=outer_r;
            budget_.take(2);
            SweptVolume(profile_,sub).intersect(axis,low[u],low[v],spans);
            if(!overlaps()) return false;
        }
        if(m.wire_radius>sub_dev+margin_) {
            sub.wire_radius=std::nextafter(m.wire_radius-sub_dev-margin_,0.0);
            if(sub.wire_radius>0.0) {
                budget_.take(2);
                SweptVolume(profile_,sub).intersect(axis,low[u],low[v],spans);
                if(overlaps()) return true;
            }
        }
        if(depth>=12 || sub_dev<=margin_) return true;
        double sm=s0+(s1-s0)/2.0,tm=t0+(t1-t0)/2.0;
        return self(self,s0,sm,t0,tm,depth+1) || self(self,sm,s1,t0,tm,depth+1) ||
               self(self,s0,sm,tm,t1,depth+1) || self(self,sm,s1,tm,t1,depth+1);
    };
    return visit(visit,0.0,1.0,0.0,1.0,0);
}
bool MaterialWitness::sweep_hits(Sweep &sweep,uint32_t axis,const double low[3],const double high[3],std::vector<Span> &spans) {
    budget_.take();const auto &box=sweep.bounds;
    for(int k=0;k<3;++k) if(low[k]>box.max[k]||high[k]<box.min[k]) return false;
    uint32_t u=axis==0?1:0,v=axis==2?1:2;
    budget_.take(2*sweep.strips);solid_of(sweep).intersect(axis,low[u],low[v],spans);
    for(const auto &span:spans) {
        budget_.take();
        if(span.lo<=high[axis] && span.hi>=low[axis]) return refine_hit(sweep,axis,low,high);
    }
    return false;
}
bool MaterialWitness::cut_hits(uint32_t id,uint32_t axis,const double low[3],const double high[3]) {
    budget_.take();const auto &node=nodes_[id];
    for(int k=0;k<3;++k) if(low[k]>node.bounds.max[k] || high[k]<node.bounds.min[k]) return false;
    if(node.end-node.begin>4) return cut_hits(node.left,axis,low,high)||cut_hits(node.right,axis,low,high);
    std::vector<Span> spans;
    for(uint32_t i=node.begin;i<node.end;++i) if(sweep_hits(sweeps_[order_[i]],axis,low,high,spans)) return true;
    return false;
}
bool MaterialWitness::later_hits(uint32_t axis,const double low[3],const double high[3]) {
    bool nearby=true;
    for(int k=0;k<3;++k) if(low[k]>later_bounds_.max[k] || high[k]<later_bounds_.min[k]) nearby=false;
    if(nearby) {
        std::vector<Span> spans;
        for(uint32_t i=0;i<later_sweeps_;++i) if(sweep_hits(sweeps_[i],axis,low,high,spans)) return true;
    }
    for(uint32_t i=0;i<later_masks_;++i) if(mask_hits(*masks_[i],low,high)) return true;
    return false;
}
bool MaterialWitness::mask_hits(const DexelGrid &mask,const double low[3],const double high[3]) {
    budget_.take();const auto &g=mask.grid();uint32_t first[2],end[2];const double half=g.spacing/2;
    for(uint32_t d=0;d<2;++d) {
        uint32_t world=d==0?g.u_axis():g.v_axis();
        auto edge=[&](uint32_t i,bool upper) {
            double center=g.origin[d]+i*g.spacing;
            return std::nextafter(upper?center+half:center-half,upper?INFINITY:-INFINITY);
        };
        uint32_t a=0,b=g.count[d];
        while(a<b) {budget_.take();uint32_t m=a+(b-a)/2;if(edge(m,true)<low[world]) a=m+1;else b=m;}
        first[d]=a;a=0;b=g.count[d];
        while(a<b) {budget_.take();uint32_t m=a+(b-a)/2;if(edge(m,false)<=high[world]) a=m+1;else b=m;}
        end[d]=a;
    }
    for(uint32_t j=first[1];j<end[1];++j) for(uint32_t i=first[0];i<end[0];++i) {
        budget_.take();auto ray=mask.view(i,j);
        for(uint32_t n=0;n<ray.count;++n) {budget_.take();if(ray.lo[n]<=high[g.axis] && ray.hi[n]>=low[g.axis]) return true;}
    }
    return false;
}
bool MaterialWitness::segment(uint32_t axis,const double point[3],double end) {
    budget_.take();double low[3],high[3];std::copy_n(point,3,low);std::copy_n(point,3,high);
    low[axis]=std::min(point[axis],end);high[axis]=std::max(point[axis],end);
    const auto &source=*stock_.material_source();
    if(!source.mesh) {
        for(int k=0;k<3;++k) if(!(low[k]>source.box.min[k]+margin_ && high[k]<source.box.max[k]-margin_)) return false;
    } else {
        budget_.take(source.positions.size()+source.indices.size());
        if(!certify_mesh_segment(source.positions.data(),source.indices.data(),uint32_t(source.indices.size()),axis,point,
            std::nextafter(low[axis]-margin_,-INFINITY),std::nextafter(high[axis]+margin_,INFINITY))) return false;
    }
    if(!nodes_.empty() && cut_hits(0,axis,low,high)) return false;
    for(const auto *mask:masks_) if(mask_hits(*mask,low,high)) return false;
    return true;
}
bool MaterialWitness::sweep_reaches(const Sweep &sweep,const double from[3],const double to[3],
        const double low[3],const double high[3]) {
    const Motion &m=sweep.motion;const Vector p=vector(from),q=vector(to);
    const Vector p0=vector(m.p0),b0=vector(m.b0),p1=vector(m.p1),b1=vector(m.b1);
    // `s` runs along the wire and `t` along its motion. A part of the bilinear patch lies within its twist of its two
    // triangles, so the wire's radius and that twist decide it, or its quarters do.
    const auto visit=[&](const auto &self,double s0,double s1,double t0,double t1,uint32_t depth) -> bool {
        budget_.take();
        const auto at=[&](double s,double t) {return (p0*(1-s)+b0*s)*(1-t)+(p1*(1-s)+b1*s)*t;};
        const Vector corner[4]={at(s0,t0),at(s1,t0),at(s0,t1),at(s1,t1)};
        const double twist=(s1-s0)*(t1-t0)*sweep.twist_norm/4,reach=m.wire_radius+twist+slack_;
        const auto apart=[&](double Vector::*axis,int k) {
            const auto [least,most]=std::minmax({corner[0].*axis,corner[1].*axis,corner[2].*axis,corner[3].*axis});
            return low[k]>most+reach || high[k]<least-reach;
        };
        if(apart(&Vector::x,0) || apart(&Vector::y,1) || apart(&Vector::z,2)) return false;
        budget_.take(2);
        const double distance=std::min(triangle_distance(p,q,{corner[0],corner[1],corner[3]},slack_),
            triangle_distance(p,q,{corner[0],corner[3],corner[2]},slack_));
        if(distance>reach) return false;
        if(depth>=8 || distance+twist<=m.wire_radius || twist<=slack_) return true;
        const double s=s0+(s1-s0)/2,t=t0+(t1-t0)/2;
        return self(self,s0,s,t0,t,depth+1) || self(self,s,s1,t0,t,depth+1) ||
               self(self,s0,s,t,t1,depth+1) || self(self,s,s1,t,t1,depth+1);
    };
    return visit(visit,0,1,0,1,0);
}
bool MaterialWitness::chord_cut(uint32_t id,const double from[3],const double to[3],const double low[3],const double high[3]) {
    budget_.take();const auto &node=nodes_[id];
    const auto apart=[&](const Bounds &box) {
        for(int k=0;k<3;++k) if(low[k]>box.max[k]+slack_ || high[k]<box.min[k]-slack_) return true;
        return false;
    };
    if(apart(node.bounds)) return false;
    if(node.end-node.begin>4) return chord_cut(node.left,from,to,low,high) || chord_cut(node.right,from,to,low,high);
    for(uint32_t i=node.begin;i<node.end;++i) {
        budget_.take();const auto &sweep=sweeps_[order_[i]];
        if(!apart(sweep.bounds) && sweep_reaches(sweep,from,to,low,high)) return true;
    }
    return false;
}
bool MaterialWitness::mask_reaches(const DexelGrid &mask,const double from[3],const double to[3]) {
    budget_.take();const auto &g=mask.grid();const double half=g.spacing/2+slack_;
    const uint32_t world[2]={g.u_axis(),g.v_axis()};
    int64_t first[2],end[2];
    for(int d=0;d<2;++d) {
        const auto [least,most]=std::minmax(from[world[d]],to[world[d]]);
        first[d]=std::max<int64_t>(0,int64_t(std::floor((least-half-g.origin[d])/g.spacing)));
        end[d]=std::min<int64_t>(g.count[d],int64_t(std::ceil((most+half-g.origin[d])/g.spacing))+1);
    }
    for(int64_t j=first[1];j<end[1];++j) for(int64_t i=first[0];i<end[0];++i) {
        budget_.take();
        // The part of the chord over this column.
        double begin=0,finish=1;const int64_t column[2]={i,j};
        for(int d=0;d<2;++d) {
            const double center=g.origin[d]+double(column[d])*g.spacing,start=from[world[d]],travel=to[world[d]]-start;
            if(std::fabs(travel)<=slack_) {
                if(std::fabs(start-center)>half+slack_) finish=-1;
                continue;
            }
            const double a=(center-half-start)/travel,b=(center+half-start)/travel;
            begin=std::max(begin,std::min(a,b));finish=std::min(finish,std::max(a,b));
        }
        if(begin>finish) continue;
        const double a=from[g.axis]+(to[g.axis]-from[g.axis])*begin,b=from[g.axis]+(to[g.axis]-from[g.axis])*finish;
        const auto ray=mask.view(uint32_t(i),uint32_t(j));
        for(uint32_t n=0;n<ray.count;++n) {
            budget_.take();
            if(ray.lo[n]<=std::max(a,b)+slack_ && ray.hi[n]>=std::min(a,b)-slack_) return true;
        }
    }
    return false;
}
bool MaterialWitness::chord(const double from[3],const double to[3]) {
    budget_.take();double low[3],high[3];
    for(int k=0;k<3;++k) {low[k]=std::min(from[k],to[k]);high[k]=std::max(from[k],to[k]);}
    // Cheapest first: most chords that fail cross a kerf.
    if(!nodes_.empty() && chord_cut(0,from,to,low,high)) return false;
    const auto &source=*stock_.material_source();
    if(!source.mesh) {
        for(int k=0;k<3;++k) if(!(low[k]>source.box.min[k]+margin_ && high[k]<source.box.max[k]-margin_)) return false;
    } else {
        // One end inside the surface, and no crossing of it.
        budget_.take(source.positions.size()+source.indices.size());
        if(!certify_mesh_segment(source.positions.data(),source.indices.data(),uint32_t(source.indices.size()),0,from,
            std::nextafter(from[0]-margin_,-INFINITY),std::nextafter(from[0]+margin_,INFINITY))) return false;
        for(size_t i=0;i+2<source.indices.size();i+=3) {
            const auto corner=[&](size_t k) {return vector(source.positions.data()+3*size_t(source.indices[i+k]));};
            if(!(triangle_distance(vector(from),vector(to),{corner(0),corner(1),corner(2)},slack_)>slack_)) return false;
        }
    }
    for(const auto *mask:masks_) if(mask_reaches(*mask,from,to)) return false;
    return true;
}
bool MaterialWitness::remembered_segment(uint32_t axis,const double point[3],double end) {
    const WitnessProofs::Segment key{axis,{point[0],point[1],point[2],end}};
    bool inside=false,known=false;
    if(known_) if(auto found=known_->segments.find(key);found!=known_->segments.end()) {known=true;inside=found->second;}
    if(!known) inside=segment(axis,point,end);
    else {
        budget_.take();
        if(inside) {
            double low[3],high[3];std::copy_n(point,3,low);std::copy_n(point,3,high);
            low[axis]=std::min(point[axis],end);high[axis]=std::max(point[axis],end);
            inside=!later_hits(axis,low,high);
        }
    }
    proofs_->segments.insert_or_assign(key,inside);
    return inside;
}
void MaterialWitness::publish() {stock_.proofs()=std::move(proofs_);}
double MaterialWitness::chordal_ghost_margin(const double point[3],uint32_t axis) {
    budget_.take();
    const auto &source=*stock_.material_source();
    if(!source.mesh) {
        for(int k=0;k<3;++k) if(!(point[k]>source.box.min[k]+margin_ && point[k]<source.box.max[k]-margin_)) return 0.0;
    } else {
        budget_.take(source.positions.size()+source.indices.size());
        if(!certify_mesh_segment(source.positions.data(),source.indices.data(),uint32_t(source.indices.size()),axis,point,
            std::nextafter(point[axis]-margin_,-INFINITY),std::nextafter(point[axis]+margin_,INFINITY))) return 0.0;
    }
    for(const auto *mask:masks_) if(mask_hits(*mask,point,point)) return 0.0;
    if(nodes_.empty()) return 0.0;
    const uint32_t u=axis==0?1:0,v=axis==2?1:2;
    double max_dev=0.0;
    bool real_hit=false;
    std::vector<Span> spans,exact;
    auto walk=[&](auto &self,uint32_t id) -> void {
        if(real_hit) return;
        budget_.take();const auto &node=nodes_[id];
        for(int k=0;k<3;++k) if(point[k]>node.bounds.max[k] || point[k]<node.bounds.min[k]) return;
        if(node.end-node.begin>4) {self(self,node.left);self(self,node.right);return;}
        for(uint32_t i=node.begin;i<node.end && !real_hit;++i) {
            budget_.take();auto &sweep=sweeps_[order_[i]];const auto &box=sweep.bounds;
            bool nearby=true;
            for(int k=0;k<3;++k) if(point[k]>box.max[k] || point[k]<box.min[k]) nearby=false;
            if(!nearby) continue;
            budget_.take(2*sweep.strips);solid_of(sweep).intersect(axis,point[u],point[v],spans);
            bool coarse=false;
            for(const auto &span:spans) {budget_.take();if(span.lo<=point[axis] && span.hi>=point[axis]) {coarse=true;break;}}
            if(!coarse) continue;
            if(!refine_hit(sweep,axis,point,point)) continue;
            budget_.take(2*sweep.strips);
            SweptVolume(profile_,sweep.motion).intersect(axis,point[u],point[v],exact);
            for(const auto &es:exact) {budget_.take();if(es.lo<=point[axis] && es.hi>=point[axis]) {real_hit=true;return;}}
            max_dev=std::max(max_dev,sweep.deviation+margin_);
        }
    };
    walk(walk,0);
    return (!real_hit && max_dev>0.0) ? max_dev+4.0*margin_ : 0.0;
}
}
