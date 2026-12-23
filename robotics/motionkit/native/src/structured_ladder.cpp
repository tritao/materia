#include "coarse_ladder.h"
#include <new>
#include <memory>
#include <set>
#include <tuple>
namespace {
struct CompactCandidate {
    const double *joints;const uint32_t *external_coordinates;
    unsigned roll_index,tilt_index,azimuth_index,branch;
};
struct CompactSlice {
    const double *joints;const uint32_t *coordinates;
    unsigned count,joint_count,external_count;
    unsigned size()const{return count;}
    bool empty()const{return count==0;}
    CompactCandidate operator[](unsigned i)const {
        auto c=coordinates+i*(external_count+4);
        return {joints+i*joint_count,c,c[external_count],c[external_count+1],c[external_count+2],c[external_count+3]};
    }
    struct Iterator {
        const CompactSlice *slice;unsigned index;
        CompactCandidate operator*()const{return (*slice)[index];}
        Iterator &operator++(){++index;return *this;}
        bool operator!=(const Iterator &other)const{return index!=other.index;}
    };
    Iterator begin()const{return {this,0};}
    Iterator end()const{return {this,count};}
};
struct CompactSlices {
    const mk_configuration_sample *samples;unsigned count;
    const double *joints;const uint32_t *coordinates;unsigned joint_count,external_count;
    unsigned size()const{return count;}
    bool empty()const{return count==0;}
    CompactCandidate candidate(unsigned i)const{return CompactSlice{joints,coordinates,0,joint_count,external_count}[i];}
    CompactSlice operator[](unsigned i)const {
        auto first=samples[i].first_candidate;
        return {joints?joints+size_t(first)*joint_count:nullptr,
            coordinates?coordinates+size_t(first)*(external_count+4):nullptr,
            samples[i].candidate_count,joint_count,external_count};
    }
};
}
template<class Layers>
static mk_result search_ladder(const Layers &slices,const mk_ladder_request *request,
    const mk_configuration_sample *samples,uint32_t sample_count,
    const double *state_costs,uint32_t candidate_count,
    const mk_ladder_edge *blocked_edges,uint32_t blocked_edge_count,
    uint32_t *out_indices,mk_ladder_result *out_result) {
    if(!request || request->struct_size!=sizeof(*request) || !samples || !sample_count ||
        (candidate_count && !state_costs) || !out_indices || !out_result)
        return MK_ERROR_INVALID_ARGUMENT;
    if(blocked_edge_count && !blocked_edges)return MK_ERROR_INVALID_ARGUMENT;
    *out_result={};out_result->struct_size=sizeof(*out_result);out_result->failed_sample=UINT32_MAX;
    for(unsigned i=0;i<sample_count;++i){out_indices[i]=UINT32_MAX;
        const auto &s=samples[i];
        if(s.struct_size!=sizeof(s) || !std::isfinite(s.distance) || s.distance<0 ||
            (i && s.distance<=samples[i-1].distance) || s.first_candidate>candidate_count ||
            s.candidate_count>candidate_count-s.first_candidate)return MK_ERROR_INVALID_ARGUMENT;
    }
    if(request->joint_count==0 || request->joint_count>MK_MAX_JOINTS || request->external_count>request->joint_count ||
        request->roll_count==0 || request->tilt_count==0 || request->azimuth_count==0)
        return MK_ERROR_INVALID_ARGUMENT;
    for(unsigned i=0;i<candidate_count;++i){auto c=slices.candidate(i);auto cost=state_costs[i];
        if(c.roll_index>=request->roll_count || c.tilt_index>=request->tilt_count ||
            c.azimuth_index>=request->azimuth_count || std::isnan(cost) || cost<0)return MK_ERROR_INVALID_ARGUMENT;
        for(unsigned j=0;j<request->joint_count;++j)if(!std::isfinite(c.joints[j]))return MK_ERROR_INVALID_ARGUMENT;
    }
    for(unsigned i=0;i<blocked_edge_count;++i){const auto &e=blocked_edges[i];
        if(e.struct_size!=sizeof(e) || !e.sample || e.sample>=sample_count ||
            e.from_candidate>=samples[e.sample-1].candidate_count || e.to_candidate>=samples[e.sample].candidate_count)
            return MK_ERROR_INVALID_ARGUMENT;
    }
    try {
        std::set<std::tuple<unsigned,unsigned,unsigned>> excluded;
        for(unsigned i=0;i<blocked_edge_count;++i){const auto &e=blocked_edges[i];excluded.emplace(e.sample,e.from_candidate,e.to_candidate);}
        std::function<bool(unsigned,unsigned,unsigned)> allowed;
        if(!excluded.empty())allowed=[&](unsigned layer,unsigned from,unsigned to){return !excluded.count({layer,from,to});};
        motionkit::LadderSettings settings;settings.joints=request->joint_count;settings.externals=request->external_count;
        settings.rolls=request->roll_count;settings.tilts=request->tilt_count;settings.azimuths=request->azimuth_count;
        settings.roll_weight=request->roll_weight;
        for(unsigned j=0;j<request->external_count;++j)settings.external_radius[j]=request->external_radius[j];
        settings.roll_radius=request->roll_radius;settings.tilt_radius=request->tilt_radius;
        settings.azimuth_radius=request->azimuth_radius;
        for(unsigned j=0;j<MK_MAX_JOINTS;++j){settings.jump[j]=request->max_jump[j];settings.weight[j]=request->weights[j];
            settings.velocity[j]=request->velocity[j];settings.start[j]=request->start_joints[j];}
        std::vector<std::vector<double>> costs(sample_count);
        for(unsigned i=0;i<sample_count;++i)if(samples[i].candidate_count)
            costs[i].assign(state_costs+samples[i].first_candidate,state_costs+samples[i].first_candidate+samples[i].candidate_count);
        auto result=request->coarse_sample_stride ? motionkit::coarse_ladder(slices,settings,
            motionkit::CoarseLadderSettings{request->coarse_sample_stride,request->coarse_lattice_stride,
                request->corridor_radius,request->corridor_widenings},costs,allowed) : motionkit::structured_ladder(slices,settings,costs,allowed);
        out_result->failed_sample=result.failed;out_result->cost=result.cost;out_result->tested_edges=result.tested_edges;out_result->backend=result.backend;
        if(result.failed!=UINT32_MAX){out_result->failed_distance=samples[result.failed].distance;
            out_result->failure_kind=result.no_candidates?1:2;return MK_ERROR_GENERATION;}
        for(unsigned i=0;i<sample_count;++i)out_indices[i]=samples[i].first_candidate+result.route[i];
        return MK_OK;
    }catch(const std::invalid_argument &){return MK_ERROR_INVALID_ARGUMENT;}
    catch(const std::bad_alloc &){return MK_ERROR_OUT_OF_MEMORY;}
}

extern "C" mk_result MK_CALL mk_search_ladder_compact_filtered(const mk_ladder_request *request,
    const mk_configuration_sample *samples,uint32_t sample_count,
    const double *joints,uint32_t joint_value_count,const uint32_t *coordinates,uint32_t coordinate_count,
    const double *state_costs,uint32_t candidate_count,
    const mk_ladder_edge *blocked_edges,uint32_t blocked_edge_count,
    uint32_t *out_indices,mk_ladder_result *out_result) {
    if(!request || request->struct_size!=sizeof(*request) ||
        uint64_t(candidate_count)*request->joint_count!=joint_value_count ||
        uint64_t(candidate_count)*(uint64_t(request->external_count)+4)!=coordinate_count ||
        (candidate_count && (!joints || !coordinates)))return MK_ERROR_INVALID_ARGUMENT;
    return search_ladder(CompactSlices{samples,sample_count,joints,coordinates,request->joint_count,request->external_count},
        request,samples,sample_count,state_costs,candidate_count,blocked_edges,blocked_edge_count,out_indices,out_result);
}
