#!/bin/bash
# Records the microphone and prints what was said.
#   dictate.sh record <es|en|it|pt>   records until `stop`, then prints the text
#   dictate.sh stop                   ends the recording under way
# Exit codes of `record`: 3 not set up, 4 no speech heard, 5 already recording.
data="${XDG_DATA_HOME:-$HOME/.local/share}/claude-tinyasr"
run="${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is not set}"
pidfile="$run/claude-tinyasr.pid"
max_seconds=600

recorder() { # the pid of the recording under way, if any
  local pid
  pid=$(cat "$pidfile" 2>/dev/null) || return 1
  [ "$(cat "/proc/$pid/comm" 2>/dev/null)" = timeout ] && echo "$pid"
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
find "$run" -maxdepth 1 -name 'claude-tinyasr.*.wav' -mmin +15 -delete 2>/dev/null

wav=$(mktemp "$run/claude-tinyasr.XXXXXX.wav") || exit 1
trap 'rm -f "$wav" "$pidfile"' EXIT

# setpriv: the microphone closes even if this script is killed.
setpriv --pdeathsig TERM timeout "$max_seconds" \
  pw-record --rate 16000 --channels 1 --format s16 "$wav" &
echo $! > "$pidfile"
echo "recording" >&2
wait
rm -f "$pidfile"

[ -s "$wav" ] || { echo "nothing was recorded" >&2; exit 1; }
text=$("$data/venv/bin/python" -I "$(dirname "$0")/transcribe.py" "$data" "$wav" "$language") || exit 1
[ -n "$text" ] || exit 4
printf '%s\n' "$text"
