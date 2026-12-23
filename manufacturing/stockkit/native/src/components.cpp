#include "components.hpp"
#include "material_domain.hpp"
#include <cmath>
#include <numeric>
#include <stdexcept>

namespace stockkit {
namespace {
constexpr uint32_t no_interval = UINT32_MAX;

// A uniform subtree represents active Z intervals already in one union-find
// component. Joining one representative is exactly the same set of graph edges
// as visiting every leaf. Union can only make this cached fact more true; a
// changed active interval invalidates its ancestors. Sampling has a separate
// cache, so skipped leaves still receive their original shared-node flag.
template<class Find, class Join>
class IntervalSweep {
    struct Node {
        uint32_t representative=no_interval;
        bool uniform=true, sampled=true;
        uint32_t first=0,end=0; // Occupied leaves only; empty margins need no join.
    };
    uint32_t count_;
    Find &find_;
    Join &join_;
    std::vector<uint8_t> &sampled_;
    std::vector<Node> tree_;
    void refresh(uint32_t n) {
        auto &out=tree_[n];const auto &a=tree_[2*n], &b=tree_[2*n+1];
        if (a.representative==no_interval) out=b;
        else if (b.representative==no_interval) out=a;
        else {
            out.representative=a.representative;
            out.uniform=a.uniform && b.uniform && find_(a.representative)==find_(b.representative);
            out.sampled=a.sampled && b.sampled;
            out.first=a.first;out.end=b.end;
        }
    }
    template<class Iterator>
    void set_many(uint32_t n,uint32_t lo,uint32_t hi,Iterator &next,Iterator end) {
        if(next==end || next->column>=hi) return;
        if (hi-lo==1) {
            uint32_t id=no_interval;
            // Coincident leave/enter events are sorted in that order. Only
            // their final value is observable at this sampled height.
            while(next!=end && next->column==lo) {id=next->interval;++next;}
            tree_[n]={id,true,id==no_interval || sampled_[id]!=0,lo,hi};return;
        }
        uint32_t middle=lo+(hi-lo)/2;
        set_many(2*n,lo,middle,next,end);
        set_many(2*n+1,middle,hi,next,end);
        refresh(n);
    }
    void mark(uint32_t n,uint32_t lo,uint32_t hi) {
        if (tree_[n].sampled) return;
        if (hi-lo==1) sampled_[tree_[n].representative]=1;
        else {uint32_t middle=lo+(hi-lo)/2;mark(2*n,lo,middle);mark(2*n+1,middle,hi);}
        tree_[n].sampled=true;
    }
    bool link(uint32_t n,uint32_t lo,uint32_t hi,uint32_t first,uint32_t end,uint32_t source) {
        if (end<=lo || first>=hi || tree_[n].representative==no_interval) return false;
        if (first<=tree_[n].first && tree_[n].end<=end && tree_[n].uniform) {
            join_(source,tree_[n].representative);mark(n,lo,hi);return true;
        }
        uint32_t middle=lo+(hi-lo)/2;
        bool a=link(2*n,lo,middle,first,end,source);
        bool b=link(2*n+1,middle,hi,first,end,source);
        refresh(n);return a || b;
    }
public:
    IntervalSweep(uint32_t count,Find &find,Join &join,std::vector<uint8_t> &sampled)
        :count_(count),find_(find),join_(join),sampled_(sampled),tree_(size_t(count)*4) {}
    template<class Iterator>
    void set_many(Iterator begin,Iterator end) {set_many(1,0,count_,begin,end);}
    bool link(uint32_t first,uint32_t end,uint32_t source) {return link(1,0,count_,first,end,source);}
};
}
uint32_t Components::find(uint32_t id) {
    while(parent_[id]!=id) { parent_[id]=parent_[parent_[id]]; id=parent_[id]; }
    return id;
}
void Components::join(uint32_t a,uint32_t b) {
    a=find(a); b=find(b);
    // Stable IDs, independent of traversal and thread count.
    if(a!=b) parent_[std::max(a,b)]=std::min(a,b);
}
Components::Components(const Stock &stock):stock_(stock) {
    if(stock.lattice().axes!=7) throw std::invalid_argument("components need tri-dexel stock");
    uint64_t total=0;
    for(uint32_t axis=0;axis<3;++axis) {
        const auto &g=*stock.grid(axis); auto &offset=offsets_[axis];
        uint32_t nu=g.grid().count[0], nv=g.grid().count[1];
        offset.reserve(size_t(nu)*nv+1);
        for(uint32_t j=0;j<nv;++j) for(uint32_t i=0;i<nu;++i) {
            if(total>UINT32_MAX) throw std::length_error("too many intervals");
            offset.push_back(uint32_t(total)); total+=g.count(i,j);
        }
        if(total>UINT32_MAX) throw std::length_error("too many intervals");
        offset.push_back(uint32_t(total));
    }
    parent_.resize(total);
    for(uint32_t i=0;i<total;++i) parent_[i]=i;
    std::vector<uint8_t> sampled(total, 0);
    const auto &l=stock.lattice();
    // Sweep each row's Z intervals through the sampled heights. The old
    // node-by-node intersection walks the entire 3D volume even for an uncut
    // box. Here each Z interval enters/leaves once, and range joins skip
    // already-unified interiors while preserving every shared-node edge.
    auto root=[&](uint32_t id) {return find(id);};
    auto unite=[&](uint32_t a,uint32_t b) {join(a,b);};
    auto sample_bound=[&](double z,bool upper) {
        auto before=[&](uint32_t index) {
            double point=l.origin[2]+index*l.spacing;
            return point<z || (upper && point==z);
        };
        // Division usually locates the exact grid bracket immediately. Check
        // that bracket using the original coordinate arithmetic before using
        // it; large origins and rounded-on-plane cases retain binary search.
        double position=(z-l.origin[2])/l.spacing;
        if(std::isfinite(position)) {
            double estimate=upper?std::floor(position)+1:std::ceil(position);
            uint32_t candidate=uint32_t(std::max(0.0,std::min(estimate,double(l.count[2]))));
            if((candidate==0 || before(candidate-1)) && (candidate==l.count[2] || !before(candidate))) return candidate;
        }
        uint32_t lo=0,hi=l.count[2];
        while(lo<hi) {
            uint32_t middle=lo+(hi-lo)/2;
            if (before(middle)) lo=middle+1; else hi=middle;
        }
        return lo;
    };
    struct Event {uint32_t sample,column,interval;};
    for(uint32_t axis=0;axis<2;++axis) {
        const auto &g=*stock.grid(axis);uint32_t nu=g.grid().count[0],nv=g.grid().count[1];
        uint32_t across=l.count[axis];
        for(uint32_t i=0;i<nu;++i) {
            std::vector<Event> events;
            for(uint32_t k=0;k<across;++k) {
                uint32_t x=axis==0?k:i,y=axis==0?i:k;
                auto ray=stock.z().view(x,y);uint32_t previous_end=0;
                for(uint32_t m=0;m<ray.count;++m) {
                    uint32_t first=std::max(previous_end,sample_bound(ray.lo[m],false));
                    uint32_t end=sample_bound(ray.hi[m],true);previous_end=std::max(previous_end,end);
                    if(first>=end) continue;
                    uint32_t id=offsets_[2][size_t(y)*l.count[0]+x]+m;
                    events.push_back({first,k,id});
                    if(end<nv) events.push_back({end,k,no_interval});
                }
            }
            if(events.empty()) continue; // No Z-sampled node can join this row.
            // Events are emitted by increasing column and interval; the
            // previous_end clamp emits a coincident leave before the next
            // enter. Stable buckets by height preserve that total order in
            // linear time, including the shared-sample ownership rule.
            std::vector<size_t> next(nv,0);
            for(const auto &event:events) ++next[event.sample];
            size_t through=0;
            for(auto &count:next) {size_t n=count;count=through;through+=n;}
            std::vector<Event> ordered(events.size());
            for(const auto &event:events) ordered[next[event.sample]++]=event;
            events.swap(ordered);
            IntervalSweep<decltype(root),decltype(unite)> active(across,root,unite,sampled);
            size_t event=0;
            for(uint32_t j=0;j<nv;++j) {
                auto end=event;
                while(end<events.size() && events[end].sample==j) ++end;
                if(end!=event) {active.set_many(events.begin()+event,events.begin()+end);event=end;}
                auto ray=g.view(i,j);
                for(uint32_t n=0;n<ray.count;++n) {
                    double first=std::ceil((ray.lo[n]-l.origin[axis])/l.spacing);
                    double last=std::floor((ray.hi[n]-l.origin[axis])/l.spacing);
                    uint32_t a=uint32_t(std::max(0.0,std::min(first,double(across))));
                    int64_t b=int64_t(std::max(-1.0,std::min(last,double(across)-1)));
                    uint32_t id=offsets_[axis][size_t(j)*nu+i]+n;
                    if(b>=int64_t(a) && active.link(a,uint32_t(b)+1,id)) sampled[id]=1;
                }
            }
        }
    }
    // Attach sub-cell fringes with no transverse node when neighbouring
    // intervals have the very same two boundary planes.
    // Their linear strip is connected; opposite kerf faces have opposite
    // normals and cannot pass this test. Do not infer links for unmatched
    // or curved surfaces that the lattice did not sample.
    for (uint32_t axis=0; axis<3; ++axis) {
        const auto &g=*stock.grid(axis); const auto &d=g.grid();
        uint32_t nu=d.count[0], nv=d.count[1];
        auto link=[&](uint32_t i, uint32_t j, uint32_t ni, uint32_t nj) {
            auto a=g.view(i,j), b=g.view(ni,nj);
            if (!a.count || !b.count) return;
            auto plane=[&](uint32_t x, uint32_t y, bool high) {
                auto an=high?a.hi_normal+3*x:a.lo_normal+3*x;
                auto bn=high?b.hi_normal+3*y:b.lo_normal+3*y;
                double length=0;
                for (uint32_t k=0;k<3;++k) {
                    if (std::fabs(an[k]-bn[k])>1e-7) return false;
                    length+=an[k]*an[k];
                }
                if (length<0.99) return false;
                double along=(high?a.hi[x]:a.lo[x])-(high?b.hi[y]:b.lo[y]);
                double distance=an[axis]*along + an[d.u_axis()]*(g.ray_u(i)-g.ray_u(ni))
                    + an[d.v_axis()]*(g.ray_v(j)-g.ray_v(nj));
                return std::fabs(distance)<=1e-6*d.spacing;
            };
            uint32_t x=0,y=0;
            while (x<a.count && y<b.count) {
                uint32_t a_id=offsets_[axis][size_t(j)*nu+i]+x;
                uint32_t b_id=offsets_[axis][size_t(nj)*nu+ni]+y;
                if (sampled[a_id]!=sampled[b_id] &&
                    std::min(a.hi[x],b.hi[y])>std::max(a.lo[x],b.lo[y]) &&
                    plane(x,y,false) && plane(x,y,true))
                    join(offsets_[axis][size_t(j)*nu+i]+x,offsets_[axis][size_t(nj)*nu+ni]+y);
                if (a.hi[x]<b.hi[y]) ++x; else ++y;
            }
        };
        for (uint32_t j=0;j<nv;++j) for (uint32_t i=0;i<nu;++i) {
            if(i+1<nu) link(i,j,i+1,j);
            if(j+1<nv) link(i,j,i,j+1);
        }
    }
    labels_.resize(total); std::vector<uint32_t> ids(total,UINT32_MAX);
    for(uint32_t i=0;i<total;++i) {
        uint32_t root=find(i);
        if(ids[root]==UINT32_MAX) {
            ids[root]=uint32_t(pieces.size()); Piece p;
            for(int k=0;k<3;++k) { p.bounds.min[k]=INFINITY; p.bounds.max[k]=-INFINITY; }
            pieces.push_back(p);
        }
        labels_[i]=ids[root];
    }
    for(uint32_t axis=0;axis<3;++axis) {
        const auto &g=*stock.grid(axis); uint32_t nu=g.grid().count[0],nv=g.grid().count[1];
        for(uint32_t j=0;j<nv;++j) for(uint32_t i=0;i<nu;++i) {
            auto r=g.view(i,j);
            for(uint32_t n=0;n<r.count;++n) {
                auto &p=pieces[labels_[offsets_[axis][size_t(j)*nu+i]+n]];
                double lo[3]{},hi[3]{}; lo[axis]=r.lo[n];hi[axis]=r.hi[n];
                lo[g.grid().u_axis()]=hi[g.grid().u_axis()]=g.ray_u(i);
                lo[g.grid().v_axis()]=hi[g.grid().v_axis()]=g.ray_v(j);
                for(int k=0;k<3;++k) { p.bounds.min[k]=std::min(p.bounds.min[k],lo[k]);p.bounds.max[k]=std::max(p.bounds.max[k],hi[k]); }
                if(axis==2) p.volume+=(r.hi[n]-r.lo[n])*l.spacing*l.spacing;
            }
        }
    }
}
bool Components::at(const double point[3],uint32_t &component) const {
    bool found=false;
    for(uint32_t axis=0;axis<3;++axis) {
        const auto &g=*stock_.grid(axis); const auto &d=g.grid();
        double u=std::round((point[d.u_axis()]-d.origin[0])/d.spacing);
        double v=std::round((point[d.v_axis()]-d.origin[1])/d.spacing);
        if(u<0 || v<0 || u>=d.count[0] || v>=d.count[1]) return false;
        uint32_t i=uint32_t(u),j=uint32_t(v); auto r=g.view(i,j);
        bool inside=false;
        for(uint32_t n=0;n<r.count;++n) if(point[axis]>=r.lo[n] && point[axis]<=r.hi[n]) {
            uint32_t id=labels_[offsets_[axis][size_t(j)*d.count[0]+i]+n];
            if(found && component!=id) return false;
            component=id; found=inside=true; break;
        }
        if(!inside) return false;
    }
    return found;
}
double Components::retain(Stock &stock,uint32_t component) const {
    std::vector<uint8_t> selected(pieces.size(),0);
    selected.at(component)=1;
    return retain_set(stock,selected);
}
double Components::retain_set(Stock &stock,const std::vector<uint8_t> &selected) const {
    double before=stock.z().volume();
    if(stock.material_source() && std::none_of(labels_.begin(),labels_.end(),[&](uint32_t id){return selected[id]!=0;})) {
        // Clearing all represented material also clears unsampled source
        // regions beyond its columns. Their old source cannot be ghost support.
        stock.source_mesh(nullptr,0,nullptr,0);
    } else if(stock.material_source() && std::any_of(labels_.begin(),labels_.end(),[&](uint32_t id){return !selected[id];})) {
        std::array<std::shared_ptr<const DexelGrid>,3> discarded;
        for(uint32_t axis=0;axis<3;++axis) {
            const auto &g=*stock.grid(axis);auto mask=std::make_shared<DexelGrid>(g.grid());
            // Most of a component's complement is unchanged parent material.
            // Keep those immutable tiles shared instead of duplicating the
            // whole parent for every simultaneously retained component.
            auto saved=g.snapshot();
            if(!mask->restore(*saved)) throw std::logic_error("Component mask lattice changed");
            std::vector<Interval> ray,removed;
            for(uint32_t j=0;j<g.grid().count[1];++j) for(uint32_t i=0;i<g.grid().count[0];++i) {
                g.read(i,j,ray);removed.clear();
                for(uint32_t n=0;n<ray.size();++n)
                    if(!selected[labels_[offsets_[axis][size_t(j)*g.grid().count[0]+i]+n]]) removed.push_back(ray[n]);
                if(removed.size()!=ray.size()) mask->write(i,j,removed);
            }
            mask->pack();discarded[axis]=std::move(mask);
        }
        // Own removed-only grids before any source mutation. They do not
        // depend on this graph or on the lifetime of the parent stock.
        stock.record_discarded(std::move(discarded));
    }
    bool changed=false;
    for(uint32_t axis=0;axis<3;++axis) {
        auto &g=*stock.grid(axis);uint32_t nu=g.grid().count[0],nv=g.grid().count[1];
        std::vector<Interval> ray,kept;
        for(uint32_t j=0;j<nv;++j) for(uint32_t i=0;i<nu;++i) {
            g.read(i,j,ray);kept.clear();
            for(uint32_t n=0;n<ray.size();++n)
                if(selected[labels_[offsets_[axis][size_t(j)*nu+i]+n]]) kept.push_back(ray[n]);
            if(kept.size()!=ray.size()) {g.write(i,j,kept);changed=true;}
        }
    }
    if(changed) {
        stock.pack();
        // X/Y-only components can disappear without changing Z intervals.
        for(uint32_t t=0;t<stock.z().tile_count();++t) stock.z().touch(t);
    }
    return before-stock.z().volume();
}
void Components::groups(WitnessBudget &budget,std::vector<uint32_t> &out) const {
    budget.take(pieces.size());
    std::vector<uint32_t> parent(pieces.size());std::iota(parent.begin(),parent.end(),0);
    uint32_t remaining=uint32_t(pieces.size());
    // One raw component is already proved connected by the interval graph.
    // With no possible new union, neither history preparation nor a scan can
    // change its group map. The same fact applies after the last proved union.
    if(remaining<=1) {budget.take(remaining);out=std::move(parent);return;}
    MaterialWitness witness(stock_,budget);
    auto root=[&](uint32_t id) {
        while(parent[id]!=id) {budget.take();parent[id]=parent[parent[id]];id=parent[id];}return id;
    };
    // Z is the represented-volume axis. Visit its positive-mass fringes
    // first so a completed proof can avoid scanning the transverse grids.
    // Traversal changes neither the candidate edges nor their witnesses;
    // successful unions still select the stable minimum raw ID.
    for(uint32_t pass=0;pass<3 && remaining>1;++pass) {
        uint32_t axis=(pass+2)%3;
        const auto &g=*stock_.grid(axis);const auto &d=g.grid();
        auto link=[&](uint32_t i,uint32_t j,uint32_t ni,uint32_t nj,uint32_t across) {
            // The outer column visit covers these constant-time rejects.
            // Empty rays cannot connect anything. Two single intervals with
            // the same raw label already belong to one component, regardless
            // of their depths; no overlap walk or witness is needed. Do not
            // generalise this to matching multi-interval label sequences:
            // their off-diagonal overlaps can still join distinct pieces.
            size_t a_index=size_t(j)*d.count[0]+i,b_index=size_t(nj)*d.count[0]+ni;
            uint32_t a_count=offsets_[axis][a_index+1]-offsets_[axis][a_index];
            uint32_t b_count=offsets_[axis][b_index+1]-offsets_[axis][b_index];
            if(!a_count || !b_count) return;
            if(a_count==1 && b_count==1 &&
                labels_[offsets_[axis][a_index]]==labels_[offsets_[axis][b_index]]) return;
            budget.take();auto a=g.view(i,j),b=g.view(ni,nj);uint32_t x=0,y=0;
            while(x<a.count && y<b.count) {
                budget.take();uint32_t first=root(labels_[offsets_[axis][size_t(j)*d.count[0]+i]+x]);
                uint32_t second=root(labels_[offsets_[axis][size_t(nj)*d.count[0]+ni]+y]);
                double low=std::max(a.lo[x],b.lo[y]),high=std::min(a.hi[x],b.hi[y]);
                if(first!=second && low<high) {
                    double midpoint=low+(high-low)/2;
                    if(midpoint>low && midpoint<high) {
                        double point[3];point[axis]=midpoint;point[d.u_axis()]=g.ray_u(i);point[d.v_axis()]=g.ray_v(j);
                        double end=across==d.u_axis()?g.ray_u(ni):g.ray_v(nj);
                        if(witness.segment(across,point,end)) {
                            parent[std::max(first,second)]=std::min(first,second);
                            if(--remaining==1) return;
                        }
                    }
                }
                if(a.hi[x]<b.hi[y]) ++x;else ++y;
            }
        };
        for(uint32_t j=0;j<d.count[1] && remaining>1;++j) for(uint32_t i=0;i<d.count[0] && remaining>1;++i) {
            budget.take();
            if(i+1<d.count[0]) link(i,j,i+1,j,d.u_axis());
            if(j+1<d.count[1] && remaining>1) link(i,j,i,j+1,d.v_axis());
        }
    }
    std::vector<uint32_t> result(pieces.size());
    for(uint32_t i=0;i<pieces.size();++i) {budget.take();result[i]=root(i);}
    out=std::move(result);
}
}
