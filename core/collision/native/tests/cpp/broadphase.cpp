#include "broadphase_scene.hpp"
#include <coal/hfield.h>
#include <cstdio>
#include <cstdlib>

namespace {
int failures=0;
void expect(bool value,const char *what) {
    if(!value) {std::printf("FAILED: %s\n",what);++failures;}
}
bool equal(double a,double b) {return a==b || (std::isnan(a) && std::isnan(b));}
bool equal(const ck::PairResult &a,const ck::PairResult &b) {
    if(a.a!=b.a || a.b!=b.b || a.body_a!=b.body_a || a.body_b!=b.body_b ||
       !equal(a.distance,b.distance) || !equal(a.required,b.required))return false;
    for(int k=0;k<3;++k)if(!equal(a.point_a[k],b.point_a[k]) || !equal(a.point_b[k],b.point_b[k]) ||
                           !equal(a.normal[k],b.normal[k]))return false;
    return true;
}
void equal(const std::vector<ck::PairResult> &a,const std::vector<ck::PairResult> &b,const char *what) {
    if(a.size()!=b.size()) {expect(false,what);return;}
    for(size_t i=0;i<a.size();++i)if(!equal(a[i],b[i])) {expect(false,what);return;}
}
void compare(ck::World &loop,ck::World &tree) {
    std::vector<ck::PairResult> a,b;
    for(double margin : {-0.02,0.0,0.005,0.25}) {
        expect(loop.check(margin,a)==tree.check(margin,b),"check support identical");
        equal(a,b,"check ids, bodies and order identical");
    }
    for(double query : {-0.03,0.0,0.005,0.5}) {
        expect(loop.distances(query,a)==tree.distances(query,b),"distance support identical");
        equal(a,b,"signed distances, witnesses, normals and stable order identical");
    }
    const double table[4]={0.005,0.0005,0.0005,0.001};
    const ck::Margins margins{2,table};
    std::vector<double> inflation(loop.body_count(),0.0);
    for(size_t i=0;i<inflation.size();++i)inflation[i]=0.01*(i%4);
    for(const double *extra : {static_cast<const double *>(nullptr),static_cast<const double *>(inflation.data())}) {
        bool fa=false,fb=false;ck::PairResult pa,pb;
        expect(loop.violation(margins,extra,fa,pa)==tree.violation(margins,extra,fb,pb),"violation support identical");
        expect(fa==fb && (!fa || equal(pa,pb)),"first violation and per-group/body required margin identical");
        bool any=false;
        expect(tree.any_violation(margins,extra,any) && any==fa,"boolean planner query agrees with ordered query");
        expect(loop.any_violation(margins,extra,any) && any==fa,"boolean pair loop agrees with ordered query");
        expect(tree.any_violation(margins,extra,any) && any==fa,"recent blocker is rechecked");
    }
    // Equal query partitions must produce the same certificate through the
    // exhaustive loop and inflated proxy trees, including recent blockers.
    for (int mode=0;mode<3;++mode) {
        std::vector<int32_t> rigid(loop.body_count(),0);
        for (size_t body=0;body<rigid.size();++body) rigid[body]=mode==0 ? 0 : mode==1 ? 1 : 1+body%3;
        bool loop_blocked=false,tree_blocked=false;
        expect(loop.any_violation(margins,inflation.data(),loop_blocked,rigid.data()) &&
               tree.any_violation(margins,inflation.data(),tree_blocked,rigid.data()) && loop_blocked==tree_blocked,
               "rigid relative bounds agree between pair loop and swept proxy tree");
    }
    std::unordered_map<uint64_t,uint32_t> indices;
    std::vector<double> relative_bounds;
    for(uint32_t body=0;body+1<loop.body_count();++body) {
        indices.emplace(ck::relative_pair_key(body,body+1),uint32_t(relative_bounds.size()));
        relative_bounds.push_back(0.001*(body%5));
    }
    ck::RelativeInflation relative{&indices,relative_bounds.data()};
    bool relative_loop=false,relative_tree=false;
    expect(loop.any_violation(margins,inflation.data(),relative_loop,nullptr,&relative) &&
           tree.any_violation(margins,inflation.data(),relative_tree,nullptr,&relative) && relative_loop==relative_tree,
           "sparse relative bounds agree between exhaustive loop and independently inflated broadphase");
    bool fa=false,fb=false;ck::PairResult pa,pb;
    expect(loop.closest(margins,fa,pa)==tree.closest(margins,fb,pb),"closest support identical");
    expect(fa==fb && (!fa || equal(pa,pb)),"closest pair, distance, witnesses and required margin identical");
}
const double identity[7]={0,0,0,0,0,0,1};
}

int main() {
    // Compound policy may contain many possible pairs. Far geometry must not
    // allocate a narrow-phase solver per pair before broad-phase filtering.
    {
        ck::World compound;
        const auto moving=compound.add_body(0),fixed=compound.add_body(0);
        compound.set_body_static(fixed,true);
        for (int i=0;i<200;++i) {
            const double a[7]={i*0.1,0,0,0,0,0,1},b[7]={i*0.1,1,0,0,0,0,1};
            compound.add(moving,a,std::make_shared<coal::Box>(0.01,0.01,0.01),false);
            compound.add(fixed,b,std::make_shared<coal::Box>(0.01,0.01,0.01),false);
        }
        const double table[1]={0.001};ck::Margins margins{1,table};bool found=false;
        expect(compound.any_violation(margins,nullptr,found) && !found,"separated compound is clear");
        auto storage=compound.query_storage();
        expect(storage.collisions==0 && storage.distances==0,"broad-phase-rejected compound pairs allocate no narrow-phase kernels");
        const double contact[7]={0,1,0,0,0,0,1};compound.set_body_pose(moving,contact);
        expect(compound.any_violation(margins,nullptr,found) && found,"moved compound lazily detects contact");
        storage=compound.query_storage();
        expect(storage.collisions+storage.distances==1,"boolean query allocates only the first actual blocker kernel");
        ck::PairResult result;
        expect(compound.pair_distance(1,2,result) && result.distance<0,"direct pair distances also initialize a distance kernel");
        std::vector<ck::PairResult> measured;
        expect(compound.distances(0.001,measured) && measured.size()==200,"ordered compound distances initialize all actual near pairs");
        storage=compound.query_storage();
        expect(storage.collisions+storage.distances<=201,"distance kernels stay proportional to nearby pairs");
    }

    // Distant objects must not retain heavyweight narrow-phase solvers. Moving
    // a previously distant pair into range must still create and use its solver.
    {
        ck::World sparse(0);
        const auto moving = sparse.add_body(0);
        auto box = std::make_shared<coal::Box>(1,1,1);
        const auto moving_object = sparse.add(moving,identity,box,false);
        uint32_t first_fixed = 0;
        for (int i=1;i<=300;++i) {
            const double position[7]={10.0*i,0,0,0,0,0,1};
            const auto fixed=sparse.add(-1,position,box,false);
            if(i==1) first_fixed=fixed;
        }
        const double margin=0.01;
        const ck::Margins margins{1,&margin};
        bool found=false;ck::PairResult hit;
        expect(sparse.violation(margins,nullptr,found,hit) && !found,"distant scene is clear");
        auto storage=sparse.query_storage();
        expect(storage.pairs==300 && storage.collisions==0 && storage.distances==0,
               "broadphase-rejected pairs retain no narrow-phase solver state");
        const double near[7]={10,0,0,0,0,0,1};
        sparse.set_body_pose(moving,near);
        expect(sparse.violation(margins,nullptr,found,hit) && found && hit.a==moving_object && hit.b==first_fixed,
               "previously distant pair is queried after movement");
        storage=sparse.query_storage();
        expect(storage.collisions==1 && storage.distances==1,"only measured pair retains query state");
        std::vector<ck::PairResult> all;
        expect(sparse.distances(INFINITY,all) && all.size()==300,"unbounded distance query still measures every pair");
        storage=sparse.query_storage();
        expect(storage.collisions==1 && storage.distances==300,"distance queries do not allocate collision solvers");
        sparse.set_object_rule(moving_object,first_fixed,CK_RULE_ALLOW,CK_PAIR_PROCESS_CONTACT);
        expect(sparse.violation(margins,nullptr,found,hit) && !found,"rule mutation drops former blocker");
        storage=sparse.query_storage();
        expect(storage.pairs==299 && storage.collisions==0 && storage.distances==0,"rebuild releases obsolete solver state");
    }

    // One authored scene, run above and below the policy threshold. Exact
    // equality includes pair ordering and every numeric result field.
    ck_test::Cell loop(100,std::numeric_limits<size_t>::max()),tree(100,ck::World::kBroadphaseThreshold);
    for(int i=0;i<40;++i) {loop.move(i*0.17);tree.move(i*0.17);compare(loop.world,tree.world);}
    for(auto *cell : {&loop,&tree}) {
        cell->world.set_inflation(cell->links[5],0.02);
        cell->world.set_object_rule(cell->boxes[0],cell->boxes[1],CK_RULE_CHECK,0);
        cell->world.set_object_rule(cell->links[0],cell->boxes[0],CK_RULE_ALLOW,CK_PAIR_PROCESS_CONTACT);
    }
    compare(loop.world,tree.world);

    // Motion certificates have very different bounds per body. Alternate
    // large, tiny and zero bounds, also issuing ordinary queries in between:
    // proxy boxes must shrink and follow changed poses, without mutating the
    // actual collision geometry, ordered witnesses or recent-blocker policy.
    for (int sample=0;sample<30;++sample) {
        loop.move(0.29*sample);tree.move(0.29*sample);
        std::vector<double> inflation(loop.world.body_count(),0.0);
        for (size_t body=0;body<inflation.size();++body)
            inflation[body]=(sample%3==0 ? 0.0 : body==size_t(sample%6) ? 2.0 : 1e-8*(body+1));
        for (double ceiling : {-1.0,0.0,0.002}) {
            const double table[4]={0.005,0.0005,0.0005,0.001};
            const ck::Margins margins{2,table,sample%2==0,ceiling};
            bool expected=false,actual=false;ck::PairResult pair;
            expect(loop.world.violation(margins,inflation.data(),expected,pair) &&
                   tree.world.any_violation(margins,inflation.data(),actual) && expected==actual,
                   "heterogeneous motion bounds agree with exhaustive narrow phase");
        }
        compare(loop.world,tree.world);
    }
    const auto la=loop.world.allow_overlapping({0,1,2,3,4,5});
    const auto ta=tree.world.allow_overlapping({0,1,2,3,4,5});
    expect(la==ta,"reference-overlap marking identical");
    compare(loop.world,tree.world);

    // Reattach, explicitly checked static pairs, and later fixed-body pose
    // updates exercise both tree membership rebuilds and incremental updates.
    for(auto *cell : {&loop,&tree}) {
        auto fixed=cell->world.add_body(0);cell->world.set_body_static(fixed,true);
        cell->world.attach(cell->boxes[0],fixed,identity);
        double value[7]={0,0,1,0,0,0,1};cell->world.set_body_pose(fixed,value);
    }
    compare(loop.world,tree.world);
    for(auto *cell : {&loop,&tree}) {
        double value[7]={0.12,0,1.1,0,0,0,1};cell->world.set_body_pose(6,value);
        cell->move(2.4);
    }
    compare(loop.world,tree.world);
    // An unbounded query must not discard poses pending in an existing tree.
    loop.move(3.2);tree.move(3.2);
    std::vector<ck::PairResult> a,b;
    loop.world.distances(INFINITY,a);tree.world.distances(INFINITY,b);
    equal(a,b,"unbounded distance query identical");compare(loop.world,tree.world);
    for(auto *cell : {&loop,&tree}) {
        cell->world.remove(cell->boxes.back());
        cell->world.attach(cell->boxes[0],-1,identity);
        cell->world.set_object_rule(cell->boxes[0],cell->boxes[1],CK_RULE_DEFAULT,0);
    }
    compare(loop.world,tree.world);

    // The production policy crosses its threshold as checked pairs disappear
    // and return. Poses made during the loop interval must reach the new tree.
    for(auto *cell : {&loop,&tree}) {
        cell->world.set_body_static(cell->bodies[4],true);
        cell->world.set_body_static(cell->bodies[5],true);
        cell->move(3.6);
    }
    compare(loop.world,tree.world);
    for(auto *cell : {&loop,&tree}) {
        cell->world.set_body_static(cell->bodies[4],false);
        cell->world.set_body_static(cell->bodies[5],false);
        cell->move(3.9);
    }
    compare(loop.world,tree.world);

    // Infinite shapes bypass the finite tree; updated height-field bounds do
    // not require changing topology or rebuilding narrow-phase functions.
    std::array<uint32_t,2> fields;
    size_t i=0;
    for(auto *cell : {&loop,&tree}) {
        double at[7]={0,0,-0.5,0,0,0,1};
        cell->world.add(-1,at,std::make_shared<coal::Halfspace>(coal::Vec3s::UnitZ(),0.0),false);
        coal::MatrixXs heights=coal::MatrixXs::Zero(3,3);
        fields[i++]=cell->world.add(-1,at,std::make_shared<coal::HeightField<coal::OBBRSS>>(2,2,heights,-1),true);
    }
    compare(loop.world,tree.world);
    double heights[9]={0,0.1,0,0.1,0.2,0.1,0,0.1,0};
    expect(loop.world.set_heights(fields[0],heights,9) && tree.world.set_heights(fields[1],heights,9),"heights updated");
    compare(loop.world,tree.world);

    // Equality at zero and at an exact positive AABB margin includes contact,
    // even though coal's tree traversal prunes with strict less-than.
    ck::World small(std::numeric_limits<size_t>::max()),large(0);
    for(auto *world : {&small,&large}) {
        auto body=world->add_body(0);
        world->add(body,identity,std::make_shared<coal::Box>(1,1,1),false);
        double touching[7]={1,0,0,0,0,0,1};
        world->add(-1,touching,std::make_shared<coal::Box>(1,1,1),false);
        touching[0]=1.25;
        world->add(-1,touching,std::make_shared<coal::Box>(1,1,1),false);
    }
    compare(small,large);
    small.check(0,a);large.check(0,b);
    expect(a.size()==1 && b.size()==1,"zero-margin boundary contact retained");
    small.check(0.25,a);large.check(0.25,b);
    expect(a.size()==2 && b.size()==2,"exact positive-margin contact retained");
    // Flags do not expose a pair order, but must retain all margin contexts
    // and must not reuse a stale answer from the recent-blocker hint.
    for(double margin : {0.0,0.25,0.5}) for(double ceiling : {-1.0,0.0,0.1}) {
        double table[1]={margin};ck::Margins margins{1,table,false,ceiling};
        for(bool contact : {false,true}) {
            margins.contact=contact;
            bool ordered=false,any=false;ck::PairResult pair;
            expect(large.violation(margins,nullptr,ordered,pair) && large.any_violation(margins,nullptr,any) && ordered==any,
                   "boolean boundary and ceiling contexts agree");
        }
    }
    for(auto *world : {&small,&large}) {
        double away[7]={10,0,0,0,0,0,1};world->set_body_pose(0,away);
    }
    compare(small,large);
    // A dock touch rule must not require a stationary-tree self traversal.
    // Retain its exact contact/air margins, ordering and pose/rule invalidation,
    // including scenes with no moving objects at all.
    ck::World fixedLoop(std::numeric_limits<size_t>::max()),fixedTree(0);
    for(auto *world : {&fixedLoop,&fixedTree}) {
        auto body=world->add_body(0);world->set_body_static(body,true);
        auto first=world->add(body,identity,std::make_shared<coal::Box>(0.2,0.2,0.2),false);
        double at[7]={0.21,0,0,0,0,0,1};
        auto second=world->add(-1,at,std::make_shared<coal::Box>(0.2,0.2,0.2),false);
        world->set_object_rule(first,second,CK_RULE_TOUCH,CK_PAIR_DECLARED_CONTACT);
        world->set_object_margins(first,second,0.02,0.0);
        // Dense, intentionally overlapping stationary fixture geometry remains
        // excluded by the ordinary static policy.
        for(int k=0;k<64;++k) world->add(-1,identity,std::make_shared<coal::Box>(0.1,0.1,0.1),false);
    }
    compare(fixedLoop,fixedTree);
    for(auto *world : {&fixedLoop,&fixedTree}) {
        double at[7]={0.05,0,0,0,0,0,1};world->set_body_pose(0,at);
    }
    compare(fixedLoop,fixedTree);
    for(auto *world : {&fixedLoop,&fixedTree}) world->set_object_rule(1,2,CK_RULE_DEFAULT,0);
    compare(fixedLoop,fixedTree);
    for(auto *world : {&fixedLoop,&fixedTree}) world->set_body_static(0,false);
    compare(fixedLoop,fixedTree);
    // Sparse override maxima may be reused, but not the per-query air/contact
    // selection, ceiling or inflation. Raising/removing an override must not
    // leave a stale search radius that hides a violating pair.
    ck::World marginLoop(std::numeric_limits<size_t>::max()),marginTree(0);
    for(auto *world : {&marginLoop,&marginTree}) {
        auto body=world->add_body(0);
        world->add(body,identity,std::make_shared<coal::Box>(0.2,0.2,0.2),false);
        double at[7]={0.25,0,0,0,0,0,1};
        world->add(-1,at,std::make_shared<coal::Box>(0.2,0.2,0.2),false);
        at[0]=0.7;world->add(-1,at,std::make_shared<coal::Box>(0.2,0.2,0.2),false);
    }
    auto compareMargins = [&]() {
        const double table[1]={0.005};
        for(bool contact : {false,true}) for(double ceiling : {-1.0,0.0,0.03,0.2}) {
            const ck::Margins margins{1,table,contact,ceiling};
            const double inflation[1]={0.02};
            for(const double *extra : {static_cast<const double *>(nullptr),inflation}) {
                bool a=false,b=false,any=false;ck::PairResult pa,pb;
                expect(marginLoop.violation(margins,extra,a,pa) && marginTree.violation(margins,extra,b,pb),"edited sparse margins remain supported");
                expect(a==b && (!a || equal(pa,pb)),"cached sparse maximum preserves exact ordered violation");
                expect(marginTree.any_violation(margins,extra,any) && any==a,"cached sparse maximum preserves boolean query");
            }
        }
    };
    compareMargins();
    for(const auto &value : {std::array<double,2>{0.1,0.0},{0.0,0.1},{0.02,0.01},{0.6,0.6},{-1.0,-1.0}}) {
        for(auto *world : {&marginLoop,&marginTree}) world->set_object_margins(1,2,value[0],value[1]);
        compareMargins();
    }
    for(auto *world : {&marginLoop,&marginTree}) {
        world->set_object_margins(1,2,0.6,0.6);
        world->set_object_margins(1,3,0.6,0.0);
    }
    compareMargins();
    for(auto *world : {&marginLoop,&marginTree}) world->remove(2);
    compareMargins();
    // A planner halves an edge, so its motion bounds shrink from query to query on one world. The tree must follow
    // them down: a narrow query after a wide one reaches the same few pairs as on a world that never saw the wide one.
    {
        ck::World reused(0),fresh(0);
        for(auto *world : {&reused,&fresh}) {
            auto body=world->add_body(0);
            world->add(int32_t(body),identity,std::make_shared<coal::Box>(0.2,0.2,0.2),false);
            for(int k=0;k<500;++k) {
                double at[7]={0.5+k,0,0,0,0,0,1};
                world->add(-1,at,std::make_shared<coal::Box>(0.2,0.2,0.2),false);
            }
        }
        const double table[1]={0.005},wide[1]={1000.0},narrow[1]={0.01};
        const ck::Margins margins{1,table};bool found=false;
        expect(reused.any_violation(margins,wide,found) && found,"a wide motion bound reaches the row");
        expect(reused.any_violation(margins,narrow,found) && !found,"a narrow motion bound is clear after a wide one");
        expect(fresh.any_violation(margins,narrow,found) && !found,"a narrow motion bound is clear on a fresh world");
        expect(reused.broadphase_tests()<=fresh.broadphase_tests()+8,"the broadphase shrinks with the motion bound");
    }
    // Unsupported checked pairs must still refuse, even after a supported
    // query found a blocker that could otherwise short-circuit the query.
    coal::MatrixXs unsupportedHeights=coal::MatrixXs::Zero(3,3);
    large.add(-1,identity,std::make_shared<coal::HeightField<coal::OBBRSS>>(2,2,unsupportedHeights,-1),true);
    large.add(0,identity,std::make_shared<coal::HeightField<coal::OBBRSS>>(2,2,unsupportedHeights,-1),true);
    double table[1]={0.005};ck::Margins margins{1,table};bool found=false;
    expect(!large.any_violation(margins,nullptr,found),"unsupported pairs refuse the boolean query");
    if(failures)return EXIT_FAILURE;
    std::printf("broadphase: loop and tree results are exactly identical\n");
}
