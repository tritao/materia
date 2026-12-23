#pragma once
#include "stock.hpp"
#include <cmath>
#include <tuple>

namespace stockkit {
struct MaterialBox { double min[3], max[3]; };

/** Enclosing rectangular partition of the Z-column model. Only Z endpoints
    may grow, by at most expansion; no transverse hole or small axial gap is
    filled. Face windows keep the bound for every original column, independent
    of a quantization grid's phase. */
inline bool material_boxes(const Stock &stock,double expansion,uint32_t max_boxes,
        uint32_t budget,uint32_t &work,double &axial_margin,std::vector<MaterialBox> &result) {
    work=0;axial_margin=0;result.clear();
    auto consume=[&]() {if(work==budget) return false;++work;return true;};
    struct Range {
        uint32_t i0,i1,j0,j1,parts,slot;
        double lo,hi,lo_floor,hi_ceiling,highest_lo,lowest_hi;
    };
    // Rounded subtraction/addition must never enlarge a face's allowance.
    auto allowance=[](double value,double amount,bool upper) {
        double bound=upper?value+amount:value-amount;
        if(!std::isfinite(bound)) return value;
        auto error=[&]() {return upper?bound-value:value-bound;};
        if(error()>amount) bound=std::nextafter(bound,value);
        return error()>=0 && error()<=amount ? bound : value;
    };
    auto combine=[](Range &next,const Range &prior) {
        double lo=std::min(next.lo,prior.lo),hi=std::max(next.hi,prior.hi);
        double floor=std::max(next.lo_floor,prior.lo_floor),ceiling=std::min(next.hi_ceiling,prior.hi_ceiling);
        double highest=std::max(next.highest_lo,prior.highest_lo),lowest=std::min(next.lowest_hi,prior.lowest_hi);
        // One common material station also prevents joining disjoint depths
        // merely because a large requested allowance could span both.
        if(lo<floor || hi>ceiling || highest>=lowest) return false;
        next.lo=lo;next.hi=hi;next.lo_floor=floor;next.hi_ceiling=ceiling;
        next.highest_lo=highest;next.lowest_hi=lowest;return true;
    };
    std::vector<Range> active,current,strips;
    const auto &rays=stock.z();const auto &grid=rays.grid();
    auto key=[](const Range &a) {return std::tie(a.i0,a.parts,a.slot);};
    for(uint32_t j=0;j<grid.count[1];++j) {
        if(!consume()) return false;
        current.clear();size_t previous=0;
        for(uint32_t i=0;i<grid.count[0];++i) {
            if(!consume()) return false;
            const auto ray=rays.view(i,j);
            for(uint32_t n=0;n<ray.count;++n) {
                if(!consume()) return false;
                // Reserve half of each original gap: either neighbouring
                // face receives at most a quarter, under the caller's axial
                // allowance. Small gaps remain open without requiring every
                // varying face to become its own collision primitive.
                double below=n>0 ? std::min(expansion,(ray.lo[n]-ray.hi[n-1])/4) : expansion;
                double above=n+1<ray.count ? std::min(expansion,(ray.lo[n+1]-ray.hi[n])/4) : expansion;
                Range next{i,i+1,j,j+1,ray.count,n,ray.lo[n],ray.hi[n],
                    allowance(ray.lo[n],below,false),allowance(ray.hi[n],above,true),ray.lo[n],ray.hi[n]};
                while(previous<active.size() && key(active[previous])<key(next)) {
                    if(!consume()) return false;
                    strips.push_back(active[previous++]);
                }
                if(previous<active.size() && key(active[previous])==key(next)) {
                    if(!consume()) return false;
                    const auto &prior=active[previous++];
                    if(combine(next,prior)) next.j0=prior.j0;else strips.push_back(prior);
                }
                current.push_back(next);
            }
        }
        while(previous<active.size()) {
            if(!consume()) return false;
            strips.push_back(active[previous++]);
        }
        active.swap(current);
    }
    for(const auto &range:active) {if(!consume()) return false;strips.push_back(range);}
    struct Exhausted {};
    try {
        std::sort(strips.begin(),strips.end(),[&](const Range &a,const Range &b) {
            if(!consume()) throw Exhausted{};
            return std::tie(a.j0,a.j1,a.parts,a.slot,a.i0)<std::tie(b.j0,b.j1,b.parts,b.slot,b.i0);
        });
    } catch(const Exhausted &) {return false;}
    size_t count=0;
    for(const auto &range:strips) {
        if(!consume()) return false;
        if(count) {
            const auto &prior=strips[count-1];
            if(prior.j0==range.j0 && prior.j1==range.j1 && prior.parts==range.parts && prior.slot==range.slot && prior.i1==range.i0) {
                if(!consume()) return false;
                Range merged=range;
                if(combine(merged,prior)) {merged.i0=prior.i0;strips[count-1]=merged;continue;}
            }
        }
        if(count==max_boxes) return false;
        strips[count++]=range;
    }
    for(size_t n=0;n<count;++n) {
        if(!consume()) return false;
        const auto &r=strips[n];MaterialBox box{};
        box.min[0]=grid.origin[0]+(double(r.i0)-.5)*grid.spacing;
        box.max[0]=grid.origin[0]+(double(r.i1)-.5)*grid.spacing;
        box.min[1]=grid.origin[1]+(double(r.j0)-.5)*grid.spacing;
        box.max[1]=grid.origin[1]+(double(r.j1)-.5)*grid.spacing;
        box.min[2]=r.lo;box.max[2]=r.hi;
        for(int k=0;k<3;++k) if(!std::isfinite(box.min[k]) || !std::isfinite(box.max[k]) || box.max[k]<=box.min[k]) return false;
        double growth=std::max(r.highest_lo-r.lo,r.hi-r.lowest_hi);
        if(growth>expansion) return false;
        axial_margin=std::max(axial_margin,growth);result.push_back(box);
    }
    return true;
}
}
