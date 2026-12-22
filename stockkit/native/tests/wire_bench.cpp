// Full reference foam block, millimetres. One tick advances the wire 1 mm.
#include "stockkit.h"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <vector>
#if defined(__linux__)
#include <sys/resource.h>
#endif
using Clock=std::chrono::steady_clock;
double seconds(Clock::time_point a,Clock::time_point b) {return std::chrono::duration<double>(b-a).count();}
int main() {
    sk_lattice l{};l.struct_size=sizeof l;l.axes=SK_AXES_ALL;l.spacing=1;
    l.origin[0]=l.origin[1]=l.origin[2]=-0.5;
    l.count[0]=1002;l.count[1]=602;l.count[2]=302;
    sk_box box{};box.struct_size=sizeof box;
    box.max[0]=1000;box.max[1]=600;box.max[2]=300;
    sk_stock_handle stock{};auto begin=Clock::now();
    if(sk_stock_create_box(&l,&box,&stock)!=SK_OK) return 1;
    sk_stock_set_threads(stock,1);
    sk_profile_segment p[2]{};
    for(auto &s:p) {s.struct_size=sizeof s;s.kind=SK_SEGMENT_LINE;}
    p[0].r1=p[1].r0=p[1].r1=0.25;p[1].z1=1;
    sk_tool_handle tool{};if(sk_tool_create(p,2,&tool)!=SK_OK) return 1;
    auto created=Clock::now();
    sk_stock_info initial{};sk_stock_get_info(stock,&initial);
    std::vector<double> us;
    for(int tick=0;tick<1000;++tick) {
        sk_move m{};m.struct_size=sizeof m;m.kind=SK_MOVE_WIRE;m.source=tick;
        m.start[0]=m.start_b[0]=tick;m.end[0]=m.end_b[0]=tick+1;
        m.start[1]=m.end[1]=-1;m.start_b[1]=m.end_b[1]=601;
        m.start[2]=m.end[2]=m.start_b[2]=m.end_b[2]=150;
        m.wire_radius=0.25;m.wire_tolerance=0.001;
        sk_move_result result{};sk_cut_summary summary{};
        auto before=Clock::now();
        if(sk_stock_cut(stock,tool,&m,1,&result,&summary)!=SK_OK) return 1;
        us.push_back(seconds(before,Clock::now())*1e6);
    }
    auto cut=Clock::now();sk_stock_info final{};sk_stock_get_info(stock,&final);
    uint32_t count=8;sk_component pieces[8]{};
    if(sk_stock_components(stock,pieces,&count)!=SK_OK || count!=2) {
        std::printf("component failure: %u pieces\n",count);return 1;
    }
    auto connected=Clock::now();double sum=0;for(double t:us) sum+=t;
    std::sort(us.begin(),us.end());
    std::printf("1000 x 600 x 300 mm block, 1 mm tri-dexel, %llu rays, one thread\n",
        (unsigned long long)(uint64_t(l.count[0])*l.count[1]+uint64_t(l.count[0])*l.count[2]+uint64_t(l.count[1])*l.count[2]));
    std::printf("create %.3f s; 1000 ticks %.3f s; mean %.1f us, median %.1f us, p95 %.1f us\n",
        seconds(begin,created),seconds(created,cut),sum/us.size(),us[us.size()/2],us[us.size()*95/100]);
    std::printf("stock memory %.1f -> %.1f MiB; components %u in %.3f s; removed %.1f mm^3\n",
        initial.bytes/1048576.,final.bytes/1048576.,count,seconds(cut,connected),initial.volume-final.volume);
#if defined(__linux__)
    rusage usage{};getrusage(RUSAGE_SELF,&usage);
    std::printf("peak process RSS %.1f MiB (includes component graph)\n",usage.ru_maxrss/1024.);
#endif
    sk_stock_destroy(stock);sk_tool_destroy(tool);
}
