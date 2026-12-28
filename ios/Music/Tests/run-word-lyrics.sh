#!/bin/bash
# 用途：用 Xcode 已解析的依赖跑逐字歌词测试，不连接歌词服务。
set -eu
package="${1:?请指定 Xcode 已解析的 Yams 源码目录}"
package="$(cd "$package" && pwd)"
cd "$(dirname "$0")/../Music"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swift build --package-path "$package" --scratch-path "$work/build" -j 4 >/dev/null
bin="$(swift build --package-path "$package" --scratch-path "$work/build" --show-bin-path)"
cat > "$work/Support.swift" <<'SWIFT'
struct MediaItem {
    let title: String
    let artist, trackTitle: String?
}
enum MusicDebug { static func log(_ message: String) {} }
SWIFT
if [[ -f "$bin/libYams.a" ]]; then
    objects=("$bin/libYams.a")
else
    objects=()
    while IFS= read -r -d '' file; do objects+=("$file"); done < <(find "$bin/CYaml.build" "$bin/Yams.build" -name '*.o' -print0)
fi
swiftc -parse-as-library -I "$bin" -I "$bin/Modules" -I "$package/Sources/CYaml/include" \
    Models/{MediaMetadata,Lyrics,WordTiming,WordLyricsFile}.swift Services/LyricsProvider.swift \
    "$work/Support.swift" ../Tests/WordLyricsFileTests.swift "${objects[@]}" -o "$work/test"
"$work/test"
