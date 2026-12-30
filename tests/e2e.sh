#!/bin/bash
# Runs the real setup, recording scripts and model over a WAV file, with a
# stand-in for the microphone: tests/e2e.sh <16 kHz mono wav> <language> <word it says>
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
wav=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export XDG_DATA_HOME="${E2E_DATA:-$work/data}" E2E_WAV="$wav"
failed=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', wanted '$3'"; failed=1; fi; }

XDG_DATA_HOME="$work/none" "$root/scripts/dictate.sh" record "$2"; check "says it is not set up" $? 3
"$root/scripts/setup.sh" || exit 1

if [ "$(uname -s)" = Darwin ]; then
  # The real module was imported by setup.sh; this one plays the file.
  site=$("$XDG_DATA_HOME/claude-tinyasr/venv/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
  cp "$site/sounddevice.py" "$work/real.py"
  trap 'cp "$work/real.py" "$site/sounddevice.py"; rm -rf "$work"' EXIT
  cat > "$site/sounddevice.py" <<'PY'
import os, wave
class RawInputStream:
    def __init__(self, samplerate, channels, dtype, callback):
        self.callback = callback
    def __enter__(self):
        with wave.open(os.environ["E2E_WAV"]) as w:
            sound = w.readframes(w.getnframes())
        self.callback(bytes(len(sound)) if os.environ.get("E2E_MUTE") else sound, 0, None, None)
    def __exit__(self, *_):
        pass
PY
else
  mkdir "$work/bin"
  printf '#!/bin/bash\ncp "$E2E_WAV" "${@: -1}"; exec sleep 60\n' > "$work/bin/pw-record"
  chmod +x "$work/bin/pw-record"
  export PATH="$work/bin:$PATH"
fi

start() { # <output> <errors>: returns once the microphone is open
  "$root/scripts/dictate.sh" record "$language" >"$1" 2>"$2" & job=$!
  for _ in $(seq 100); do grep -q recording "$2" 2>/dev/null && break; sleep 0.1; done
  sleep 0.5
}
language=$2
start "$work/out" "$work/err"
"$root/scripts/dictate.sh" record "$language"; check "refuses a second recording" $? 5
"$root/scripts/dictate.sh" stop
wait "$job"; check "ends well" $? 0
cat "$work/out" "$work/err"
grep -qi "$3" "$work/out"; check "hears '$3'" $? 0

if [ "$(uname -s)" = Darwin ]; then
  E2E_MUTE=1 start "$work/out" "$work/err"
  "$root/scripts/dictate.sh" stop
  wait "$job"; check "notices a microphone without permission" $? 6
fi

start "$work/out" "$work/err"
kill -9 "$job"; wait "$job" 2>/dev/null; sleep 1.5
pgrep -f 'claude-tinyasr.*voice.wav' >/dev/null; check "closes the microphone when killed" $? 1
exit $failed
