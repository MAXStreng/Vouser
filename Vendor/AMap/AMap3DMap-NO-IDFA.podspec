Pod::Spec.new do |s|
  s.name             = "AMap3DMap-NO-IDFA"
  s.version          = "11.2.100"
  s.summary          = "MAMapKit 3D for iOS."
  s.description      = "3D Map SDK for iOS by Autonavi."
  s.homepage         = "https://lbs.amap.com/api/ios-sdk/summary/"
  s.license          = { :type => "Copyright", :text => "Copyright © 2014 AutoNavi. All Rights Reserved.\n" }
  s.author           = "lbs.amap.com"
  s.source           = { :http => "https://raw.githubusercontent.com/MAXStreng/Vouser/build/vouser-1.5/Vendor/AMap/AMap_iOS_3DMap_Lib_V11.2.100.zip" }
  s.source_files     = "MAMapKit.framework/**/*.{h}"
  s.public_header_files = "MAMapKit.framework/Headers/*.h"
  s.resources        = "MAMapKit.framework/AMap.bundle"
  s.vendored_frameworks = "MAMapKit.framework"
  s.platform         = :ios, "9.0"
  s.requires_arc     = true
  s.frameworks       = "QuartzCore", "CoreLocation", "SystemConfiguration", "CoreTelephony", "Security", "OpenGLES", "CoreText", "CoreGraphics", "GLKit"
  s.libraries        = "z", "c++"
  s.xcconfig         = { "ARCHS" => "$(ARCHS_STANDARD)" }
  s.dependency "AMapFoundation-NO-IDFA", ">= 1.9.0"
end
