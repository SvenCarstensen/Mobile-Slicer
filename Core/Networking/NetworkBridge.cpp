#include "obn/mqtt_client.hpp"
#include "AmsDrying.hpp"
#include "obn/ftps.hpp"
#include "obn/ssdp.hpp"
#include "obn/print_job.hpp"
#include "obn/mqtt_seq.hpp"
#include "obn/log.hpp"
#include "obn/config.hpp"
#include "obn/version.hpp"
#include <nlohmann/json.hpp>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <memory>
#include <mutex>
#include <regex>
using json = nlohmann::json;
thread_local int bs_ftp_port=990;
namespace {
std::mutex operationMutex, stateMutex;
std::atomic<bool> cancelTransfer{false};
json state={{"connection","disconnected"},{"telemetry",json::object()},{"devices",json::array()},{"progress",0.0}};
struct Session {
    std::string host, serial, code, ca;
    int ftpPort=990;
    std::unique_ptr<obn::mqtt::Client> client;
    ~Session() { if(client) client->disconnect(); }
};
// Lifetime is explicitly controlled by disconnect, including Flutter lifecycle.
std::unique_ptr<Session> session;
obn::ssdp::Discovery discovery;
void setState(const std::string& key,json value) {std::lock_guard<std::mutex> l(stateMutex);state[key]=std::move(value);}
std::string required(const json& r,const char* key) {
    auto s=r.at(key).get<std::string>();
    if(s.empty() || s.size()>1024) throw std::runtime_error(std::string("Invalid ")+key);
    return s;
}
void publish(const json& message) {
    if(!session || !session->client->is_connected()) throw std::runtime_error("Printer is not connected.");
    int rc=session->client->publish("device/"+session->serial+"/request",message.dump(),1,false);
    if(rc) throw std::runtime_error(obn::mqtt::Client::err_str(rc));
}
void connect(const json& r) {
    auto next=std::make_unique<Session>();
    next->host=required(r,"host");next->serial=required(r,"serial");
    next->code=required(r,"code");next->ca=required(r,"ca");
    if(!std::regex_match(next->host,std::regex("[A-Za-z0-9.:-]+")) || !std::regex_match(next->serial,std::regex("[A-Za-z0-9_-]+")))
        throw std::runtime_error("Invalid IP address or serial number.");
    if(!std::filesystem::is_regular_file(next->ca)) throw std::runtime_error("Printer certificate is missing.");
    next->ftpPort=r.value("ftpPort",990);
    if(next->ftpPort<1 || next->ftpPort>65535)throw std::runtime_error("Invalid FTPS port");
    session.reset();
    {std::lock_guard<std::mutex> l(stateMutex);state["connection"]="connecting";state["telemetry"]=json::object();state["error"]=nullptr;state["serial"]=next->serial;}
    auto* handle=next.get();
    next->client=std::make_unique<obn::mqtt::Client>("MobileSlicer-"+obn::next_mqtt_seq_id());
    next->client->set_on_connect([handle](int rc) {
        setState("connection",rc==0 ? "connected" : "error");
        if(rc) {setState("error",obn::mqtt::Client::connack_str(rc));return;}
        handle->client->subscribe("device/"+handle->serial+"/report",1);
        handle->client->publish("device/"+handle->serial+"/request",json({{"pushing",{{"sequence_id",obn::next_mqtt_seq_id()},{"command","pushall"},{"version",1},{"push_target",1}}}}).dump(),1);
    });
    next->client->set_on_disconnect([](int rc) {setState("connection",rc ? "reconnecting" : "disconnected");});
    next->client->set_on_message([](const obn::mqtt::Message& msg) {
        if(msg.payload.size()>4*1024*1024) return;
        auto data=json::parse(msg.payload,nullptr,false);if(data.is_discarded() || !data.is_object()) return;
        std::lock_guard<std::mutex> l(stateMutex);
        state["telemetry"].merge_patch(data);
        for(const auto* section : {"print","camera"})
            if(data.contains(section) && data[section].is_object() && data[section].contains("result")) state["lastCommand"]=data[section];
    });
    obn::mqtt::ConnectConfig cfg;
    cfg.host=next->host;cfg.username="bblp";cfg.password=next->code;cfg.ca_file=next->ca;cfg.tls_verify_hostname=next->serial;
    session=std::move(next);
    int rc=session->client->connect(cfg);
    if(rc) {setState("connection","error");throw std::runtime_error(obn::mqtt::Client::err_str(rc));}
}
BBL::PrintParams printParams(const json& r) {
    BBL::PrintParams p{};
    p.plate_index=1;p.task_bed_leveling=r.value("bedLeveling",true);
    p.task_flow_cali=r.value("flowCalibration",false);p.task_vibration_cali=false;
    p.task_use_ams=r.value("useAms",false);p.task_layer_inspect=false;p.task_record_timelapse=false;
    p.use_ssl_for_ftp=true;p.task_bed_type="auto";
    p.project_name=r.value("name","iPad print");p.task_name=p.project_name;
    p.ams_mapping=r.value("amsMapping",json::array()).dump();
    return p;
}
json deviceControl(const json& r,const json& telemetry=json::object()) {
    auto action=r.at("action").get<std::string>();
    json body={{"sequence_id",obn::next_mqtt_seq_id()}};std::string section="print";
    if(action=="amsDrying") {
        body.update(tablet::ams::command(r,telemetry));
    } else if(action=="light") {
        section="system";body.update({{"command","ledctrl"},{"led_node","chamber_light"},{"led_mode",r.value("enabled",false)?"on":"off"},{"led_on_time",500},{"led_off_time",500},{"loop_times",1},{"interval_time",0}});
    } else if(action=="speed") {
        int v=r.at("value");if(v<1||v>4)throw std::runtime_error("Invalid print mode");
        body.update({{"command","print_speed"},{"param",std::to_string(v)}});
    } else if(action=="temperature") {
        auto heater=r.at("heater").get<std::string>();int v=r.at("value");
        if((heater!="nozzle"&&heater!="bed")||v<0||v>(heater=="bed"?120:350))throw std::runtime_error("Invalid target temperature");
        body.update({{"command","gcode_line"},{"param",std::string(heater=="bed"?"M140 S":"M104 S")+std::to_string(v)+"\n"}});
    } else if(action=="fan") {
        int v=r.at("value"),index=r.at("index");if(v<0||v>100||index<1||index>3)throw std::runtime_error("Invalid fan setting");
        body.update({{"command","gcode_line"},{"param","M106 P"+std::to_string(index)+" S"+std::to_string((v*255+50)/100)+"\n"}});
    } else if(action=="calibration") {
        int option=r.at("option");if(option<=0||(option&~14))throw std::runtime_error("Invalid calibration");
        body.update({{"command","calibration"},{"option",option}});
    } else if(action=="amsLoad" || action=="amsUnload" || action=="amsRfid" || action=="amsSettings") {
        const int ams=r.at("ams"), slot=r.value("slot",0);
        if(ams<0 || ams>15 || slot<0 || slot>3)throw std::runtime_error("Invalid AMS slot. This AMS address format is not supported yet.");
        if(action=="amsRfid")body.update({{"command","ams_get_rfid"},{"ams_id",ams},{"slot_id",slot}});
        else if(action=="amsSettings")body.update({{"command","ams_user_setting"},{"ams_id",ams},{"startup_read_option",r.at("startup").get<bool>()},{"tray_read_option",r.at("insertion").get<bool>()},{"calibrate_remain_flag",r.at("remaining").get<bool>()}});
        else {
            int current=r.at("current"),target=r.at("temperature");
            if(current<0 || current>350 || target<170 || target>320)throw std::runtime_error("Invalid filament change temperature (170–320 °C).");
            if(r.contains("extruder")) {
                int extruder=r.at("extruder");if(extruder<0||extruder>1)throw std::runtime_error("Invalid extruder");
                body["extruder_id"]=extruder;
            }
            const bool unload=action=="amsUnload";
            body.update({{"command","ams_change_filament"},{"ams_id",ams},{"slot_id",unload?255:slot},{"target",unload?255:ams*4+slot},{"curr_temp",current},{"tar_temp",target}});
        }
    } else if(action=="amsControl") {
        const auto v=r.at("value").get<std::string>();
        if(v!="pause" && v!="resume" && v!="abort")throw std::runtime_error("Invalid AMS command");
        body.update({{"command","ams_control"},{"param",v}});
    } else if(action=="amsBackup") {
        body.update({{"command","print_option"},{"auto_switch_filament",r.at("enabled").get<bool>()}});
    } else if(action=="cameraRecord" || action=="cameraTimelapse") {
        section="camera";body.update({{"command",action=="cameraRecord"?"ipcam_record_set":"ipcam_timelapse"},{"control",r.at("enabled").get<bool>()?"enable":"disable"}});
    } else throw std::runtime_error("Unknown device control");
    return {{section,body}};
}
json execute(const json& r) {
    const std::string op=r.at("operation");
    if(op=="poll") {std::lock_guard<std::mutex> l(stateMutex);auto out=state;out["dryers"]=tablet::ams::dryers(state["telemetry"].value("print",json::object()));return out;}
    if(op=="cancel") {cancelTransfer=true;return json::object();}
    std::lock_guard<std::mutex> control(operationMutex);
    if(op=="build_control")return deviceControl(r,r.value("telemetry",json::object()));
    if(op=="drying_state")return {{"dryers",tablet::ams::dryers(r.at("telemetry"))}};
    if(op=="version") return {{"name","Open Bamboo Networking"},{"version",OBN_PROJECT_VERSION},{"commit","7292dc23c492fabc2874ce614690595ef430d779"},{"tlsVerification",true},{"cloud",true}};
    if(op=="connect") {connect(r);return json::object();}
    if(op=="disconnect") {session.reset();discovery.stop();setState("connection","disconnected");return json::object();}
    if(op=="discover") {
        bool started=discovery.start(2021,[](std::string message) {
            auto data=json::parse(message,nullptr,false);if(data.is_discarded())return;
            std::lock_guard<std::mutex> l(stateMutex);auto& devices=state["devices"];
            for(auto& d:devices) if(d.value("dev_id","")==data.value("dev_id","")) {d=data;return;}
            if(devices.size()<100)devices.push_back(data);
        });
        if(!started)throw std::runtime_error("Could not start printer discovery. Use the IP address.");
        return json::object();
    }
    if(op=="discovery_stop") {discovery.stop();return json::object();}
    if(op=="parse_discovery") {
        // Same parser as discovery, also used in offline integration tests.
        auto packet=required(r,"packet");obn::ssdp::Headers h;
        if(!obn::ssdp::parse(packet.data(),packet.size(),h))throw std::runtime_error("Invalid discovery packet");
        return json::parse(obn::ssdp::to_device_info_json(h));
    }
    if(op=="build_print_command") {
        auto p=printParams(r);obn::print_job::ProjectFileOpts opts;
        opts.file_path=required(r,"remote");opts.url=obn::print_job::build_ftp_url(opts.file_path);opts.md5="from_sd_card";
        return json::parse(obn::print_job::build_project_file_json(p,opts));
    }
    if(!session || !session->client->is_connected())throw std::runtime_error("Printer is not connected.");
    if(op=="control") {
        json telemetry;{std::lock_guard<std::mutex> l(stateMutex);telemetry=state["telemetry"].value("print",json::object());}
        publish(deviceControl(r,telemetry));return {{"sent",true}};
    }
    if(op=="command") {
        auto command=required(r,"command");
        if(command!="pause" && command!="resume" && command!="stop" && command!="pushall")throw std::runtime_error("Unsupported printer command");
        json body={{"command",command},{"sequence_id",obn::next_mqtt_seq_id()},{"param",""}};
        publish({{command=="pushall" ? "pushing" : "print",body}});return {{"sent",true}};
    }
    if(op=="files" || op=="upload") {
        cancelTransfer=false;setState("progress",0.0);
        if(op=="files") {
            obn::ftps::Client ftp;obn::ftps::ConnectConfig cfg;
            cfg.port=session->ftpPort;cfg.host=session->host;cfg.password=session->code;cfg.ca_file=session->ca;cfg.tls_verify_hostname=session->serial;
            auto error=ftp.connect(cfg);if(!error.empty())throw std::runtime_error(error);
            std::vector<obn::ftps::Entry> entries;
            error=ftp.list_entries(r.value("directory","/"),&entries);ftp.quit();if(!error.empty())throw std::runtime_error(error);
            json result=json::array();for(const auto& e:entries)result.push_back({{"name",e.name},{"directory",e.is_dir},{"size",e.size}});
            return {{"files",result}};
        }
        auto p=printParams(r);p.dev_ip=session->host;p.dev_id=session->serial;p.password=session->code;
        p.filename=required(r,"path");p.ftp_folder="/sdcard";
        if(!std::filesystem::is_regular_file(p.filename) || std::filesystem::file_size(p.filename)>512*1024*1024)
            throw std::runtime_error("Print file is missing or exceeds 512 MB.");
        // A repeated upload must not overwrite an existing printer file.
        auto storageParams=p;
        storageParams.project_name += "-" + std::to_string(std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::system_clock::now().time_since_epoch()).count());
        auto remote=obn::print_job::build_ftp_remote_path(p,obn::print_job::pick_remote_name(storageParams));
        std::string stored,error;uint64_t total=0;
        bs_ftp_port=session->ftpPort;
        int rc=obn::print_job::ftp_upload(p,remote,session->ca,[&error](int stage,int code,std::string info) {
            if(stage==BBL::PrintingStageERROR)error=info;else setState("progress",std::clamp(code/100.0,0.0,1.0));
        },[]{return cancelTransfer.load();},-1,total,&stored);
        if(rc)throw std::runtime_error(cancelTransfer ? "Transfer cancelled" : error);
        return {{"remote",stored},{"bytes",total}};
    }
    if(op=="print") {
        if(cancelTransfer)throw std::runtime_error("Transfer was cancelled.");
        auto p=printParams(r);obn::print_job::ProjectFileOpts opts;
        opts.file_path=required(r,"remote");opts.url=obn::print_job::build_ftp_url(opts.file_path);opts.md5="from_sd_card";
        publish(json::parse(obn::print_job::build_project_file_json(p,opts)));
        return {{"sent",true}};
    }
    throw std::runtime_error("Unknown networking operation");
}
}
extern "C" __attribute__((visibility("default"))) const char* bs_network(const char* input) {
    static thread_local std::string response;
    try {response=json({{"result",execute(json::parse(input))}}).dump();}
    catch(const std::exception& e){response=json({{"error",e.what()}}).dump();}
    catch(...){response="{\"error\":\"Networking failed\"}";}
    return response.c_str();
}
