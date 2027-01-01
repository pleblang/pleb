#!/usr/bin/env bash
# Check the formal proofs of the s2n-bignum routines in compiler/s2n_bignum.pleb with HOL Light.
#
#   hardening/replay-s2n-proofs.sh S2N_BIGNUM_CHECKOUT HOL_LIGHT_DIR
#
# The checkout has to be at the commit named in check-s2n-bignum.py, which this runs first: it shows that the proofs
# are about the bytes that the compiler carries. HOL_LIGHT_DIR is made anew at the revision that s2n-bignum pins,
# unless it is there. Needs opam 2.5, initialized, and on Ubuntu 24.04 the packages build-essential git m4 pkg-config
# python3 libpcre2-dev libgmp-dev libstring-shellquote-perl. PROOF_JOBS (6) says how many proofs run at once.
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "usage: $0 S2N_BIGNUM_CHECKOUT HOL_LIGHT_DIR" >&2
    exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
root=$(cd -- "$1" && pwd -P)
python3 "$here/check-s2n-bignum.py" "$root"
pin=$(sed -n 's/^HOLLIGHT_COMMIT=//p' "$root/tools/hol-light-version.env")
[ -d "$2" ] || bash "$root/tools/setup-hol-light.sh" "$2"
hol=$(cd -- "$2" && pwd -P)
test "$(git -C "$hol" rev-parse HEAD)" = "$pin"
logs=$(mktemp -d "${TMPDIR:-/tmp}/pleb-s2n-proofs.XXXXXXXX")
# s2n-bignum's own runner. It fails unless every proof ends in its theorem, with no axioms but those of HOL Light.
make -C "$root/x86" HOLDIR="$hol" fork-proofs PROOF_JOBS="${PROOF_JOBS:-6}" PROOF_OUTPUT="$logs/run" PROOFS="$(
    sed -n 's/^    ("s2n_[a-z0-9_]*", "\([a-z0-9_/]*\)", .*/\1/p' "$here/check-s2n-bignum.py" | tr '\n' ' ')"
echo "all proofs hold; logs in $logs/run"
