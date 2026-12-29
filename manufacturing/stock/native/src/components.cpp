#include "components.hpp"
#include "material_domain.hpp"
#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <map>
#include <numeric>
#include <stdexcept>
#include <tuple>

namespace stockkit {
namespace {
constexpr uint32_t no_interval = UINT32_MAX;

// The Z interval active in each column of a row as the row is swept through the
// sampled heights. Linking a transverse interval joins every Z interval active in
// its columns. Two neighbouring occupied columns once joined stay joined until
// either changes, so only the pairs marked `loose` still need a join and only the
// columns marked `fresh` their shared-node flag: the graph is the one visiting
// every column would build, in words of 64 columns instead.
template<class Join>
class IntervalSweep {
    Join &join_;
    std::vector<uint8_t> &sampled_;
    std::vector<uint32_t> active_;
    std::vector<uint64_t> occupied_, loose_, fresh_; // loose: not known joined to the occupied column before it
    static uint64_t bit(uint32_t column) {return uint64_t(1)<<(column&63);}
    /** The first occupied column from `first` on, or `end`. */
    uint32_t next_occupied(uint32_t first,uint32_t end) const {
        if(first>=end) return end;
        size_t word=first>>6;uint64_t bits=occupied_[word]&(~uint64_t(0)<<(first&63));
        while(!bits) {if((++word<<6)>=end) return end;bits=occupied_[word];}
        return std::min(end,uint32_t(word<<6)+uint32_t(std::countr_zero(bits)));
    }
    /** The last occupied column before `column`, which has one. */
    uint32_t previous_occupied(uint32_t column) const {
        size_t word=column>>6;uint64_t bits=occupied_[word]&(bit(column)-1);
        while(!bits) bits=occupied_[--word];
        return uint32_t(word<<6)+63-uint32_t(std::countl_zero(bits));
    }
    /** Visits the columns of [first,end) in both sets, clearing them from `marks`. */
    template<class Visit>
    void take(std::vector<uint64_t> &marks,uint32_t first,uint32_t end,Visit visit) {
        for(size_t word=first>>6;(word<<6)<end;++word) {
            uint64_t bits=marks[word]&occupied_[word];
            if(word==first>>6) bits&=~uint64_t(0)<<(first&63);
            if(end-(word<<6)<64) bits&=bit(end)-1;
            marks[word]&=~bits;
            for(;bits;bits&=bits-1) visit(uint32_t(word<<6)+uint32_t(std::countr_zero(bits)));
        }
    }
public:
    IntervalSweep(uint32_t count,Join &join,std::vector<uint8_t> &sampled)
        :join_(join),sampled_(sampled),active_(count,no_interval),
         occupied_((size_t(count)+63)/64),loose_(occupied_.size()),fresh_(occupied_.size()) {}
    void reset() {
        std::fill(occupied_.begin(),occupied_.end(),0);
        std::fill(loose_.begin(),loose_.end(),0);std::fill(fresh_.begin(),fresh_.end(),0);
    }
    void set(uint32_t column,uint32_t interval) {
        active_[column]=interval;uint64_t mark=bit(column);size_t word=column>>6;
        if(interval==no_interval) occupied_[word]&=~mark;
        else {
            occupied_[word]|=mark;loose_[word]|=mark;
            if(sampled_[interval]) fresh_[word]&=~mark; else fresh_[word]|=mark;
        }
        uint32_t next=next_occupied(column+1,uint32_t(active_.size()));
        if(next<active_.size()) loose_[next>>6]|=bit(next);
    }
    /** Joins `source` with every interval active in [first,end); false when there is none. */
    bool link(uint32_t first,uint32_t end,uint32_t source) {
        first=next_occupied(first,end);
        if(first==end) return false;
        join_(source,active_[first]);
        take(loose_,first+1,end,[&](uint32_t column) {join_(active_[previous_occupied(column)],active_[column]);});
        take(fresh_,first,end,[&](uint32_t column) {sampled_[active_[column]]=1;});
        return true;
    }
};
// std::ceil, without a library call per interval on targets that have no rounding instruction.
double ceiling(double value) {
    if(!(std::fabs(value)<1e15)) return std::ceil(value);
    double whole=double(int64_t(value));
    return whole<value?whole+1:whole;
}
/** The first sampled height not below `z`, or above it when `upper`; the count of heights when there is none. */
uint32_t sample_bound(const Lattice &l,double z,bool upper) {
    auto before=[&](uint32_t index) {
        double point=l.origin[2]+index*l.spacing;
        return point<z || (upper && point==z);
    };
    // Division usually locates the exact grid bracket immediately. Check
    // that bracket using the original coordinate arithmetic before using
    // it; large origins and rounded-on-plane cases retain binary search.
    double position=(z-l.origin[2])/l.spacing;
    if(std::isfinite(position)) {
        double estimate=upper?-ceiling(-position)+1:ceiling(position);
        uint32_t candidate=uint32_t(std::max(0.0,std::min(estimate,double(l.count[2]))));
        if((candidate==0 || before(candidate-1)) && (candidate==l.count[2] || !before(candidate))) return candidate;
    }
    uint32_t lo=0,hi=l.count[2];
    while(lo<hi) {
        uint32_t middle=lo+(hi-lo)/2;
        if (before(middle)) lo=middle+1; else hi=middle;
    }
    return lo;
}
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
    for(uint32_t axis=0;axis<3;++axis) total+=stock.grid(axis)->interval_count();
    if(total>UINT32_MAX) throw std::length_error("too many intervals");
    const auto &l=stock.lattice();
    // Threads share every stage by rows. Nothing depends on which thread takes
    // a row: rows are numbered and joined in order afterwards.
    const unsigned sharers=stock.sharers();
    // The lattice samples each interval holds along its own axis, by raw ID.
    // They are all the graph depends on: an interval holding no sample has {0,0}.
    struct Samples {uint32_t first,end;};
    std::vector<Samples> samples(total);
    uint32_t assigned=0;
    for(uint32_t axis=0;axis<3;++axis) {
        const auto &g=*stock.grid(axis); auto &offset=offsets_[axis];
        const uint32_t nu=g.grid().count[0], nv=g.grid().count[1], along=l.count[axis];
        offset.resize(size_t(nu)*nv+1);
        std::vector<uint32_t> start(nv);
        stock.share(nv,[&](unsigned,uint32_t j) {
            uint32_t count=0;
            for(uint32_t i=0;i<nu;++i) {offset[size_t(j)*nu+i]=count;count+=g.count(i,j);}
            start[j]=count;
        });
        for(auto &row:start) {uint32_t count=row;row=assigned;assigned+=count;}
        offset.back()=assigned;
        auto held=[&](double lo,double hi) {
            if(axis==2) return Samples{sample_bound(l,lo,false),sample_bound(l,hi,true)};
            double first=(lo-l.origin[axis])/l.spacing,last=(hi-l.origin[axis])/l.spacing;
            uint32_t a=uint32_t(std::max(0.0,std::min(ceiling(first),double(along))));
            int64_t b=int64_t(std::max(-1.0,std::min(-ceiling(-last),double(along)-1)));
            return b>=int64_t(a)?Samples{a,uint32_t(b)+1}:Samples{0,0};
        };
        stock.share(nv,[&](unsigned,uint32_t j) {
            // Neighbouring rays mostly repeat the same interval.
            double lo=NAN,hi=NAN;Samples repeated{0,0};
            for(uint32_t i=0;i<nu;++i) {
                Samples *out=samples.data()+(offset[size_t(j)*nu+i]+=start[j]);
                auto ray=g.view(i,j);uint32_t previous_end=0;
                for(uint32_t n=0;n<ray.count;++n) {
                    if(ray.lo[n]!=lo || ray.hi[n]!=hi) {lo=ray.lo[n];hi=ray.hi[n];repeated=held(lo,hi);}
                    Samples own=repeated;
                    if(axis==2) { // A sample two Z intervals share belongs to the lower one.
                        own.first=std::max(own.first,previous_end);
                        previous_end=std::max(previous_end,own.end);
                        if(own.first>=own.end) own={0,0};
                    }
                    out[n]=own;
                }
            }
        });
    }
    // Raw intervals meet at lattice nodes, and every node lies in one row of
    // X rays and one of Y rays. Connect each row's intervals on their own: a
    // row's Z intervals enter and leave as it is swept through the sampled
    // heights, and each transverse interval joins those active along it.
    // `labels_` holds each interval's part of its row; a Z interval lies in a
    // row of each kind, and `across_part` is its part of the second.
    labels_.resize(total);
    const uint32_t z_first=offsets_[2].front();
    std::vector<uint32_t> across_part(total-z_first);
    std::vector<uint8_t> sampled(total, 0);
    // Each row's parts, as the least raw ID in each; the rows' first parts.
    std::array<std::vector<std::vector<uint32_t>>,2> least;
    std::array<std::vector<uint32_t>,2> base;
    struct Event {uint32_t sample,column,interval;};
    struct Sweeper {
        std::vector<Event> events, ordered;
        std::vector<size_t> next;
        std::vector<uint32_t> row,previous,raw,local,part;
        std::vector<uint8_t> row_sampled;
        uint32_t parts=0;
        uint32_t root(uint32_t id) {
            while(local[id]!=id) {local[id]=local[local[id]];id=local[id];}
            return id;
        }
        void operator()(uint32_t a,uint32_t b) {a=root(a);b=root(b);if(a!=b) local[std::max(a,b)]=std::min(a,b);}
    };
    for(uint32_t axis=0;axis<2;++axis) {
        const auto &g=*stock.grid(axis);const uint32_t nu=g.grid().count[0],nv=g.grid().count[1];
        const uint32_t across=l.count[axis];
        least[axis].resize(nu);
        std::vector<Sweeper> sweepers(sharers);
        std::vector<IntervalSweep<Sweeper>> sweeps;sweeps.reserve(sharers);
        for(auto &each:sweepers) sweeps.emplace_back(across,each,each.row_sampled);
        stock.share(nu,[&](unsigned worker,uint32_t i) {
            auto &[events,ordered,next,row,previous,raw,local,part,row_sampled,parts]=sweepers[worker];
            auto &active=sweeps[worker];
            row.clear();raw.clear();
            auto append=[&](uint32_t grid,size_t ray) {
                uint32_t id=offsets_[grid][ray],end=offsets_[grid][ray+1];
                row.push_back(end-id);
                for(;id<end;++id) {row.push_back(samples[id].first);row.push_back(samples[id].end);raw.push_back(id);}
            };
            for(uint32_t k=0;k<across;++k) append(2,axis==0?size_t(i)*l.count[0]+k:size_t(k)*l.count[0]+i);
            const size_t columns=row.size();
            for(uint32_t j=0;j<nv;++j) append(axis,size_t(j)*nu+i);
            // Rows along a straight cut hold the same samples one after another,
            // and so have the same parts.
            if(row!=previous) {
                local.resize(raw.size());std::iota(local.begin(),local.end(),0);
                row_sampled.assign(raw.size(),0);
                events.clear();size_t at=0;uint32_t id=0;
                for(uint32_t k=0;k<across;++k) for(uint32_t count=row[at++];count;--count,++id,at+=2) {
                    if(row[at]==row[at+1]) continue;
                    events.push_back({row[at],k,id});
                    if(row[at+1]<nv) events.push_back({row[at+1],k,no_interval});
                }
                // Events are emitted by increasing column and interval; the
                // shared-sample rule emits a coincident leave before the next
                // enter. Stable buckets by height preserve that total order in
                // linear time.
                next.assign(nv,0);
                for(const auto &event:events) ++next[event.sample];
                size_t through=0;
                for(auto &count:next) {size_t n=count;count=through;through+=n;}
                ordered.resize(events.size());
                for(const auto &event:events) ordered[next[event.sample]++]=event;
                active.reset();
                size_t event=0;at=columns;
                for(uint32_t j=0;j<nv;++j) {
                    // Coincident leave/enter events of a column are in that order. Only
                    // their final value is observable at this sampled height.
                    for(;event<ordered.size() && ordered[event].sample==j;++event) {
                        const auto &change=ordered[event];
                        if(event+1<ordered.size() && ordered[event+1].sample==j && ordered[event+1].column==change.column) continue;
                        active.set(change.column,change.interval);
                    }
                    for(uint32_t count=row[at++];count;--count,++id,at+=2)
                        if(row[at]<row[at+1] && active.link(row[at],row[at+1],id)) row_sampled[id]=1;
                }
                // Number the parts by first interval; a root is its part's least ID.
                part.resize(raw.size());parts=0;
                for(uint32_t n=0;n<raw.size();++n) part[n]=local[n]==n?parts++:part[sweepers[worker].root(n)];
                previous.swap(row);
            }
            auto &lowest=least[axis][i];lowest.assign(parts,UINT32_MAX);
            for(uint32_t n=0;n<raw.size();++n) {
                const uint32_t id=raw[n];
                if(row_sampled[n]) sampled[id]=1;
                lowest[part[n]]=std::min(lowest[part[n]],id);
                (axis==1 && id>=z_first?across_part[id-z_first]:labels_[id])=part[n];
            }
        });
        base[axis].reserve(nu);
        for(const auto &lowest:least[axis]) {
            base[axis].push_back(uint32_t(parent_.size()));
            for(size_t n=0;n<lowest.size();++n) parent_.push_back(uint32_t(parent_.size()));
        }
    }
    // The row a ray's intervals were numbered in: X and Y rays by U, Z rays by Y.
    auto part_base=[&](uint32_t axis,uint32_t i,uint32_t j) {return axis==2?base[0][j]:base[axis][i];};
    for(uint32_t j=0;j<l.count[1];++j) for(uint32_t i=0;i<l.count[0];++i) {
        const size_t ray=size_t(j)*l.count[0]+i;
        for(uint32_t id=offsets_[2][ray];id<offsets_[2][ray+1];++id) join(base[0][j]+labels_[id],base[1][i]+across_part[id-z_first]);
    }
    // Attach sub-cell fringes with no transverse node when neighbouring
    // intervals have the very same two boundary planes.
    // Their linear strip is connected; opposite kerf faces have opposite
    // normals and cannot pass this test. Do not infer links for unmatched
    // or curved surfaces that the lattice did not sample.
    std::vector<std::vector<std::pair<uint32_t,uint32_t>>> attached(sharers);
    for (uint32_t axis=0; axis<3; ++axis) {
        const auto &g=*stock.grid(axis); const auto &d=g.grid();
        uint32_t nu=d.count[0], nv=d.count[1];
        const auto &off=offsets_[axis];
        if (!std::memchr(sampled.data()+off.front(), 0, off.back()-off.front())) continue;
        std::vector<uint8_t> ray_mask(size_t(nu)*nv, 0);
        stock.share(nv, [&](unsigned, uint32_t j) {
            for (size_t idx=size_t(j)*nu; idx<size_t(j+1)*nu; ++idx) {
                uint8_t m=0;
                for (uint32_t id=off[idx]; id<off[idx+1]; ++id) m |= sampled[id] ? 1u : 2u;
                ray_mask[idx]=m;
            }
        });
        auto link=[&](std::vector<std::pair<uint32_t,uint32_t>> &joins, uint32_t i, uint32_t j, uint32_t ni, uint32_t nj) {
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
                    joins.push_back({part_base(axis,i,j)+labels_[a_id],part_base(axis,ni,nj)+labels_[b_id]});
                if (a.hi[x]<b.hi[y]) ++x; else ++y;
            }
        };
        stock.share(nv, [&](unsigned worker, uint32_t j) {
            for (uint32_t i=0;i<nu;++i) {
                if(i+1<nu) link(attached[worker],i,j,i+1,j);
                if(j+1<nv) link(attached[worker],i,j,i,j+1);
            }
        });
    }
    for(const auto &joins:attached) for(const auto &[a,b]:joins) join(a,b);
    // A part's parent never has the higher number, so one pass finds every
    // root. Pieces are numbered by their least raw ID.
    for(auto &part_of:parent_) part_of=parent_[part_of];
    std::vector<uint32_t> piece_of(parent_.size(),UINT32_MAX);
    for(uint32_t axis=0,node=0;axis<2;++axis) for(const auto &lowest:least[axis]) for(uint32_t id:lowest) {
        uint32_t &first=piece_of[parent_[node++]];first=std::min(first,id);
    }
    std::vector<std::pair<uint32_t,uint32_t>> roots;
    for(uint32_t node=0;node<parent_.size();++node) if(parent_[node]==node) roots.push_back({piece_of[node],node});
    std::sort(roots.begin(),roots.end());
    pieces.resize(roots.size());
    for(auto &p:pieces) for(int k=0;k<3;++k) { p.bounds.min[k]=INFINITY; p.bounds.max[k]=-INFINITY; }
    for(uint32_t n=0;n<roots.size();++n) piece_of[roots[n].second]=n;
    for(uint32_t node=0;node<parent_.size();++node) piece_of[node]=piece_of[parent_[node]];
    std::vector<uint32_t>().swap(parent_);
    std::vector<std::vector<Bounds>> widened(sharers);
    for(uint32_t axis=0;axis<3;++axis) {
        const auto &g=*stock.grid(axis); const uint32_t nu=g.grid().count[0],nv=g.grid().count[1];
        const uint32_t u=g.grid().u_axis(),v=g.grid().v_axis();
        stock.share(nv,[&](unsigned worker,uint32_t j) {
            auto &bounds=widened[worker];
            if(bounds.empty()) {
                bounds.resize(pieces.size());
                for(size_t n=0;n<pieces.size();++n) bounds[n]=pieces[n].bounds;
            }
            // Neighbouring intervals of a row are mostly of one piece: gather
            // each stretch of them before widening the piece's bounds.
            uint32_t current=UINT32_MAX,first=0,last=0;double lo=0,hi=0;
            auto finish=[&] {
                if(current==UINT32_MAX) return;
                auto widen=[&](uint32_t k,double low,double high) {
                    auto &box=bounds[current];box.min[k]=std::min(box.min[k],low);box.max[k]=std::max(box.max[k],high);
                };
                widen(axis,lo,hi);widen(u,g.ray_u(first),g.ray_u(last));widen(v,g.ray_v(j),g.ray_v(j));
            };
            for(uint32_t i=0;i<nu;++i) {
                auto r=g.view(i,j);const uint32_t from=part_base(axis,i,j);
                uint32_t *label=labels_.data()+offsets_[axis][size_t(j)*nu+i];
                for(uint32_t n=0;n<r.count;++n) {
                    label[n]=piece_of[from+label[n]];
                    if(label[n]!=current) {finish();current=label[n];first=i;lo=r.lo[n];hi=r.hi[n];}
                    else {lo=std::min(lo,r.lo[n]);hi=std::max(hi,r.hi[n]);}
                    last=i;
                }
            }
            finish();
        });
    }
    for(const auto &bounds:widened) for(size_t n=0;n<bounds.size();++n) for(int k=0;k<3;++k) {
        pieces[n].bounds.min[k]=std::min(pieces[n].bounds.min[k],bounds[n].min[k]);
        pieces[n].bounds.max[k]=std::max(pieces[n].bounds.max[k],bounds[n].max[k]);
    }
    // One sum per piece in ray order, whatever the thread count.
    const auto &z=stock.z();const uint32_t *label=labels_.data()+z_first;
    for(uint32_t j=0;j<l.count[1];++j) for(uint32_t i=0;i<l.count[0];++i) {
        auto r=z.view(i,j);
        for(uint32_t n=0;n<r.count;++n) pieces[*label++].volume+=(r.hi[n]-r.lo[n])*l.spacing*l.spacing;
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
namespace {
// How far a chord may reach, in ray spacings, how many places on a fragment it may start from, and how many of a
// neighbouring group's nearest intervals it may end on, and of one raw component of it: the faces across a kerf are often
// nearer than the edge the fragment continues. They bound the search; only the proof decides.
constexpr int chord_reach=16;
constexpr size_t chord_starts=12,chord_ends=16,component_ends=4;
// A fragment's own rays number no more than this. A body's do.
constexpr double fragment_columns=4096;
}
template<class Visit>
void Components::visit_rays(const Bounds &box,WitnessBudget &budget,Visit visit) const {
    for(uint32_t axis=0;axis<3;++axis) {
        const auto &g=*stock_.grid(axis);const auto &d=g.grid();const uint32_t world[2]={d.u_axis(),d.v_axis()};
        int64_t first[2],end[2];
        for(int k=0;k<2;++k) {
            first[k]=std::max<int64_t>(0,int64_t(std::ceil((box.min[world[k]]-d.origin[k])/d.spacing-1e-6)));
            end[k]=std::min<int64_t>(d.count[k],int64_t(std::floor((box.max[world[k]]-d.origin[k])/d.spacing+1e-6))+1);
        }
        for(int64_t j=first[1];j<end[1];++j) for(int64_t i=first[0];i<end[0];++i) {
            budget.take();const auto ray=g.view(uint32_t(i),uint32_t(j));
            const uint32_t base=offsets_[axis][size_t(j)*d.count[0]+size_t(i)];
            for(uint32_t n=0;n<ray.count;++n) {
                budget.take();
                if(ray.lo[n]>box.max[axis] || ray.hi[n]<box.min[axis]) continue;
                std::array<double,3> low,high;
                low[axis]=ray.lo[n];high[axis]=ray.hi[n];
                low[world[0]]=high[world[0]]=g.ray_u(uint32_t(i));low[world[1]]=high[world[1]]=g.ray_v(uint32_t(j));
                visit(labels_[base+n],axis,low,high);
            }
        }
    }
}
template<class Root>
std::vector<Components::Fragment> Components::fragments(WitnessBudget &budget,Root &root) const {
    std::map<uint32_t,Bounds> boxes;
    for(uint32_t id=0;id<pieces.size();++id) {
        budget.take();const auto &bounds=pieces[id].bounds;
        const auto [entry,added]=boxes.try_emplace(root(id),bounds);
        if(!added) for(int k=0;k<3;++k) {
            entry->second.min[k]=std::min(entry->second.min[k],bounds.min[k]);
            entry->second.max[k]=std::max(entry->second.max[k],bounds.max[k]);
        }
    }
    std::vector<Fragment> found;
    const double spacing=stock_.lattice().spacing;
    for(const auto &[id,box]:boxes) {
        double count[3];for(int k=0;k<3;++k) count[k]=(box.max[k]-box.min[k])/spacing+1;
        if(count[0]*count[1]+count[1]*count[2]+count[2]*count[0]>fragment_columns) continue;
        Fragment fragment{id,{}};
        visit_rays(box,budget,[&](uint32_t raw,uint32_t axis,const auto &low,const auto &high) {
            if(root(raw)!=id) return;
            auto middle=low;middle[axis]+=(high[axis]-low[axis])/2;fragment.starts.push_back(middle);
        });
        std::sort(fragment.starts.begin(),fragment.starts.end());
        if(fragment.starts.size()>chord_starts) {
            for(size_t n=0;n<chord_starts;++n) fragment.starts[n]=fragment.starts[n*(fragment.starts.size()-1)/(chord_starts-1)];
            fragment.starts.resize(chord_starts);
        }
        found.push_back(std::move(fragment));
    }
    return found;
}
template<class Root>
void Components::chords_from(const Fragment &fragment,WitnessBudget &budget,Root &root,std::vector<Chord> &chords) const {
    const double reach=chord_reach*stock_.lattice().spacing;
    for(const auto &start:fragment.starts) {
        Bounds box;for(int k=0;k<3;++k) {box.min[k]=start[k]-reach;box.max[k]=start[k]+reach;}
        struct End { uint32_t raw; Chord chord; };
        std::map<uint32_t,std::vector<End>> nearest;
        visit_rays(box,budget,[&](uint32_t raw,uint32_t axis,const auto &low,const auto &high) {
            const uint32_t other=root(raw);
            if(other==fragment.group) return;
            // A little inside the interval: its ends are on the surface.
            const double inset=std::min(stock_.lattice().spacing/4,(high[axis]-low[axis])/4);
            Chord chord{0,fragment.group,other,start,low};
            chord.to[axis]=std::clamp(start[axis],low[axis]+inset,high[axis]-inset);
            chord.length=std::hypot(chord.to[0]-start[0],chord.to[1]-start[1],chord.to[2]-start[2]);
            if(chord.length>reach) return;
            auto &kept=nearest[other];
            const auto place=std::upper_bound(kept.begin(),kept.end(),chord.length,
                [](double length,const End &end) {return length<end.chord.length;});
            const auto same=[&](const End &end) {return end.raw==raw;};
            if(size_t(place-kept.begin())>=chord_ends || std::count_if(kept.begin(),place,same)>=int(component_ends)) return;
            const auto at=kept.insert(place,{raw,chord});
            // The farthest of this component gives way first, then the farthest of all.
            if(std::count_if(kept.begin(),kept.end(),same)>int(component_ends))
                kept.erase(std::find_if(kept.rbegin(),std::make_reverse_iterator(at),same).base()-1);
            else if(kept.size()>chord_ends) kept.pop_back();
        });
        for(const auto &[other,kept]:nearest) for(const auto &end:kept) chords.push_back(end.chord);
    }
}
void Components::groups(WitnessBudget &budget,std::vector<uint32_t> &out) const {
    // A cut can add history without changing this graph, so compare both.
    if(!grouped_.groups.empty() && grouped_.source==stock_.material_source() && grouped_.trace==stock_.material_trace()) {
        budget.take(grouped_.work);out=grouped_.groups;return;
    }
    const uint32_t before=budget.used;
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
        // Only overlapping intervals of two raw pieces can need a proof, and
        // almost no pair of neighbouring rays has any. Collect those pairs, and
        // the work of ruling the others out, before the ordered proofs.
        struct Pair {uint32_t i;bool along_v;uint64_t work_before;};
        struct Row {std::vector<Pair> pairs;uint64_t ruled_out=0;};
        std::vector<Row> rows(d.count[1]);
        const uint32_t *ids=labels_.data();const auto &offset=offsets_[axis];
        auto survey=[&](uint32_t i,uint32_t j,uint32_t ni,uint32_t nj,Row &row) {
            // Empty rays cannot connect anything. Two single intervals with
            // the same raw label already belong to one component, regardless
            // of their depths. Do not generalise this to matching
            // multi-interval label sequences: their off-diagonal overlaps can
            // still join distinct pieces.
            size_t a_index=size_t(j)*d.count[0]+i,b_index=size_t(nj)*d.count[0]+ni;
            uint32_t a_first=offset[a_index],a_count=offset[a_index+1]-a_first;
            uint32_t b_first=offset[b_index],b_count=offset[b_index+1]-b_first;
            if(!a_count || !b_count) return;
            if(a_count==1 && b_count==1 && ids[a_first]==ids[b_first]) return;
            auto a=g.view(i,j),b=g.view(ni,nj);uint32_t x=0,y=0;uint64_t work=1;
            while(x<a.count && y<b.count) {
                ++work;
                if(ids[a_first+x]!=ids[b_first+y] && std::max(a.lo[x],b.lo[y])<std::min(a.hi[x],b.hi[y])) {
                    row.pairs.push_back({i,nj!=j,uint64_t(i)+1+row.ruled_out});return;
                }
                if(a.hi[x]<b.hi[y]) ++x;else ++y;
            }
            row.ruled_out+=work;
        };
        stock_.share(d.count[1],[&](unsigned,uint32_t j) {
            for(uint32_t i=0;i<d.count[0];++i) {
                if(i+1<d.count[0]) survey(i,j,i+1,j,rows[j]);
                if(j+1<d.count[1]) survey(i,j,i,j+1,rows[j]);
            }
        });
        auto link=[&](uint32_t i,uint32_t j,uint32_t ni,uint32_t nj,uint32_t across) {
            budget.take();auto a=g.view(i,j),b=g.view(ni,nj);uint32_t x=0,y=0;
            while(x<a.count && y<b.count) {
                budget.take();uint32_t first=root(ids[offset[size_t(j)*d.count[0]+i]+x]);
                uint32_t second=root(ids[offset[size_t(nj)*d.count[0]+ni]+y]);
                double low=std::max(a.lo[x],b.lo[y]),high=std::min(a.hi[x],b.hi[y]);
                if(first!=second && low<high) {
                    double midpoint=low+(high-low)/2;
                    if(midpoint>low && midpoint<high) {
                        double point[3];point[axis]=midpoint;point[d.u_axis()]=g.ray_u(i);point[d.v_axis()]=g.ray_v(j);
                        double end=across==d.u_axis()?g.ray_u(ni):g.ray_v(nj);
                        if(witness.remembered_segment(across,point,end)) {
                            parent[std::max(first,second)]=std::min(first,second);
                            if(--remaining==1) return;
                        }
                    }
                }
                if(a.hi[x]<b.hi[y]) ++x;else ++y;
            }
        };
        for(uint32_t j=0;j<d.count[1] && remaining>1;++j) {
            uint64_t charged=0;
            for(const auto &pair:rows[j].pairs) {
                if(remaining<=1) break;
                budget.take(pair.work_before-charged);charged=pair.work_before;
                if(pair.along_v) link(pair.i,j,pair.i,j+1,d.v_axis());
                else link(pair.i,j,pair.i+1,j,d.u_axis());
            }
            if(remaining>1) budget.take(d.count[0]+rows[j].ruled_out-charged);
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
    if(remaining>1) {
        // A cut that tapers to an edge leaves fragments along it, each where the edge crosses a line of rays, and the
        // edge between them unsampled. Straight chords along the edge, shortest first, prove what still joins them.
        std::vector<Chord> chords;
        for(const auto &fragment:fragments(budget,root)) chords_from(fragment,budget,root,chords);
        std::sort(chords.begin(),chords.end(),[](const Chord &a,const Chord &b) {
            return std::tie(a.length,a.first,a.second,a.from,a.to)<std::tie(b.length,b.first,b.second,b.from,b.to);
        });
        for(const auto &chord:chords) {
            const uint32_t first=root(chord.first),second=root(chord.second);
            if(first==second || !witness.chord(chord.from.data(),chord.to.data())) continue;
            parent[std::max(first,second)]=std::min(first,second);
            if(--remaining<=1) break;
        }
    }
    std::vector<uint32_t> result(pieces.size());
    for(uint32_t i=0;i<pieces.size();++i) {budget.take();result[i]=root(i);}
    witness.publish();
    grouped_={stock_.material_source(),stock_.material_trace(),result,budget.used-before};
    out=std::move(result);
}
}
