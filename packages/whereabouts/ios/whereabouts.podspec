#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint whereabouts.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'whereabouts'
  s.version          = '0.1.0'
  s.summary          = 'Location for Flutter apps on iOS, Android and the web.'
  s.description      = <<-DESC
Location for Flutter apps on iOS, Android and the web, built on FFI and JNI.
                       DESC
  s.homepage         = 'https://github.com/metal-president/flutter_whereabouts'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Teruaki Kinoshita' => 'https://github.com/metal-president' }
  s.source           = { :path => '.' }
  s.source_files = 'whereabouts/Sources/whereabouts/**/*.swift'
  s.resource_bundles = { 'whereabouts_privacy' => ['whereabouts/Sources/whereabouts/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.9'
end
