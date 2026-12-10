#!/bin/sh
set -eu
export MACOSX_DEPLOYMENT_TARGET=15.0
root=build/deps
src=$root/source
sub=$src/subprojects
mkdir -p "$sub/packagecache"
fetch() {
    if [ ! -f "$2" ]; then curl --fail --location --silent --show-error "$1" -o "$2.download"; mv "$2.download" "$2"; fi
    printf '%s  %s\n' "$3" "$2" | shasum -a 256 --check --status
}
wheel=$root/meson-1.7.2-py3-none-any.whl
fetch https://files.pythonhosted.org/packages/e5/2b/46bda4ef5a7ae4135dbfe27fc0368c44e5a349a897a54fdf2cedb8dcb66e/meson-1.7.2-py3-none-any.whl "$wheel" 82c6818dc81743c96de3a458f06175776ebfde4081195ea31ea6971838f25e38
fetch https://freedesktop.org/software/pulseaudio/webrtc-audio-processing/webrtc-audio-processing-1.3.tar.xz "$root/webrtc-1.3.tar.xz" 2365e93e778d7b61b5d6e02d21c47d97222e9c7deff9e1d0838ad6ec2e86f1b9
if [ ! -d "$sub/webrtc-audio-processing" ]; then
    tar xf "$root/webrtc-1.3.tar.xz" -C "$sub"
    mv "$sub/webrtc-audio-processing-1.3" "$sub/webrtc-audio-processing"
fi
cp "$sub/webrtc-audio-processing/subprojects/abseil-cpp.wrap" "$sub/"
fetch https://github.com/abseil/abseil-cpp/archive/20230125.1.tar.gz "$sub/packagecache/abseil-cpp-20230125.1.tar.gz" 81311c17599b3712069ded20cca09a62ab0bf2a89dfa16993786c8782b7ed145
fetch https://wrapdb.mesonbuild.com/v2/abseil-cpp_20230125.1-4/get_patch "$sub/packagecache/abseil-cpp_20230125.1-4_patch.zip" 112ee72052049d930396c2778fc1c6e184137905dd75d60a97dcfc386426610d
cp Native/AEC3.cpp Native/AEC3.h Native/meson.build "$src/"
if [ ! -f "$root/meson/mesonbuild/mesonmain.py" ]; then python3 -m zipfile -e "$wheel" "$root/meson"; fi
export PYTHONPATH="$PWD/$root/meson"
python3 -m mesonbuild.mesonmain setup --wrap-mode=forcefallback build/native "$src"
ninja -C build/native libRecordlineAEC.dylib
