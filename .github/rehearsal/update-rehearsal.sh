#!/bin/bash
# v${NEW} update rehearsal (nothing published). Isolated: scratch HOME and GNUSTEP_HOME, GNUSTEP_USER_CONFIG_FILE
# with absolute user dirs, --root for every CLI call. Never GNUSTEP_USER_ROOT; no sudo.
#  R1  THE upgrade for ${PREV} users: a v${PREV} install moved to the staged ${NEW} by its own ${PREV} CLI, explicit
#      --manifest = staged ${NEW} re-signed with the rehearsal key and served on 127.0.0.1.
#  R3  that ${NEW} install: update --check against the same staged manifest -> no updates.
#  R2  the staged ${NEW} CLI, default discovery against the REAL production Latest (v${PREV}), no --manifest,
#      no trust override, on a v0.1.5 install -> ${PREV}.
#  D   doctor on the ${NEW} install recognises the managed install.
set -u
: "${NEW:?}" "${PREV:?}" "${HOME_REAL:?}"
B=${UPD:?}
REH=${REH:?}
PORT=18473
rm -rf "$B"; mkdir -p "$B/home" "$B/gsuser/GNUstep" "$B/gsuser/Defaults"
printf 'GNUSTEP_USER_DIR=%s\nGNUSTEP_USER_DEFAULTS_DIR=%s\n' "$B/gsuser/GNUstep" "$B/gsuser/Defaults" > "$B/gsuser/GNUstep.conf"
export HOME="$B/home" GNUSTEP_HOME="$B/home" GNUSTEP_USER_CONFIG_FILE="$B/gsuser/GNUstep.conf" GNUSTEP_BOOTSTRAP_SKIP_PATH_UPDATE=1
unset GNUSTEP_USER_ROOT RELEASE_TRUST_ROOT GNUSTEP_BOOTSTRAP_ALLOW_UNSIGNED
ver() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]+"/state/cli-state.json")).get("cli_version"))' "$1" 2>/dev/null; }
boot() { # version root
  curl -fsSL "https://github.com/danjboyd/gnustep-cli-new/releases/download/v$1/gnustep-bootstrap.sh" -o "$B/bs-$1.sh"
  sh "$B/bs-$1.sh" setup --yes --root "$2" > "$B/boot-$1-$(basename $2).log" 2>&1; echo "bootstrap $1 -> $2: exit $? version $(ver $2)"
}

# Serve the rehearsal release tree (signed with the throwaway key by rehearse-release.sh).
mkdir -p "$B/serve/download"; ln -s "$REH/release-root/stable/${NEW}" "$B/serve/download/v${NEW}"
(cd "$B/serve" && exec python3 -m http.server $PORT --bind 127.0.0.1 > "$B/http.log" 2>&1) &
HTTP=$!; trap 'kill $HTTP 2>/dev/null' EXIT
REALGS=$HOME_REAL/GNUstep; snap() { find "$REALGS" -type f -printf "%p %s %T@\n" 2>/dev/null | sort; }; BEFORE=$(snap); sleep 1
STAGED="http://127.0.0.1:$PORT/download/v${NEW}/release-manifest.json"
curl -fsS -o /dev/null "$STAGED" && echo "staged manifest served: $STAGED"

echo "== R1 (${PREV} install, its own CLI, explicit --manifest = staged ${NEW})"
A="$B/r1-new"; boot ${PREV} "$A"
RELEASE_TRUST_ROOT="$REH/keys/release-public.pem" "$A/bin/gnustep" update --yes --root "$A" --manifest "$STAGED" > "$B/r1.log" 2>&1
echo "R1 exit $? : ${PREV} -> $(ver $A)"; tail -2 "$B/r1.log"

echo "== R3 (${NEW} install, --check against the staged manifest)"
RELEASE_TRUST_ROOT="$REH/keys/release-public.pem" "$A/bin/gnustep" update --check --root "$A" --manifest "$STAGED" > "$B/r3.log" 2>&1
echo "R3 exit $?"; tail -2 "$B/r3.log"
"$A/bin/gnustep" --version 2>&1 | head -1

C="$B/r2-old"; boot 0.1.5 "$C"

echo "== R2 (staged ${NEW} CLI, default discovery, production Latest, no --manifest, no trust override)"
"$A/bin/gnustep" update --check --root "$C" > "$B/r2-check.log" 2>&1; echo "R2 check exit $?"; tail -2 "$B/r2-check.log"
"$A/bin/gnustep" update --yes --root "$C" > "$B/r2.log" 2>&1
echo "R2 exit $? : 0.1.5 -> $(ver $C)"; tail -2 "$B/r2.log"

echo "== D (doctor on the ${NEW} install from R1: must recognise the managed install, #53 + #62)"
( set +u; . "$A/System/Library/Makefiles/GNUstep.sh" && "$A/bin/gnustep" doctor --json > "$B/doctor.json" 2> "$B/doctor.err" )
python3 -I - "$B/doctor.json" "$A" <<'PY'
import json, sys, os
d = json.load(open(sys.argv[1])); root = os.path.realpath(sys.argv[2])
c = {x["id"]: x for x in d["checks"]}
i = c["managed.install.integrity"]; n = c["native-toolchain.assess"]
kinds = [a["kind"] for a in d["actions"]]
mr = n["details"].get("managed_root")
ok = i["status"] == "ok" and mr and os.path.realpath(mr) == root and "use_managed_toolchain" in kinds and "choose a managed install" not in json.dumps(d)
print(f"D integrity={i['status']} managed_root={mr} actions={kinds} ok={ok}")
print("D message:", n["message"])
PY

echo "== K (#81: after R1's upgrade, exactly one backup of the root)"
ls -d "$B"/r1-new.backup* "$B"/r1-new.*bak* "$B"/r1-new-* 2>/dev/null; ls -a "$B" | grep -i 'r1-new' | tr '\n' ' '; echo
( set +u; . "$A/System/Library/Makefiles/GNUstep.sh" && "$A/bin/gnustep" doctor --json > "$B/doctor-k.json" 2>/dev/null; python3 -I -c 'import json,sys; c={x["id"]:x for x in json.load(open(sys.argv[1]))["checks"]}; b=c.get("managed.install.backups") or {}; d=b.get("details") or {}; bl=d.get("backups") or []; print("K backups check:", b.get("status"), b.get("message")); print("K backups status=%s count=%d rollback_kept=%s removable=%d" % (b.get("status"), len(bl), sum(1 for x in bl if x.get("used_by_rollback")) == 1, len(d.get("removable_paths") or [])))' "$B/doctor-k.json" )

echo "== P (patched variant on R1's ${NEW} install, from the staged manifest; then back to stock)"
RELEASE_TRUST_ROOT="$REH/keys/release-public.pem" "$A/bin/gnustep" setup --variant patched --root "$A" --manifest "$STAGED" --json > "$B/p.json" 2>&1; echo "P patched exit $?"
python3 -I - "$A" <<'PY'
import hashlib, json, sys
from pathlib import Path
root = Path(sys.argv[1])
rec = json.load(open(root / "carry-layer.json"))
ok = all(hashlib.sha256((root / f["path"]).read_bytes()).hexdigest() == f["sha256"] for f in rec["files"])
print(f"P layer {rec['target']} release {rec['release']}: {len(rec['files'])} files patched={ok}; patches={[p['id'] for p in rec['patches']]}")
PY
( "$A/bin/gnustep" doctor --json > "$B/doctor-p.json" 2>/dev/null; python3 -I -c 'import json,sys; c={x["id"]:x for x in json.load(open(sys.argv[1]))["checks"]}; v=c.get("managed.toolchain.variant"); s=c.get("managed.toolchain.sources"); print("P doctor variant:", v and v["status"], v and v["details"].get("toolchain_variant")); print("P doctor sources:", s and s["status"], s and s["message"][:160])' "$B/doctor-p.json" )
"$A/bin/gnustep" setup --variant stock --root "$A" --json > "$B/p-stock.json" 2>&1; echo "P back to stock exit $? ; carry-layer.json present: $([ -e "$A/carry-layer.json" ] && echo yes || echo no)"

echo "== RB (#85: setup --rollback on R1's install returns to ${PREV}, then the CLI works)"
"$A/bin/gnustep" setup --rollback --root "$A" --json > "$B/rb.json" 2>&1; echo "RB exit $? : now $(ver $A)"
"$A/bin/gnustep" --version 2>&1 | head -1
[ "$BEFORE" = "$(snap)" ] && echo "real ~/GNUstep unchanged" || echo "REAL ~/GNUstep CHANGED"
