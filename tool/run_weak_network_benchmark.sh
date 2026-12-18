#!/bin/sh
set -eu
# Requires ffmpeg, Flutter and a working macOS desktop build environment.
fixture="$HOME/Library/Containers/com.zyq1120.tvShow/Data/tmp/aptv-weaknet-benchmark-$$.mp4"
mkdir -p "$(dirname "$fixture")"
trap 'rm -f "$fixture"' EXIT HUP INT TERM
ffmpeg -hide_banner -loglevel error -f lavfi -i 'testsrc2=size=320x180:rate=12' \
  -t 15 -c:v libx264 -preset ultrafast -b:v 100k -maxrate 100k -bufsize 200k \
  -pix_fmt yuv420p -movflags +faststart -y "$fixture"
flutter test integration_test/weak_network_test.dart -d macos --dart-define="APTV_WEAK_FIXTURE=$fixture"
