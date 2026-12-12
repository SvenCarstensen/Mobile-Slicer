#!/usr/bin/env ruby
require 'xcodeproj'
root = File.expand_path('..', __dir__)
project = Xcodeproj::Project.open(File.join(root, 'app/ios/Runner.xcodeproj'))
runner = project.targets.find { |t| t.name == 'Runner' }
group = project.main_group.find_subpath('Runner', false)
['MetalViewport.swift', 'TransformGizmo.swift', 'CutPlaneGizmo.swift', 'CutConnectorGizmo.swift', 'MobileServices.swift', 'CameraViewport.swift'].each do |name|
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
  config.build_settings['PRODUCT_NAME'] = 'Orca Slicer Mobile'
  config.build_settings['INFOPLIST_KEY_CFBundleDisplayName'] = 'Orca Slicer Mobile'
  config.build_settings['SWIFT_VERSION'] = '5.0'
  config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'de.appcreation.orcaslicermobile'
  if config.name == 'Release'
    # Scope the distribution profile to the app, not Swift package resource bundles.
    config.build_settings['CODE_SIGN_STYLE[sdk=iphoneos*]'] = 'Manual'
    config.build_settings['CODE_SIGN_IDENTITY[sdk=iphoneos*]'] = 'Apple Distribution'
    config.build_settings['DEVELOPMENT_TEAM[sdk=iphoneos*]'] = '$(BAMBU_SIGNING_TEAM)'
    config.build_settings['PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]'] = '$(BAMBU_PROVISIONING_PROFILE)'
  end
  if ARGV.include?('--link-engine')
    config.build_settings['OTHER_LDFLAGS'] = ['$(inherited)', '"$(PROJECT_DIR)/../../Build/$(PLATFORM_NAME)/libPlateBambu.a"',
      '-Wl,-u,_bs_job_create,-u,_bs_job_destroy,-u,_bs_job_run,-u,_bs_job_progress,-u,_bs_job_cancel,-u,_bs_job_error,-u,_bs_job_result,-u,_bs_engine_version,-u,_bs_workspace,-u,_bs_network,-u,_bs_cloud',
      '-lc++', '-lz', '-lexpat', '-liconv', '-framework', 'ModelIO', '-framework', 'CoreText', '-framework', 'Accelerate']
  end
end
project.targets.find { |t| t.name == 'RunnerTests' }&.build_configurations&.each do |config|
  config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'de.appcreation.orcaslicermobile.RunnerTests'
  config.build_settings['TEST_HOST'] = '$(BUILT_PRODUCTS_DIR)/Orca Slicer Mobile.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Orca Slicer Mobile'
end
project.save
puts 'Configured iPad target and Metal viewport'
