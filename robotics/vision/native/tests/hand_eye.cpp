#include "visionkit.h"
#include <opencv2/calib3d.hpp>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>
#include <fstream>
#include <filesystem>
#include <limits>

namespace {
struct Rigid { cv::Matx33d r; cv::Vec3d t; };
Rigid operator*(const Rigid &a, const Rigid &b) { return {a.r*b.r, a.r*b.t + a.t}; }
Rigid inverse(const Rigid &a) { return {a.r.t(), -(a.r.t()*a.t)}; }
Rigid rigid(double rx, double ry, double rz, double x, double y, double z) {
    cv::Mat r; cv::Rodrigues(cv::Vec3d(rx, ry, rz), r);
    return {cv::Matx33d(r), cv::Vec3d(x, y, z)};
}
vk_pose3 pose(const Rigid &a) {
    cv::Mat rv; cv::Rodrigues(cv::Mat(a.r), rv);
    const double angle = cv::norm(rv), s = angle > 0 ? std::sin(angle/2)/angle : 0.5;
    return {sizeof(vk_pose3), a.t[0], a.t[1], a.t[2],
        rv.at<double>(0)*s, rv.at<double>(1)*s, rv.at<double>(2)*s, std::cos(angle/2)};
}
Rigid rigid(const vk_pose3 &p) {
    const double x=p.qx,y=p.qy,z=p.qz,w=p.qw;
    return {cv::Matx33d(1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w), 2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w),
        2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)), cv::Vec3d(p.x,p.y,p.z)};
}
double angle(const cv::Matx33d &a, const cv::Matx33d &b) {
    const cv::Matx33d d = a.t()*b;
    return std::acos(std::min(1.0, std::max(-1.0, (d(0,0)+d(1,1)+d(2,2)-1)/2)));
}

void solves_eye_in_hand() {
    const Rigid camera = rigid(0.1, -0.2, 1.4, 0.03, -0.05, 0.08), target = rigid(0, 0.3, 0, 0.6, 0.1, -0.2);
    std::vector<vk_pose3> flanges, targets;
    for (int view = 0; view < 8; ++view) {
        const Rigid flange = rigid(0.4*std::sin(view*1.7), 0.5*std::cos(view*1.1), 0.3*view, 0.4 + 0.05*view,
            -0.1 + 0.03*view, 0.5 - 0.02*view);
        flanges.push_back(pose(flange));
        targets.push_back(pose(inverse(camera)*inverse(flange)*target));
    }
    vk_pose3 solved{sizeof(vk_pose3), 0, 0, 0, 0, 0, 0, 0};
    vk_hand_eye_residual residual{sizeof(vk_hand_eye_residual), 0, 0};
    assert(vk_hand_eye(flanges.data(), targets.data(), uint32_t(flanges.size()), &solved, &residual) == VK_OK);
    const Rigid found = rigid(solved);
    assert(cv::norm(found.t - camera.t) < 1e-6 && angle(found.r, camera.r) < 1e-6);
    assert(residual.translation_m < 1e-6 && residual.rotation_rad < 1e-6);
    // A corrupted view shows in the residual.
    targets[3].x += 0.002;
    assert(vk_hand_eye(flanges.data(), targets.data(), uint32_t(flanges.size()), &solved, &residual) == VK_OK);
    assert(residual.translation_m > 5e-4);
    assert(vk_hand_eye(flanges.data(), targets.data(), 2, &solved, &residual) == VK_ERROR_INVALID_ARGUMENT);
}

void rejects_nonfinite_reprojection_cost() {
    vk_pose3 flanges[6]{}, targets[6]{};
    for(int i=0;i<6;++i) {
        auto &p=flanges[i];p.struct_size=sizeof(p);
        p.qw=std::cos((0.3+0.2*i)/2);
        const double s=std::sin((0.3+0.2*i)/2);
        if(i%3==0)p.qx=s;else if(i%3==1)p.qy=s;else p.qz=s;
        targets[i]=p;targets[i].qx=-p.qx;targets[i].qy=-p.qy;targets[i].qz=-p.qz;
    }
    vk_pose3 found{sizeof(vk_pose3),0,0,0,0,0,0,0};vk_hand_eye_residual spread{sizeof(spread),0,0};
    assert(vk_hand_eye(flanges,targets,6,&found,&spread)==VK_OK);
    vk_point3 objects[12];vk_pixel pixels[12]{};uint32_t views[12];
    for(int i=0;i<12;++i) {
        const double value=std::numeric_limits<double>::max();
        objects[i]={value,value,value};views[i]=i%6;
    }
    const vk_camera_model model{sizeof(model),640,480,400,400,319.5,239.5,VK_DISTORTION_NONE,0,0,0,0,0};
    // Finite inputs can still overflow projection or its squared cost. A failed
    // fit must not report the unchanged seed as a successful calibration.
    found.x=123.0;spread.translation_m=456.0;
    assert(vk_refine_hand_eye(&model,flanges,targets,6,objects,pixels,views,12,&found,&spread)==VK_ERROR_BACKEND);
    assert(found.x==123.0 && spread.translation_m==456.0);
}

// Captured noisy corner observations from the camera-era tending cell. The
// optical camera poses act as flanges, so the recovered mount is identity;
// the stationary target pose remains unknown to the solver.
void refines_noisy_image_corners() {
    std::ifstream input(std::filesystem::path(__FILE__).parent_path()/"data/tending-hand-eye-corners.txt");
    uint32_t count=0,points=0;input>>count>>points;assert(input && count==5 && points==80);
    std::vector<vk_pose3> flanges(count),targets(count);
    for(auto &p:flanges){p.struct_size=sizeof(p);input>>p.x>>p.y>>p.z>>p.qx>>p.qy>>p.qz>>p.qw;}
    std::vector<vk_point3> objects(points);std::vector<vk_pixel> pixels(points);std::vector<uint32_t> views(points);
    for(uint32_t i=0;i<points;++i)input>>views[i]>>objects[i].x>>objects[i].y>>objects[i].z>>pixels[i].x>>pixels[i].y;
    assert(input);
    const vk_camera_model model{sizeof(vk_camera_model),640,480,400,400,319.5,239.5,VK_DISTORTION_NONE,0,0,0,0,0};
    for(uint32_t view=0;view<count;++view){
        std::vector<vk_point3> o;std::vector<vk_pixel> p;
        for(uint32_t i=0;i<points;++i)if(views[i]==view){o.push_back(objects[i]);p.push_back(pixels[i]);}
        std::vector<double> errors(o.size());targets[view].struct_size=sizeof(vk_pose3);
        assert(vk_solve_pnp(&model,o.data(),p.data(),o.size(),VK_PNP_ITERATIVE,&targets[view],errors.data())==VK_OK);
    }
    vk_pose3 found{sizeof(vk_pose3),0,0,0,0,0,0,0};vk_hand_eye_residual spread{sizeof(vk_hand_eye_residual),0,0};
    assert(vk_hand_eye(flanges.data(),targets.data(),count,&found,&spread)==VK_OK);
    assert(cv::norm(rigid(found).t)>0.002); // Per-view pose fitting amplifies corner noise.
    assert(vk_refine_hand_eye(&model,flanges.data(),targets.data(),count,objects.data(),pixels.data(),views.data(),points,&found,&spread)==VK_OK);
    assert(cv::norm(rigid(found).t)<0.0005 && angle(rigid(found).r,cv::Matx33d::eye())<0.0035);
    assert(vk_refine_hand_eye(&model,flanges.data(),targets.data(),count,objects.data(),pixels.data(),views.data(),4,&found,&spread)==VK_ERROR_INVALID_ARGUMENT);
    views[0]=count;
    assert(vk_refine_hand_eye(&model,flanges.data(),targets.data(),count,objects.data(),pixels.data(),views.data(),points,&found,&spread)==VK_ERROR_INVALID_ARGUMENT);
}

// Original RGB patches around the four tray markers, preserving their pixel
// positions. Five captured optical poses serve as flanges: the mount is identity.
void calibrates_small_raster_markers() {
    std::ifstream input(std::filesystem::path(__FILE__).parent_path()/"data/tending-calibration-patches.bin", std::ios::binary);
    uint32_t count=0; input>>count; assert(input && count==5);
    const vk_camera_model model{sizeof(vk_camera_model),640,480,400,400,319.5,239.5,VK_DISTORTION_NONE,0,0,0,0,0};
    const vk_marker_detector_params params{sizeof(vk_marker_detector_params),0.03,1};
    vk_marker_detector detector=0; assert(vk_marker_detector_create(VK_ARUCO_4X4_50,&params,&detector)==VK_OK);
    std::vector<vk_pose3> flanges(count),targets(count);
    std::vector<vk_point3> objects; std::vector<vk_pixel> pixels; std::vector<uint32_t> views;
    for(uint32_t view=0;view<count;++view) {
        auto &p=flanges[view]; p.struct_size=sizeof(p);
        input>>p.x>>p.y>>p.z>>p.qx>>p.qy>>p.qz>>p.qw;
        uint32_t patches=0; input>>patches; assert(patches==4);
        std::vector<uint8_t> rgb(640*480*3,128);
        for(uint32_t patch=0;patch<patches;++patch) {
            uint32_t x,y,w,h; input>>x>>y>>w>>h; input.get();
            assert(input && x+w<=640 && y+h<=480);
            for(uint32_t row=0;row<h;++row)
                input.read(reinterpret_cast<char*>(rgb.data()+((y+row)*640+x)*3),w*3);
            assert(input); input.get();
        }
        vk_image_view image{sizeof(vk_image_view),640,480,640*3,VK_PIXEL_RGB8,uint32_t(rgb.size()),rgb.data()};
        vk_marker_observation seen[16]{}; uint32_t found=0;
        assert(vk_marker_detect(detector,&image,&model,0.02,seen,16,&found)==VK_OK);
        std::vector<vk_point3> points; std::vector<vk_pixel> corners;
        for(uint32_t i=0;i<found;++i) {
            const auto &marker=seen[i]; if(marker.id>=4)continue;
            constexpr double pitch=0.17841137595009792,label=0.02*4/3;
            const double x=(marker.id%2 ? 1 : -1)*((2*pitch+0.1)/2+0.004+label/2);
            const double y=(marker.id<2 ? -1 : 1)*((pitch+0.1)/2-label/2);
            const double offsets[4][2]={{-0.01,0.01},{0.01,0.01},{0.01,-0.01},{-0.01,-0.01}};
            for(int k=0;k<4;++k) {points.push_back({x+offsets[k][0],y+offsets[k][1],0.004});corners.push_back(marker.corners[k]);}
        }
        assert(points.size()==16); std::vector<double> errors(points.size());
        targets[view].struct_size=sizeof(vk_pose3);
        assert(vk_solve_pnp(&model,points.data(),corners.data(),points.size(),VK_PNP_ITERATIVE,&targets[view],errors.data())==VK_OK);
        objects.insert(objects.end(),points.begin(),points.end());pixels.insert(pixels.end(),corners.begin(),corners.end());
        views.insert(views.end(),points.size(),view);
    }
    vk_marker_detector_destroy(detector);
    vk_pose3 found{sizeof(vk_pose3),0,0,0,0,0,0,0}; vk_hand_eye_residual spread{sizeof(vk_hand_eye_residual),0,0};
    assert(vk_refine_hand_eye(&model,flanges.data(),targets.data(),count,objects.data(),pixels.data(),views.data(),objects.size(),&found,&spread)==VK_OK);
    assert(cv::norm(rigid(found).t)<0.00025);
    // With relativeCornerRefinmentWinSize=0.8f (for antialiased small corners), this
    // captured fixture settles around 0.00134 rad (still below the 2x-scale 0.001644 rad baseline).
    assert(angle(rigid(found).r,cv::Matx33d::eye())<0.0015);
}

void measures_a_generated_board() {
    const vk_board_spec board{sizeof(vk_board_spec), VK_BOARD_CHARUCO, 8, 6, 0.04, 0.03, VK_ARUCO_4X4_50, 0};
    // 100 pixels per square: a camera with f = 1000 px sees it fronto-parallel 0.4 m away.
    const uint32_t width = 800, height = 600;
    std::vector<uint8_t> pixels(width*height);
    assert(vk_board_image(&board, width, height, pixels.data(), uint32_t(pixels.size())) == VK_OK);
    assert(vk_board_image(&board, width, height, pixels.data(), 10) == VK_ERROR_INVALID_ARGUMENT);
    vk_image_view view{sizeof(vk_image_view), width, height, width, VK_PIXEL_GRAY8, uint32_t(pixels.size()), pixels.data()};
    std::vector<vk_board_corner> corners(64);
    uint32_t count = 0;
    assert(vk_board_detect(&view, &board, corners.data(), uint32_t(corners.size()), &count) == VK_OK);
    assert(count == 35);
    const vk_camera_model model{sizeof(vk_camera_model), width, height, 1000, 1000, 0, 0, VK_DISTORTION_NONE, 0, 0, 0, 0, 0};
    vk_pose3 camera_T_board{sizeof(vk_pose3), 0, 0, 0, 0, 0, 0, 0};
    double rms = 0;
    assert(vk_board_pose(&model, &board, corners.data(), count, &camera_T_board, &rms) == VK_OK);
    // Pixel (0, 0) is the board's top-left corner, so the board origin lies on the camera's forward axis.
    // The board's +X points into its face (along the camera's +X), its Y and Z along the camera's.
    assert(rms < 0.2);
    assert(std::abs(camera_T_board.x - 0.4) < 1e-3 && std::abs(camera_T_board.y) < 1e-3 && std::abs(camera_T_board.z) < 1e-3);
    assert(angle(rigid(camera_T_board).r, cv::Matx33d::eye()) < 2e-3);
}

void solves_with_180_degree_flip() {
    // Two views separated by an exact 180-degree roll around the optical axis with small PnP noise:
    // Park & Martin's matrix logarithm can flip sign at theta == pi and produce det == -1.
    const vk_pose3 flanges[5] = {
        {sizeof(vk_pose3), -0.5820488743199227, -0.7973190493615427, 1.454428614755285,
         0.5474187909517282, 0.5474187910640426, -0.4475853743125718, 0.44758537420742933},
        {sizeof(vk_pose3), -0.5820488736317365, -0.7973190292890426, 1.45442861618833,
         -0.447585374304708, 0.4475853743469028, 0.5474187909388183, 0.5474187909693444},
        {sizeof(vk_pose3), -0.49662106962415653, -0.711891217977498, 1.4544286190347635,
         -0.44758537431416523, 0.547418790961892, 0.5474187909640269, 0.4475853743157299},
        {sizeof(vk_pose3), -0.6674766748644613, -0.7118912270290507, 1.4544286428724065,
         -0.5474187910092633, 0.447585374300947, 0.44758537424620254, 0.5474187909843101},
        {sizeof(vk_pose3), -0.5820488774449556, -0.7118912381019371, 1.3829999999745348,
         0.5000000000745148, 0.5000000005565948, -0.49999999992678956, 0.4999999994421006}
    };
    vk_pose3 targets[5] = {
        {sizeof(vk_pose3), 0.4414042, -0.0000181, 0.0033827, 0.5478492, 0.5478813, -0.4471195, -0.4470216},
        {sizeof(vk_pose3), 0.4414189, 0.0000167, -0.0034041, 0.4470152, -0.4471124, -0.5478859, 0.5478471},
        {sizeof(vk_pose3), 0.4413318, -0.0033915, 0.0000142, -0.4476921, 0.5473294, 0.5474021, -0.4476832},
        {sizeof(vk_pose3), 0.4414122, 0.0032194, -0.0000118, 0.5474913, -0.4475088, -0.4474195, 0.5474884},
        {sizeof(vk_pose3), 0.3627814, -0.0000112, 0.0000934, 0.5000181, 0.5000092, -0.4999891, -0.4999836}
    };
    for (auto &t : targets) {
        const double n = std::sqrt(t.qx * t.qx + t.qy * t.qy + t.qz * t.qz + t.qw * t.qw);
        t.qx /= n; t.qy /= n; t.qz /= n; t.qw /= n;
    }
    vk_pose3 found{sizeof(vk_pose3), 0, 0, 0, 0, 0, 0, 0};
    vk_hand_eye_residual spread{sizeof(vk_hand_eye_residual), 0, 0};
    assert(vk_hand_eye(flanges, targets, 5, &found, &spread) == VK_OK);
    const Rigid recovered = rigid(found);
    assert(cv::norm(recovered.t) < 0.01 && angle(recovered.r, cv::Matx33d::eye()) < 0.02);
    assert(spread.translation_m < 0.01 && spread.rotation_rad < 0.02);
}

void writes_a_detectable_marker() {
    const uint32_t side = 120, pad = 40, size = side + 2*pad;
    std::vector<uint8_t> marker(side*side), image(size*size, 255);
    assert(vk_marker_image(VK_ARUCO_4X4_50, 7, side, marker.data(), uint32_t(marker.size())) == VK_OK);
    assert(vk_marker_image(VK_ARUCO_4X4_50, 50, side, marker.data(), uint32_t(marker.size())) == VK_ERROR_INVALID_ARGUMENT);
    for (uint32_t y = 0; y < side; ++y) for (uint32_t x = 0; x < side; ++x) image[(y+pad)*size + x+pad] = marker[y*side+x];
    vk_marker_detector detector = VK_INVALID_MARKER_DETECTOR;
    assert(vk_marker_detector_create(VK_ARUCO_4X4_50, nullptr, &detector) == VK_OK);
    vk_image_view view{sizeof(vk_image_view), size, size, size, VK_PIXEL_GRAY8, uint32_t(image.size()), image.data()};
    const vk_camera_model model{sizeof(vk_camera_model), size, size, 500, 500, size/2.0, size/2.0, VK_DISTORTION_NONE, 0, 0, 0, 0, 0};
    std::vector<vk_marker_observation> found(4);
    for (auto &item : found) item.struct_size = sizeof(vk_marker_observation);
    uint32_t count = 0;
    assert(vk_marker_detect(detector, &view, &model, 0.05, found.data(), uint32_t(found.size()), &count) == VK_OK);
    assert(count == 1 && found[0].id == 7);
    vk_marker_detector_destroy(detector);
}
}

int main() {
    solves_eye_in_hand();
    solves_with_180_degree_flip();
    rejects_nonfinite_reprojection_cost();
    refines_noisy_image_corners();
    calibrates_small_raster_markers();
    measures_a_generated_board();
    writes_a_detectable_marker();
    std::puts("visionkit hand-eye tests passed");
    return 0;
}
