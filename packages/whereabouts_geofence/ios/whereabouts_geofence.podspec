#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint whereabouts_geofence.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'whereabouts_geofence'
  s.version          = '0.1.1'
  s.summary          = 'Geofencing for Flutter apps on iOS and Android.'
  s.description      = <<-DESC
Geofencing for Flutter apps on iOS and Android, with events while the app is not running, built on FFI and JNI.
                       DESC
  s.homepage         = 'https://github.com/metal-president/flutter_whereabouts'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Teruaki Kinoshita' => 'https://github.com/metal-president' }
  s.source           = { :path => '.' }
  s.source_files = 'whereabouts_geofence/Sources/**/*.{swift,h,m}'
  s.public_header_files = 'whereabouts_geofence/Sources/whereabouts_geofence_launch/include/*.h'
  s.resource_bundles = { 'whereabouts_geofence_privacy' => ['whereabouts_geofence/Sources/whereabouts_geofence/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.frameworks = 'CoreLocation', 'UIKit'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.9'
end
