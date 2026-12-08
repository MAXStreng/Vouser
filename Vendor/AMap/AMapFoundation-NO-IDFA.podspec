Pod::Spec.new do |s|
  s.name             = "AMapFoundation-NO-IDFA"
  s.version          = "1.9.5"
  s.summary          = "AMapFoundationKit for iOS."
  s.description      = "AMapSearch SDK for iOS by Autonavi."
  s.homepage         = "https://lbs.amap.com/api/ios-sdk/summary/"
  s.license          = { :type => "Copyright", :text => "Copyright © 2014 AutoNavi. All Rights Reserved.\n" }
  s.author           = "lbs.amap.com"
  s.source           = { :http => "https://raw.githubusercontent.com/MAXStreng/Vouser/build/vouser-1.5/Vendor/AMap/AMap_iOS_Foundation_NO_IDFA_Lib_V1.9.5.zip" }
  s.source_files     = "AMapFoundationKit.framework/**/*.{h}"
  s.public_header_files = "AMapFoundationKit.framework/Headers/*.h"
  s.vendored_frameworks = "AMapFoundationKit.framework"
  s.platform         = :ios, "9.0"
  s.requires_arc     = true
  s.frameworks       = "SystemConfiguration", "CoreTelephony", "Security", "CoreLocation"
  s.libraries        = "z", "c++"
  s.xcconfig         = { "ARCHS" => "$(ARCHS_STANDARD)" }
  s.user_target_xcconfig = { "EXCLUDED_ARCHS[sdk=iphonesimulator*]" => "arm64" }
  s.pod_target_xcconfig  = { "EXCLUDED_ARCHS[sdk=iphonesimulator*]" => "arm64" }
end
