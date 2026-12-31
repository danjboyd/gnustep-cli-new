#!/bin/bash
# release-path rehearsal (hosted): release.yml's commands in order, throwaway keys,
# nothing published (github-release-publish is deliberately absent).
set -u
: "${NEW:?}"
R=${REH:?}
REPO=${GITHUB_WORKSPACE:?}
PORT=18473
BASE=http://127.0.0.1:$PORT
REL=$R/release-root/stable/${NEW}; TRUST=$R/index-trust; KEYS=$R/keys; OUT=$R/out
rm -rf "$R/release" "$R/release-root" "$TRUST" "$KEYS" "$OUT"; mkdir -p "$TRUST" "$KEYS" "$OUT"
cd "$REPO"
bi() { python3 scripts/internal/build_infra.py "$@"; }

step() { # name, command...
  name=$1; shift
  "$@" > "$OUT/$name.json" 2> "$OUT/$name.err"; rc=$?
  python3 -I - "$OUT/$name.json" "$name" "$rc" <<'PY'
import json, sys
path, name, rc = sys.argv[1:]
try:
    d = json.loads(open(path).read().strip().splitlines()[-1])
    print(f"{name}: exit={rc} ok={d.get('ok')} {str(d.get('summary'))[:150]}")
except Exception:
    print(f"{name}: exit={rc} (no JSON)")
PY
}

umask 077
for k in index release; do
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$KEYS/$k-private.pem" 2>/dev/null
  openssl pkey -in "$KEYS/$k-private.pem" -pubout -out "$KEYS/$k-public.pem"
done
umask 022

# Stage Release (multi-run form).
args=(--json stage-release --version ${NEW} --channel stable --base-url "$BASE" --output-dir "$R/release-root")
for kind in cli toolchain carry; do
  while IFS= read -r f; do
    b=$(basename "$f"); t=${b#gnustep-$kind-}; t=${t%-${NEW}.tar.gz}; t=${t%-${NEW}.zip}
    args+=("--$kind-input" "$t=$f")
  done < <(find "$R/in" -type f \( -name "gnustep-$kind-*-${NEW}.tar.gz" -o -name "gnustep-$kind-*-${NEW}.zip" \) | sort)
done
step stage bi "${args[@]}"
cp "$R/in/windows/windows-current-source-artifact.json" "$REL/" 2>/dev/null
step verify_staged bi --json verify-release --release-dir "$REL"

# Package Index workflow: filtered generation, signing, trust gate.
step index_generate python3 scripts/internal/package_repo.py --json --package io.github.danjboyd.arlen --package org.gnustep.tools-xctest --published-only packages --output "$TRUST/package-index.json"
# Arlen comes from the local server. Done before signing, so the digest chain is real.
if [ "${REWRITE:-0}" = 1 ]; then python3 -I - "$TRUST/package-index.json" "$BASE" <<'PY'
import json, sys
path, base = sys.argv[1:]
d = json.load(open(path))
for a in d["packages"][0]["artifacts"]:
    a["url"] = a["url"].replace("https://github.com/danjboyd/gnustep-cli-new/releases/download/v0.1.4", base + "/download/v${NEW}")
json.dump(d, open(path, "w"), indent=2)
PY
fi
step index_sign python3 scripts/internal/package_repo.py --json --sign-private-key "$KEYS/index-private.pem" --sign-public-key "$KEYS/index-public.pem" "$TRUST/package-index.json"
cp "$KEYS/index-public.pem" "$TRUST/package-index-signing-public.pem"
step index_gate python3 scripts/internal/package_repo.py --json --trust-gate --trusted-public-key "$KEYS/index-public.pem" "$TRUST/package-index.json"

# Release: the publication gate and the signed-artifact check, as release.yml words it.
step publication_gate bi --json package-artifact-publication-gate --packages-dir packages
python3 scripts/internal/package_repo.py --json packages --output "$R/generated.json" >/dev/null
if cmp -s "$R/generated.json" "$TRUST/package-index.json"; then echo "signed_artifact_check: matched full index";
else
  select=(); for id in $(python3 -c 'import json,sys; print(" ".join(p["id"] for p in json.load(open(sys.argv[1]))["packages"]))' "$TRUST/package-index.json"); do select+=(--package "$id"); done
  python3 scripts/internal/package_repo.py --json "${select[@]}" --published-only packages --output "$R/generated.json" >/dev/null
  if diff -u "$R/generated.json" "$TRUST/package-index.json" > "$OUT/signed_artifact_check.diff"; then echo "signed_artifact_check: matched filtered index"; else echo "signed_artifact_check: MISMATCH (see $OUT/signed_artifact_check.diff)"; fi
fi

# Promote and advertise.
for f in package-index.json package-index-provenance.json package-index.json.sig package-index-provenance.json.sig package-index-signing-public.pem; do
  cp "$TRUST/$f" "$REL/$f" || echo "promote: MISSING $f"
done
step advertise bi --json advertise-package-index --release-dir "$REL"
step verify_release bi --json verify-release --release-dir "$REL"
step evidence_prelim bi --json release-evidence-bundle --release-dir "$REL"
step key_rotation_drill bi --json release-key-rotation-drill --release-dir "$REL"
step sign_release bi --json sign-release-metadata --release-dir "$REL" --private-key "$KEYS/release-private.pem" --public-key "$KEYS/release-public.pem"
step controlled_gate bi --json controlled-release-gate --release-dir "$REL" --release-trust-root "$KEYS/release-public.pem" --package-index "$TRUST/package-index.json" --package-index-trust-root "$KEYS/index-public.pem"
step claim_consistency bi --json release-claim-consistency-gate --release-dir "$REL"
step immediate_rc bi --json immediate-rc-blocker-status --release-dir "$REL"
step verify_final bi --json verify-release --release-dir "$REL"
echo "--- manifest entry"
python3 -I -c "
import json,sys
m=json.load(open('$REL/release-manifest.json'))
print(json.dumps([a for a in m['releases'][0]['artifacts'] if a.get('kind')=='package-index'],indent=1))
print('artifact count',len(m['releases'][0]['artifacts']),'targets',sorted(a['id'] for a in m['releases'][0]['artifacts'] if a.get('kind')=='cli'))"
grep -c . "$REL/SHA256SUMS"; grep package-index "$REL/SHA256SUMS"; ls "$REL" | head -30
