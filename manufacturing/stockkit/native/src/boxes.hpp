#pragma once
#include "stock.hpp"
#include <algorithm>
#include <cmath>
#include <set>
#include <tuple>
#include <vector>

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
        uint32_t i0,i1,j0,j1;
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
    auto make_cell=[&](const RayView &ray,uint32_t i,uint32_t j,uint32_t n) {
        // Reserve half of each original gap: either neighbouring face receives
        // at most a quarter, under the caller's axial allowance.
        double below=n>0 ? std::min(expansion,(ray.lo[n]-ray.hi[n-1])/4) : expansion;
        double above=n+1<ray.count ? std::min(expansion,(ray.lo[n+1]-ray.hi[n])/4) : expansion;
        return Range{i,i+1,j,j+1,ray.lo[n],ray.hi[n],
            allowance(ray.lo[n],below,false),allowance(ray.hi[n],above,true),ray.lo[n],ray.hi[n]};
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
    auto box_growth=[](const Range &r) {
        return std::max(r.highest_lo-r.lo,r.hi-r.lowest_hi);
    };

    const auto &rays=stock.z();const auto &grid=rays.grid();
    const uint32_t nx=grid.count[0],ny=grid.count[1];
    if(nx==0 || ny==0) return true;
    if(uint64_t(nx)*uint64_t(ny)>uint64_t(budget)) {work=budget;return false;}

    std::vector<uint8_t> used_small(size_t(nx)*size_t(ny),0);
    std::set<std::tuple<uint32_t,uint32_t,uint32_t>> used_large;
    auto is_used=[&](uint32_t i,uint32_t j,uint32_t n) -> bool {
        if(n<8) return (used_small[size_t(j)*nx+i]&(uint8_t(1)<<n))!=0;
        return used_large.find({i,j,n})!=used_large.end();
    };
    auto mark_used=[&](uint32_t i,uint32_t j,uint32_t n) {
        if(n<8) used_small[size_t(j)*nx+i]|=uint8_t(1)<<n;
        else used_large.insert({i,j,n});
    };

    auto match_cell=[&](uint32_t i,uint32_t j,Range &trial,uint32_t &picked,bool &exhausted) -> bool {
        if(!consume()) {exhausted=true;return false;}
        const auto ray=rays.view(i,j);
        if(ray.count==0) return false;
        uint32_t m=0;
        if(ray.count>4) {
            const double *it=std::upper_bound(ray.hi,ray.hi+ray.count,trial.highest_lo);
            m=uint32_t(it-ray.hi);
        }
        for(;m<ray.count;++m) {
            if(ray.lo[m]>=trial.lowest_hi) break;
            if(ray.hi[m]<=trial.highest_lo) continue;
            if(is_used(i,j,m)) continue;
            Range cand=trial;
            if(combine(cand,make_cell(ray,i,j,m))) {
                trial=cand;picked=m;return true;
            }
        }
        return false;
    };

    std::vector<uint32_t> picks;
    for(uint32_t j=0;j<ny;++j) {
        if(!consume()) return false;
        for(uint32_t i=0;i<nx;++i) {
            if(!consume()) return false;
            const auto ray=rays.view(i,j);
            for(uint32_t n=0;n<ray.count;++n) {
                if(is_used(i,j,n)) continue;
                if(!consume()) return false;
                if(result.size()==max_boxes) return false;
                Range box=make_cell(ray,i,j,n);
                mark_used(i,j,n);
                bool can_x=(box.i1<nx),can_y=(box.j1<ny);
                double gx=0,gy=0,cur_g=0;
                while(can_x || can_y) {
                    bool try_x;
                    if(can_x && can_y) {
                        if(gx!=gy) try_x=gx<gy;
                        else try_x=(box.i1-box.i0)<=(box.j1-box.j0);
                    } else {
                        try_x=can_x;
                    }
                    bool exhausted=false;
                    if(try_x) {
                        Range trial=box;
                        const uint32_t h=box.j1-box.j0;
                        picks.resize(h);
                        bool ok=true;
                        for(uint32_t k=0;k<h;++k) {
                            if(!match_cell(box.i1,box.j0+k,trial,picks[k],exhausted)) {ok=false;break;}
                        }
                        if(exhausted) return false;
                        if(ok) {
                            for(uint32_t k=0;k<h;++k) mark_used(box.i1,box.j0+k,picks[k]);
                            trial.i1=box.i1+1;
                            box=trial;
                            double g=box_growth(box);
                            if(g>cur_g) {gx+=g-cur_g;cur_g=g;}
                            if(box.i1==nx) can_x=false;
                        } else {
                            can_x=false;
                        }
                    } else {
                        Range trial=box;
                        const uint32_t w=box.i1-box.i0;
                        picks.resize(w);
                        bool ok=true;
                        for(uint32_t k=0;k<w;++k) {
                            if(!match_cell(box.i0+k,box.j1,trial,picks[k],exhausted)) {ok=false;break;}
                        }
                        if(exhausted) return false;
                        if(ok) {
                            for(uint32_t k=0;k<w;++k) mark_used(box.i0+k,box.j1,picks[k]);
                            trial.j1=box.j1+1;
                            box=trial;
                            double g=box_growth(box);
                            if(g>cur_g) {gy+=g-cur_g;cur_g=g;}
                            if(box.j1==ny) can_y=false;
                        } else {
                            can_y=false;
                        }
                    }
                }
                MaterialBox out{};
                out.min[0]=grid.origin[0]+(double(box.i0)-.5)*grid.spacing;
                out.max[0]=grid.origin[0]+(double(box.i1)-.5)*grid.spacing;
                out.min[1]=grid.origin[1]+(double(box.j0)-.5)*grid.spacing;
                out.max[1]=grid.origin[1]+(double(box.j1)-.5)*grid.spacing;
                out.min[2]=box.lo;out.max[2]=box.hi;
                for(int k=0;k<3;++k) if(!std::isfinite(out.min[k]) || !std::isfinite(out.max[k]) || out.max[k]<=out.min[k]) return false;
                double growth=box_growth(box);
                if(growth>expansion) return false;
                axial_margin=std::max(axial_margin,growth);
                result.push_back(out);
            }
        }
    }
    return true;
}
}
