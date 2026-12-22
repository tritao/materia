#include "rake.hpp"
#include <algorithm>
#include <cmath>
#include <limits>

namespace stockkit {
namespace {
constexpr double tau=6.28318530717958647692;
struct P2 { double x,y; };
double cross(P2 a,P2 b,P2 c) {return (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x);}
RakePoint minus(RakePoint a,RakePoint b) {return {a[0]-b[0],a[1]-b[1],a[2]-b[2]};}
RakePoint cross3(RakePoint a,RakePoint b) {return {a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]};}
double norm(RakePoint a) {return std::sqrt(a[0]*a[0]+a[1]*a[1]+a[2]*a[2]);}
void hull(std::vector<P2>& p,std::vector<P2>& h) {
    h.clear();
    std::sort(p.begin(),p.end(),[](P2 a,P2 b){return a.x<b.x || (a.x==b.x&&a.y<b.y);});
    p.erase(std::unique(p.begin(),p.end(),[](P2 a,P2 b){return a.x==b.x&&a.y==b.y;}),p.end());
    if(p.size()<3)return;
    for(auto a:p) {while(h.size()>1 && cross(h[h.size()-2],h.back(),a)<=0)h.pop_back();h.push_back(a);}
    auto bottom=h.size();
    for(size_t k=p.size()-1;k-->0;) {auto a=p[k];while(h.size()>bottom && cross(h[h.size()-2],h.back(),a)<=0)h.pop_back();h.push_back(a);}
    h.pop_back();
}
using Arc=std::pair<double,double>;
// Polygon edge arithmetic is independent of the sampled circle radius.
// Precompute inverse edge length eagerly so each radius check multiplies.
struct CircleEdge { double numerator,nx,ny,inv_scale,centre; bool centre_ready; };
void circle_edges(const std::vector<P2>& polygon,std::vector<CircleEdge>& edges) {
    edges.clear();
    const size_t n=polygon.size();
    for(size_t k=0;k<n;++k) {
        P2 a=polygon[k],b=polygon[(k+1)%n];
        double nx=a.y-b.y,ny=b.x-a.x;
        double scale=std::sqrt(nx*nx+ny*ny);
        edges.push_back({nx*a.x+ny*a.y,nx,ny,scale>0.0?1.0/scale:0.0,0.0,false});
    }
}
void circle_inside(std::vector<CircleEdge>& edges,double radius,
    std::vector<Arc>& spans,std::vector<Arc>& next) {
    spans.clear();spans.push_back({0,tau});
    const double inv_r=1.0/radius;
    for(auto &edge:edges) {
        if(spans.empty())break;
        double d=edge.numerator*edge.inv_scale*inv_r;
        if(d>=1){spans.clear();return;}
        if(d<=-1)continue;
        if(!edge.centre_ready){edge.centre=std::atan2(edge.ny,edge.nx);edge.centre_ready=true;}
        double centre=edge.centre,half=std::acos(d),lo=centre-half,hi=centre+half;
        while(lo<0){lo+=tau;hi+=tau;}
        while(lo>=tau){lo-=tau;hi-=tau;}
        std::array<Arc,2> allowed;size_t count;
        if(hi<=tau){allowed[0]={lo,hi};count=1;}
        else {allowed[0]={0,hi-tau};allowed[1]={lo,tau};count=2;}
        next.clear();
        for(auto span:spans)for(size_t i=0;i<count;++i) {
            auto t=allowed[i];double l=std::max(span.first,t.first),h=std::min(span.second,t.second);
            if(l<h)next.push_back({l,h});
        }
        spans.swap(next);
    }
}
struct CutArc { size_t bin; Arc arc; };
void merge_and_cut(RingStock &stock,std::vector<std::vector<CutArc>>& results,uint32_t gash,uint32_t pass) {
    const auto &g=stock.grid;
    const size_t bins=size_t(g.radial_count)*g.axial_count;
    std::vector<size_t> counts(bins,0);
    size_t total=0;
    for(const auto &result:results) {
        total+=result.size();
        for(const auto &cut:result)counts[cut.bin]++;
    }
    if(total==0)return;
    std::vector<std::vector<Arc>> removed(bins);
    for(size_t b=0;b<bins;++b)if(counts[b]>0)removed[b].reserve(counts[b]);
    for(auto &result:results) {
        for(const auto &cut:result)removed[cut.bin].push_back(cut.arc);
        std::vector<CutArc>().swap(result);
    }
    std::vector<sk_ring_cut> cuts;
    cuts.reserve(std::min(total,bins*2));
    const double eps=32*std::numeric_limits<double>::epsilon();
    for(uint32_t z=0;z<g.axial_count;++z)for(uint32_t r=0;r<g.radial_count;++r) {
        auto &arcs=removed[size_t(z)*g.radial_count+r];
        if(arcs.empty())continue;
        if(arcs.size()>1)std::sort(arcs.begin(),arcs.end());
        double lo=arcs[0].first,hi=arcs[0].second;
        auto emit=[&](){cuts.push_back({sizeof(sk_ring_cut),r,z,1,lo,hi-lo,gash,pass});};
        for(size_t k=1;k<arcs.size();++k) {
            if(arcs[k].first<=hi+eps*std::max(1.0,std::abs(hi)))hi=std::max(hi,arcs[k].second);
            else {emit();lo=arcs[k].first;hi=arcs[k].second;}
        }
        emit();
    }
    stock.cut(cuts.data(),uint32_t(cuts.size()));
}
RakePoint transform(RakePoint p,const sk_rake_pose &pose) {
    RakePoint out{};
    for(int i=0;i<3;++i)out[i]=pose.translation[i]+pose.rotation[3*i]*p[0]+pose.rotation[3*i+1]*p[1]+pose.rotation[3*i+2]*p[2];
    return out;
}
}

bool build_rake_tool(const double *vertices,uint32_t vertex_count,const sk_rake_region *regions,
    uint32_t region_count,uint32_t gashes,RakeTool &out) {
    if(!vertices||!regions||!region_count||gashes<2||gashes>256||vertex_count<3)return false;
    out.gashes.resize(gashes);
    for(uint32_t region=0;region<region_count;++region) {
        const auto &r=regions[region];
        if(r.struct_size!=sizeof(r)||r.gash>=gashes||r.count<3||r.first>vertex_count||r.count>vertex_count-r.first)return false;
        std::vector<RakePoint> points;
        for(uint32_t k=0;k<r.count;++k) {
            auto i=3ull*(r.first+k);RakePoint p{vertices[i],vertices[i+1],vertices[i+2]};
            for(double v:p)if(!std::isfinite(v))return false;
            if(points.empty()||norm(minus(p,points.back()))>1e-12)points.push_back(p);
        }
        if(points.size()>2&&norm(minus(points.front(),points.back()))<1e-12)points.pop_back();
        if(points.size()<3)return false;
        RakePoint n{};
        for(size_t k=1;k+1<points.size();++k) {
            auto candidate=cross3(minus(points[k],points[0]),minus(points[k+1],points[0]));
            if(norm(candidate)>norm(n))n=candidate;
        }
        double magnitude=norm(n);if(!std::isfinite(magnitude)||magnitude<=1e-14)return false;
        for(auto p:points) {
            auto d=minus(p,points[0]);
            if(std::abs(d[0]*n[0]+d[1]*n[1]+d[2]*n[2])/magnitude>1e-8)return false;
        }
        int drop=0;for(int k=1;k<3;++k)if(std::abs(n[k])>std::abs(n[drop]))drop=k;
        int u=(drop+1)%3,v=(drop+2)%3;
        std::vector<P2> p;for(auto q:points)p.push_back({q[u],q[v]});
        double area=0;for(size_t k=0;k<p.size();++k)area+=p[k].x*p[(k+1)%p.size()].y-p[k].y*p[(k+1)%p.size()].x;
        if(!std::isfinite(area)||area==0)return false;
        std::vector<uint32_t> remaining;for(uint32_t k=0;k<p.size();++k)remaining.push_back(k);
        if(area<0)std::reverse(remaining.begin(),remaining.end());
        auto &mesh=out.gashes[r.gash];uint32_t base=uint32_t(mesh.vertices.size());
        mesh.vertices.insert(mesh.vertices.end(),points.begin(),points.end());
        while(remaining.size()>2) {
            bool ear=false;
            for(size_t k=0;k<remaining.size();++k) {
                uint32_t a=remaining[(k+remaining.size()-1)%remaining.size()],b=remaining[k],c=remaining[(k+1)%remaining.size()];
                if(cross(p[a],p[b],p[c])<=1e-16)continue;
                bool inside=false;
                for(auto q:remaining)if(q!=a&&q!=b&&q!=c&&cross(p[a],p[b],p[q])>=-1e-16&&cross(p[b],p[c],p[q])>=-1e-16&&cross(p[c],p[a],p[q])>=-1e-16){inside=true;break;}
                if(inside)continue;
                mesh.triangles.push_back({base+a,base+b,base+c});
                remaining.erase(remaining.begin()+k);ear=true;break;
            }
            if(!ear)return false;
        }
    }
    return std::all_of(out.gashes.begin(),out.gashes.end(),[](const RakeMesh &m){return !m.triangles.empty();});
}

void sweep_rake(RingStock &stock,const RakeTool &tool,uint32_t gash,uint32_t pass,
    const sk_rake_pose *poses,uint32_t pose_count) {
    const auto &mesh=tool.gashes[gash];const auto &g=stock.grid;
    const double dr=(g.radius_max-g.radius_min)/g.radial_count,dz=(g.z_max-g.z_min)/g.axial_count;
    const double inv_dr=1.0/dr,inv_dz=1.0/dz;
    const double rmax_sq=g.radius_max*g.radius_max,rmin_sq=g.radius_min*g.radius_min;
    if(pose_count<2)return;
    // A worker owns a contiguous range of pose segments, including all transforms,
    // culling and circle intersections. No interval or floating reduction is shared.
    // Every resulting arc is sorted by the existing union below, so chunk order
    // cannot change endpoints or gash/pass provenance.
    const unsigned jobs=std::min<unsigned>(stock.pool.size(),pose_count-1);
    std::vector<std::vector<CutArc>> results(jobs);
    stock.pool.run(jobs,[&](unsigned job) {
    const uint32_t first=1+uint64_t(pose_count-1)*job/jobs;
    const uint32_t last=1+uint64_t(pose_count-1)*(job+1)/jobs;
    auto &result=results[job];
    result.reserve(256);
    std::vector<P2> intersections,polygon;intersections.reserve(24);polygon.reserve(48);
    std::vector<CircleEdge> edges;edges.reserve(24);
    std::vector<Arc> spans,next;spans.reserve(24);next.reserve(24);
    std::vector<RakePoint> previous,current(mesh.vertices.size());
    for(size_t k=0;k<mesh.vertices.size();++k)current[k]=transform(mesh.vertices[k],poses[first-1]);
    for(uint32_t pose=first;pose<last;++pose) {
        previous.swap(current);current.resize(mesh.vertices.size());
        for(size_t k=0;k<mesh.vertices.size();++k)current[k]=transform(mesh.vertices[k],poses[pose]);
        double allMinZ=std::numeric_limits<double>::infinity(),allMaxZ=-allMinZ;
        for(size_t k=0;k<current.size();++k) {allMinZ=std::min({allMinZ,previous[k][2],current[k][2]});allMaxZ=std::max({allMaxZ,previous[k][2],current[k][2]});}
        if(allMinZ>g.z_max||allMaxZ<g.z_min)continue;
        for(auto tri:mesh.triangles) {
            std::array<RakePoint,6> p{previous[tri[0]],previous[tri[1]],previous[tri[2]],current[tri[0]],current[tri[1]],current[tri[2]]};
            auto planeNormal=cross3(minus(p[1],p[0]),minus(p[2],p[0]));
            double thickness=0;
            for(size_t k=3;k<6;++k) {auto d=minus(p[k],p[0]);thickness=std::max(thickness,std::abs(d[0]*planeNormal[0]+d[1]*planeNormal[1]+d[2]*planeNormal[2]));}
            if(thickness==0)continue; // a stationary or in-plane moving face sweeps no volume
            double minz=p[0][2],maxz=minz,minx=p[0][0],maxx=minx,miny=p[0][1],maxy=miny;
            for(auto v:p){minz=std::min(minz,v[2]);maxz=std::max(maxz,v[2]);minx=std::min(minx,v[0]);maxx=std::max(maxx,v[0]);miny=std::min(miny,v[1]);maxy=std::max(maxy,v[1]);}
            if(minx>g.radius_max||maxx<-g.radius_max||miny>g.radius_max||maxy<-g.radius_max||minz>g.z_max||maxz<g.z_min)continue;
            double closeX=std::clamp(0.0,minx,maxx),closeY=std::clamp(0.0,miny,maxy);
            double farX=std::max(std::abs(minx),std::abs(maxx)),farY=std::max(std::abs(miny),std::abs(maxy));
            if(closeX*closeX+closeY*closeY>rmax_sq||farX*farX+farY*farY<rmin_sq)continue;
            int first=int(std::clamp(std::ceil((minz-g.z_min)*inv_dz-0.5),0.0,double(g.axial_count))),last=int(std::clamp(std::floor((maxz-g.z_min)*inv_dz-0.5),-1.0,double(g.axial_count)-1));
            for(int z=first;z<=last;++z) {
                double height=g.z_min+(z+0.5)*dz;intersections.clear();
                for(size_t a=0;a<6;++a) {
                    if(p[a][2]==height)intersections.push_back({p[a][0],p[a][1]});
                    for(size_t b=a+1;b<6;++b)if((p[a][2]<height&&p[b][2]>height)||(p[b][2]<height&&p[a][2]>height)) {
                        double t=(height-p[a][2])/(p[b][2]-p[a][2]);
                        intersections.push_back({p[a][0]+t*(p[b][0]-p[a][0]),p[a][1]+t*(p[b][1]-p[a][1])});
                    }
                }
                hull(intersections,polygon);if(polygon.size()<3)continue;
                double rmax2=0,rmin2=std::numeric_limits<double>::infinity();bool contains=true;
                for(size_t k=0;k<polygon.size();++k) {
                    P2 a=polygon[k],b=polygon[(k+1)%polygon.size()];rmax2=std::max(rmax2,a.x*a.x+a.y*a.y);
                    double dx=b.x-a.x,dy=b.y-a.y,len2=dx*dx+dy*dy;
                    double t=len2>0.0?std::clamp(-(a.x*dx+a.y*dy)/len2,0.0,1.0):0.0;
                    double px=a.x+t*dx,py=a.y+t*dy;
                    rmin2=std::min(rmin2,px*px+py*py);if(cross(a,b,{0,0})<0)contains=false;
                }
                double rmax=std::sqrt(rmax2),rmin=contains?0.0:std::sqrt(rmin2);
                int r0=int(std::clamp(std::ceil((rmin-g.radius_min)*inv_dr-0.5),0.0,double(g.radial_count))),r1=int(std::clamp(std::floor((rmax-g.radius_min)*inv_dr-0.5),-1.0,double(g.radial_count)-1));
                if(r0>r1)continue;
                circle_edges(polygon,edges);
                for(int r=r0;r<=r1;++r) {
                    circle_inside(edges,g.radius_min+(r+0.5)*dr,spans,next);
                    for(auto arc:spans)result.push_back({size_t(z)*g.radial_count+r,arc});
                }
            }
        }
    }
    });
    merge_and_cut(stock,results,gash,pass);
}
// Share transforms and prism bounds, preserving the single-domain clipping
// arithmetic and deterministic interval union separately for each domain.
void sweep_rake_pair(RingStock &left,RingStock &right,const RakeTool &tool,uint32_t gash,uint32_t pass,
    const sk_rake_pose *poses,uint32_t pose_count) {
    const auto &mesh=tool.gashes[gash];RingStock *stocks[]={&left,&right};
    if(pose_count<2)return;
    // A worker owns a contiguous range of pose segments, including all transforms,
    // culling and circle intersections. No interval or floating reduction is shared.
    // Every resulting arc is sorted by the existing union below, so chunk order
    // cannot change endpoints or gash/pass provenance.
    const unsigned jobs=std::min<unsigned>(left.pool.size(),pose_count-1);
    std::array<std::vector<std::vector<CutArc>>,2> results;for(auto &domain:results)domain.resize(jobs);
    const std::array<double,2> drs{
        (left.grid.radius_max-left.grid.radius_min)/left.grid.radial_count,
        (right.grid.radius_max-right.grid.radius_min)/right.grid.radial_count
    };
    const std::array<double,2> dzs{
        (left.grid.z_max-left.grid.z_min)/left.grid.axial_count,
        (right.grid.z_max-right.grid.z_min)/right.grid.axial_count
    };
    const std::array<double,2> inv_drs{1.0/drs[0],1.0/drs[1]};
    const std::array<double,2> inv_dzs{1.0/dzs[0],1.0/dzs[1]};
    const std::array<double,2> rmax_sqs{left.grid.radius_max*left.grid.radius_max,right.grid.radius_max*right.grid.radius_max};
    const std::array<double,2> rmin_sqs{left.grid.radius_min*left.grid.radius_min,right.grid.radius_min*right.grid.radius_min};
    left.pool.run(jobs,[&](unsigned job) {
    const uint32_t first=1+uint64_t(pose_count-1)*job/jobs;
    const uint32_t last=1+uint64_t(pose_count-1)*(job+1)/jobs;
    results[0][job].reserve(256);
    results[1][job].reserve(256);
    std::vector<P2> intersections,polygon;intersections.reserve(24);polygon.reserve(48);
    std::vector<CircleEdge> edges;edges.reserve(24);
    std::vector<Arc> spans,next;spans.reserve(24);next.reserve(24);
    std::vector<RakePoint> previous,current(mesh.vertices.size());
    for(size_t k=0;k<mesh.vertices.size();++k)current[k]=transform(mesh.vertices[k],poses[first-1]);
    for(uint32_t pose=first;pose<last;++pose) {
        previous.swap(current);current.resize(mesh.vertices.size());
        for(size_t k=0;k<mesh.vertices.size();++k)current[k]=transform(mesh.vertices[k],poses[pose]);
        double allMinZ=std::numeric_limits<double>::infinity(),allMaxZ=-allMinZ;
        for(size_t k=0;k<current.size();++k) {allMinZ=std::min({allMinZ,previous[k][2],current[k][2]});allMaxZ=std::max({allMaxZ,previous[k][2],current[k][2]});}
        if((allMinZ>left.grid.z_max||allMaxZ<left.grid.z_min)&&(allMinZ>right.grid.z_max||allMaxZ<right.grid.z_min))continue;
        for(auto tri:mesh.triangles) {
            std::array<RakePoint,6> p{previous[tri[0]],previous[tri[1]],previous[tri[2]],current[tri[0]],current[tri[1]],current[tri[2]]};
            auto planeNormal=cross3(minus(p[1],p[0]),minus(p[2],p[0]));
            double thickness=0;
            for(size_t k=3;k<6;++k) {auto d=minus(p[k],p[0]);thickness=std::max(thickness,std::abs(d[0]*planeNormal[0]+d[1]*planeNormal[1]+d[2]*planeNormal[2]));}
            if(thickness==0)continue; // a stationary or in-plane moving face sweeps no volume
            double minz=p[0][2],maxz=minz,minx=p[0][0],maxx=minx,miny=p[0][1],maxy=miny;
            for(auto v:p){minz=std::min(minz,v[2]);maxz=std::max(maxz,v[2]);minx=std::min(minx,v[0]);maxx=std::max(maxx,v[0]);miny=std::min(miny,v[1]);maxy=std::max(maxy,v[1]);}
            double closeX=std::clamp(0.0,minx,maxx),closeY=std::clamp(0.0,miny,maxy);
            double farX=std::max(std::abs(minx),std::abs(maxx)),farY=std::max(std::abs(miny),std::abs(maxy));
            double close2=closeX*closeX+closeY*closeY,far2=farX*farX+farY*farY;
            for(unsigned domain=0;domain<2;++domain){
            const auto &g=stocks[domain]->grid;auto &result=results[domain][job];
            const double dr=drs[domain],dz=dzs[domain],inv_dr=inv_drs[domain],inv_dz=inv_dzs[domain];
            if(minx>g.radius_max||maxx<-g.radius_max||miny>g.radius_max||maxy<-g.radius_max||minz>g.z_max||maxz<g.z_min)continue;
            if(close2>rmax_sqs[domain]||far2<rmin_sqs[domain])continue;
            int first=int(std::clamp(std::ceil((minz-g.z_min)*inv_dz-0.5),0.0,double(g.axial_count))),last=int(std::clamp(std::floor((maxz-g.z_min)*inv_dz-0.5),-1.0,double(g.axial_count)-1));
            for(int z=first;z<=last;++z) {
                double height=g.z_min+(z+0.5)*dz;intersections.clear();
                for(size_t a=0;a<6;++a) {
                    if(p[a][2]==height)intersections.push_back({p[a][0],p[a][1]});
                    for(size_t b=a+1;b<6;++b)if((p[a][2]<height&&p[b][2]>height)||(p[b][2]<height&&p[a][2]>height)) {
                        double t=(height-p[a][2])/(p[b][2]-p[a][2]);
                        intersections.push_back({p[a][0]+t*(p[b][0]-p[a][0]),p[a][1]+t*(p[b][1]-p[a][1])});
                    }
                }
                hull(intersections,polygon);if(polygon.size()<3)continue;
                double rmax2=0,rmin2=std::numeric_limits<double>::infinity();bool contains=true;
                for(size_t k=0;k<polygon.size();++k) {
                    P2 a=polygon[k],b=polygon[(k+1)%polygon.size()];rmax2=std::max(rmax2,a.x*a.x+a.y*a.y);
                    double dx=b.x-a.x,dy=b.y-a.y,len2=dx*dx+dy*dy;
                    double t=len2>0.0?std::clamp(-(a.x*dx+a.y*dy)/len2,0.0,1.0):0.0;
                    double px=a.x+t*dx,py=a.y+t*dy;
                    rmin2=std::min(rmin2,px*px+py*py);if(cross(a,b,{0,0})<0)contains=false;
                }
                double rmax=std::sqrt(rmax2),rmin=contains?0.0:std::sqrt(rmin2);
                int r0=int(std::clamp(std::ceil((rmin-g.radius_min)*inv_dr-0.5),0.0,double(g.radial_count))),r1=int(std::clamp(std::floor((rmax-g.radius_min)*inv_dr-0.5),-1.0,double(g.radial_count)-1));
                if(r0>r1)continue;
                circle_edges(polygon,edges);
                for(int r=r0;r<=r1;++r) {
                    circle_inside(edges,g.radius_min+(r+0.5)*dr,spans,next);
                    for(auto arc:spans)result.push_back({size_t(z)*g.radial_count+r,arc});
                }
            }
            }
        }
    }
    });
    for(unsigned domain=0;domain<2;++domain)merge_and_cut(*stocks[domain],results[domain],gash,pass);
}
}
