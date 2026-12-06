Pod::Spec.new do |s|
  s.name             = 'VoiceMint'
  s.version          = '0.1.1'
  s.summary          = 'Talk to a VoiceMint agent by voice from an iOS app.'
  s.description      = 'Live voice sessions with VoiceMint agents: microphone in with Apple voice processing ' \
                       '(echo cancellation), the agent\'s voice out, live transcripts and barge-in.'
  s.homepage         = 'https://github.com/alphaaiservice/voicemint-ios'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Alpha AI Service Pvt Ltd' => 'https://github.com/alphaaiservice' }
  s.source           = { :git => 'https://github.com/alphaaiservice/voicemint-ios.git', :tag => s.version.to_s }
  s.ios.deployment_target = '15.0'
  s.swift_versions   = ['5.9', '5.10', '6.0']
  s.source_files     = 'Sources/VoiceMint/**/*.swift'
  s.frameworks       = 'AVFoundation'
  s.dependency 'VoiceMintCore', s.version.to_s
end
