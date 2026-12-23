#include "stockkit.h"
#include <cmath>
#include <cstring>
#include <cstdio>
#include <stdexcept>
#include <vector>
namespace {
constexpr double tau=6.28318530717958647692;
int checks=0;
void check(bool b,const char *message){++checks;if(!b)throw std::runtime_error(message);}
void near(double a,double b,double t,const char *message){check(std::isfinite(a)&&std::abs(a-b)<=t,message);}
sk_ring_stock_handle stock(double ri=1,double ro=3) {
    sk_ring_grid g{sizeof(sk_ring_grid),8,2,ri,ro,-0.5,0.5};sk_ring_stock_handle out{};
    check(sk_ring_stock_create(&g,&out)==0,"stock create");return out;
}
sk_rake_pose pose(double z) {
    sk_rake_pose out{};out.struct_size=sizeof(out);out.rotation[0]=out.rotation[4]=out.rotation[8]=1;out.translation[2]=z;return out;
}
sk_rake_tool_handle tool(const std::vector<double>&vertices) {
    sk_rake_region regions[]={{sizeof(sk_rake_region),0,uint32_t(vertices.size()/3),0},{sizeof(sk_rake_region),0,uint32_t(vertices.size()/3),1}};
    sk_rake_tool_handle out{};check(sk_rake_tool_create(vertices.data(),uint32_t(vertices.size()),regions,2,2,&out)==0,"rake tool create");return out;
}
std::vector<sk_ring_interval> read(sk_ring_stock_handle s,uint32_t r,uint32_t z) {
    uint32_t count=0;auto status=sk_ring_stock_read_circle(s,r,z,nullptr,&count);
    check(status==0||status==SK_ERROR_LIMIT,"circle count");std::vector<sk_ring_interval> out(count);
    check(sk_ring_stock_read_circle(s,r,z,out.data(),&count)==0,"read circle");return out;
}
void analytic() {
    auto s=stock(),truth=stock();auto t=tool({0.3,-4,0,1.2,-4,0,1.2,4,0,0.3,4,0});
    sk_rake_pose poses[]={pose(-1),pose(1)};
    check(sk_ring_stock_sweep_rake(s,t,0,7,poses,2)==0,"translated rake sweep");
    check(sk_ring_stock_cut_slab(truth,0,0.3,1.2,0,7)==0,"slab oracle");
    for(uint32_t r=0;r<8;++r)for(uint32_t z=0;z<2;++z) {
        auto a=read(s,r,z),b=read(truth,r,z);check(a.size()==b.size(),"slab topology");
        for(size_t k=0;k<a.size();++k) {
            near(a[k].lo,b[k].lo,1e-13,"slab lower endpoint");near(a[k].hi,b[k].hi,1e-13,"slab upper endpoint");
            check(a[k].lo_pass==b[k].lo_pass&&a[k].hi_pass==b[k].hi_pass,"slab provenance");
        }
    }
    auto invalid=poses[0];invalid.rotation[0]=2;
    sk_rake_pose bad[]={poses[0],invalid};
    check(sk_ring_stock_sweep_rake(s,t,0,7,bad,2)==SK_ERROR_INVALID_ARGUMENT,"non-rigid pose rejected");
    sk_rake_tool_destroy(t);check(sk_ring_stock_sweep_rake(s,t,0,7,poses,2)==SK_ERROR_INVALID_HANDLE,"stale tool rejected");
    sk_ring_stock_destroy(s);sk_ring_stock_destroy(truth);
}
void concave() {
    auto s=stock(0.5,1.5);auto t=tool({-2,-2,0,2,-2,0,2,0,0,0,0,0,0,2,0,-2,2,0});
    sk_rake_pose still[]={pose(0),pose(0)};
    check(sk_ring_stock_sweep_rake(s,t,0,2,still,2)==0,"static face");
    near(read(s,0,0)[0].hi,tau,0,"static face removes no material");
    sk_rake_pose poses[]={pose(-1),pose(1)};
    check(sk_ring_stock_sweep_rake(s,t,0,2,poses,2)==0,"concave polygon sweep");
    for(uint32_t r=0;r<8;++r)for(uint32_t z=0;z<2;++z) {
        auto a=read(s,r,z);if(a.size()!=1){for(auto i:a)std::printf("notch r=%u z=%u %.17g %.17g\n",r,z,i.lo,i.hi);}check(a.size()==1,"concave region does not fill its notch");
        near(a[0].lo,0,1e-13,"notch start");near(a[0].hi,tau/4,1e-13,"notch end");
    }
    sk_rake_tool_destroy(t);sk_ring_stock_destroy(s);
}
void rotational_convergence() {
    auto toolHandle=tool({1,0,-1,3,0,-1,3,0,1,1,0,1});
    double errors[2]={};
    for(int resolution=0;resolution<2;++resolution) {
        uint32_t steps=resolution==0?4:64;
        sk_ring_grid g{sizeof(sk_ring_grid),4,1,2.98,3.02,-0.5,0.5};sk_ring_stock_handle s{};
        check(sk_ring_stock_create(&g,&s)==0,"rotating stock");
        std::vector<sk_rake_pose> poses;
        for(uint32_t k=0;k<=steps;++k) {
            double angle=tau/4*k/steps;auto p=pose(0);
            p.rotation[0]=p.rotation[4]=std::cos(angle);p.rotation[1]=-std::sin(angle);p.rotation[3]=std::sin(angle);
            poses.push_back(p);
        }
        check(sk_ring_stock_sweep_rake(s,toolHandle,0,1,poses.data(),uint32_t(poses.size()))==0,"rotating face sweep");
        for(uint32_t r=0;r<4;++r) {
            double retained=0;for(auto arc:read(s,r,0))retained+=arc.hi-arc.lo;
            double radius=g.radius_min+(r+0.5)*(g.radius_max-g.radius_min)/g.radial_count;
            double expected=radius<3?tau/4:0;
            errors[resolution]+=std::abs(tau-retained-expected)*radius;
        }
        sk_ring_stock_destroy(s);
    }
    check(errors[0]>0.01,"coarse curved path has chord error");
    check(errors[1]<1e-10,"refined sweep matches analytic rotating sector");
    sk_rake_tool_destroy(toolHandle);
}

void thread_identical(unsigned threads) {
    sk_ring_grid g{sizeof(sk_ring_grid),32,8,1,3,-1,1};sk_ring_stock_handle one{},many{};
    check(sk_ring_stock_create(&g,&one)==0&&sk_ring_stock_create(&g,&many)==0,"parallel rake stocks");
    check(sk_ring_stock_set_threads(one,1)==0&&sk_ring_stock_set_threads(many,threads)==0,"parallel rake thread settings");
    auto t=tool({0.3,-4,0,1.2,-4,0,1.2,4,0,0.3,4,0});
    for(unsigned pass=0;pass<3;++pass) {
        std::vector<sk_rake_pose> poses;
        for(unsigned k=0;k<17;++k){auto p=pose(-1.5+3.0*k/16);double a=0.2*pass+0.3*k/16;
            p.rotation[0]=p.rotation[4]=std::cos(a);p.rotation[1]=-std::sin(a);p.rotation[3]=std::sin(a);poses.push_back(p);}
        check(sk_ring_stock_sweep_rake(one,t,0,pass,poses.data(),poses.size())==0,"serial rotating/translating rake");
        check(sk_ring_stock_sweep_rake(many,t,0,pass,poses.data(),poses.size())==0,"parallel rotating/translating rake");
        for(unsigned z=0;z<8;++z)for(unsigned r=0;r<32;++r){auto a=read(one,r,z),b=read(many,r,z);
            check(a.size()==b.size(),"parallel rake topology identical");
            for(size_t k=0;k<a.size();++k){
                check(std::memcmp(&a[k].lo,&b[k].lo,sizeof(double))==0&&std::memcmp(&a[k].hi,&b[k].hi,sizeof(double))==0,"parallel rake endpoints bit identical");
                check(a[k].lo_gash==b[k].lo_gash&&a[k].hi_gash==b[k].hi_gash&&a[k].lo_pass==b[k].lo_pass&&a[k].hi_pass==b[k].hi_pass,"parallel rake provenance identical");}}
    }
    sk_rake_tool_destroy(t);sk_ring_stock_destroy(one);sk_ring_stock_destroy(many);
}

void paired_domains() {
    auto t=tool({0.3,-4,0,1.2,-4,0,1.2,4,0,0.3,4,0});
    for(unsigned fixture=0;fixture<3;++fixture){
        sk_ring_grid ga{sizeof(sk_ring_grid),32,fixture==0?2u:1u,1,3,fixture==0?-0.1:-1.25,fixture==0?0.1:-0.75};
        sk_ring_grid gb{sizeof(sk_ring_grid),fixture==2?8u:4u,fixture==0?8u:1u,fixture==2?0.2:1.2,fixture==2?4.0:2.2,fixture==0?-2.0:0.75,fixture==0?2.0:1.25};
        sk_ring_stock_handle a{},b{},oa{},ob{};
        check(sk_ring_stock_create(&ga,&a)==0&&sk_ring_stock_create(&gb,&b)==0&&sk_ring_stock_create(&ga,&oa)==0&&sk_ring_stock_create(&gb,&ob)==0,"paired independent domains");
        check(sk_ring_stock_set_threads(a,fixture%2?1:4)==0&&sk_ring_stock_set_threads(b,8)==0&&sk_ring_stock_set_threads(oa,1)==0&&sk_ring_stock_set_threads(ob,4)==0,"paired varied thread counts");
        for(unsigned pass=0;pass<3;++pass){
            std::vector<sk_rake_pose> poses;
            for(unsigned k=0;k<17;++k){auto p=pose(-1.5+3.0*k/16);double angle=.2*pass+.3*k/16;
                p.rotation[0]=p.rotation[4]=std::cos(angle);p.rotation[1]=-std::sin(angle);p.rotation[3]=std::sin(angle);poses.push_back(p);}
            check(sk_ring_stock_sweep_rake(oa,t,pass%2,pass,poses.data(),poses.size())==0&&sk_ring_stock_sweep_rake(ob,t,pass%2,pass,poses.data(),poses.size())==0,"independent sweep oracle");
            check(sk_ring_stock_sweep_rake_pair(a,b,t,pass%2,pass,poses.data(),poses.size())==0,"paired sweep");
            check(sk_ring_stock_sweep_rake_pair(a,a,t,0,pass,poses.data(),poses.size())==SK_ERROR_INVALID_ARGUMENT,"duplicate paired domain rejected");
            check(sk_ring_stock_sweep_rake_pair(a,{},t,0,pass,poses.data(),poses.size())==SK_ERROR_INVALID_HANDLE,"invalid second domain rejected before mutation");
            auto bad=poses;bad[1].rotation[0]=2;
            check(sk_ring_stock_sweep_rake_pair(a,b,t,0,pass,bad.data(),bad.size())==SK_ERROR_INVALID_ARGUMENT,"invalid paired pose rejected before mutation");
            for(unsigned domain=0;domain<2;++domain){auto g=domain?gb:ga;auto actual=domain?b:a,oracle=domain?ob:oa;
                for(unsigned z=0;z<g.axial_count;++z)for(unsigned r=0;r<g.radial_count;++r){auto x=read(actual,r,z),y=read(oracle,r,z);
                    check(x.size()==y.size(),"paired topology identical");
                    for(size_t k=0;k<x.size();++k){
                        check(std::memcmp(&x[k].lo,&y[k].lo,sizeof(double))==0&&std::memcmp(&x[k].hi,&y[k].hi,sizeof(double))==0,"paired endpoints bit identical");
                        check(x[k].lo_gash==y[k].lo_gash&&x[k].hi_gash==y[k].hi_gash&&x[k].lo_pass==y[k].lo_pass&&x[k].hi_pass==y[k].hi_pass,"paired provenance identical");}}
            }
        }
        sk_ring_stock_destroy(a);sk_ring_stock_destroy(b);sk_ring_stock_destroy(oa);sk_ring_stock_destroy(ob);
    }
    sk_rake_tool_destroy(t);
}

void multi_region_lazy_and_seam() {
    // Three spatially separated regions on gash 0 (two enter/exit the Z band at different poses,
    // one stays completely outside) plus a dummy region on gash 1. Exercises region OBB culling,
    // lazy vertex-transform cache invalidation & reuse, and unit-pseudo seam/quadrant handling.
    std::vector<double> vertices{
        // Region 0 (gash 0): spans x in [0.5, 1.4], y in [-3, 3], z = -4
        0.5,-3,-4, 1.4,-3,-4, 1.4,3,-4, 0.5,3,-4,
        // Region 1 (gash 0): spans x in [-1.5, -0.6], y in [-3, 3], z = +4
        -1.5,-3,4, -0.6,-3,4, -0.6,3,4, -1.5,3,4,
        // Region 2 (gash 0): always far outside Z band
        0.5,-1,100, 1.5,-1,100, 1.5,1,100, 0.5,1,100,
        // Region 3 (gash 1): dummy region
        0.5,-1,0, 1.5,-1,0, 1.5,1,0, 0.5,1,0,
    };
    sk_rake_region regions[]={
        {sizeof(sk_rake_region),0,4,0},
        {sizeof(sk_rake_region),4,4,0},
        {sizeof(sk_rake_region),8,4,0},
        {sizeof(sk_rake_region),12,4,1},
    };
    sk_rake_tool_handle t{};
    check(sk_rake_tool_create(vertices.data(),uint32_t(vertices.size()),regions,4,2,&t)==0,"multi-region tool create");
    sk_ring_grid g{sizeof(sk_ring_grid),24,4,0.8,2.2,-1.0,1.0};
    sk_ring_stock_handle s1{},s4{},s8{},pr_a{},pr_b{};
    check(sk_ring_stock_create(&g,&s1)==0&&sk_ring_stock_create(&g,&s4)==0&&sk_ring_stock_create(&g,&s8)==0,"multi-region stocks");
    check(sk_ring_stock_create(&g,&pr_a)==0&&sk_ring_stock_create(&g,&pr_b)==0,"multi-region paired stocks");
    check(sk_ring_stock_set_threads(s1,1)==0&&sk_ring_stock_set_threads(s4,4)==0&&sk_ring_stock_set_threads(s8,8)==0,"multi-region threads");
    check(sk_ring_stock_set_threads(pr_a,4)==0&&sk_ring_stock_set_threads(pr_b,4)==0,"multi-region pair threads");
    std::vector<sk_rake_pose> poses;
    for(unsigned k=0;k<49;++k) {
        auto p=pose(-6.0+12.0*k/48.0);
        double a=0.7*k/48.0;
        p.rotation[0]=p.rotation[4]=std::cos(a);p.rotation[1]=-std::sin(a);p.rotation[3]=std::sin(a);
        poses.push_back(p);
    }
    check(sk_ring_stock_sweep_rake(s1,t,0,1,poses.data(),uint32_t(poses.size()))==0,"multi-region 1 thread");
    check(sk_ring_stock_sweep_rake(s4,t,0,1,poses.data(),uint32_t(poses.size()))==0,"multi-region 4 threads");
    check(sk_ring_stock_sweep_rake(s8,t,0,1,poses.data(),uint32_t(poses.size()))==0,"multi-region 8 threads");
    check(sk_ring_stock_sweep_rake_pair(pr_a,pr_b,t,0,1,poses.data(),uint32_t(poses.size()))==0,"multi-region pair");
    bool cut_seen=false;
    for(uint32_t z=0;z<g.axial_count;++z)for(uint32_t r=0;r<g.radial_count;++r) {
        auto a=read(s1,r,z),b=read(s4,r,z),c=read(s8,r,z),pa=read(pr_a,r,z),pb=read(pr_b,r,z);
        if(a.size()!=1||a[0].lo!=0.0||a[0].hi!=tau)cut_seen=true;
        check(a.size()==b.size()&&a.size()==c.size()&&a.size()==pa.size()&&a.size()==pb.size(),"multi-region topology identical");
        for(size_t k=0;k<a.size();++k) {
            check(std::memcmp(&a[k].lo,&b[k].lo,sizeof(double))==0&&std::memcmp(&a[k].hi,&b[k].hi,sizeof(double))==0,"multi-region 1v4 bit identical");
            check(std::memcmp(&a[k].lo,&c[k].lo,sizeof(double))==0&&std::memcmp(&a[k].hi,&c[k].hi,sizeof(double))==0,"multi-region 1v8 bit identical");
            check(std::memcmp(&a[k].lo,&pa[k].lo,sizeof(double))==0&&std::memcmp(&a[k].hi,&pa[k].hi,sizeof(double))==0,"multi-region pair A bit identical");
            check(std::memcmp(&a[k].lo,&pb[k].lo,sizeof(double))==0&&std::memcmp(&a[k].hi,&pb[k].hi,sizeof(double))==0,"multi-region pair B bit identical");
        }
    }
    check(cut_seen,"multi-region sweep removes material");
    // Verify seam & quadrant accuracy: polygon covering origin yields empty circles;
    // slab crossing 0/tau matches cut_slab oracle to 1e-13 across all quadrants.
    auto origin_stock=stock(0.5,1.5);
    auto origin_tool=tool({-2,-2,0,2,-2,0,2,2,0,-2,2,0});
    sk_rake_pose oz[]={pose(-1),pose(1)};
    check(sk_ring_stock_sweep_rake(origin_stock,origin_tool,0,5,oz,2)==0,"origin-containing sweep");
    for(uint32_t r=0;r<8;++r)for(uint32_t z=0;z<2;++z)check(read(origin_stock,r,z).empty(),"origin-containing polygon clears full circles");
    for(double ang:{0.0,tau/4,tau/2,3*tau/4}) {
        auto s=stock(1,3),truth=stock(1,3);
        auto st=tool({0.3,-4,0,1.2,-4,0,1.2,4,0,0.3,4,0});
        auto p0=pose(-1),p1=pose(1);
        p0.rotation[0]=p0.rotation[4]=p1.rotation[0]=p1.rotation[4]=std::cos(ang);
        p0.rotation[1]=p1.rotation[1]=-std::sin(ang);p0.rotation[3]=p1.rotation[3]=std::sin(ang);
        sk_rake_pose sp[]={p0,p1};
        check(sk_ring_stock_sweep_rake(s,st,0,3,sp,2)==0,"quadrant sweep");
        check(sk_ring_stock_cut_slab(truth,ang,0.3,1.2,0,3)==0,"quadrant slab oracle");
        for(uint32_t r=0;r<8;++r)for(uint32_t z=0;z<2;++z) {
            auto a=read(s,r,z),b=read(truth,r,z);
            check(a.size()==b.size(),"quadrant slab topology");
            for(size_t k=0;k<a.size();++k) {
                near(a[k].lo,b[k].lo,1e-13,"quadrant slab lo");
                near(a[k].hi,b[k].hi,1e-13,"quadrant slab hi");
            }
        }
        sk_rake_tool_destroy(st);sk_ring_stock_destroy(s);sk_ring_stock_destroy(truth);
    }
    sk_rake_tool_destroy(origin_tool);sk_ring_stock_destroy(origin_stock);
    sk_rake_tool_destroy(t);
    sk_ring_stock_destroy(s1);sk_ring_stock_destroy(s4);sk_ring_stock_destroy(s8);
    sk_ring_stock_destroy(pr_a);sk_ring_stock_destroy(pr_b);
}

}
int main() {try{analytic();concave();rotational_convergence();thread_identical(4);thread_identical(8);paired_domains();multi_region_lazy_and_seam();}catch(const std::exception&e){std::printf("FAIL after %d checks: %s\n",checks,e.what());return 1;}
std::printf("Rake sweep: %d checks passed\n",checks);return 0;}
