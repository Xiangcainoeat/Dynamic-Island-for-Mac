source common.sh
clang++ -mmacosx-version-min=15.0 -std=c++17 -fobjc-arc -c "$src/audio/AudioBridge.mm" -o obj/bridge.o
clang++ -mmacosx-version-min=15.0 -std=c++17 -c "$src/audio/AudioProcessor.cpp" -o obj/audio.o
find deps/lottieui/Sources -name '*.swift' -print0 | xargs -0 swiftc "${flags[@]}" -parse-as-library -emit-module -emit-module-path obj/LottieUI.swiftmodule -module-name LottieUI -whole-module-optimization -c -o obj/lottie.o
