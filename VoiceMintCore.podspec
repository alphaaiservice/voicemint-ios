Pod::Spec.new do |s|
  s.name             = 'VoiceMintCore'
  s.version          = '0.1.1'
  s.summary          = 'VoiceMint mobile protocol: live voice codec, session state machine, PCM helpers.'
  s.description      = 'The platform-independent part of the VoiceMint iOS SDK: the live voice protocol codec, ' \
                       'the session state machine and PCM helpers. Most apps depend on VoiceMint, which pulls this in.'
  s.homepage         = 'https://github.com/alphaaiservice/voicemint-ios'
  s.documentation_url = 'https://docs.voicemint.io'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Alpha AI Service Pvt Ltd' => 'developers@alphaaiservice.com' }
  s.source           = { :git => 'https://github.com/alphaaiservice/voicemint-ios.git', :tag => "v#{s.version}" }
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  # Swift 5 language mode, as for SwiftPM (swift-tools-version 5.9); in Swift 6
  # mode the strict-concurrency diagnostics in VoiceMint are errors.
  s.swift_versions   = ['5.9', '5.10']
  s.source_files     = 'Sources/VoiceMintCore/**/*.swift'
end
