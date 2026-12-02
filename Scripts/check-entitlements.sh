#!/bin/zsh
# The network-free promise has to fail the build, not the review (#68).
#
# The helper runs sandboxed and must be able to do exactly one thing with the outside world: talk
# to the game over the application-group channel. Anything that could move data off the Mac, widen
# file access, or load privileged services is a build failure here.
#
# Allowed:
#   com.apple.security.app-sandbox                       the sandbox itself
#   com.apple.security.application-groups                the rendezvous with the app
#   com.apple.security.temporary-exception.mach-lookup   only the helper's own service name
# Everything else fails, in particular:
#   com.apple.security.network.client / network.server   the whole point of the exercise
#   com.apple.security.files.*                           no file access beyond the group container
#   com.apple.security.cs.*                              no disabling protections
#
# Usage: Scripts/check-entitlements.sh <entitlements-plist> [signed-artifact]
# With a second argument the entitlements are read out of the signed artifact, so CI checks what
# ships rather than what was meant to ship.
set -eu

if [[ -n "${2:-}" ]]; then
    target=""
    plist=""
else
    target=${1:?usage: check-entitlements.sh <entitlements-or-artifact> [artifact]}
    plist=$target
fi
if [[ -n "${2:-}" ]]; then
    plist=$(mktemp /tmp/helper-entitlements.XXXXXX)
    trap 'rm -f "$plist"' EXIT
    codesign -d --entitlements :- "$2" > "$plist" 2>/dev/null
fi
[[ -f "$plist" ]] || { print -u2 "error: no entitlements at '$plist'"; exit 1 }

allowed_app_group="9FMWXUVHRW.app.deskraid.spike"
allowed_mach_lookup="app.deskraid.helper"

json=$(mktemp /tmp/helper-entitlements-json.XXXXXX)
plutil -convert json -o "$json" "$plist"
trap 'rm -f "$json"' EXIT

problems=0
while IFS=$'\t' read -r key value; do
    case "$key" in
        com.apple.security.app-sandbox|com.apple.security.application-groups|com.apple.security.temporary-exception.mach-lookup.global-name) ;;
        *)
            print -u2 "error: '$key' is not allowed in the helper's entitlements."
            problems=1
            ;;
    esac
done < <(python3 - "$json" <<'PY'
import json, sys
with open(sys.argv[1]) as handle:
    data = json.load(handle)
for key, value in sorted(data.items()):
    print(f"{key}\t{json.dumps(value)}")
PY
)

# Values are checked too: a wider application group or an extra mach service is as bad as a new key.
if (( problems == 0 )); then
    python3 - "$json" "$allowed_app_group" "$allowed_mach_lookup" <<'PY' || problems=1
import json, sys
path, allowed_group, allowed_service = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path) as handle:
    data = json.load(handle)
extra = [g for g in data.get("com.apple.security.application-groups", []) if g != allowed_group]
if extra:
    print(f"error: unexpected application group(s): {extra}", file=sys.stderr)
    sys.exit(1)
extra = [s for s in data.get("com.apple.security.temporary-exception.mach-lookup.global-name", [])
         if s != allowed_service]
if extra:
    print(f"error: unexpected mach service(s): {extra}", file=sys.stderr)
    sys.exit(1)
PY
fi

if (( problems == 0 )); then
    print "entitlements ok"
fi
exit $problems
