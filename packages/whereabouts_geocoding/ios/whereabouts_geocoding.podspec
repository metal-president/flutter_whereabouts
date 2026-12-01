#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint whereabouts_geocoding.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'whereabouts_geocoding'
  s.version          = '0.1.0'
  s.summary          = 'Forward and reverse geocoding for Flutter apps on iOS and Android.'
  s.description      = <<-DESC
Forward and reverse geocoding for Flutter apps on iOS and Android, built on FFI and JNI.
                       DESC
  s.homepage         = 'https://github.com/metal-president/flutter_whereabouts'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Teruaki Kinoshita' => 'https://github.com/metal-president' }
  s.source           = { :path => '.' }
  s.source_files = 'whereabouts_geocoding/Sources/whereabouts_geocoding/**/*.swift'
  s.resource_bundles = { 'whereabouts_geocoding_privacy' => ['whereabouts_geocoding/Sources/whereabouts_geocoding/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.frameworks = 'Contacts', 'CoreLocation', 'MapKit', 'Network'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.9'
end
