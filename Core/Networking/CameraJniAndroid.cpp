// Android JNI wrappers for Open Bamboo Networking camera streaming (CameraBridge.h).
#include "CameraBridge.h"

#include <jni.h>
#include <cstdint>
#include <string>

namespace {

std::string jstring_to_std(JNIEnv* env, jstring str) {
    if (!str) return {};
    const char* chars = env->GetStringUTFChars(str, nullptr);
    if (!chars) return {};
    std::string out(chars);
    env->ReleaseStringUTFChars(str, chars);
    return out;
}

}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_de_appcreation_orcaslicermobile_NativeBridge_cameraOpen(JNIEnv* env, jclass, jstring url, jstring ca) {
    const std::string url_str = jstring_to_std(env, url);
    const std::string ca_str = jstring_to_std(env, ca);
    void* handle = bs_camera_open(url_str.c_str(), ca_str.c_str());
    return reinterpret_cast<jlong>(handle);
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_de_appcreation_orcaslicermobile_NativeBridge_cameraRead(JNIEnv* env, jclass, jlong handle, jintArray out_meta) {
    const uint8_t* bytes = nullptr;
    int length = 0;
    int format = 0;
    const int rc = bs_camera_read(reinterpret_cast<void*>(handle), &bytes, &length, &format);
    if (out_meta && env->GetArrayLength(out_meta) >= 2) {
        jint meta[2] = {rc, format};
        env->SetIntArrayRegion(out_meta, 0, 2, meta);
    }
    if (rc != 0 || !bytes || length <= 0) {
        return nullptr;
    }
    jbyteArray arr = env->NewByteArray(length);
    if (!arr) return nullptr;
    env->SetByteArrayRegion(arr, 0, length, reinterpret_cast<const jbyte*>(bytes));
    return arr;
}

extern "C" JNIEXPORT void JNICALL
Java_de_appcreation_orcaslicermobile_NativeBridge_cameraCancel(JNIEnv*, jclass, jlong handle) {
    if (handle != 0) bs_camera_cancel(reinterpret_cast<void*>(handle));
}

extern "C" JNIEXPORT void JNICALL
Java_de_appcreation_orcaslicermobile_NativeBridge_cameraClose(JNIEnv*, jclass, jlong handle) {
    if (handle != 0) bs_camera_close(reinterpret_cast<void*>(handle));
}

extern "C" JNIEXPORT jstring JNICALL
Java_de_appcreation_orcaslicermobile_NativeBridge_cameraError(JNIEnv* env, jclass) {
    const char* err = bs_camera_error();
    return env->NewStringUTF(err ? err : "");
}
