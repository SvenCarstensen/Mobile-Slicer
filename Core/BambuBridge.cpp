#include "BambuBridge.h"
#include "ModelEditing.hpp"
#include "generated/BambuFilamentIds.hpp"
#include "libslic3r/pchheader.hpp"
#include "libslic3r/Model.hpp"
#include "libslic3r/Print.hpp"
#include "libslic3r/PrintConfig.hpp"
#include "libslic3r/Utils.hpp"
#include "libslic3r/Format/bbs_3mf.hpp"
#include <nlohmann/json.hpp>
#include <tbb/global_control.h>
#include <tbb/task_arena.h>
#include <atomic>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <filesystem>
#include <mutex>

using namespace Slic3r;
extern std::mutex bs_engine_mutex;
extern void bs_init_printer_config(DynamicPrintConfig&);
extern void bs_apply_layer_ranges(ModelObject&,const nlohmann::json&);
extern void bs_apply_layer_profile(ModelObject&,const nlohmann::json&);
struct BSJob {
    std::atomic<float> progress{0};
    std::atomic<bool> cancelled{false};
    Print print;
    std::string result, error;
};
const char* bs_engine_version() { return "OrcaSlicer 2.5.3 (40c05129) · Orca Slicer Mobile 0.4"; }
BSJob* bs_job_create() { try { return new BSJob; } catch (...) { return nullptr; } }
float bs_job_progress(const BSJob* j) { return j ? j->progress.load() : 0; }
void bs_job_cancel(BSJob* j) { if (j) { j->cancelled = true; j->print.cancel(); } }
const char* bs_job_result(const BSJob* j) { return j ? j->result.c_str() : ""; }
const char* bs_job_error(const BSJob* j) { return j ? j->error.c_str() : "Could not allocate slicing job"; }
void bs_job_destroy(BSJob* j) { delete j; }

int bs_job_run(BSJob* job, const float* triangles, size_t triangle_count,
               const char* profile_path, const char* options_json, const char* output_path) {
    if (!job) return 1;
    std::string temporary;
    try {
        if (!triangles || triangle_count == 0 || triangle_count > 1000000 || !profile_path || !output_path)
            throw std::runtime_error("Invalid model or output path");
        if (job->cancelled) throw CanceledException();
        // Avoid unbounded worker pools and simultaneous engine global-state mutations.
        std::unique_lock<std::mutex> engine_lock(bs_engine_mutex);
        if (job->cancelled) throw CanceledException();
        tbb::global_control threads(tbb::global_control::max_allowed_parallelism, 4);
        set_logging_level(1);
        const char* tmpdir = std::getenv("TMPDIR");
        set_temporary_dir((tmpdir && *tmpdir) ? std::string(tmpdir) : std::filesystem::temp_directory_path().string());
        const auto options = nlohmann::json::parse(options_json ? options_json : "{}");
        Model model;
        auto parts=options.value("objects", nlohmann::json::array({{{"start",0},{"count",triangle_count},{"name","iPad model"},{"filament",1}}}));
        if(parts.empty()) throw std::runtime_error("No printable objects");
        std::map<std::string,ModelObject*> roots;
        for(int pass=0;pass<2;++pass) for(const auto& part:parts) {
            if(part.contains("parentId") != bool(pass))continue;
            size_t start=part.at("start"), count=part.at("count");
            if(count==0 || start>triangle_count || count>triangle_count-start) throw std::runtime_error("Invalid object range");
            indexed_triangle_set its;
            its.vertices.reserve(count*3); its.indices.reserve(count);
            for(size_t t=0;t<count;++t) {
                for(size_t v=0;v<3;++v) {
                    const float* p=triangles+(start+t)*9+v*3;
                    if(!std::isfinite(p[0])||!std::isfinite(p[1])||!std::isfinite(p[2])) throw std::runtime_error("Invalid model coordinate");
                    its.vertices.emplace_back(p[0],p[1],p[2]);
                }
                its.indices.emplace_back(int(t*3),int(t*3+1),int(t*3+2));
            }
            its_merge_vertices(its);
            bs_add_scene_volume(model,TriangleMesh(std::move(its)),part,roots);
        }

        // apply() creates options through their definitions, retaining enum maps.
        // Cloning FullPrintConfig directly copies enum-vector defaults with null maps.
        DynamicPrintConfig config;
        config.apply(FullPrintConfig::defaults());
        std::map<std::string,std::string> attributes;
        std::string reason;
        ConfigSubstitutionContext substitutions(ForwardCompatibilitySubstitutionRule::EnableSilent);
        if (config.load_from_json(profile_path, substitutions, false, attributes, reason) != 0)
            throw std::runtime_error("Could not load printer profile: " + reason);
        bs_init_printer_config(config);
        const double layer = options.value("layer_height", 0.2);
        const int walls = options.value("walls", 2);
        const int infill = options.value("infill", 15);
        if (!std::isfinite(layer) || layer < 0.01 || layer > 10 || walls < 0 || walls > 100 || infill < 0 || infill > 100)
            throw std::runtime_error("Invalid print settings");
        config.set_deserialize_strict("layer_height", std::to_string(layer));
        // Preserve the nozzle-specific initial layer from the selected profile.
        config.set_deserialize_strict("wall_loops", std::to_string(walls));
        config.set_deserialize_strict("sparse_infill_density", std::to_string(infill) + "%");
        config.set_deserialize_strict("enable_support", options.value("supports", false) ? "1" : "0");
        config.set_deserialize_strict("post_process", "");
        config.set_deserialize_strict("enable_prime_tower", "0");
        config.set_deserialize_strict("filename_format", "plate.gcode");
        if (options.contains("overrides")) {
            for (auto it=options["overrides"].begin();it!=options["overrides"].end();++it) {
                if(it.key()=="post_process") continue;
                config.set_deserialize_strict(it.key(), it.value().get<std::string>());
            }
        }
        config.normalize_fdm();
        // Tablet scenes use a local 0..width/depth bed. Orca machine coordinates
        // may instead be centered on a delta printer or have a negative offset.
        if (options.contains("origin")) {
            const auto origin = options["origin"].get<std::vector<double>>();
            if (origin.size() != 2 || !std::isfinite(origin[0]) || !std::isfinite(origin[1]))
                throw std::runtime_error("Invalid printer origin");
            for (auto* object : model.objects) object->translate(Vec3d(origin[0],origin[1],0));
        }
        // Same vendor detection as the upstream Orca command-line slicer.
        job->print.is_BBL_printer() = config.opt_string("printer_model").compare(0,9,"Bambu Lab") == 0;
        if (job->print.is_BBL_printer()) {
            if (auto* ids = config.option<ConfigOptionStrings>("filament_ids"))
                for (auto& id : ids->values) id = bs_bambu_filament_id(id);
        }
        job->print.set_plate_origin(Vec3d::Zero());
        job->print.set_status_callback([job](const PrintBase::SlicingStatus& status) {
            if (job->cancelled) throw CanceledException();
            if (status.percent >= 0) job->progress = std::clamp(status.percent / 100.f, 0.f, 0.98f);
        });
        job->print.apply(model, config);
        if (job->cancelled) throw CanceledException();
        auto problem = job->print.validate();
        if (!problem.string.empty()) throw std::runtime_error(problem.string);
        temporary = std::string(output_path) + ".partial.gcode";
        GCodeProcessorResult result;
        // Upstream's locale-initialization barrier uses the arena's concurrency.
        // Match it to the global cap so it cannot wait for unavailable workers.
        tbb::task_arena arena(4);
        arena.execute([&] {
            job->print.process();
            if (job->cancelled) throw CanceledException();
            job->print.export_gcode(temporary, &result);
        });
        if (job->cancelled) throw CanceledException();
        if (std::rename(temporary.c_str(), output_path) != 0)
            throw std::runtime_error("Could not finish the export file");
        if (options.contains("package_path")) {
            PlateData plate;
            plate.plate_index = 0;
            for (size_t i=0;i<model.objects.size();++i) plate.objects_and_instances.emplace_back(int(i),0);
            plate.gcode_file = output_path;
            plate.is_sliced_valid = true;
            plate.printer_model_id = config.opt_string("printer_model");
            plate.nozzle_diameters = config.option("nozzle_diameter")->serialize();
            plate.gcode_prediction = std::to_string(int(result.print_statistics.modes[0].time));
            plate.gcode_weight = std::to_string(job->print.print_statistics().total_weight);
            plate.toolpath_outside = result.toolpath_outside;
            plate.timelapse_warning_code = result.timelapse_warning_code;
            plate.is_label_object_enabled = result.label_object_enabled;
            plate.limit_filament_maps = result.limit_filament_maps;
            plate.layer_filaments = result.layer_filaments;
            plate.filament_change_sequence = result.filament_change_sequence;
            plate.nozzle_change_sequence = result.nozzle_change_sequence;
            plate.optimal_assignment = result.optimal_assignment;
            plate.first_layer_time = std::to_string(result.initial_layer_time);
            plate.is_support_used = job->print.is_support_used();
            plate.config.apply(config);
            plate.parse_filament_info(&result);
            auto package = options["package_path"].get<std::string>();
            auto staging = package + ".partial.3mf";
            StoreParams params;
            params.path = staging.c_str(); params.model = &model; params.config = &config;
            params.plate_data_list = {&plate};
            params.strategy = SaveStrategy::Zip64 | SaveStrategy::WithGcode | SaveStrategy::WithSliceInfo | SaveStrategy::Silence;
            int packageStage=0;
            params.proFn=[&](int stage,int,int,bool& cancel){packageStage=stage;cancel=job->cancelled;};
            try {
                if (!store_bbs_3mf(params)) throw std::runtime_error("Could not create printer package (stage " + std::to_string(packageStage) + ")");
                if (job->cancelled) throw CanceledException();
                if (std::rename(staging.c_str(),package.c_str()) != 0) throw std::runtime_error("Could not finish printer package");
            } catch (...) { std::remove(staging.c_str()); throw; }
        }
        job->result = nlohmann::json({{"path", output_path}, {"triangles", triangle_count}, {"engine", bs_engine_version()}}).dump();
        job->progress = 1;
        return 0;
    } catch (const CanceledException&) {
        job->error = "Slicing cancelled";
        if (!temporary.empty()) std::remove(temporary.c_str());
        return 2;
    } catch (const SlicingErrors& e) {
        job->error = job->print.slicing_errors_message(e);
    } catch (const std::exception& e) {
        job->error = e.what();
    } catch (...) {
        job->error = "Unknown slicing error";
    }
    if (!temporary.empty()) std::remove(temporary.c_str());
    return 1;
}
