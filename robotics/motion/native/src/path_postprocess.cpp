#include "path_internal.hpp"
#include "trajectory_merge.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <memory>
#include <new>
#include <stdexcept>
#include <vector>

using namespace motionkit::path_internal;

extern "C" {

mk_result MK_CALL mk_project_couplings(mk_trajectory_handle trajectory,
                                       const uint32_t *followers, const uint32_t *leaders,
                                       const double *ratios, const double *offsets,
                                       uint32_t term_count, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    if (term_count && (!followers || !leaders || !ratios || !offsets)) return MK_ERROR_INVALID_ARGUMENT;
    uint32_t joints = 0, segments = 0;
    auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    status = mk_trajectory_segment_count(trajectory, &segments);
    if (status != MK_OK) return status;
    for (uint32_t term = 0; term < term_count; ++term)
        if (followers[term] >= joints || leaders[term] >= joints || !std::isfinite(ratios[term]) ||
            !std::isfinite(offsets[term])) return MK_ERROR_INVALID_ARGUMENT;
    mk_trajectory_handle projected{};
    status = mk_trajectory_create(joints, &projected);
    if (status != MK_OK) return status;
    try {
        auto segment = std::make_unique<mk_segment>();
        // One retention decision per complete follower row. Mixing retained
        // and reprojected pieces can introduce a C2 seam even when each local
        // polynomial identity is individually within rounding error.
        auto identity_row=[&](const mk_segment& piece,uint32_t first,uint32_t last,
                mk_joint_coefficients& output,bool check) {
            motionkit::PolynomialIdentityRoundoff identity;
            long double power=1;
            const long double seconds=static_cast<long double>(piece.duration_ns)*1e-9L;
            const auto& target=piece.coefficients[followers[first]];
            for(uint32_t degree=0;degree<=piece.degree;++degree) {
                long double sum=0,magnitude=0;
                for(uint32_t term=first;term<last;++term) {
                    const long double product=static_cast<long double>(ratios[term])*piece.coefficients[leaders[term]].value[degree];
                    const long double offset=degree==0 ? offsets[term] : 0;
                    sum+=product+offset;magnitude+=std::abs(product)+std::abs(offset);
                }
                output.value[degree]=static_cast<double>(sum);
                if(check)identity.coefficient(degree,target.value[degree],sum,magnitude,power);
                power*=seconds;
            }
            return !check || (identity.holds() && identity.stateHolds(seconds,1e-6L,1e-9L));
        };
        std::array<bool,MK_MAX_JOINTS> retain;retain.fill(true);
        uint32_t remaining=0;
        for(uint32_t term=0;term<term_count;++term)
            if(term==0 || followers[term]!=followers[term-1])++remaining;
        for(uint32_t index=0;index<segments && remaining>0;++index) {
            segment->struct_size=sizeof(mk_segment);
            status=mk_trajectory_get_segment(trajectory,index,segment.get());
            if(status!=MK_OK) {mk_trajectory_destroy(projected);return status;}
            for(uint32_t first=0;first<term_count;) {
                uint32_t last=first+1;while(last<term_count && followers[last]==followers[first])++last;
                if(retain[followers[first]]) {
                    mk_joint_coefficients output{};
                    retain[followers[first]]=identity_row(*segment,first,last,output,true);
                    if(!retain[followers[first]])--remaining;
                }
                first=last;
            }
        }
        // A changed leader invalidates a follower's proof against the original
        // rows. Terms arrive in dependency order, so this closure needs one pass.
        for(uint32_t term=0;term<term_count;++term)
            if(!retain[leaders[term]])retain[followers[term]]=false;
        for (uint32_t index = 0; index < segments; ++index) {
            *segment = mk_segment{};
            segment->struct_size = sizeof(mk_segment);
            status = mk_trajectory_get_segment(trajectory, index, segment.get());
            if (status != MK_OK) { mk_trajectory_destroy(projected); return status; }
            // Projection is idempotent to its arithmetic error. Native path
            // composition and common-time Hermite fits already preserve linear
            // couplings. Re-summing their independently rounded leader rows can
            // destroy a well-conditioned stationary follower through cancellation.
            // Keep that row when its entire normalized-time polynomial satisfies
            // the identity within roundoff of the defining linear combination.
            for (uint32_t first = 0; first < term_count;) {
                uint32_t last=first+1;
                while(last<term_count && followers[last]==followers[first])++last;
                auto &target=segment->coefficients[followers[first]];
                mk_joint_coefficients projected_row{};
                const bool already_projected=retain[followers[first]];
                if(!already_projected)identity_row(*segment,first,last,projected_row,false);
                if(!already_projected) {
                    if(std::getenv("MOTIONKIT_TRACE_PROJECTION") && index<2) {
                        std::fprintf(stderr,"PROJECTION index=%u t=%lld row=%u duration=%lld",index,
                            static_cast<long long>(segment->t0_ns),followers[first],static_cast<long long>(segment->duration_ns));
                        for(uint32_t degree=0;degree<=segment->degree;++degree)
                            std::fprintf(stderr," c%u=%.17g->%.17g",degree,target.value[degree],projected_row.value[degree]);
                        std::fprintf(stderr,"\n");
                    }
                    target=projected_row;
                }
                first=last;
            }
            status = mk_trajectory_append_segment(projected, segment.get());
            if (status != MK_OK) { mk_trajectory_destroy(projected); return status; }
        }
    } catch (const std::bad_alloc &) { mk_trajectory_destroy(projected); return MK_ERROR_OUT_OF_MEMORY; }
    *out_trajectory = projected;
    return MK_OK;
}

static mk_result advance_joint_context(mk_trajectory_handle trajectory, uint32_t joint, double lead_seconds,
        double window_seconds, int64_t origin_ns, bool final_context, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    if (!std::isfinite(lead_seconds) || lead_seconds < 0.0 || !std::isfinite(window_seconds) || window_seconds <= 0.0 ||
            origin_ns<0 || window_seconds*0.5e9>static_cast<double>(INT64_MAX/16))
        return MK_ERROR_INVALID_ARGUMENT;
    uint32_t joints = 0, segments = 0;
    int64_t duration_ns = 0;
    auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    if (joint >= joints) return MK_ERROR_INVALID_ARGUMENT;
    status = mk_trajectory_segment_count(trajectory, &segments);
    if (status != MK_OK) return status;
    status = mk_trajectory_duration_ns(trajectory, &duration_ns);
    if (status != MK_OK) return status;
    if (!segments || duration_ns<=0) return MK_ERROR_INVALID_ARGUMENT;
    const int64_t half_ns = std::max<int64_t>(1, static_cast<int64_t>(std::llround(window_seconds * 0.5e9)));
    if (half_ns>INT64_MAX/16 || duration_ns>INT64_MAX-half_ns || origin_ns>INT64_MAX-duration_ns)
        return MK_ERROR_INVALID_ARGUMENT;
    const double window = static_cast<double>(2 * half_ns) * 1e-9;
    // Cut at source boundaries, their half-window shifts, and the true-end taper
    // cuts. Each piece has a known polynomial: degree five outside the taper,
    // up to fifteen when both tapers overlap. Preserve its quintic terms directly
    // and endpoint-fit only the higher-degree remainder. Other joints keep their
    // polynomials, re-expressed from the start of each piece.
    std::vector<mk_segment> source;
    try {
        source.resize(segments);
        for (uint32_t index = 0; index < segments; ++index) {
            source[index] = mk_segment{};
            source[index].struct_size = sizeof(mk_segment);
            status = mk_trajectory_get_segment(trajectory, index, &source[index]);
            if (status != MK_OK) return status;
        }
    } catch (const std::bad_alloc &) { return MK_ERROR_OUT_OF_MEMORY; }
    std::vector<int64_t> cuts;
    const int64_t window_ns = 2 * half_ns;
    auto cut = [&](int64_t at) { if (at > 0 && at < duration_ns) cuts.push_back(at); };
    for (const auto &piece : source) {
        for (const int64_t boundary : {piece.t0_ns, piece.t0_ns + piece.duration_ns}) {
            cut(boundary); cut(boundary - half_ns); cut(boundary + half_ns);
        }
    }
    for (int k = 1; k <= 8; ++k) {
        cut(window_ns*k/8-origin_ns);
        if (final_context) cut(duration_ns-window_ns*k/8);
    }
    cuts.push_back(0);
    cuts.push_back(duration_ns);
    std::sort(cuts.begin(), cuts.end());
    cuts.erase(std::unique(cuts.begin(), cuts.end()), cuts.end());
    mk_trajectory_handle advanced{};
    status = mk_trajectory_create(joints, &advanced);
    if (status != MK_OK) return status;
    try {
        auto piece = std::make_unique<mk_segment>();
        size_t from = 0;
        for (size_t index = 0; index + 1 < cuts.size() && status == MK_OK; ++index) {
            const int64_t begin = cuts[index], finish = cuts[index + 1];
            // The plan's segment the piece lies in.
            while (from + 1 < source.size() && source[from].t0_ns + source[from].duration_ns <= begin) ++from;
            const auto &original = source[from];
            *piece = mk_segment{};
            piece->struct_size = sizeof(mk_segment);
            piece->t0_ns = begin;
            piece->duration_ns = finish - begin;
            piece->joint_count = original.joint_count;
            piece->degree = 5;
            // p(shift + tau) = sum_k c_k (shift + tau)^k, re-expanded in tau.
            const double shift = static_cast<double>(begin - original.t0_ns) * 1e-9;
            for (uint32_t joint_index = 0; joint_index < original.joint_count; ++joint_index) {
                const auto &c = original.coefficients[joint_index].value;
                auto &out = piece->coefficients[joint_index].value;
                for (int m = 0; m <= MK_MAX_DEGREE; ++m) {
                    double sum = 0.0, binomial = 1.0, power = 1.0;
                    for (int k = m; k <= static_cast<int>(original.degree); ++k) {
                        sum += c[k] * binomial * power;
                        binomial = binomial * static_cast<double>(k + 1) / static_cast<double>(k + 1 - m);
                        power *= shift;
                    }
                    out[m] = sum;
                }
            }
            // Work in normalized local time. Outside the taper the pressure
            // advance is exactly quintic; refitting absolute positions over a
            // one-tick piece would turn their rounding into false acceleration.
            using Local = std::array<long double,16>;
            const long double h=static_cast<long double>(finish-begin)*1e-9L;
            auto shifted = [&](int64_t advance) {
                Local result{};
                const long double middle=static_cast<long double>(begin)+
                    static_cast<long double>(finish-begin)*0.5L+advance;
                if ((middle<0 && origin_ns==0) || (middle>=duration_ns && final_context)) {
                    const auto& edge=middle<0 ? source.front() : source.back();
                    const long double t=middle<0 ? 0.0L : edge.duration_ns*1e-9L;
                    for (int k=static_cast<int>(edge.degree);k>=0;--k)
                        result[0]=result[0]*t+edge.coefficients[joint].value[k];
                    return result;
                }
                auto found=std::upper_bound(source.begin(),source.end(),middle,
                    [](long double time,const mk_segment& segment){return time<segment.t0_ns;});
                // A retained context edge is not a physical stop. Continue
                // its polynomial outside the borrowed support; publication
                // still crops that speculative part using the filter horizon.
                const auto& segment=found==source.begin() ? source.front() : *(found-1);
                const long double offset=(static_cast<long double>(begin)+advance-segment.t0_ns)*1e-9L;
                long double time_power=1;
                for (unsigned m=0;m<=segment.degree;++m) {
                    long double binomial=1,power=1;
                    for (unsigned k=m;k<=segment.degree;++k) {
                        result[m]+=segment.coefficients[joint].value[k]*binomial*power*time_power;
                        binomial*=static_cast<long double>(k+1)/(k+1-m);power*=offset;
                    }
                    time_power*=h;
                }
                return result;
            };
            auto smooth = [&](long double start,long double slope) {
                Local result{};
                const long double middle=start+slope*0.5L;
                if (middle>=1) { result[0]=1;return result; }
                if (middle<=0) return result;
                const long double coefficients[]={0,0,0,10,-15,6};
                long double slope_power=1;
                for (int m=0;m<=5;++m) {
                    long double binomial=1,power=1;
                    for (int k=m;k<=5;++k) {
                        result[m]+=coefficients[k]*binomial*power*slope_power;
                        binomial*=static_cast<long double>(k+1)/(k+1-m);power*=start;
                    }
                    slope_power*=slope;
                }
                return result;
            };
            const long double window_ticks=2*static_cast<long double>(half_ns);
            const auto rise=smooth((static_cast<long double>(origin_ns)+begin)/window_ticks,
                static_cast<long double>(finish-begin)/window_ticks);
            Local fall{};fall[0]=1;
            if (final_context) fall=smooth(static_cast<long double>(duration_ns-begin)/window_ticks,
                -static_cast<long double>(finish-begin)/window_ticks);
            Local taper{},mean{},full=shifted(0);
            for (int i=0;i<=5;++i) for (int j=0;j<=5;++j) taper[i+j]+=rise[i]*fall[j];
            const auto plus=shifted(half_ns),minus=shifted(-half_ns);
            for (int i=0;i<=5;++i) mean[i]=(plus[i]-minus[i])*lead_seconds/window;
            for (int i=0;i<=5;++i) for (int j=0;j<=10;++j) full[i+j]+=mean[i]*taper[j];
            // Fit only the high-degree remainder. It and its first two
            // derivatives vanish at zero, so endpoint matching never subtracts
            // the large absolute position or velocity from its own prediction.
            long double value=0,first=0,second=0;
            for (int k=6;k<16;++k) {
                value+=full[k];first+=k*full[k];second+=k*(k-1)*full[k];
            }
            full[3]+=10*value-4*first+0.5L*second;
            full[4]+=-15*value+7*first-second;
            full[5]+=6*value-3*first+0.5L*second;
            long double power=1;
            for (int k=0;k<=5;++k) {
                piece->coefficients[joint].value[k]=static_cast<double>(full[k]/power);
                power*=h;
            }
            status = mk_trajectory_append_segment(advanced, piece.get());
        }
        if (status != MK_OK) { mk_trajectory_destroy(advanced); return status; }
    } catch (const std::bad_alloc &) { mk_trajectory_destroy(advanced); return MK_ERROR_OUT_OF_MEMORY; }
    *out_trajectory = advanced;
    return MK_OK;
}

mk_result MK_CALL mk_advance_joint(mk_trajectory_handle trajectory, uint32_t joint, double lead_seconds,
        double window_seconds, mk_trajectory_handle* out_trajectory) {
    return advance_joint_context(trajectory,joint,lead_seconds,window_seconds,0,true,out_trajectory);
}

mk_result MK_CALL mk_advance_joint_context(mk_trajectory_handle trajectory, uint32_t joint, double lead_seconds,
        double window_seconds, int64_t origin_ns, uint32_t final_context, mk_trajectory_handle* out_trajectory) {
    if (out_trajectory) out_trajectory->id=0;
    if (final_context>1) return MK_ERROR_INVALID_ARGUMENT;
    return advance_joint_context(trajectory,joint,lead_seconds,window_seconds,origin_ns,final_context!=0,out_trajectory);
}

mk_result MK_CALL mk_merge_segments(mk_trajectory_handle trajectory, const double *position_tolerance,
                                    const double *velocity_tolerance, const double *acceleration_tolerance,
                                    const double *velocity_limit, const double *acceleration_limit,
                                    const double *position_lower, const double *position_upper,
                                    uint32_t joint_count, double max_duration_seconds,
                                    mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    uint32_t joints = 0;
    const auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    if (joints != joint_count) return MK_ERROR_INVALID_ARGUMENT;
    return motionkit::merge_trajectory(trajectory, {position_tolerance, velocity_tolerance, acceleration_tolerance,
        velocity_limit, acceleration_limit, position_lower, position_upper, max_duration_seconds}, out_trajectory);
}

mk_result MK_CALL mk_merge_segments_position_budget(mk_trajectory_handle trajectory,const double *position_tolerance,
    const double *velocity_limit,const double *acceleration_limit,const double *jerk_limit,const double *position_lower,const double *position_upper,
    uint32_t joint_count,double max_duration_seconds,mk_trajectory_handle *out_trajectory) {
    if(!out_trajectory)return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id=0;
    if(!jerk_limit)return MK_ERROR_INVALID_ARGUMENT;
    uint32_t joints=0;
    const auto status=mk_trajectory_joint_count(trajectory,&joints);
    if(status!=MK_OK)return status;
    if(joints!=joint_count)return MK_ERROR_INVALID_ARGUMENT;
    return motionkit::merge_trajectory_position_budget(trajectory,{position_tolerance,nullptr,nullptr,
        velocity_limit,acceleration_limit,position_lower,position_upper,max_duration_seconds,INT64_MAX,jerk_limit},out_trajectory);
}

mk_result MK_CALL mk_shape_trajectory(mk_trajectory_handle trajectory, const uint32_t *impulse_counts,
                                       const double *delays_seconds, const double *amplitudes, uint32_t joint_count,
                                       uint32_t table_size, mk_trajectory_handle *out_trajectory) {
    if (!out_trajectory) return MK_ERROR_INVALID_ARGUMENT;
    out_trajectory->id = 0;
    if (!impulse_counts || !delays_seconds || !amplitudes || joint_count == 0 ||
        table_size != joint_count * static_cast<uint32_t>(MK_MAX_SHAPER_IMPULSES))
        return MK_ERROR_INVALID_ARGUMENT;
    constexpr uint32_t kSlots = MK_MAX_SHAPER_IMPULSES;
    // The tables are copied before the convolution, which can take long: it reads nothing of the caller's from here on.
    const std::vector<uint32_t> impulses(impulse_counts, impulse_counts + joint_count);
    const std::vector<double> weights(amplitudes, amplitudes + table_size);
    std::vector<int64_t> delay_ns(table_size, 0);
    for (uint32_t j = 0; j < joint_count; ++j) {
        if (impulses[j] == 0 || impulses[j] > kSlots) return MK_ERROR_INVALID_ARGUMENT;
        double sum = 0.0;
        for (uint32_t i = 0; i < impulses[j]; ++i) {
            const double delay = delays_seconds[j * kSlots + i], amplitude = weights[j * kSlots + i];
            if (!std::isfinite(delay) || delay < 0.0 || delay > 60.0 || !std::isfinite(amplitude) || !(amplitude > 0.0))
                return MK_ERROR_INVALID_ARGUMENT;
            delay_ns[j * kSlots + i] = static_cast<int64_t>(std::llround(delay * 1e9));
            sum += amplitude;
        }
        if (std::abs(sum - 1.0) > 1e-6) return MK_ERROR_INVALID_ARGUMENT;
    }
    uint32_t joints = 0, count = 0;
    auto status = mk_trajectory_joint_count(trajectory, &joints);
    if (status != MK_OK) return status;
    if (joints != joint_count) return MK_ERROR_INVALID_ARGUMENT;
    status = mk_trajectory_segment_count(trajectory, &count);
    if (status != MK_OK) return status;
    if (count == 0) return MK_ERROR_INVALID_ARGUMENT;
    constexpr int kTerms = MK_MAX_DEGREE + 1;
    mk_trajectory_handle shaped{};
    status = mk_trajectory_create(joints, &shaped);
    if (status != MK_OK) return status;
    try {
        // The input in compact form: where each segment starts, how long it is, its degree and its coefficients.
        std::vector<int64_t> start(count), length(count);
        std::vector<uint8_t> degree(count);
        std::vector<double> coefficient(static_cast<size_t>(count) * joints * kTerms, 0.0);
        {
            auto segment = std::make_unique<mk_segment>();
            for (uint32_t s = 0; s < count; ++s) {
                *segment = mk_segment{};
                segment->struct_size = sizeof(mk_segment);
                status = mk_trajectory_get_segment(trajectory, s, segment.get());
                if (status != MK_OK) { mk_trajectory_destroy(shaped); return status; }
                start[s] = segment->t0_ns;
                length[s] = segment->duration_ns;
                degree[s] = static_cast<uint8_t>(segment->degree);
                for (uint32_t j = 0; j < joints; ++j)
                    for (int k = 0; k < kTerms; ++k)
                        coefficient[(static_cast<size_t>(s) * joints + j) * kTerms + k] = segment->coefficients[j].value[k];
            }
        }
        const int64_t origin = start[0], finish = start[count - 1] + length[count - 1];
        auto coefficients_of = [&](uint32_t s, uint32_t j) { return &coefficient[(static_cast<size_t>(s) * joints + j) * kTerms]; };
        // A joint's position at the end of the last segment: where it is held afterwards.
        std::vector<double> first_position(joints), last_position(joints);
        for (uint32_t j = 0; j < joints; ++j) {
            first_position[j] = coefficients_of(0, j)[0];
            const double tau = static_cast<double>(length[count - 1]) * 1e-9;
            double p = 0.0;
            for (int k = kTerms - 1; k >= 0; --k) p = p * tau + coefficients_of(count - 1, j)[k];
            last_position[j] = p;
        }
        // Every instant at which some delayed copy of some joint changes segment, the start and the end of the result.
        std::vector<int64_t> distinct;
        for (uint32_t j = 0; j < joints; ++j)
            for (uint32_t i = 0; i < impulses[j]; ++i) {
                const auto offset = delay_ns[j * kSlots + i];
                if (std::find(distinct.begin(), distinct.end(), offset) == distinct.end()) distinct.push_back(offset);
            }
        int64_t longest = 0;
        for (const auto offset : distinct) longest = std::max(longest, offset);
        std::vector<int64_t> cuts;
        cuts.reserve((static_cast<size_t>(count) + 1) * distinct.size() + 2);
        cuts.push_back(origin);
        cuts.push_back(finish + longest);
        for (const auto offset : distinct) {
            for (uint32_t s = 0; s < count; ++s) cuts.push_back(start[s] + offset);
            cuts.push_back(finish + offset);
        }
        std::sort(cuts.begin(), cuts.end());
        cuts.erase(std::unique(cuts.begin(), cuts.end()), cuts.end());
        // Index of the segment holding instant `t` (start[s] <= t < start[s] + length[s]), found from a moving guess.
        auto segment_at = [&](int64_t t) {
            const auto found = std::upper_bound(start.begin(), start.end(), t);
            return static_cast<uint32_t>(found - start.begin()) - 1;
        };
        double binomial[kTerms][kTerms] = {};
        for (int m = 0; m < kTerms; ++m) {
            binomial[m][0] = 1.0;
            for (int k = 1; k <= m; ++k) binomial[m][k] = binomial[m - 1][k - 1] + (k <= m - 1 ? binomial[m - 1][k] : 0.0);
        }
        auto output = std::make_unique<mk_segment>();
        for (size_t c = 0; c + 1 < cuts.size(); ++c) {
            const int64_t u0 = cuts[c], u1 = cuts[c + 1];
            *output = mk_segment{};
            output->struct_size = sizeof(mk_segment);
            output->t0_ns = u0;
            output->duration_ns = u1 - u0;
            uint32_t used_degree = 0;
            for (uint32_t j = 0; j < joints; ++j) {
                double sum[kTerms] = {};
                for (uint32_t i = 0; i < impulses[j]; ++i) {
                    const double amplitude = weights[j * kSlots + i];
                    const int64_t begin = u0 - delay_ns[j * kSlots + i];
                    // The copy is in the segment it spends the interval in (its middle says which, for a cut that was dropped
                    // as too close leaves a change of segment a hair inside the interval).
                    const int64_t middle = begin + (u1 - u0) / 2;
                    if (middle < origin) { sum[0] += amplitude * first_position[j]; continue; }
                    if (middle >= finish) { sum[0] += amplitude * last_position[j]; continue; }
                    const uint32_t s = segment_at(middle);
                    used_degree = std::max<uint32_t>(used_degree, degree[s]);
                    // The segment's polynomial in the time since `u0`: its coefficients moved by `shift` seconds.
                    const double shift = static_cast<double>(begin - start[s]) * 1e-9;
                    const double *source = coefficients_of(s, j);
                    for (int k = 0; k <= static_cast<int>(degree[s]); ++k) {
                        double moved = 0.0, power = 1.0;
                        for (int m = k; m <= static_cast<int>(degree[s]); ++m) {
                            moved += binomial[m][k] * source[m] * power;
                            power *= shift;
                        }
                        sum[k] += amplitude * moved;
                    }
                }
                for (int k = 0; k < kTerms; ++k) output->coefficients[j].value[k] = sum[k];
            }
            output->joint_count = joints;
            output->degree = used_degree;
            status = mk_trajectory_append_segment(shaped, output.get());
            if (status != MK_OK) { mk_trajectory_destroy(shaped); return status; }
        }
    } catch (const std::bad_alloc &) { mk_trajectory_destroy(shaped); return MK_ERROR_OUT_OF_MEMORY; }
    *out_trajectory = shaped;
    return MK_OK;
}

} // extern "C"
