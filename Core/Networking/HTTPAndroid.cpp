// Android HTTPS transport for Open Bamboo Networking via JNI HttpsURLConnection.
// Verified system TLS (including Android 14+ APEX CA store), no redirects, 16 MB limit.
#include "obn/http_client.hpp"

#include <jni.h>
#include <algorithm>
#include <cctype>
#include <iomanip>
#include <mutex>
#include <sstream>
#include <string>

namespace {

std::mutex g_jni_mutex;
JavaVM* g_jvm = nullptr;
jclass g_bridge_class = nullptr;
jmethodID g_http_perform = nullptr;

bool validate_https_url(const std::string& url) {
    constexpr const char* prefix = "https://";
    if (url.size() <= 8 || url.compare(0, 8, prefix) != 0) return false;
    const size_t slash = url.find('/', 8);
    const std::string authority = url.substr(8, slash == std::string::npos ? std::string::npos : slash - 8);
    if (authority.empty() || authority.find('@') != std::string::npos) return false;
    return true;
}

class JniThreadGuard {
public:
    explicit JniThreadGuard(JavaVM* vm) : vm_(vm) {
        if (!vm_) return;
        jint rc = vm_->GetEnv(reinterpret_cast<void**>(&env_), JNI_VERSION_1_6);
        if (rc == JNI_EDETACHED) {
            if (vm_->AttachCurrentThread(&env_, nullptr) == JNI_OK) {
                attached_ = true;
            } else {
                env_ = nullptr;
            }
        } else if (rc != JNI_OK) {
            env_ = nullptr;
        }
    }
    ~JniThreadGuard() {
        if (attached_ && vm_) vm_->DetachCurrentThread();
    }
    JNIEnv* env() const { return env_; }

private:
    JavaVM* vm_ = nullptr;
    JNIEnv* env_ = nullptr;
    bool attached_ = false;
};

void clear_exception(JNIEnv* env) {
    if (env && env->ExceptionCheck()) env->ExceptionClear();
}

std::string to_std_string(JNIEnv* env, jstring value) {
    if (!value) return {};
    const char* chars = env->GetStringUTFChars(value, nullptr);
    if (!chars) return {};
    std::string out(chars);
    env->ReleaseStringUTFChars(value, chars);
    return out;
}

obn::http::Response send_android(const obn::http::Request& req) {
    obn::http::Response result;
    if (!validate_https_url(req.url) || req.insecure) {
        result.error = "Cloud requests require verified HTTPS";
        return result;
    }

    JavaVM* vm = nullptr;
    jclass bridge_cls = nullptr;
    jmethodID perform_mid = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_jni_mutex);
        vm = g_jvm;
        bridge_cls = g_bridge_class;
        perform_mid = g_http_perform;
    }
    if (!vm || !bridge_cls || !perform_mid) {
        result.error = "Android HTTP transport is not initialized";
        return result;
    }

    JniThreadGuard guard(vm);
    JNIEnv* env = guard.env();
    if (!env) {
        result.error = "Could not attach JNI thread for cloud request";
        return result;
    }

    if (env->PushLocalFrame(32) != JNI_OK) {
        result.error = "Out of JNI local references";
        return result;
    }

    static const char* const methods[] = {"GET", "POST", "PUT", "DELETE", "PATCH"};
    const int method_idx = std::clamp(int(req.method), 0, 4);

    jclass string_cls = env->FindClass("java/lang/String");
    jstring j_method = env->NewStringUTF(methods[method_idx]);
    jstring j_url = env->NewStringUTF(req.url.c_str());

    const jsize header_count = static_cast<jsize>(req.headers.size());
    jobjectArray j_keys = env->NewObjectArray(header_count, string_cls, nullptr);
    jobjectArray j_vals = env->NewObjectArray(header_count, string_cls, nullptr);
    jsize idx = 0;
    for (const auto& kv : req.headers) {
        jstring k = env->NewStringUTF(kv.first.c_str());
        jstring v = env->NewStringUTF(kv.second.c_str());
        env->SetObjectArrayElement(j_keys, idx, k);
        env->SetObjectArrayElement(j_vals, idx, v);
        env->DeleteLocalRef(k);
        env->DeleteLocalRef(v);
        ++idx;
    }

    jbyteArray j_body = nullptr;
    if (!req.body.empty()) {
        j_body = env->NewByteArray(static_cast<jsize>(req.body.size()));
        if (j_body) {
            env->SetByteArrayRegion(j_body, 0, static_cast<jsize>(req.body.size()),
                                    reinterpret_cast<const jbyte*>(req.body.data()));
        }
    }

    jobjectArray j_res = static_cast<jobjectArray>(env->CallStaticObjectMethod(
        bridge_cls,
        perform_mid,
        j_method,
        j_url,
        j_keys,
        j_vals,
        j_body,
        static_cast<jint>(std::max(1, req.timeout_s)),
        static_cast<jboolean>(req.no_default_accept),
        static_cast<jboolean>(req.no_default_content_type)));

    if (env->ExceptionCheck() || !j_res || env->GetArrayLength(j_res) < 4) {
        clear_exception(env);
        result.error = "Cloud transport interrupted";
        env->PopLocalFrame(nullptr);
        return result;
    }

    jobject j_status_obj = env->GetObjectArrayElement(j_res, 0);
    jbyteArray j_res_body = static_cast<jbyteArray>(env->GetObjectArrayElement(j_res, 1));
    jstring j_content_type = static_cast<jstring>(env->GetObjectArrayElement(j_res, 2));
    jstring j_error = static_cast<jstring>(env->GetObjectArrayElement(j_res, 3));

    if (j_error) {
        std::string err = to_std_string(env, j_error);
        if (!err.empty()) {
            result.error = std::move(err);
            env->PopLocalFrame(nullptr);
            return result;
        }
    }

    if (j_status_obj) {
        jclass int_cls = env->FindClass("java/lang/Integer");
        jmethodID int_val = env->GetMethodID(int_cls, "intValue", "()I");
        result.status_code = env->CallIntMethod(j_status_obj, int_val);
    }

    if (j_res_body) {
        const jsize len = env->GetArrayLength(j_res_body);
        if (len > 16 * 1024 * 1024) {
            result.error = "Cloud response exceeds 16 MB";
            env->PopLocalFrame(nullptr);
            return result;
        }
        if (len > 0) {
            result.body.resize(static_cast<size_t>(len));
            env->GetByteArrayRegion(j_res_body, 0, len, reinterpret_cast<jbyte*>(result.body.data()));
        }
    }

    if (j_content_type) {
        result.content_type = to_std_string(env, j_content_type);
    }

    clear_exception(env);
    env->PopLocalFrame(nullptr);
    return result;
}

}  // namespace

extern "C" JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void*) {
    std::lock_guard<std::mutex> lock(g_jni_mutex);
    g_jvm = vm;
    JNIEnv* env = nullptr;
    if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) != JNI_OK) {
        return JNI_ERR;
    }
    jclass local = env->FindClass("de/appcreation/orcaslicermobile/NativeBridge");
    if (local) {
        g_bridge_class = static_cast<jclass>(env->NewGlobalRef(local));
        g_http_perform = env->GetStaticMethodID(
            g_bridge_class,
            "httpPerform",
            "(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;[Ljava/lang/String;[BIZZ)[Ljava/lang/Object;");
        env->DeleteLocalRef(local);
        if (env->ExceptionCheck()) env->ExceptionClear();
    } else if (env->ExceptionCheck()) {
        env->ExceptionClear();
    }
    return JNI_VERSION_1_6;
}

extern "C" JNIEXPORT void JNICALL
Java_de_appcreation_orcaslicermobile_NativeBridge_nativeInitHttpBridge(JNIEnv* env, jclass cls) {
    std::lock_guard<std::mutex> lock(g_jni_mutex);
    if (!g_jvm) env->GetJavaVM(&g_jvm);
    if (g_bridge_class) {
        env->DeleteGlobalRef(g_bridge_class);
        g_bridge_class = nullptr;
    }
    g_bridge_class = static_cast<jclass>(env->NewGlobalRef(cls));
    g_http_perform = env->GetStaticMethodID(
        g_bridge_class,
        "httpPerform",
        "(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;[Ljava/lang/String;[BIZZ)[Ljava/lang/Object;");
    if (env->ExceptionCheck()) env->ExceptionClear();
}

namespace obn::http {

void global_init() {}

std::string url_encode(const std::string& value) {
    std::ostringstream s;
    s << std::hex << std::uppercase;
    for (unsigned char c : value) {
        if (std::isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') {
            s << c;
        } else {
            s << '%' << std::setw(2) << std::setfill('0') << unsigned(c);
        }
    }
    return s.str();
}

std::string redact_secret_headers(const std::string&) {
    return "[headers omitted]";
}

Response perform(const Request& req) {
    return send_android(req);
}

Response get_json(const std::string& url,
                  const std::map<std::string, std::string>& headers,
                  const std::string& ca) {
    Request r;
    r.url = url;
    r.headers = headers;
    r.ca_file = ca;
    return perform(r);
}

Response post_json(const std::string& url,
                   const std::string& body,
                   const std::map<std::string, std::string>& headers,
                   const std::string& ca) {
    Request r;
    r.method = Method::POST;
    r.url = url;
    r.body = body;
    r.headers = headers;
    r.ca_file = ca;
    return perform(r);
}

}  // namespace obn::http
