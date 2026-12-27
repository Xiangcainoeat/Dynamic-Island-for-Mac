set -e
archive() {
 curl -fsSL --max-time 120 --retry 1 "$1" -o "$2.zip"
 echo "$3  $2.zip" | shasum -a 256 -c -
 ditto -x -k "$2.zip" "$2-bin"
}
archive https://github.com/airbnb/lottie-ios/releases/download/4.5.2/Lottie.xcframework.zip Lottie 92206ff6af80373903767214ac16215838f6da11dedca789c0439299b46b6694
archive https://github.com/sparkle-project/Sparkle/releases/download/2.7.0/Sparkle-for-Swift-Package-Manager.zip Sparkle a1fb05c4fd6b73bc351f4d326e6171473b7a99b7f2bfa8f5f69f7281f66dc387
wait
