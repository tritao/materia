// C-ABI resource regression for simultaneous lossless component extraction.
// Geometry checks run everywhere; glibc also measures live retained allocation.
#include "stockkit.h"
#include <algorithm>
#include <array>
#include <cstdlib>
#include <cmath>
#include <cstdio>
#include <vector>
#if defined(__GLIBC__)
#include <malloc.h>
#endif

#define require(condition) do { \
    if (!(condition)) { \
        std::fprintf(stderr,"Failed at line %d: %s\n",__LINE__,#condition); \
        std::abort(); \
    } \
} while (0)

static size_t live_heap() {
#if defined(__GLIBC__)
#if __GLIBC_PREREQ(2, 33)
    auto m = mallinfo2(); return size_t(m.uordblks) + size_t(m.hblkhd);
#endif
#endif
    return 0;
}
static sk_stock_info info(sk_stock_handle stock) {
    sk_stock_info out{}; out.struct_size=sizeof out;
    require(sk_stock_get_info(stock,&out)==SK_OK); return out;
}
int main() {
    sk_lattice lattice{}; lattice.struct_size=sizeof lattice; lattice.axes=7;
    lattice.spacing=.5;
    for(int a=0;a<3;++a) {lattice.origin[a]=.25;lattice.count[a]=129;}
    std::vector<double> positions; std::vector<uint32_t> triangles;
    const uint32_t faces[]={0,2,1,0,3,2,4,5,6,4,6,7,0,1,5,0,5,4,
        1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    for(int z=0;z<2;++z) for(int y=0;y<2;++y) for(int x=0;x<2;++x) {
        double lo[]={1.+32*x,1.+32*y,1.+32*z};
        uint32_t base=uint32_t(positions.size()/3);
        for(auto corner:std::array<std::array<int,3>,8>{{{0,0,0},{1,0,0},{1,1,0},{0,1,0},
                {0,0,1},{1,0,1},{1,1,1},{0,1,1}}})
            for(int a=0;a<3;++a) positions.push_back(lo[a]+24*corner[a]);
        for(auto index:faces) triangles.push_back(base+index);
    }
    sk_stock_handle source{};
    require(sk_stock_create_mesh(&lattice,positions.data(),uint32_t(positions.size()),
        triangles.data(),uint32_t(triangles.size()),&source)==SK_OK);
    auto initial=info(source);
    uint32_t count=8;std::vector<sk_component> components(count);
    require(sk_stock_components(source,components.data(),&count)==SK_OK && count==8);
    sk_snapshot_handle saved{};require(sk_stock_snapshot(source,&saved)==SK_OK);
    size_t before=live_heap();double volume=0;
    std::vector<sk_stock_handle> held;
    for(uint32_t i=0;i<count;++i) {
        sk_stock_handle part{};require(sk_stock_create_empty(&lattice,&part)==SK_OK);
        require(sk_stock_restore(part,saved)==SK_OK);double removed=0;
        require(sk_stock_retain_component(part,components[i].id,&removed)==SK_OK);
        volume+=info(part).volume;
        for(uint32_t j=0;j<count;++j) {
            double p[3];for(int a=0;a<3;++a) p[a]=(components[j].min[a]+components[j].max[a])/2;
            uint32_t work=0,proved=99;
            require(sk_stock_material_segment(part,0,p[0],p[1],p[2],p[0]+1,1000000,&work,&proved)==SK_OK);
            require(proved==uint32_t(i==j));
        }
        held.push_back(part);
    }
    size_t after=live_heap(),growth=after>before ? after-before : 0;
    // Allow per-grid metadata, changed boundary tiles and allocator overhead;
    // exclude a complete private complement for every one of the eight parts.
    size_t bound=size_t(initial.bytes)*6+4*1024*1024;
    std::printf("8 simultaneous components: source estimate=%llu, retained heap growth=%zu, bound=%zu bytes\n",
        static_cast<unsigned long long>(initial.bytes),growth,bound);std::fflush(stdout);
    require(std::abs(volume-initial.volume)<=1e-12*initial.volume);
    require(info(source).volume==initial.volume);
    bool bounded=before==0 || growth<=bound;
    for(auto part:held) sk_stock_destroy(part);
    sk_snapshot_destroy(saved);sk_stock_destroy(source);
    return bounded ? 0 : 1;
}
