#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint whereabouts_tracking.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'whereabouts_tracking'
  s.version          = '0.2.0'
  s.summary          = 'Background location tracking for Flutter apps on iOS and Android.'
  s.description      = <<-DESC
Background location tracking for Flutter apps on iOS and Android, built on FFI and JNI.
                       DESC
  s.homepage         = 'https://github.com/metal-president/flutter_whereabouts'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Teruaki Kinoshita' => 'https://github.com/metal-president' }
  s.source           = { :path => '.' }
  s.source_files = 'whereabouts_tracking/Sources/whereabouts_tracking/**/*.swift'
  s.resource_bundles = { 'whereabouts_tracking_privacy' => ['whereabouts_tracking/Sources/whereabouts_tracking/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.frameworks = 'CoreLocation', 'UIKit'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.9'
end
