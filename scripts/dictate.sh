#!/bin/bash
# Records the microphone and prints what was said. Linux and macOS (bash 3.2).
#   dictate.sh record <es|en|it|pt>   records until `stop`, then prints the text
#   dictate.sh stop                   ends the recording under way
# Exit codes of `record`: 3 not set up, 4 no speech heard, 5 already recording,
# 6 the system gives no sound from the microphone.
here=$(cd "$(dirname "$0")" && pwd)
data="${XDG_DATA_HOME:-$HOME/.local/share}/claude-tinyasr"
system=$(uname -s)
max_seconds=600

# A folder only this user can read.
if [ "$system" = Darwin ]; then
  run=$(getconf DARWIN_USER_TEMP_DIR) || exit 1
  run="${run%/}"
else
  run="${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is not set}"
fi
pidfile="$run/claude-tinyasr.pid"

recorder() { # the pid of the recording under way, if any
  local pid
  pid=$(cat "$pidfile" 2>/dev/null) || return 1
  case "$(ps -ww -o command= -p "$pid" 2>/dev/null)" in
    *claude-tinyasr*voice.wav*) echo "$pid" ;;
    *) return 1 ;;
  esac
}

case "$1" in
  stop)
    pid=$(recorder) && kill "$pid"
    exit 0
    ;;
  record) language="${2:-en}" ;;
  *) echo "usage: dictate.sh record <language> | stop" >&2; exit 2 ;;
esac

[ -f "$data/.ready" ] || exit 3
recorder >/dev/null && exit 5

# Recordings left by a run that was killed; newer ones may be in use.
find "$run" -maxdepth 1 -type d -name 'claude-tinyasr.*' -mmin +15 -exec rm -rf {} + 2>/dev/null

folder=$(mktemp -d "$run/claude-tinyasr.XXXXXX") || exit 1
trap 'rm -rf "$folder" "$pidfile"' EXIT
wav="$folder/voice.wav"

# Either way, the microphone closes even if this script is killed.
if [ "$system" = Darwin ]; then
  "$data/venv/bin/python" -I "$here/record.py" "$wav" "$max_seconds" &
  echo $! > "$pidfile"
else
  setpriv --pdeathsig TERM timeout "$max_seconds" \
    pw-record --rate 16000 --channels 1 --format s16 "$wav" &
  echo $! > "$pidfile"
  echo "recording" >&2
fi
wait $!
[ $? -eq 6 ] && exit 6
rm -f "$pidfile"

[ -s "$wav" ] || { echo "nothing was recorded" >&2; exit 1; }
text=$("$data/venv/bin/python" -I "$here/transcribe.py" "$data" "$wav" "$language") || exit 1
[ -n "$text" ] || exit 4
printf '%s\n' "$text"
