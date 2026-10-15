#include "engine_errors.hpp"
#include <atomic>
#include <cassert>
#include <thread>

struct ForeignFailure {};
std::atomic<int> foreign_calls{0};
void foreign_handler(const char*) {++foreign_calls; throw ForeignFailure{};}

void exhaust_native_stack() {
    char error[1024]{};
    auto* spec = mj_parseXMLString("<mujoco><size memory='1M'/></mujoco>",nullptr,error,sizeof(error));
    assert(spec);
    auto* model = mj_compile(spec,nullptr); assert(model); mj_deleteSpec(spec);
    auto* data = mj_makeData(model); assert(data);
    bool caught = false;
    try {
        nksim_mujoco::engine_errors::Scope scope;
        mj_markStack(data);
        mj_stackAllocNum(data,1024*1024); // Real fatal C-engine allocation path.
    } catch (const nksim_mujoco::engine_errors::Failure&) {caught = true;}
    assert(caught && nksim_mujoco::engine_errors::scope_depth == 0);
    mj_deleteData(data); mj_deleteModel(model);
}

int main() {
    mju_user_error = foreign_handler;
    exhaust_native_stack();
    std::thread first(exhaust_native_stack), second(exhaust_native_stack);
    first.join(); second.join();
    bool chained = false;
    try {mju_error("Expected foreign engine error");} catch (const ForeignFailure&) {chained = true;}
    assert(chained && foreign_calls == 1);
}
