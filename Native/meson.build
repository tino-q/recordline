project('recordline-aec', 'cpp', default_options: ['cpp_std=c++17', 'default_library=static', 'buildtype=release'])
apm = subproject('webrtc-audio-processing')
shared_library('RecordlineAEC', 'AEC3.cpp', dependencies: apm.get_variable('audio_processing_dep'), include_directories: apm.get_variable('webrtc_inc'), cpp_args: ['-DWEBRTC_MAC', '-DWEBRTC_POSIX'])
