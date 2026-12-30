// Included after section_caps.hpp: section contours share cap eligibility, stroke
// geometry and visibility, with their own clipping predicate.
template<class StateT>
bool prepare_contours(StateT &state,const RenderPlan &plan,const SceneSnapshot &snapshot,
                      unsigned samples,GpuExecutionStats &stats) {
    const auto diagnostic = render_internal::env_value("NK_SCENE_SECTION_CONTOURS");
    if (diagnostic && *diagnostic == "0") return true;
    for(auto it=state.contours.begin();it!=state.contours.end();) {
        if(!snapshot.find_node(NodeId{it->first.first})) {
            it=state.contours.erase(it);
        } else ++it;
    }
    if(!state.caps.empty()&&!ensure_stroke_pipeline(state,stats,samples))return false;
    for(const auto &cap:state.caps) {
        const auto &batch=state.batches[cap.batch];
        const auto *geometry=snapshot.find_geometry(batch.key.geometry);
        auto local=render_internal::section_plane_local(plan.clip_planes()[cap.plane],batch.records[cap.instance].transform);
        auto &entry=state.contours[{batch.instances[cap.instance].value,cap.plane}];
        const bool changed=entry.section.update(geometry->payload,local,geometry->revision);
        if(changed){++stats.section_contours_rebuilt;entry.uploaded=false;}
        else ++stats.section_contour_cache_hits;
        if(entry.uploaded)continue;
        const auto &segments=entry.section.segments;
        if(segments.size()>std::numeric_limits<std::uint32_t>::max()/(stroke_corners.size()*sizeof(StrokeVertex)))
            return set_failure(state,stats,NKGPU_ERROR_INVALID_ARGUMENT);
        std::vector<StrokeVertex> vertices;vertices.reserve(segments.size()*stroke_corners.size());
        for(const auto &segment:segments)for(const auto &corner:stroke_corners)
            vertices.push_back({segment.start,segment.end,corner});
        entry.buffer = state.contour_pages.store(vertices);
        entry.count=static_cast<std::uint32_t>(vertices.size());entry.uploaded=true;
    }
    const auto result = state.flush_pages(state.contour_pages);
    return result == NKGPU_OK || set_failure(state, stats, result);
}

template<class StateT>
bool draw_contours(StateT &state,const RenderPlan &plan,const SceneSnapshot &snapshot,
                   unsigned samples,GpuExecutionStats &stats) {
    const auto diagnostic = render_internal::env_value("NK_SCENE_SECTION_CONTOURS");
    if (diagnostic && *diagnostic == "0") return true;
    if(state.caps.empty())return true;
    if(!state.surface_buffer_ready)return set_failure(state,stats,NKGPU_ERROR_WRONG_STATE);
    const StrokeUniformData viewport{{float(std::max(state.viewport_width,1u)),float(std::max(state.viewport_height,1u)),0.85f,0.0f}};
    for(const auto &cap:state.caps) {
        const auto &batch=state.batches[cap.batch];
        const auto &entry=state.contours.at({batch.instances[cap.instance].value,cap.plane});
        if(!entry.count)continue;
        ClipUniformData clips{};clips.count[1]=1; // Geometric contours, not surface-edge remnants.
        for(std::size_t p=0;p<plan.clip_planes().size();++p)if(p!=cap.plane)
            clips.planes[static_cast<std::size_t>(clips.count[0]++)]=plan.clip_planes()[p];
        const auto color=stroke_color_for(plan,snapshot.find_material(batch.key.material));
        auto result=nkgpu_apply_pipeline(state.renderer,state.pipelines[pipeline_slot(samples)].stroke);
        if(result==NKGPU_OK)result=nkgpu_apply_uniform_data(state.renderer,1,
            reinterpret_cast<const std::uint8_t *>(plan.view_projection().data()),sizeof(float)*16);
        if(result==NKGPU_OK)result=nkgpu_apply_uniform_data(state.renderer,3,reinterpret_cast<const std::uint8_t *>(&viewport),sizeof(viewport));
        if(result==NKGPU_OK)result=nkgpu_apply_uniform_data(state.renderer,0,reinterpret_cast<const std::uint8_t *>(color.data()),sizeof(color));
        if(result==NKGPU_OK)result=nkgpu_apply_uniform_data(state.renderer,2,reinterpret_cast<const std::uint8_t *>(&clips),sizeof(clips));
        // Contours lie on their own caps, which the visible-surface buffer holds.
        if(result==NKGPU_OK)result=apply_stroke_surfaces(state,plan);
        if(result==NKGPU_OK)result=nkgpu_apply_vertex_buffer(state.renderer,0,entry.buffer.handle(),entry.buffer.offset());
        if(result==NKGPU_OK)result=nkgpu_apply_vertex_buffer(state.renderer,1,batch.instance_buffer(),batch.instance_offset()+static_cast<unsigned>(cap.instance*instance_stride));
        if(result==NKGPU_OK)result=nkgpu_draw(state.renderer,0,entry.count,1);
        if(result!=NKGPU_OK)return set_failure(state,stats,result);
        if(state.capture_profiler)state.capture_profiler->triangles(entry.count);
        ++stats.draw_calls;
    }
    return true;
}
