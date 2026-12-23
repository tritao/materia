#include "material_domain.hpp"
#include "mesh.hpp"
#include <cmath>
#include <numeric>

namespace stockkit {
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
    if(source.mesh) {
        budget_.take(source.positions.size());
        for(double value:source.positions) scale=std::max(scale,std::fabs(value));
    } else for(int k=0;k<3;++k) scale=std::max({scale,std::fabs(source.box.min[k]),std::fabs(source.box.max[k])});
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
    for(auto trace=stock.material_trace();trace;trace=trace->previous) {
        budget_.take();
        for(const auto &grid:trace->discarded) if(grid) {budget_.take();masks_.push_back(grid.get());}
        for(auto motion:trace->cuts) {
            budget_.take();double n=wire_piece_count(motion);budget_.take(uint64_t(n)*2);
            double twist[3];for(int k=0;k<3;++k) twist[k]=(motion.b1[k]-motion.p1[k])-(motion.b0[k]-motion.p0[k]);
            double deviation=std::hypot(twist[0],twist[1],twist[2])/(4*n);
            motion.wire_radius=std::nextafter(motion.wire_radius+deviation+margin_,INFINITY);
            sweeps_.push_back({std::make_unique<SweptVolume>(profile_,motion),uint64_t(n)});
        }
    }
    budget_.take(sweeps_.size());order_.resize(sweeps_.size());std::iota(order_.begin(),order_.end(),0);
    if(!order_.empty()) build(0,uint32_t(order_.size()));
}
uint32_t MaterialWitness::build(uint32_t begin,uint32_t end) {
    budget_.take();Node node;node.begin=begin;node.end=end;
    double center_min[3],center_max[3];
    for(int k=0;k<3;++k) {node.bounds.min[k]=center_min[k]=INFINITY;node.bounds.max[k]=center_max[k]=-INFINITY;}
    for(uint32_t i=begin;i<end;++i) {
        budget_.take();const auto &bounds=sweeps_[order_[i]].solid->bounds();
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
            budget_.take();const auto &x=sweeps_[a].solid->bounds(),&y=sweeps_[b].solid->bounds();
            return x.min[axis]/2+x.max[axis]/2<y.min[axis]/2+y.max[axis]/2;
        });
        nodes_[id].left=build(begin,middle);nodes_[id].right=build(middle,end);
    }
    return id;
}
bool MaterialWitness::cut_hits(uint32_t id,uint32_t axis,const double low[3],const double high[3]) {
    budget_.take();const auto &node=nodes_[id];
    for(int k=0;k<3;++k) if(low[k]>node.bounds.max[k] || high[k]<node.bounds.min[k]) return false;
    if(node.end-node.begin>4) return cut_hits(node.left,axis,low,high)||cut_hits(node.right,axis,low,high);
    std::vector<Span> spans;uint32_t u=axis==0?1:0,v=axis==2?1:2;
    for(uint32_t i=node.begin;i<node.end;++i) {
        budget_.take();const auto &sweep=sweeps_[order_[i]];const auto &box=sweep.solid->bounds();bool nearby=true;
        for(int k=0;k<3;++k) if(low[k]>box.max[k]||high[k]<box.min[k]) nearby=false;
        if(!nearby) continue;
        budget_.take(2*sweep.strips);sweep.solid->intersect(axis,low[u],low[v],spans);
        for(const auto &span:spans) {budget_.take();if(span.lo<=high[axis] && span.hi>=low[axis]) return true;}
    }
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
}
