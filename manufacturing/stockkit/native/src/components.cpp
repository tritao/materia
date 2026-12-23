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
    void reset() { std::fill(tree_.begin(), tree_.end(), Node{}); }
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
    std::vector<Event> events, ordered;
    std::vector<size_t> next;
    for(uint32_t axis=0;axis<2;++axis) {
        const auto &g=*stock.grid(axis);uint32_t nu=g.grid().count[0],nv=g.grid().count[1];
        uint32_t across=l.count[axis];
        IntervalSweep<decltype(root),decltype(unite)> active(across,root,unite,sampled);
        for(uint32_t i=0;i<nu;++i) {
            events.clear();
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
            next.assign(nv,0);
            for(const auto &event:events) ++next[event.sample];
            size_t through=0;
            for(auto &count:next) {size_t n=count;count=through;through+=n;}
            ordered.resize(events.size());
            for(const auto &event:events) ordered[next[event.sample]++]=event;
            events.swap(ordered);
            active.reset();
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
        const auto &off=offsets_[axis];
        bool any_unsampled=false;
        for (uint32_t id=off.front(); id<off.back(); ++id) {
            if (!sampled[id]) { any_unsampled=true; break; }
        }
        if (!any_unsampled) continue;
        std::vector<uint8_t> ray_mask(size_t(nu)*nv, 0);
        for (size_t idx=0; idx<size_t(nu)*nv; ++idx) {
            uint8_t m=0;
            for (uint32_t id=off[idx]; id<off[idx+1]; ++id) {
                m |= sampled[id] ? 1u : 2u;
                if (m==3u) break;
            }
            ray_mask[idx]=m;
        }
        auto link=[&](uint32_t i, uint32_t j, uint32_t ni, uint32_t nj) {
            size_t a_idx=size_t(j)*nu+i, b_idx=size_t(nj)*nu+ni;
            if (((ray_mask[a_idx] | ray_mask[b_idx]) != 3u) || !ray_mask[a_idx] || !ray_mask[b_idx]) return;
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
                uint32_t a_id=off[a_idx]+x;
                uint32_t b_id=off[b_idx]+y;
                if (sampled[a_id]!=sampled[b_id] &&
                    std::min(a.hi[x],b.hi[y])>std::max(a.lo[x],b.lo[y]) &&
                    plane(x,y,false) && plane(x,y,true))
                    join(a_id,b_id);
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
    // Second pass for small still-disconnected features (e.g. sharp sloped or
    // cambered airfoil edges) whose intervals on adjacent rays miss axial
    // overlap or exit a narrow wedge on a single axis-aligned hop. Every
    // staircase step is certified by the same MaterialWitness.
    if(remaining>1) {
        std::vector<uint32_t> group_count(pieces.size(),0);
        for(uint32_t id:labels_) group_count[root(id)]++;
        bool has_small=false;
        for(uint32_t i=0;i<pieces.size();++i) if(group_count[i]>0 && group_count[i]<=64) {has_small=true;break;}
        if(has_small) {
            auto try_staircase=[&](uint32_t axis,uint32_t across,uint32_t other,
                    double a0,double a1,double u0,double u1,double v) -> bool {
                double endp[3];endp[axis]=a1;endp[across]=u1;endp[other]=v;
                if(!witness.segment(axis,endp,endp[axis])) return false;
                double mid[3];mid[axis]=a0+(a1-a0)/2;mid[across]=u0+(u1-u0)/2;mid[other]=v;
                if(!witness.segment(axis,mid,mid[axis])) return false;
                for(uint32_t steps:{1u,4u,16u,64u}) {
                    for(int order=0;order<2;++order) {
                        bool ok=true;
                        double cur_a=a0,cur_u=u0;
                        for(uint32_t s=1;s<=steps && ok;++s) {
                            double frac=double(s)/double(steps);
                            double next_a=s==steps?a1:a0+(a1-a0)*frac;
                            double next_u=s==steps?u1:u0+(u1-u0)*frac;
                            double p[3];p[other]=v;
                            if(order==0) {
                                p[axis]=cur_a;p[across]=cur_u;
                                if(next_u!=cur_u && !witness.segment(across,p,next_u)) {ok=false;break;}
                                cur_u=next_u;
                                p[axis]=cur_a;p[across]=cur_u;
                                if(next_a!=cur_a && !witness.segment(axis,p,next_a)) {ok=false;break;}
                                cur_a=next_a;
                            } else {
                                p[axis]=cur_a;p[across]=cur_u;
                                if(next_a!=cur_a && !witness.segment(axis,p,next_a)) {ok=false;break;}
                                cur_a=next_a;
                                p[axis]=cur_a;p[across]=cur_u;
                                if(next_u!=cur_u && !witness.segment(across,p,next_u)) {ok=false;break;}
                                cur_u=next_u;
                            }
                        }
                        if(ok) return true;
                    }
                }
                return false;
            };
            auto try_staircase_3d=[&](const double p0[3],const double p1[3]) -> bool {
                if(!witness.segment(2,p1,p1[2])) return false;
                double mid[3]{(p0[0]+p1[0])/2,(p0[1]+p1[1])/2,(p0[2]+p1[2])/2};
                if(!witness.segment(2,mid,mid[2])) return false;
                for(uint32_t steps:{1u,4u,16u,64u}) {
                    for(int perm=0;perm<2;++perm) {
                        bool ok=true;
                        double cur[3]{p0[0],p0[1],p0[2]};
                        const uint32_t ord[2][3]={{0,1,2},{2,1,0}};
                        for(uint32_t s=1;s<=steps && ok;++s) {
                            double frac=double(s)/double(steps);
                            double nxt[3]{s==steps?p1[0]:p0[0]+(p1[0]-p0[0])*frac,
                                s==steps?p1[1]:p0[1]+(p1[1]-p0[1])*frac,
                                s==steps?p1[2]:p0[2]+(p1[2]-p0[2])*frac};
                            for(int c=0;c<3 && ok;++c) {
                                uint32_t ax=ord[perm][c];
                                if(nxt[ax]!=cur[ax] && !witness.segment(ax,cur,nxt[ax])) ok=false;
                                cur[ax]=nxt[ax];
                            }
                        }
                        if(ok) return true;
                    }
                }
                return false;
            };
            auto try_adaptive_path=[&](const double p0[3],const double p1[3]) -> bool {
                if(!witness.segment(2,p1,p1[2])) return false;
                double cur[3]{p0[0],p0[1],p0[2]};
                for(int iter=0;iter<80;++iter) {
                    bool done=true;
                    for(int k=0;k<3;++k) if(cur[k]!=p1[k]) {done=false;break;}
                    if(done) return true;
                    // Try greedy direct completion on remaining axes (both orders).
                    bool progressed=false;
                    for(int k=0;k<3;++k) {
                        uint32_t ax=uint32_t((iter+k)%3);
                        double rem=p1[ax]-cur[ax];
                        if(rem==0.0) continue;
                        if(witness.segment(ax,cur,p1[ax])) {
                            cur[ax]=p1[ax];
                            progressed=true;
                            continue;
                        }
                        // Find the largest safe advance along `ax` (halving down to sub-nanometer)
                        // and move halfway into that certified span to stay centered in narrow wedges.
                        double f=0.5;
                        while(std::fabs(rem*f)>1e-10) {
                            double nxt=cur[ax]+rem*f;
                            if(witness.segment(ax,cur,nxt)) {
                                // Refine one step outward, then take 0.5 of the certified reach
                                // to avoid hugging the cut boundary on the next perpendicular move.
                                double safe=nxt;
                                double further=cur[ax]+rem*std::min(1.0,f*1.5);
                                if(further!=nxt && witness.segment(ax,cur,further)) safe=further;
                                double move=cur[ax]+(safe-cur[ax])*0.5;
                                if(move!=cur[ax] && witness.segment(ax,cur,move)) {
                                    cur[ax]=move;
                                    progressed=true;
                                }
                                break;
                            }
                            f*=0.5;
                        }
                    }
                    if(!progressed) return false;
                }
                return cur[0]==p1[0] && cur[1]==p1[1] && cur[2]==p1[2];
            };
            for(uint32_t pass=0;pass<3 && remaining>1;++pass) {
                uint32_t axis=(pass+2)%3;
                const auto &g=*stock_.grid(axis);const auto &d=g.grid();
                const double h=d.spacing;
                const uint32_t nu=d.count[0],nv=d.count[1];
                for(uint32_t j=0;j<nv && remaining>1;++j)
                for(uint32_t i=0;i<nu && remaining>1;++i) {
                    size_t a_index=size_t(j)*nu+i;
                    uint32_t a_beg=offsets_[axis][a_index],a_end=offsets_[axis][a_index+1];
                    if(a_beg==a_end) continue;
                    bool cell_small=false;
                    for(uint32_t o=a_beg;o<a_end;++o) if(group_count[root(labels_[o])]<=64) {cell_small=true;break;}
                    if(!cell_small) continue;
                    auto a=g.view(i,j);
                    const int dirs[8][2]={{-1,0},{1,0},{0,-1},{0,1},{-1,-1},{-1,1},{1,-1},{1,1}};
                    for(uint32_t x=0;x<a.count && remaining>1;++x) {
                        uint32_t first=root(labels_[a_beg+x]);
                        if(group_count[first]>64) continue;
                        double a_mid=a.lo[x]+(a.hi[x]-a.lo[x])/2;
                        double p0[3];p0[axis]=a_mid;p0[d.u_axis()]=g.ray_u(i);p0[d.v_axis()]=g.ray_v(j);
                        bool merged=false;
                        // For short intervals (where target_a == a_mid), a
                        // staircase starting at p0 can only succeed if p0
                        // itself is certified material; otherwise check
                        // interior quarter-points before falling back to Pass 3.
                        const bool p0_short = (a.hi[x] - a.lo[x] <= h);
                        bool p0_certified = witness.segment(axis, p0, p0[axis]);
                        if (!p0_certified && a.hi[x] - a.lo[x] > 1e-12) {
                            for (double frac : {0.25, 0.75}) {
                                double cand = a.lo[x] + (a.hi[x] - a.lo[x]) * frac;
                                p0[axis] = cand;
                                if (witness.segment(axis, p0, p0[axis])) {
                                    a_mid = cand;
                                    p0_certified = true;
                                    break;
                                }
                            }
                            if (!p0_certified) p0[axis] = a_mid;
                        }
                        const bool try_pass2 = p0_certified || !p0_short;
                        for(int dir=0;try_pass2 && dir<8 && remaining>1 && !merged;++dir) {
                            int ni=int(i)+dirs[dir][0],nj=int(j)+dirs[dir][1];
                            if(ni<0 || nj<0 || ni>=int(nu) || nj>=int(nv)) continue;
                            size_t b_index=size_t(nj)*nu+uint32_t(ni);
                            uint32_t b_beg=offsets_[axis][b_index],b_end=offsets_[axis][b_index+1];
                            if(b_beg==b_end) continue;
                            auto b=g.view(uint32_t(ni),uint32_t(nj));
                            bool ortho=(dirs[dir][0]==0 || dirs[dir][1]==0);
                            uint32_t across=dirs[dir][0]!=0?d.u_axis():d.v_axis();
                            uint32_t other=dirs[dir][0]!=0?d.v_axis():d.u_axis();
                            double u0=dirs[dir][0]!=0?g.ray_u(i):g.ray_v(j);
                            double u1=dirs[dir][0]!=0?g.ray_u(uint32_t(ni)):g.ray_v(uint32_t(nj));
                            double v=dirs[dir][0]!=0?g.ray_v(j):g.ray_u(i);
                            for(uint32_t k=0;k<b.count && remaining>1;++k) {
                                first=root(labels_[a_beg+x]);
                                uint32_t second=root(labels_[b_beg+k]);
                                if(first==second) continue;
                                double gap=std::max(b.lo[k]-a.hi[x],a.lo[x]-b.hi[k]);
                                if(gap>h) continue;
                                double b_mid=b.lo[k]+(b.hi[k]-b.lo[k])/2;
                                double target_a=a_mid;
                                if(a.hi[x]-a.lo[x]>h)
                                    target_a=b_mid<a.lo[x]?a.lo[x]+h/4:b_mid>a.hi[x]?a.hi[x]-h/4:b_mid;
                                bool connected=false;
                                for(double inset:{h/16,h/4}) {
                                    double target_b=b_mid;
                                    if(b.hi[k]-b.lo[k]>2*inset)
                                        target_b=a_mid<b.lo[k]?b.lo[k]+inset:a_mid>b.hi[k]?b.hi[k]-inset:a_mid;
                                    if(ortho) {
                                        if(try_staircase(axis,across,other,target_a,target_b,u0,u1,v)) {connected=true;break;}
                                        if(p0_certified && a.hi[x]-a.lo[x]<h/8) {
                                            double pa[3]{p0[0],p0[1],p0[2]},pb[3];
                                            pa[axis]=target_a;
                                            pb[axis]=target_b;pb[across]=u1;pb[other]=v;
                                            if(try_adaptive_path(pa,pb)) {connected=true;break;}
                                        }
                                    } else {
                                        double pa[3]{p0[0],p0[1],p0[2]},pb[3];
                                        pa[axis]=target_a;
                                        pb[axis]=target_b;pb[d.u_axis()]=g.ray_u(uint32_t(ni));pb[d.v_axis()]=g.ray_v(uint32_t(nj));
                                        if(try_staircase_3d(pa,pb) || (p0_certified && a.hi[x]-a.lo[x]<h/8 && try_adaptive_path(pa,pb))) {connected=true;break;}
                                    }
                                }
                                if(connected) {
                                    uint32_t lo_r=std::min(first,second),hi_r=std::max(first,second);
                                    parent[hi_r]=lo_r;
                                    group_count[lo_r]+=group_count[hi_r];
                                    group_count[hi_r]=0;
                                    --remaining;
                                    merged=true;
                                    break;
                                }
                            }
                        }
                        if(merged || remaining<=1) continue;
                        // For small transverse (X/Y) fringes, also check the nearest Z-ray
                        // columns (within half a grid cell in X/Y) via certified 3D staircase.
                        if(p0_certified && axis!=2) {
                            const auto &zg=*stock_.grid(2);const auto &zd=zg.grid();
                            const auto &l=stock_.lattice();
                            int ix0=int(std::round((p0[0]-l.origin[0])/l.spacing));
                            int iy0=int(std::round((p0[1]-l.origin[1])/l.spacing));
                            for(int dx=-1;dx<=1 && !merged && remaining>1;++dx)
                            for(int dy=-1;dy<=1 && !merged && remaining>1;++dy) {
                                int ix=ix0+dx,iy=iy0+dy;
                                if(ix<0 || iy<0 || ix>=int(zd.count[0]) || iy>=int(zd.count[1])) continue;
                                size_t zb_index=size_t(iy)*zd.count[0]+uint32_t(ix);
                                uint32_t zb_beg=offsets_[2][zb_index],zb_end=offsets_[2][zb_index+1];
                                if(zb_beg==zb_end) continue;
                                auto zb=zg.view(uint32_t(ix),uint32_t(iy));
                                for(uint32_t k=0;k<zb.count && !merged;++k) {
                                    first=root(labels_[a_beg+x]);
                                    uint32_t second=root(labels_[zb_beg+k]);
                                    if(first==second) continue;
                                    double gap=std::max(zb.lo[k]-p0[2],p0[2]-zb.hi[k]);
                                    if(gap>2*h) continue;
                                    double z_mid=zb.lo[k]+(zb.hi[k]-zb.lo[k])/2;
                                    for(double inset:{h/16,h/4}) {
                                        double tz=z_mid;
                                        if(zb.hi[k]-zb.lo[k]>2*inset)
                                            tz=p0[2]<zb.lo[k]?zb.lo[k]+inset:p0[2]>zb.hi[k]?zb.hi[k]-inset:p0[2];
                                        double pb[3]{zg.ray_u(uint32_t(ix)),zg.ray_v(uint32_t(iy)),tz};
                                        if(try_staircase_3d(p0,pb) || (a.hi[x]-a.lo[x]<h/8 && try_adaptive_path(p0,pb))) {
                                            uint32_t lo_r=std::min(first,second),hi_r=std::max(first,second);
                                            parent[hi_r]=lo_r;
                                            group_count[lo_r]+=group_count[hi_r];
                                            group_count[hi_r]=0;
                                            --remaining;
                                            merged=true;
                                            break;
                                        }
                                    }
                                }
                            }
                        }
                        if(merged || remaining<=1) continue;
                        // Pass 3: if this small interval's midpoint survived Stock::cut ONLY
                        // due to a sweep's conservative witness inflation skin (outside the
                        // exact triangulated sweep but inside the inflated witness envelope),
                        // check if stepping out of that skin (<= ghost margin) enters
                        // certified material leading to a UNIQUE adjacent group. Never merges
                        // if two distinct groups are reachable (cannot bridge any kerf).
                        double ghost = !p0_certified ? witness.chordal_ghost_margin(p0, axis) : 0.0;
                        if(ghost>0.0) {
                            uint32_t unique_target=no_interval;
                            bool ambiguous=false;
                            auto record_candidate=[&](uint32_t second) {
                                if(second==first || second==unique_target) return;
                                if(unique_target==no_interval) unique_target=second;
                                else ambiguous=true;
                            };
                            auto try_ghost_3d=[&](const double pb[3]) -> bool {
                                double dx=pb[0]-p0[0],dy=pb[1]-p0[1],dz=pb[2]-p0[2];
                                double dist=std::sqrt(dx*dx+dy*dy+dz*dz);
                                if(!(dist>0.0)) return false;
                                double step=std::min(dist*0.5,ghost);
                                double ps[3]{p0[0]+dx*(step/dist),p0[1]+dy*(step/dist),p0[2]+dz*(step/dist)};
                                if(!witness.segment(axis,ps,ps[axis])) return false;
                                return try_staircase_3d(ps,pb);
                            };
                            for(int dir=0;dir<8 && !ambiguous;++dir) {
                                int ni=int(i)+dirs[dir][0],nj=int(j)+dirs[dir][1];
                                if(ni<0 || nj<0 || ni>=int(nu) || nj>=int(nv)) continue;
                                size_t b_index=size_t(nj)*nu+uint32_t(ni);
                                uint32_t b_beg=offsets_[axis][b_index],b_end=offsets_[axis][b_index+1];
                                if(b_beg==b_end) continue;
                                auto b=g.view(uint32_t(ni),uint32_t(nj));
                                bool ortho=(dirs[dir][0]==0 || dirs[dir][1]==0);
                                uint32_t across=dirs[dir][0]!=0?d.u_axis():d.v_axis();
                                uint32_t other=dirs[dir][0]!=0?d.v_axis():d.u_axis();
                                double u0=dirs[dir][0]!=0?g.ray_u(i):g.ray_v(j);
                                double u1=dirs[dir][0]!=0?g.ray_u(uint32_t(ni)):g.ray_v(uint32_t(nj));
                                double v=dirs[dir][0]!=0?g.ray_v(j):g.ray_u(i);
                                double step=std::min(std::fabs(u1-u0)*0.5,ghost);
                                double u_start=u0+(u1>u0?step:-step);
                                for(uint32_t k=0;k<b.count && !ambiguous;++k) {
                                    uint32_t second=root(labels_[b_beg+k]);
                                    if(second==first || second==unique_target) continue;
                                    double low=std::max(a.lo[x],b.lo[k]),high=std::min(a.hi[x],b.hi[k]);
                                    bool ok=false;
                                    if(ortho && low<high) {
                                        double mid_ax=low+(high-low)/2;
                                        double ps[3];ps[axis]=mid_ax;ps[across]=u_start;ps[other]=v;
                                        if(witness.segment(across,ps,u1)) ok=true;
                                    }
                                    if(!ok) {
                                        double gap=std::max(b.lo[k]-a.hi[x],a.lo[x]-b.hi[k]);
                                        if(gap<=h) {
                                            double b_mid=b.lo[k]+(b.hi[k]-b.lo[k])/2;
                                            double target_b=b.hi[k]-b.lo[k]>h/2
                                                ? (a_mid<b.lo[k]?b.lo[k]+h/4:a_mid>b.hi[k]?b.hi[k]-h/4:a_mid) : b_mid;
                                            if(ortho) {
                                                if(try_staircase(axis,across,other,a_mid,target_b,u_start,u1,v)) ok=true;
                                            } else {
                                                double pb[3];
                                                pb[axis]=target_b;pb[d.u_axis()]=g.ray_u(uint32_t(ni));pb[d.v_axis()]=g.ray_v(uint32_t(nj));
                                                if(try_ghost_3d(pb)) ok=true;
                                            }
                                        }
                                    }
                                    if(ok) record_candidate(second);
                                }
                            }
                            if(axis!=2 && !ambiguous) {
                                const auto &zg=*stock_.grid(2);const auto &zd=zg.grid();
                                const auto &l=stock_.lattice();
                                int ix0=int(std::round((p0[0]-l.origin[0])/l.spacing));
                                int iy0=int(std::round((p0[1]-l.origin[1])/l.spacing));
                                for(int dx=-1;dx<=1 && !ambiguous;++dx)
                                for(int dy=-1;dy<=1 && !ambiguous;++dy) {
                                    int ix=ix0+dx,iy=iy0+dy;
                                    if(ix<0 || iy<0 || ix>=int(zd.count[0]) || iy>=int(zd.count[1])) continue;
                                    size_t zb_index=size_t(iy)*zd.count[0]+uint32_t(ix);
                                    uint32_t zb_beg=offsets_[2][zb_index],zb_end=offsets_[2][zb_index+1];
                                    if(zb_beg==zb_end) continue;
                                    auto zb=zg.view(uint32_t(ix),uint32_t(iy));
                                    for(uint32_t k=0;k<zb.count && !ambiguous;++k) {
                                        uint32_t second=root(labels_[zb_beg+k]);
                                        if(second==first || second==unique_target) continue;
                                        double gap=std::max(zb.lo[k]-p0[2],p0[2]-zb.hi[k]);
                                        if(gap>2*h) continue;
                                        double z_mid=zb.lo[k]+(zb.hi[k]-zb.lo[k])/2;
                                        for(double inset:{h/16,h/4}) {
                                            double tz=z_mid;
                                            if(zb.hi[k]-zb.lo[k]>2*inset)
                                                tz=p0[2]<zb.lo[k]?zb.lo[k]+inset:p0[2]>zb.hi[k]?zb.hi[k]-inset:p0[2];
                                            double pb[3]{zg.ray_u(uint32_t(ix)),zg.ray_v(uint32_t(iy)),tz};
                                            if(try_ghost_3d(pb)) {record_candidate(second);break;}
                                        }
                                    }
                                }
                            }
                            if(!ambiguous && unique_target!=no_interval) {
                                first=root(labels_[a_beg+x]);
                                unique_target=root(unique_target);
                                if(first!=unique_target) {
                                    uint32_t lo_r=std::min(first,unique_target),hi_r=std::max(first,unique_target);
                                    parent[hi_r]=lo_r;
                                    group_count[lo_r]+=group_count[hi_r];
                                    group_count[hi_r]=0;
                                    --remaining;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    std::vector<uint32_t> result(pieces.size());
    for(uint32_t i=0;i<pieces.size();++i) {budget.take();result[i]=root(i);}
    out=std::move(result);
}
}
