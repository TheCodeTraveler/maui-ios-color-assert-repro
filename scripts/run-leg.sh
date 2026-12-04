#!/usr/bin/env bash
# Usage: run-leg.sh <leg> <expectation: bug|clean> <runtime: coreclr|mono> <mode> <max-attempts> <seconds-per-attempt>
# Needs UDID (booted simulator) and APP (path to the .app). Writes results/<leg>/ and results/<leg>.json.
# Exit 0 only when the leg's expectation holds:
#   bug   - at least one attempt crashed with the CGColor signature (a probabilistic race, so it retries)
#   clean - every attempt printed REPRO-DONE, none crashed
set -u
leg=$1 expectation=$2 runtime=$3 mode=$4 max_attempts=$5 seconds=$6
out="results/$leg"
mkdir -p "$out"
bundle_id=com.example.colorassertrepro

xcrun simctl install "$UDID" "$APP" || { echo "::error::install failed"; exit 1; }

signature_attempts=0 clean_attempts=0 other_attempts=0 attempts=0
details=""
for attempt in $(seq 1 "$max_attempts"); do
  attempts=$attempt
  console="$out/console-$attempt.txt"
  marker=$(date +%s)
  # macOS has no timeout command; perl's alarm survives exec. SIMCTL_CHILD_ passes the variable to the app.
  SIMCTL_CHILD_REPRO_MODE=$mode SIMCTL_CHILD_REPRO_SECONDS=$seconds \
    perl -e 'alarm shift; exec @ARGV' $((seconds + 90)) \
    xcrun simctl launch --console-pty --terminate-running-process "$UDID" "$bundle_id" > "$console" 2>&1
  sleep 3
  for ips in "$HOME"/Library/Logs/DiagnosticReports/ColorAssertRepro*.ips; do
    [ -e "$ips" ] && [ "$(stat -f %m "$ips")" -ge "$marker" ] && cp "$ips" "$out/attempt-$attempt-$(basename "$ips")"
  done

  start_ok=false done_ok=false
  grep -q "REPRO-START mode=$mode runtime=$runtime " "$console" && start_ok=true
  grep -q "REPRO-DONE " "$console" && done_ok=true
  calls=$(grep -c "REPRO-CALL" "$console")
  crash_text=$(cat "$console" "$out"/attempt-"$attempt"-*.ips 2>/dev/null)
  crashed=false signature=false
  echo "$crash_text" | grep -Eq "SIGSEGV|EXC_BAD_ACCESS" && crashed=true
  echo "$crash_text" | grep -Eq "CGColor" && signature=true

  if ! $start_ok; then
    result="no-start (marker REPRO-START mode=$mode runtime=$runtime missing)"; other_attempts=$((other_attempts + 1))
  elif $crashed && $signature && ! $done_ok; then
    result="crash with CGColor signature after $calls calls"; signature_attempts=$((signature_attempts + 1))
  elif $done_ok && ! $crashed; then
    result="clean: $(grep 'REPRO-DONE' "$console" | tr -d '\r')"; clean_attempts=$((clean_attempts + 1))
  else
    result="other (done=$done_ok crashed=$crashed signature=$signature calls=$calls)"; other_attempts=$((other_attempts + 1))
  fi
  echo "attempt $attempt: $result"
  details="$details| $attempt | $result |"$'\n'

  if [ "$expectation" = bug ] && [ "$signature_attempts" -ge 1 ]; then break; fi
  if [ "$expectation" = clean ] && [ "$clean_attempts" -ne "$attempt" ]; then break; fi
done

if [ "$expectation" = bug ]; then
  [ "$signature_attempts" -ge 1 ] && ok=true || ok=false
  expected="at least one crash: SIGSEGV with CGColor in the stack"
  observed="$signature_attempts crashing attempt(s) of $attempts, $clean_attempts clean, $other_attempts other"
else
  [ "$clean_attempts" -eq "$max_attempts" ] && ok=true || ok=false
  expected="$max_attempts of $max_attempts attempts print REPRO-DONE, no crash"
  observed="$clean_attempts clean of $attempts attempt(s), $signature_attempts crashing, $other_attempts other"
fi

cat > "results/$leg.json" <<J
{ "leg": "$leg", "runtime": "$runtime", "mode": "$mode", "expectation": "$expectation", "expected": "$expected", "observed": "$observed", "ok": $ok }
J
{
  echo "### Leg \`$leg\` ($runtime, helper: $mode)"
  echo
  echo "| Expected | Observed | Verdict |"
  echo "| --- | --- | --- |"
  echo "| $expected | $observed | $($ok && echo PASS || echo FAIL) |"
  echo
  echo "| Attempt | Result |"
  echo "| --- | --- |"
  printf '%s' "$details"
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"

$ok
