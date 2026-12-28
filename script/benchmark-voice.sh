#!/bin/bash
# Real ChatGPT requests. Uses the currently signed-in Codex subscription.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
assets="$(mktemp -d "$PWD/.build/voice-latency.XXXXXX")"
trap 'rm -f "$assets"/[0-8].aiff; rmdir "$assets"' EXIT
i=0
while IFS= read -r question; do
    say -v Milena -r 165 -o "$assets/$i.aiff" "$question"
    i=$((i + 1))
done <<'END'
Как называется столица Италии?
Какая планета ближе всего к Солнцу?
Кто написал роман Евгений Онегин?
Как называется самое глубокое озеро в мире?
Как называется процесс образования органических веществ на свету у растений?
Как называется столица Франции?
Какой газ выделяют растения при фотосинтезе?
Как называется самый большой океан на Земле?
Какой металл в чистом виде лучше проводит ток, медь или железо?
END
SUFLER_VOICE_BENCHMARK="$assets" swift test --filter VoiceLatencyTests.testAnswerLatency
