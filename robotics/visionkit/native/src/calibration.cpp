#include "visionkit.h"
#include <opencv2/calib3d.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/objdetect/charuco_detector.hpp>
#include <opencv2/objdetect/aruco_board.hpp>
#include <opencv2/objdetect/aruco_dictionary.hpp>
#include <algorithm>
#include <array>
#include <cmath>
#include <climits>
#include <vector>

namespace {
bool valid_board(const vk_board_spec *b) {
    return b && b->struct_size >= sizeof(*b) && b->columns >= 3 && b->rows >= 3 &&
        b->columns <= 100 && b->rows <= 100 && b->legacy_pattern <= 1 &&
        std::isfinite(b->square_size_m) &&
        b->square_size_m > 0 && (b->kind == VK_BOARD_CHESSBOARD ||
        (b->kind == VK_BOARD_CHARUCO && std::isfinite(b->marker_size_m) &&
        b->marker_size_m > 0 && b->marker_size_m < b->square_size_m &&
        (b->dictionary == VK_ARUCO_4X4_50 || b->dictionary == VK_ARUCO_5X5_100 ||
         b->dictionary == VK_APRILTAG_36H11)));
}
cv::aruco::PredefinedDictionaryType dictionary(uint32_t d) {
    if (d == VK_ARUCO_5X5_100) return cv::aruco::DICT_5X5_100;
    if (d == VK_APRILTAG_36H11) return cv::aruco::DICT_APRILTAG_36h11;
    return cv::aruco::DICT_4X4_50;
}
cv::aruco::CharucoBoard make_board(const vk_board_spec &b) {
    cv::aruco::CharucoBoard board(cv::Size(b.columns,b.rows), float(b.square_size_m),
        float(b.marker_size_m), cv::aruco::getPredefinedDictionary(dictionary(b.dictionary)));
    board.setLegacyPattern(b.legacy_pattern != 0);
    return board;
}
uint32_t corner_count(const vk_board_spec &b) {
    return b.kind == VK_BOARD_CHESSBOARD ? b.columns*b.rows : (b.columns-1)*(b.rows-1);
}
bool valid_image(const vk_image_view *v) {
    if (!v || v->struct_size < sizeof(*v) || !v->data || !v->width || !v->height ||
        v->width >= 32767 || v->height >= 32767 ||
        (v->pixel_format != VK_PIXEL_GRAY8 && v->pixel_format != VK_PIXEL_RGB8)) return false;
    const uint64_t row = uint64_t(v->width)*(v->pixel_format == VK_PIXEL_RGB8 ? 3 : 1);
    return v->stride_bytes >= row && uint64_t(v->stride_bytes)*(v->height-1)+row <= v->buffer_bytes;
}
vk_pose3 pose(const cv::Matx33d &r, const cv::Vec3d &t) {
    vk_pose3 out{sizeof(vk_pose3),t[0],t[1],t[2],0,0,0,1};
    const double trace=r(0,0)+r(1,1)+r(2,2);
    if(trace>0){double s=2*sqrt(trace+1);out.qw=s/4;out.qx=(r(2,1)-r(1,2))/s;out.qy=(r(0,2)-r(2,0))/s;out.qz=(r(1,0)-r(0,1))/s;}
    else if(r(0,0)>r(1,1)&&r(0,0)>r(2,2)){double s=2*sqrt(1+r(0,0)-r(1,1)-r(2,2));out.qw=(r(2,1)-r(1,2))/s;out.qx=s/4;out.qy=(r(0,1)+r(1,0))/s;out.qz=(r(0,2)+r(2,0))/s;}
    else if(r(1,1)>r(2,2)){double s=2*sqrt(1+r(1,1)-r(0,0)-r(2,2));out.qw=(r(0,2)-r(2,0))/s;out.qx=(r(0,1)+r(1,0))/s;out.qy=s/4;out.qz=(r(1,2)+r(2,1))/s;}
    else {double s=2*sqrt(1+r(2,2)-r(0,0)-r(1,1));out.qw=(r(1,0)-r(0,1))/s;out.qx=(r(0,2)+r(2,0))/s;out.qy=(r(1,2)+r(2,1))/s;out.qz=s/4;}
    return out;
}
/** OpenCV's camera_T_board (Rodrigues and translation) in Materia's camera and board frames. */
vk_pose3 pose(const cv::Mat &rv, const cv::Mat &tv) {
    cv::Mat rotation; cv::Rodrigues(rv,rotation);
    const cv::Matx33d basis(0,0,1,-1,0,0,0,-1,0);
    const cv::Matx33d board_basis(0,-1,0,0,0,-1,1,0,0);
    return pose(basis*cv::Matx33d(rotation)*board_basis, basis*cv::Vec3d(tv));
}
bool valid_pose(const vk_pose3 &p) {
    if (p.struct_size < sizeof(vk_pose3)) return false;
    for (double v : {p.x,p.y,p.z,p.qx,p.qy,p.qz,p.qw}) if (!std::isfinite(v)) return false;
    const double norm = p.qx*p.qx+p.qy*p.qy+p.qz*p.qz+p.qw*p.qw;
    return std::abs(norm-1) < 1e-6;
}
cv::Matx33d rotation(const vk_pose3 &p) {
    const double x=p.qx,y=p.qy,z=p.qz,w=p.qw;
    return cv::Matx33d(1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w),
                       2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w),
                       2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y));
}
cv::Vec3d translation(const vk_pose3 &p) { return cv::Vec3d(p.x,p.y,p.z); }
double angle(const cv::Matx33d &a, const cv::Matx33d &b) {
    const cv::Matx33d d = a.t()*b;
    return std::acos(std::clamp((d(0,0)+d(1,1)+d(2,2)-1)/2,-1.0,1.0));
}
bool valid_model(const vk_camera_model *m) {
    return m && m->struct_size >= sizeof(*m) && m->width && m->height && std::isfinite(m->fx) &&
        std::isfinite(m->fy) && std::isfinite(m->cx) && std::isfinite(m->cy) && m->fx > 0 && m->fy > 0 &&
        (m->distortion_model == VK_DISTORTION_NONE || m->distortion_model == VK_DISTORTION_PLUMB_BOB);
}
}
extern "C" VK_API vk_result vk_board_detect(const vk_image_view *image,const vk_board_spec *board,
    vk_board_corner *out_corners,uint32_t capacity,uint32_t *out_count) {
    if (!valid_image(image)||!valid_board(board)||!out_count||(capacity&&!out_corners)) return VK_ERROR_INVALID_ARGUMENT;
    try {
        if (vk_version() != 1) return VK_ERROR_BACKEND;
        cv::Mat raw(image->height,image->width,image->pixel_format==VK_PIXEL_RGB8?CV_8UC3:CV_8UC1,image->data,image->stride_bytes),gray;
        if(image->pixel_format==VK_PIXEL_RGB8) cv::cvtColor(raw,gray,cv::COLOR_RGB2GRAY); else gray=raw;
        std::vector<cv::Point2f> points;std::vector<int> ids;
        if(board->kind==VK_BOARD_CHESSBOARD) {
            if(cv::findChessboardCorners(gray,cv::Size(board->columns,board->rows),points,
                cv::CALIB_CB_ADAPTIVE_THRESH|cv::CALIB_CB_NORMALIZE_IMAGE)) {
                cv::cornerSubPix(gray,points,cv::Size(5,5),cv::Size(-1,-1),
                    cv::TermCriteria(cv::TermCriteria::COUNT|cv::TermCriteria::EPS,40,0.001));
                for(size_t i=0;i<points.size();++i) ids.push_back(int(i));
            }
        } else {
            cv::aruco::CharucoDetector detector(make_board(*board));
            detector.detectBoard(gray,points,ids);
            if(!points.empty()) cv::cornerSubPix(gray,points,cv::Size(3,3),cv::Size(-1,-1),
                cv::TermCriteria(cv::TermCriteria::COUNT|cv::TermCriteria::EPS,30,0.001));
        }
        *out_count=uint32_t(points.size());
        if(points.size()>capacity) return VK_ERROR_LIMIT;
        for(size_t i=0;i<points.size();++i) out_corners[i]={uint32_t(ids[i]),{points[i].x,points[i].y}};
        return VK_OK;
    } catch(const std::bad_alloc&){return VK_ERROR_OUT_OF_MEMORY;} catch(const cv::Exception&){return VK_ERROR_BACKEND;} catch(...){return VK_ERROR_BACKEND;}
}
extern "C" VK_API vk_result vk_calibrate(const vk_board_spec *board,uint32_t width,uint32_t height,
    const vk_calibration_view *views,uint32_t view_count,const vk_calibration_limits *limits,
    uint32_t flags,vk_camera_model *out_model,double *out_rms,vk_calibration_view_result *out_views) {
    if((flags & ~3u)!=0||!valid_board(board)||!width||!height||width>=32767||height>=32767||!views||view_count<5||
       view_count>INT_MAX||!limits||limits->struct_size<sizeof(*limits)||
       !std::isfinite(limits->minimum_coverage)||limits->minimum_coverage<0||limits->minimum_coverage>1||
       !std::isfinite(limits->maximum_rms_pixels)||limits->maximum_rms_pixels<=0||
       !out_model||out_model->struct_size<sizeof(*out_model)||!out_rms||!out_views) return VK_ERROR_INVALID_ARGUMENT;
    try {
        if (vk_version() != 1) return VK_ERROR_BACKEND;
        std::vector<cv::Point3f> board_points;
        if(board->kind==VK_BOARD_CHESSBOARD) {
            board_points.reserve(corner_count(*board));
            for(uint32_t row=0;row<board->rows;++row)
                for(uint32_t col=0;col<board->columns;++col)
                    board_points.emplace_back(float(col*board->square_size_m),
                                              float(row*board->square_size_m),0);
        } else {
            board_points=make_board(*board).getChessboardCorners();
        }
        std::vector<std::vector<cv::Point3f>> objects(view_count);
        std::vector<std::vector<cv::Point2f>> pixels(view_count);
        double minx=width,miny=height,maxx=0,maxy=0;
        std::array<uint32_t,16> cell_views{};
        for(uint32_t i=0;i<view_count;++i){
            const auto &v=views[i];
            if(v.struct_size<sizeof(v)||!v.corners||v.corner_count<6||v.corner_count>corner_count(*board)||
               out_views[i].struct_size<sizeof(vk_calibration_view_result)) return VK_ERROR_INVALID_ARGUMENT;
            std::vector<bool> seen(corner_count(*board),false);
            std::array<bool,16> view_cells{};
            for(uint32_t j=0;j<v.corner_count;++j){
                const auto &c=v.corners[j];
                if(c.id>=seen.size()||seen[c.id]||!std::isfinite(c.pixel.x)||!std::isfinite(c.pixel.y)||
                   c.pixel.x<0||c.pixel.x>=width||c.pixel.y<0||c.pixel.y>=height) return VK_ERROR_INVALID_ARGUMENT;
                seen[c.id]=true;objects[i].push_back(board_points[c.id]);
                pixels[i].emplace_back(float(c.pixel.x),float(c.pixel.y));
                minx=std::min(minx,c.pixel.x);miny=std::min(miny,c.pixel.y);
                maxx=std::max(maxx,c.pixel.x);maxy=std::max(maxy,c.pixel.y);
                const uint32_t cell_x=std::min(3u,uint32_t(c.pixel.x*4/width));
                const uint32_t cell_y=std::min(3u,uint32_t(c.pixel.y*4/height));
                view_cells[cell_y*4+cell_x]=true;
            }
            for(size_t cell=0;cell<16;++cell) if(view_cells[cell]) ++cell_views[cell];
        }
        const uint32_t repeated_cells=std::count_if(cell_views.begin(),cell_views.end(),
            [](uint32_t visits){return visits>=2;});
        if((maxx-minx)/width<limits->minimum_coverage||(maxy-miny)/height<limits->minimum_coverage||
           double(repeated_cells)/16<limits->minimum_coverage)
            return VK_ERROR_CALIBRATION_COVERAGE;
        cv::Mat k=cv::Mat::eye(3,3,CV_64F),d,r,t;
        std::vector<cv::Mat> rvecs,tvecs;
        if(flags & VK_CALIB_FIX_PRINCIPAL_POINT){k.at<double>(0,2)=(width-1)/2.0;k.at<double>(1,2)=(height-1)/2.0;}
        int cvflags=cv::CALIB_FIX_K4|cv::CALIB_FIX_K5|cv::CALIB_FIX_K6;
        if(flags & VK_CALIB_ZERO_TANGENT_DIST) cvflags|=cv::CALIB_ZERO_TANGENT_DIST;
        if(flags & VK_CALIB_FIX_PRINCIPAL_POINT) cvflags|=cv::CALIB_FIX_PRINCIPAL_POINT;
        double rms=cv::calibrateCamera(objects,pixels,cv::Size(width,height),k,d,rvecs,tvecs,cvflags);
        if(!std::isfinite(rms)) return VK_ERROR_BACKEND;
        if(rms>limits->maximum_rms_pixels) {
            *out_rms=rms;
            return VK_ERROR_CALIBRATION_RMS;
        }
        vk_camera_model model{sizeof(vk_camera_model),width,height,k.at<double>(0,0),k.at<double>(1,1),
            k.at<double>(0,2),k.at<double>(1,2),VK_DISTORTION_PLUMB_BOB,
            d.at<double>(0),d.at<double>(1),d.at<double>(2),d.at<double>(3),d.at<double>(4)};
        for(double value:{model.fx,model.fy,model.cx,model.cy,model.k1,
            model.k2,model.p1,model.p2,model.k3})
            if(!std::isfinite(value)) return VK_ERROR_BACKEND;
        if(model.fx<=0||model.fy<=0) return VK_ERROR_BACKEND;
        std::vector<vk_calibration_view_result> results(view_count);
        for(uint32_t i=0;i<view_count;++i){
            std::vector<cv::Point2f> projected;
            cv::projectPoints(objects[i],rvecs[i],tvecs[i],k,d,projected);
            double sq=0;for(size_t j=0;j<projected.size();++j){auto q=projected[j]-pixels[i][j];sq+=q.dot(q);}
            results[i]={sizeof(vk_calibration_view_result),sqrt(sq/projected.size()),pose(rvecs[i],tvecs[i])};
            const auto &p=results[i].camera_T_board;
            for(double value:{results[i].rms_reprojection_error,p.x,p.y,p.z,
                p.qx,p.qy,p.qz,p.qw})
                if(!std::isfinite(value)) return VK_ERROR_BACKEND;
        }
        *out_model=model;*out_rms=rms;
        for(uint32_t i=0;i<view_count;++i)out_views[i]=results[i];
        return VK_OK;
    } catch(const std::bad_alloc&){return VK_ERROR_OUT_OF_MEMORY;} catch(const cv::Exception&){return VK_ERROR_BACKEND;} catch(...){return VK_ERROR_BACKEND;}
}

extern "C" VK_API vk_result vk_board_pose(const vk_camera_model *model, const vk_board_spec *board,
    const vk_board_corner *corners, uint32_t count, vk_pose3 *out_camera_T_board, double *out_rms) {
    if(!valid_model(model)||!valid_board(board)||!corners||count<6||count>corner_count(*board)||
       !out_camera_T_board||out_camera_T_board->struct_size<sizeof(vk_pose3)||!out_rms) return VK_ERROR_INVALID_ARGUMENT;
    try {
        std::vector<cv::Point3f> board_points;
        if(board->kind==VK_BOARD_CHESSBOARD) {
            for(uint32_t row=0;row<board->rows;++row)
                for(uint32_t col=0;col<board->columns;++col)
                    board_points.emplace_back(float(col*board->square_size_m),float(row*board->square_size_m),0);
        } else board_points=make_board(*board).getChessboardCorners();
        std::vector<cv::Point3f> objects; std::vector<cv::Point2f> pixels;
        std::vector<bool> seen(board_points.size(),false);
        for(uint32_t i=0;i<count;++i){
            const auto &c=corners[i];
            if(c.id>=seen.size()||seen[c.id]||!std::isfinite(c.pixel.x)||!std::isfinite(c.pixel.y))
                return VK_ERROR_INVALID_ARGUMENT;
            seen[c.id]=true; objects.push_back(board_points[c.id]); pixels.emplace_back(float(c.pixel.x),float(c.pixel.y));
        }
        cv::Mat k=cv::Mat::eye(3,3,CV_64F),d;
        k.at<double>(0,0)=model->fx;k.at<double>(1,1)=model->fy;k.at<double>(0,2)=model->cx;k.at<double>(1,2)=model->cy;
        if(model->distortion_model==VK_DISTORTION_PLUMB_BOB)
            d=cv::Mat(cv::Matx<double,1,5>(model->k1,model->k2,model->p1,model->p2,model->k3),true);
        cv::Mat rv,tv;
        if(!cv::solvePnP(objects,pixels,k,d,rv,tv,false,cv::SOLVEPNP_ITERATIVE)) return VK_ERROR_BACKEND;
        std::vector<cv::Point2f> projected; cv::projectPoints(objects,rv,tv,k,d,projected);
        double sq=0; for(size_t j=0;j<projected.size();++j){auto q=projected[j]-pixels[j];sq+=q.dot(q);}
        const vk_pose3 result=pose(rv,tv); const double rms=std::sqrt(sq/projected.size());
        if(!valid_pose(result)||!std::isfinite(rms)) return VK_ERROR_BACKEND;
        *out_camera_T_board=result; *out_rms=rms;
        return VK_OK;
    } catch(const std::bad_alloc&){return VK_ERROR_OUT_OF_MEMORY;} catch(const cv::Exception&){return VK_ERROR_BACKEND;} catch(...){return VK_ERROR_BACKEND;}
}

extern "C" VK_API vk_result vk_hand_eye(const vk_pose3 *base_T_flange, const vk_pose3 *camera_T_target,
    uint32_t count, vk_pose3 *out_flange_T_camera, vk_hand_eye_residual *out_residual) {
    if(!base_T_flange||!camera_T_target||count<3||count>10000||!out_flange_T_camera||
       out_flange_T_camera->struct_size<sizeof(vk_pose3)||!out_residual||
       out_residual->struct_size<sizeof(vk_hand_eye_residual)) return VK_ERROR_INVALID_ARGUMENT;
    for(uint32_t i=0;i<count;++i) if(!valid_pose(base_T_flange[i])||!valid_pose(camera_T_target[i])) return VK_ERROR_INVALID_ARGUMENT;
    try {
        std::vector<cv::Mat> flange_r,flange_t,target_r,target_t;
        for(uint32_t i=0;i<count;++i){
            flange_r.push_back(cv::Mat(rotation(base_T_flange[i]))); flange_t.push_back(cv::Mat(translation(base_T_flange[i])));
            target_r.push_back(cv::Mat(rotation(camera_T_target[i]))); target_t.push_back(cv::Mat(translation(camera_T_target[i])));
        }
        // Park & Martin's matrix logarithm has a +/-pi sign ambiguity on 180-degree view flips
        // that can yield an improper reflection (det == -1) under small corner noise; fall back
        // to Kronecker-product (Andreff) and Horaud solvers when needed, accepting only proper SO(3).
        const cv::HandEyeCalibrationMethod methods[] = {
            cv::CALIB_HAND_EYE_PARK,
            cv::CALIB_HAND_EYE_ANDREFF,
            cv::CALIB_HAND_EYE_HORAUD
        };
        bool solved = false;
        vk_pose3 best_result{};
        vk_hand_eye_residual best_residual{sizeof(vk_hand_eye_residual), 0, 0};
        for (const auto method : methods) {
            cv::Mat r, t;
            try {
                cv::calibrateHandEye(flange_r, flange_t, target_r, target_t, r, t, method);
            } catch (const cv::Exception &) {
                continue;
            }
            if (r.rows != 3 || r.cols != 3 || t.rows != 3 || t.cols != 1) continue;
            const double det = cv::determinant(r);
            if (!std::isfinite(det) || std::abs(det - 1.0) > 1e-3) continue;
            const cv::Matx33d camera_r(r);
            const cv::Vec3d camera_t(t);
            const vk_pose3 result = pose(camera_r, camera_t);
            if (!valid_pose(result)) continue;
            // Every view implies one base_T_target; a consistent solution makes them agree.
            std::vector<cv::Matx33d> rotations;
            std::vector<cv::Vec3d> positions;
            cv::Vec3d mean(0, 0, 0);
            for (uint32_t i = 0; i < count; ++i) {
                const cv::Matx33d fr = rotation(base_T_flange[i]), tr = rotation(camera_T_target[i]);
                rotations.push_back(fr * camera_r * tr);
                positions.push_back(fr * (camera_r * translation(camera_T_target[i]) + camera_t) + translation(base_T_flange[i]));
                mean += positions.back();
            }
            mean *= 1.0 / count;
            vk_hand_eye_residual residual{sizeof(vk_hand_eye_residual), 0, 0};
            for (uint32_t i = 0; i < count; ++i) {
                residual.translation_m = std::max(residual.translation_m, cv::norm(positions[i] - mean));
                residual.rotation_rad = std::max(residual.rotation_rad, angle(rotations[0], rotations[i]));
            }
            if (!std::isfinite(residual.translation_m) || !std::isfinite(residual.rotation_rad)) continue;
            best_result = result;
            best_residual = residual;
            solved = true;
            break;
        }
        if (!solved) return VK_ERROR_BACKEND;
        *out_flange_T_camera = best_result;
        *out_residual = best_residual;
        return VK_OK;
    } catch(const std::bad_alloc&){return VK_ERROR_OUT_OF_MEMORY;} catch(const cv::Exception&){return VK_ERROR_BACKEND;} catch(...){return VK_ERROR_BACKEND;}
}

extern "C" VK_API vk_result vk_refine_hand_eye(const vk_camera_model *model,
    const vk_pose3 *flanges, const vk_pose3 *targets, uint32_t view_count,
    const vk_point3 *objects, const vk_pixel *pixels, const uint32_t *views, uint32_t point_count,
    vk_pose3 *out, vk_hand_eye_residual *residual) {
    if (!valid_model(model) || !objects || !pixels || !views ||
        point_count < 12 || point_count > 1000000 || !out || !residual) return VK_ERROR_INVALID_ARGUMENT;
    vk_pose3 seed{}; seed.struct_size = sizeof(seed);
    vk_hand_eye_residual spread{}; spread.struct_size = sizeof(spread);
    auto status = vk_hand_eye(flanges, targets, view_count, &seed, &spread);
    if (status != VK_OK) return status;
    if (out->struct_size < sizeof(*out) || residual->struct_size < sizeof(*residual)) return VK_ERROR_INVALID_ARGUMENT;
    for (uint32_t i=0;i<point_count;++i)
        if (views[i]>=view_count || !std::isfinite(objects[i].x) || !std::isfinite(objects[i].y) ||
            !std::isfinite(objects[i].z) || !std::isfinite(pixels[i].x) || !std::isfinite(pixels[i].y)) return VK_ERROR_INVALID_ARGUMENT;
    try {
        struct Fit final : cv::LMSolver::Callback {
            const vk_camera_model *model;
            const vk_point3 *objects; const vk_pixel *pixels; const uint32_t *views; uint32_t count;
            std::vector<cv::Matx33d> rotations; std::vector<cv::Vec3d> translations;
            cv::Mat evaluate(const cv::Mat &p) const {
                cv::Mat er, tr;
                cv::Rodrigues(p.rowRange(0,3), er); cv::Rodrigues(p.rowRange(6,9), tr);
                const cv::Matx33d eye(er), target(tr);
                const cv::Vec3d eye_t(p.at<double>(3),p.at<double>(4),p.at<double>(5));
                const cv::Vec3d target_t(p.at<double>(9),p.at<double>(10),p.at<double>(11));
                std::vector<cv::Matx33d> camera_r; std::vector<cv::Vec3d> camera_t;
                for (size_t i=0;i<rotations.size();++i) {
                    camera_r.push_back((rotations[i]*eye).t());
                    camera_t.push_back(rotations[i]*eye_t+translations[i]);
                }
                cv::Mat errors(2*count,1,CV_64F);
                for(uint32_t i=0;i<count;++i) {
                    const auto &o=objects[i]; const auto view=views[i];
                    const auto point=camera_r[view]*(target*cv::Vec3d(o.x,o.y,o.z)+target_t-camera_t[view]);
                    const double x=-point[1]/point[0], y=-point[2]/point[0], r2=x*x+y*y;
                    const bool distorted=model->distortion_model == VK_DISTORTION_PLUMB_BOB;
                    const double radial=distorted ? 1+model->k1*r2+model->k2*r2*r2+model->k3*r2*r2*r2 : 1;
                    const double u=x*radial+(distorted ? 2*model->p1*x*y+model->p2*(r2+2*x*x) : 0);
                    const double v=y*radial+(distorted ? model->p1*(r2+2*y*y)+2*model->p2*x*y : 0);
                    errors.at<double>(2*i)=model->fx*u+model->cx-pixels[i].x;
                    errors.at<double>(2*i+1)=model->fy*v+model->cy-pixels[i].y;
                }
                return errors;
            }
            bool compute(cv::InputArray parameters,cv::OutputArray errors,cv::OutputArray jacobian) const override {
                auto p=parameters.getMat(); const auto e=evaluate(p); e.copyTo(errors);
                if(jacobian.needed()) {
                    cv::Mat j(e.rows,12,CV_64F);
                    for(int column=0;column<12;++column) {
                        auto shifted=p.clone(); constexpr double step=1e-7;
                        shifted.at<double>(column)+=step;
                        cv::Mat derivative=(evaluate(shifted)-e)/step;
                        derivative.copyTo(j.col(column));
                    }
                    j.copyTo(jacobian);
                }
                return cv::checkRange(e);
            }
        };
        auto fit=cv::makePtr<Fit>(); fit->model=model;fit->objects=objects;fit->pixels=pixels;fit->views=views;fit->count=point_count;
        for(uint32_t i=0;i<view_count;++i){fit->rotations.push_back(rotation(flanges[i]));fit->translations.push_back(translation(flanges[i]));}
        const auto eye=rotation(seed);const auto eye_t=translation(seed);
        const cv::Matx33d target=rotation(flanges[0])*eye*rotation(targets[0]);
        const cv::Vec3d target_t=rotation(flanges[0])*(eye*translation(targets[0])+eye_t)+translation(flanges[0]);
        cv::Mat p(12,1,CV_64F),rv;
        cv::Rodrigues(eye,rv);rv.copyTo(p.rowRange(0,3));
        cv::Rodrigues(target,rv);rv.copyTo(p.rowRange(6,9));
        for(int i=0;i<3;++i){p.at<double>(3+i)=eye_t[i];p.at<double>(9+i)=target_t[i];}
        const auto initial_errors=fit->evaluate(p);
        const double before=cv::norm(initial_errors);
        if(!cv::checkRange(initial_errors)||!std::isfinite(before)) return VK_ERROR_BACKEND;
        cv::LMSolver::create(fit,100,1e-12)->run(p);
        if(!cv::checkRange(p)) return VK_ERROR_BACKEND;
        const auto final_errors=fit->evaluate(p);
        const double after=cv::norm(final_errors);
        if(!cv::checkRange(final_errors)||!std::isfinite(after)||after>before+1e-8) return VK_ERROR_BACKEND;
        cv::Mat r;cv::Rodrigues(p.rowRange(0,3),r);
        const cv::Matx33d refined_r(r);const cv::Vec3d refined_t(p.at<double>(3),p.at<double>(4),p.at<double>(5));
        const auto result=pose(refined_r,refined_t);if(!valid_pose(result))return VK_ERROR_BACKEND;
        cv::Vec3d mean(0,0,0);std::vector<cv::Vec3d> positions;std::vector<cv::Matx33d> turns;
        for(uint32_t i=0;i<view_count;++i){
            positions.push_back(rotation(flanges[i])*(refined_r*translation(targets[i])+refined_t)+translation(flanges[i]));mean+=positions.back();
            turns.push_back(rotation(flanges[i])*refined_r*rotation(targets[i]));
        }
        mean*=1.0/view_count;spread.translation_m=spread.rotation_rad=0;
        for(uint32_t i=0;i<view_count;++i){spread.translation_m=std::max(spread.translation_m,cv::norm(positions[i]-mean));spread.rotation_rad=std::max(spread.rotation_rad,angle(turns[0],turns[i]));}
        *out=result;*residual=spread;return VK_OK;
    } catch(const std::bad_alloc&){return VK_ERROR_OUT_OF_MEMORY;}catch(const cv::Exception&){return VK_ERROR_BACKEND;}catch(...){return VK_ERROR_BACKEND;}
}

extern "C" VK_API vk_result vk_marker_image(uint32_t dict, uint32_t id, uint32_t side_pixels,
    uint8_t *out_pixels, uint32_t capacity) {
    if((dict!=VK_ARUCO_4X4_50&&dict!=VK_ARUCO_5X5_100&&dict!=VK_APRILTAG_36H11)||side_pixels<8||side_pixels>8192||
       !out_pixels||uint64_t(side_pixels)*side_pixels>capacity) return VK_ERROR_INVALID_ARGUMENT;
    try {
        const auto d=cv::aruco::getPredefinedDictionary(dictionary(dict));
        if(int(id)>=d.bytesList.rows) return VK_ERROR_INVALID_ARGUMENT;
        cv::Mat image(side_pixels,side_pixels,CV_8UC1,out_pixels);
        cv::Mat generated; cv::aruco::generateImageMarker(d,int(id),int(side_pixels),generated,1);
        generated.copyTo(image);
        return VK_OK;
    } catch(const std::bad_alloc&){return VK_ERROR_OUT_OF_MEMORY;} catch(const cv::Exception&){return VK_ERROR_BACKEND;} catch(...){return VK_ERROR_BACKEND;}
}

extern "C" VK_API vk_result vk_board_image(const vk_board_spec *board, uint32_t width, uint32_t height,
    uint8_t *out_pixels, uint32_t capacity) {
    if(!valid_board(board)||width<16||height<16||width>16384||height>16384||!out_pixels||
       uint64_t(width)*height>capacity) return VK_ERROR_INVALID_ARGUMENT;
    try {
        cv::Mat generated;
        if(board->kind==VK_BOARD_CHARUCO) make_board(*board).generateImage(cv::Size(width,height),generated,0,1);
        else {
            // A chessboard's dimensions count inner corners: one more square along each side.
            const uint32_t columns=board->columns+1,rows=board->rows+1;
            generated=cv::Mat(height,width,CV_8UC1,cv::Scalar(255));
            for(uint32_t y=0;y<height;++y) for(uint32_t x=0;x<width;++x)
                if(((x*columns/width)+(y*rows/height))%2==0) generated.at<uint8_t>(y,x)=0;
        }
        if(generated.cols!=int(width)||generated.rows!=int(height)||generated.type()!=CV_8UC1) return VK_ERROR_BACKEND;
        generated.copyTo(cv::Mat(height,width,CV_8UC1,out_pixels));
        return VK_OK;
    } catch(const std::bad_alloc&){return VK_ERROR_OUT_OF_MEMORY;} catch(const cv::Exception&){return VK_ERROR_BACKEND;} catch(...){return VK_ERROR_BACKEND;}
}
