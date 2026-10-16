// Isolated linear-algebra experiment for dense NoSlip constraint assembly.
// This benchmark does not change MuJoCo, contacts, friction or runtime defaults.
#include <mujoco/mujoco.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <stdexcept>
#include <vector>

namespace {
using Clock=std::chrono::steady_clock;
void reference(double* result,const double* rows,double* transposed,int count,int width) {
    mju_transpose(transposed,rows,count,width);
    mju_sqrMatTD(result,transposed,nullptr,width,count);
}
void blocked_rows(double* result,const double* rows,int count,int width) {
    constexpr int tile=32;
    for (int ib=0;ib<count;ib+=tile) for (int jb=0;jb<=ib;jb+=tile)
        for (int i=ib;i<std::min(count,ib+tile);++i)
            for (int j=jb;j<std::min({count,jb+tile,i+1});++j) {
                const double value=mju_dot(rows+i*width,rows+j*width,width);
                result[i*count+j]=result[j*count+i]=value;
            }
}
int number(const char* text,int maximum) {
    char* end=nullptr;const long value=std::strtol(text,&end,10);
    if (end==text || *end || value<1 || value>maximum) throw std::runtime_error("Invalid positive benchmark dimension/repeat count");
    return static_cast<int>(value);
}
void trial(int count,int width,int repeats,bool sparse_blocks) {
    std::vector<double> rows(static_cast<size_t>(count)*width),transposed(rows.size());
    std::vector<double> expected(static_cast<size_t>(count)*count),actual(expected.size());
    // Deterministic synthetic rows. Blocks emulate independent contact groups,
    // not actual cabinet Jacobians or a new physical qualification fixture.
    for (int i=0;i<count;++i) for (int j=0;j<width;++j) {
        const bool active=!sparse_blocks || j/6==(i%std::max(1,(width+5)/6));
        rows[i*width+j]=active ? std::sin((i+1)*0.13+(j+1)*0.37) : 0;
    }
    reference(expected.data(),rows.data(),transposed.data(),count,width);
    blocked_rows(actual.data(),rows.data(),count,width);
    double maximum_error=0,maximum_value=0;
    for (size_t i=0;i<expected.size();++i) {
        if (!std::isfinite(actual[i])) throw std::runtime_error("Nonfinite Gram result");
        maximum_error=std::max(maximum_error,std::abs(actual[i]-expected[i]));
        maximum_value=std::max(maximum_value,std::abs(expected[i]));
    }
    const double error_bound=64*std::numeric_limits<double>::epsilon()*width*std::max(1.0,maximum_value);
    if (maximum_error>error_bound) throw std::runtime_error("Row Gram differs from the reference beyond floating-point accumulation tolerance");
    double reference_seconds=std::numeric_limits<double>::infinity(),row_seconds=reference_seconds;
    for (int repeat=0;repeat<repeats;++repeat) {
        const auto measure=[&](bool use_rows) {
            const auto begin=Clock::now();
            if (use_rows) blocked_rows(actual.data(),rows.data(),count,width);
            else reference(expected.data(),rows.data(),transposed.data(),count,width);
            return std::chrono::duration<double>(Clock::now()-begin).count();
        };
        // Alternate ordering; report best samples to reduce scheduler noise.
        for (int order=0;order<2;++order) {
            const bool use_rows=(repeat+order)%2;
            const auto elapsed=measure(use_rows);
            if (use_rows) row_seconds=std::min(row_seconds,elapsed);
            else reference_seconds=std::min(reference_seconds,elapsed);
        }
    }
    // Observable checksum prevents the result from becoming dead benchmark work.
    double checksum=0;for (int i=0;i<count;++i) checksum+=actual[i*count+i];
    std::printf("{\"rows\":%d,\"width\":%d,\"pattern\":\"%s\",\"repeats\":%d,\"referenceSeconds\":%.9g,\"blockedRowsSeconds\":%.9g,\"speedup\":%.9g,\"maximumError\":%.9g,\"errorBound\":%.9g,\"checksum\":%.17g}\n",
        count,width,sparse_blocks ? "six-column-blocks" : "dense",repeats,reference_seconds,row_seconds,
        reference_seconds/row_seconds,maximum_error,error_bound,checksum);
    std::fflush(stdout);
}
}
int main(int argc,char** argv) {
    try {
        if (argc!=1 && argc!=4) throw std::runtime_error("Usage: dense_gram [ROWS WIDTH REPEATS] (max 4096, 256, 100)");
        if (argc==4) {
            const int count=number(argv[1],4096),width=number(argv[2],256),repeats=number(argv[3],100);
            for (bool blocks:{false,true}) trial(count,width,repeats,blocks);
        } else for (int count:{64,512,2600}) for (int width:{8,32,64})
            for (bool blocks:{false,true}) trial(count,width,5,blocks);
        return 0;
    } catch (const std::exception& error) {std::fprintf(stderr,"Dense Gram benchmark: %s\n",error.what());return 1;}
}
