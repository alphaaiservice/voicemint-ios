Pod::Spec.new do |s|
  s.name             = 'VoiceMintCore'
  s.version          = '0.1.1'
  s.summary          = 'VoiceMint mobile protocol: live voice codec, session state machine, PCM helpers.'
  s.homepage         = 'https://github.com/alphaaiservice/voicemint-ios'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Alpha AI Service Pvt Ltd' => 'https://github.com/alphaaiservice' }
  s.source           = { :git => 'https://github.com/alphaaiservice/voicemint-ios.git', :tag => s.version.to_s }
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.swift_versions   = ['5.9', '5.10', '6.0']
  s.source_files     = 'Sources/VoiceMintCore/**/*.swift'
end
