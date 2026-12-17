cmake_minimum_required(VERSION 3.25)
if(DEFINED ANDROID_ABI OR ANDROID)
  project(TabletBambooNetworking LANGUAGES C CXX)
else()
  project(TabletBambooNetworking LANGUAGES C CXX OBJCXX)
endif()
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_POLICY_VERSION_MINIMUM 3.5)
set(ROOT "${CMAKE_CURRENT_LIST_DIR}/../..")
set(OBN "${ROOT}/Vendor/OpenBambooNetworking")
list(APPEND CMAKE_FIND_ROOT_PATH "${OPENSSL_ROOT_DIR}")
set(OPENSSL_USE_STATIC_LIBS TRUE)
find_package(OpenSSL REQUIRED COMPONENTS SSL Crypto)
# Use the upstream embedded mosquitto build, including serial-name TLS checks.
set(OBN_MOSQUITTO_GIT_TAG "v2.1.2")
set(OBN_CJSON_GIT_TAG "v1.7.18")
include("${OBN}/cmake/VendorMosquitto.cmake")
obn_vendor_mosquitto_setup()
file(READ "${OBN}/packaging/obn.conf.in" OBN_CONF_DEFAULT_TEMPLATE)
configure_file("${OBN}/cmake/obn_conf_default.h.in" obn_conf_default.h @ONLY)
add_library(TabletBambooNetworking STATIC
  NetworkBridge.cpp "${ROOT}/Build/network-source/print_job_lan.cpp"
  "${OBN}/src/print_job_naming.cpp" "${OBN}/src/print_params_ftp_prefs.cpp"
  "${OBN}/src/mqtt_client.cpp" "${ROOT}/Build/network-source/ftps.cpp" "${OBN}/src/ssdp.cpp"
  "${ROOT}/Build/network-source/MobileLanTls.cpp" "${OBN}/src/config.cpp" "${ROOT}/Build/network-source/MobileLog.cpp"
  "${ROOT}/Build/network-source/os_compat.cpp" "${ROOT}/Build/network-source/net_compat.cpp")
target_include_directories(TabletBambooNetworking PRIVATE
  "${OBN}/include" "${CMAKE_CURRENT_BINARY_DIR}" "${ROOT}/Vendor/OrcaSlicer/deps_src")
target_compile_definitions(TabletBambooNetworking PRIVATE OBN_VERSION_STRING="02.09.02.99" ABI_VERSION=0x020902)
target_link_libraries(TabletBambooNetworking PRIVATE obn_mosquitto_iface OpenSSL::SSL OpenSSL::Crypto)

target_sources(TabletBambooNetworking PRIVATE
  CloudBridge.cpp CameraBridge.cpp
  "${OBN}/src/cloud_auth.cpp" "${OBN}/src/cloud_session.cpp" "${OBN}/src/json_lite.cpp"
  "${ROOT}/Build/network-source/BambuSourceIOS.cpp" "${ROOT}/Build/network-source/SourceLogIOS.cpp"
  "${OBN}/stubs/tls_socket.cpp" "${OBN}/stubs/rtsp_client.cpp"
  "${OBN}/stubs/rtsp_passthrough.cpp" "${OBN}/stubs/h264_avcc.cpp"
  "${OBN}/src/tunnel_local.cpp" "${ROOT}/Build/network-source/tls_dial.cpp"
  "${OBN}/src/camera/TutkCameraSource.cpp" "${OBN}/src/camera/tutk/TutkSession.cpp"
  "${OBN}/src/camera/tutk/IotcClient.cpp" "${OBN}/src/camera/tutk/Fec.cpp")
target_include_directories(TabletBambooNetworking PRIVATE "${OBN}/src" "${OBN}/stubs")
target_include_directories(TabletBambooNetworking PRIVATE "${ROOT}/Build/network-source" "${CMAKE_CURRENT_LIST_DIR}")
if(APPLE)
  target_sources(TabletBambooNetworking PRIVATE HTTPApple.mm)
  set_source_files_properties(HTTPApple.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
elseif(ANDROID)
  target_sources(TabletBambooNetworking PRIVATE HTTPAndroid.cpp CameraJniAndroid.cpp)
  target_link_libraries(TabletBambooNetworking PRIVATE log)
endif()
