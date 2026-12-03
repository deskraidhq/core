#!/bin/zsh
# Model-check the input-privacy boundary (#71).
#
# Runs the design first, then one deliberately broken variant per invariant, and fails if the
# design is violated or if any broken variant passes. The second half is the point: an invariant
# that cannot fail is decoration, so each flaw here removes exactly one rule.
#
# A JDK is needed. `java` on this machine can be a mise shim with no runtime behind it, so the
# candidates are probed rather than trusted.
set -eu
here=${0:A:h}
spec="$here/../spec"

java_bin=""
for candidate in "${JAVA_BIN:-}" /opt/homebrew/opt/openjdk/bin/java /usr/bin/java "$(command -v java 2>/dev/null)"; do
    [[ -n "$candidate" && -x "$candidate" ]] || continue
    if "$candidate" -version >/dev/null 2>&1; then java_bin=$candidate; break; fi
done
[[ -n "$java_bin" ]] || { print -u2 "error: no working JDK; set JAVA_BIN or install one (brew install openjdk)"; exit 1 }

tlc() {
    "$java_bin" -cp "$spec/tla2tools.jar" tlc2.TLC -nowarning -config "$1" "$spec/InputPrivacy.tla"
}

print "== design"
out=$(tlc "$spec/InputPrivacy.cfg" 2>&1) || true
if print "$out" | grep -q 'is violated'; then
    print -u2 "$out" | tail -20
    print -u2 "error: the design violates an invariant"
    exit 1
fi
# A run that never completed is not a pass.
if ! print "$out" | grep -qE 'distinct states|No error'; then
    print -u2 "$out" | tail -20
    print -u2 "error: TLC did not complete on the design"
    exit 1
fi
print "$out" | grep -E 'distinct states' | tail -1

failures=0
for flaw in letters reshuffle mdm paused consent shortcut socketwrite; do
    out=$(tlc "$spec/broken-$flaw.cfg" 2>&1) || true
    violated=$(print "$out" | grep -o 'Invariant [A-Za-z]* is violated' | head -1)
    if [[ -z "$violated" ]]; then
        print -u2 "error: the '$flaw' flaw passed — the spec is not testing it"
        failures=1
    else
        print "flaw '$flaw' caught: $violated"
    fi
done
exit $failures
