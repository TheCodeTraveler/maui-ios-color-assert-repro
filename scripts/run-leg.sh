#!/usr/bin/env bash
# Usage: run-leg.sh <leg> <expectation: bug|clean> <runtime: coreclr|mono> <mode> <attempts> <seconds-per-attempt>
# Needs UDID (booted simulator) and APP (path to the .app). Writes results/<leg>/ and results/<leg>.json.
# Every leg runs all attempts (the bug leg does not stop at its first crash), so exposure is equal.
# Exit 0 only when the leg's expectation holds:
#   bug   - at least one attempt crashed with the signature below
#   clean - every attempt printed REPRO-DONE and none crashed
# Signature, read from the CoreCLR fatal-error block in the console: "Got a SIGSEGV", then in the stack
# that follows "at UIKit.UIColor.get_CGColor()" and "AssertDoesNotContainColor".
set -u
leg=$1 expectation=$2 runtime=$3 mode=$4 attempts=$5 seconds=$6
out="results/$leg"
mkdir -p "$out"
bundle_id=com.example.colorassertrepro
stack_lines=80
# The guard covers simulator launch latency (up to ~2 min on a loaded runner) plus the app's own loop.
hang_guard_extra=300
attempt_pids=""

xcrun simctl install "$UDID" "$APP" || { echo "::error::install failed"; exit 1; }

signature_crashes=0 other_crashes=0 clean_attempts=0 other_attempts=0 total_calls=0 first_call_ms=""
details="" first_stack=""
for attempt in $(seq 1 "$attempts"); do
  console="$out/console-$attempt.txt"
  marker=$(date +%s)
  # macOS has no timeout command; perl's alarm survives exec. SIMCTL_CHILD_ passes the variable to the app.
  SIMCTL_CHILD_REPRO_MODE=$mode SIMCTL_CHILD_REPRO_SECONDS=$seconds \
    perl -e 'alarm shift; exec @ARGV' $((seconds + hang_guard_extra)) \
    xcrun simctl launch --console-pty --terminate-running-process "$UDID" "$bundle_id" > "$console" 2>&1
  simctl_rc=$?
  elapsed=$(( $(date +%s) - marker ))
  # perl's alarm kills the child with SIGALRM, which the shell reports as 128+14.
  hang_guard_fired=false
  [ "$simctl_rc" -eq 142 ] && hang_guard_fired=true
  pid=$(sed -n 's/.*ColorAssertRepro\[\([0-9]*\):.*/\1/p' "$console" | head -1)
  [ -n "$pid" ] && attempt_pids="$attempt_pids $pid"
  start_line_time=$(grep -m1 "REPRO-START" "$console" | cut -d' ' -f1-2)
  echo "attempt $attempt: simctl exit $simctl_rc, $elapsed s total, pid ${pid:-none}, REPRO-START at ${start_line_time:-none}, hang guard fired: $hang_guard_fired"

  start_ok=false done_ok=false
  grep -q "REPRO-START mode=$mode runtime=$runtime " "$console" && start_ok=true
  grep -q "REPRO-DONE " "$console" && done_ok=true
  calls=$(grep -c "REPRO-CALL" "$console")
  total_calls=$((total_calls + calls))
  [ -z "$first_call_ms" ] && first_call_ms=$(grep -m1 "REPRO-CALL" "$console" | sed -n 's/.*ms=\([0-9]*\).*/\1/p')

  stack="$out/stack-$attempt.txt"
  awk '/Got a SIGSEGV/{f=1} f{print; n++} n>='"$stack_lines"'{exit}' "$console" > "$stack"
  segv=false signature=false retain_on_top=false
  [ -s "$stack" ] && segv=true
  if $segv && grep -q "at UIKit.UIColor.get_CGColor()" "$stack" && grep -q "AssertDoesNotContainColor" "$stack"; then
    signature=true
    grep -m1 -E '^\s+at ' "$stack" | grep -q "at CoreGraphics.CGColor.Retain()" && retain_on_top=true
  fi
  crashed=$segv
  grep -Eq "EXC_BAD_ACCESS|Fatal error|SIGSEGV|Native Crash Reporting" "$console" && crashed=true

  if ! $start_ok; then
    result="no-start (marker REPRO-START mode=$mode runtime=$runtime missing)"; other_attempts=$((other_attempts + 1))
  elif $signature; then
    result="signature crash after $calls calls, $elapsed s (CGColor.Retain on top: $retain_on_top)"; signature_crashes=$((signature_crashes + 1))
    [ -z "$first_stack" ] && first_stack=$(cat "$stack")
  elif $crashed; then
    result="crash without the signature after $calls calls, $elapsed s"; other_crashes=$((other_crashes + 1))
  elif $done_ok; then
    result="clean after $calls calls: $(grep 'REPRO-DONE' "$console" | tr -d '\r')"; clean_attempts=$((clean_attempts + 1))
  elif $hang_guard_fired; then
    result="hang guard fired after ${elapsed} s (calls=$calls, no crash, no REPRO-DONE)"; other_attempts=$((other_attempts + 1))
  else
    result="other, no crash and no REPRO-DONE (calls=$calls, $elapsed s, simctl exit $simctl_rc)"; other_attempts=$((other_attempts + 1))
  fi
  echo "attempt $attempt: $result"
  details="$details| $attempt | $calls | $result |"$'\n'
done

# ReportCrash writes each .ips well after the process dies, so collect once at the end and name the
# files by the pid inside, matched against the pids the attempts printed. Artifacts only, never used to classify.
sleep 30
for ips in "$HOME"/Library/Logs/DiagnosticReports/ColorAssertRepro*.ips; do
  [ -e "$ips" ] || continue
  ips_pid=$(grep -o '"pid":[0-9]*' "$ips" | head -1 | cut -d: -f2)
  case " $attempt_pids " in *" $ips_pid "*) cp "$ips" "$out/pid-$ips_pid-$(basename "$ips")" ;; esac
done

crashes=$((signature_crashes + other_crashes))
if [ "$expectation" = bug ]; then
  [ "$signature_crashes" -ge 1 ] && ok=true || ok=false
  expected="at least 1 signature crash in $attempts attempts"
else
  [ "$crashes" -eq 0 ] && [ "$clean_attempts" -eq "$attempts" ] && ok=true || ok=false
  expected="0 crashes, $attempts of $attempts attempts print REPRO-DONE"
fi
observed="$attempts attempts: $signature_crashes signature crash(es), $other_crashes other crash(es), $clean_attempts clean, $other_attempts other; $total_calls REPRO-CALLs (first call ${first_call_ms:-n/a} ms)"
if [ "$expectation" = bug ]; then
  $ok && verdict="Verdict: crash reproduced ($signature_crashes of $attempts attempts)" || verdict="Verdict: no signature crash in $attempts attempts (raise attempts or seconds)"
else
  $ok && verdict="Verdict: clean (0 crashes in $attempts attempts, $total_calls REPRO-CALLs)" || verdict="Verdict: NOT clean ($crashes crash(es), $other_attempts other)"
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
  echo "| Attempt | REPRO-CALLs | Result |"
  echo "| --- | --- | --- |"
  printf '%s' "$details"
  if [ -n "$first_stack" ]; then
    echo
    echo "First crash stack:"
    echo '```'
    echo "$first_stack"
    echo '```'
  fi
  echo
  echo "$verdict"
  echo
  echo "The workflow is green only when \`bug\` crashes and the three other legs are clean."
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"

$ok
