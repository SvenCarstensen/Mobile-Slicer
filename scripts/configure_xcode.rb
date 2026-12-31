#!/usr/bin/env ruby
require 'xcodeproj'
root = File.expand_path('..', __dir__)
ffi_exports = File.readlines(File.join(root, 'app/ios/Runner/NativeEngineFFI.exports'), chomp: true)
engine_exports, tls_exports = ffi_exports.partition { |name| name.start_with?('_bs_') }
project = Xcodeproj::Project.open(File.join(root, 'app/ios/Runner.xcodeproj'))
runner = project.targets.find { |t| t.name == 'Runner' }
group = project.main_group.find_subpath('Runner', false)
['MetalViewport.swift', 'ToolpathGPU.swift', 'TransformGizmo.swift', 'CutPlaneGizmo.swift', 'CutConnectorGizmo.swift', 'MobileServices.swift', 'CameraViewport.swift'].each do |name|
  ref = group.files.find { |f| f.path == name } || group.new_file(name)
  runner.source_build_phase.add_file_reference(ref, true)
end
privacy = group.files.find { |f| f.path == 'PrivacyInfo.xcprivacy' } || group.new_file('PrivacyInfo.xcprivacy')
runner.resources_build_phase.add_file_reference(privacy, true)
project.build_configurations.each do |c|
  c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
  c.build_settings['ARCHS'] = ['arm64']
end
runner.build_configurations.each do |config|
  config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
  config.build_settings['TARGETED_DEVICE_FAMILY'] = '2'
  config.build_settings['ARCHS'] = ['arm64']
  config.build_settings['PRODUCT_NAME'] = 'Mobile Slicer'
  config.build_settings['INFOPLIST_KEY_CFBundleDisplayName'] = 'Mobile Slicer'
  config.build_settings['SWIFT_VERSION'] = '5.0'
  config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'de.appcreation.mobileslicer'
  if config.name == 'Release'
    # Scope the distribution profile to the app, not Swift package resource bundles.
    config.build_settings['CODE_SIGN_STYLE[sdk=iphoneos*]'] = 'Manual'
    config.build_settings['CODE_SIGN_IDENTITY[sdk=iphoneos*]'] = 'Apple Distribution'
    config.build_settings['DEVELOPMENT_TEAM[sdk=iphoneos*]'] = '$(BAMBU_SIGNING_TEAM)'
    config.build_settings['PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]'] = '$(BAMBU_PROVISIONING_PROFILE)'
  end
  config.build_settings['OTHER_LDFLAGS'] = ['$(inherited)',
    '"$(PROJECT_DIR)/NativeEngine/$(PLATFORM_NAME)/libMobileSlicerEngine.a"',
    "-Wl,-u,#{engine_exports.join(',-u,')}",
    '-Wl,-unexported_symbol,_bs_engine_mutex',
    '"$(PROJECT_DIR)/PrinterTLS/$(PLATFORM_NAME)/libPrinterTLS.a"',
    "-Wl,-u,#{tls_exports.join(',-u,')}",
    '-lc++', '-lz', '-lexpat', '-liconv', '-framework', 'ModelIO', '-framework', 'CoreText', '-framework', 'Accelerate']
end
project.targets.find { |t| t.name == 'RunnerTests' }&.build_configurations&.each do |config|
  config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'de.appcreation.mobileslicer.RunnerTests'
  config.build_settings['TEST_HOST'] = '$(BUILT_PRODUCTS_DIR)/Mobile Slicer.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Mobile Slicer'
end
project.save
puts 'Configured iPad target and Metal viewport'
