set -e
base="$PWD"
src="$REPO/DynamicIsland"
b="$PWD/deps/.build/arm64-apple-macosx/debug"
flags=(-swift-version 5 -target arm64-apple-macosx15.0 -F "$PWD/deps/Lottie-bin/Lottie.xcframework/macos-arm64_x86_64" -F "$PWD/deps/Sparkle-bin/Sparkle.xcframework/macos-arm64_x86_64" -I "$b/Modules" -I "$PWD/obj")
mkdir -p obj
