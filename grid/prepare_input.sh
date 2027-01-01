#!/bin/bash
# prepare_input.sh <gen dir> <output.root>
# Combines the ghep files of a submit_gen.sh campaign into one NUISANCE-ready GENIE
# input: PrepareGENIE adds the flux, event-rate and cross-section histograms that
# NUISANCE uses to normalise the prediction. Flux, targets and probe are read from
# <gen dir>/gen.txt, so they always match how the events were generated.
# Run inside the SL7 container (started with /pnfs bound) after: source <stack>/setup.sh
set -eo pipefail
die() { echo "[prepare] ERROR: $*" >&2; exit 1; }
[ $# -eq 2 ] || { sed -n '2,7p' "$0"; exit 1; }
GEN=${1%/}; OUT=$2

command -v PrepareGENIE >/dev/null || die "PrepareGENIE not found: source the stack setup.sh first"
case "${GEN}${OUT}" in
  */pnfs/*) [ -d /pnfs/dune ] || die "/pnfs is not visible here: start the container with -B /cvmfs,/exp,/nashome,/pnfs" ;;
esac
[ -f "${GEN}/gen.txt" ] || die "${GEN}/gen.txt not found (is this a submit_gen.sh directory?)"
[ -d "$(dirname "${OUT}")" ] || die "output directory does not exist: $(dirname "${OUT}")"
OUT="$(readlink -f "$(dirname "${OUT}")")/$(basename "${OUT}")"

field() { awk -v k="$1" '$1==k {print $2}' "${GEN}/gen.txt"; }
FLUX=$(field flux); TARGETS=$(field targets); NJOBS=$(field jobs); NEV=$(field events_per_job)
FLUXFILE=${FLUX%,*}; FLUXHIST=${FLUX##*,}
if [ ! -f "${FLUXFILE}" ]; then FLUXFILE="${NUISANCE}/data/flux/${FLUXFILE}"; fi
[ -f "${FLUXFILE}" ] || die "flux file not found: ${FLUXFILE}"

shopt -s nullglob
FILES=( "${GEN}"/ghep/*.ghep.root )
shopt -u nullglob
[ ${#FILES[@]} -gt 0 ] || die "no ghep files in ${GEN}/ghep -- are the jobs finished? (jobsub_q -G dune --user ${USER}). If they are, each job's verdict is the '[gen] status:' line at the end of its log in ${GEN}/logs"
echo "[prepare] ${#FILES[@]} of ${NJOBS} jobs delivered (${NEV} events each)"
[ ${#FILES[@]} -eq "${NJOBS}" ] || echo "[prepare] WARNING: missing jobs; using the ${#FILES[@]} files present"
echo "[prepare] flux ${FLUXFILE},${FLUXHIST}  targets ${TARGETS}"

# work next to the output: the prepared file holds every event (GBs), /tmp may be too small
W=$(mktemp -d "$(dirname "${OUT}")/.prepare_XXXXXX"); cd "${W}"
echo "[prepare] working directory (prepare.log): ${W}"
LIST=$(IFS=,; echo "${FILES[*]}")
set +e
PrepareGENIE -i "${LIST}" -f "${FLUXFILE},${FLUXHIST}" -t "${TARGETS}" -o prepared.root > prepare.log 2>&1
RC=$?
set -e
tail -5 prepare.log
[ "${RC}" -eq 0 ] || die "PrepareGENIE failed (rc=${RC}); log: ${W}/prepare.log"
grep -q "ERR FATAL" prepare.log && die "PrepareGENIE reported a FATAL error; log: ${W}/prepare.log"

cat > check.C <<'EOF'
void check(const char* fn) {
  TFile f(fn);
  TTree* t = (TTree*)f.Get("gtree");
  printf("[prepare] gtree entries: %lld\n", t ? t->GetEntries() : -1LL);
  int miss = 0;
  for (const char* h : {"nuisance_flux", "nuisance_events", "nuisance_xsec"})
    if (!f.Get(h)) { printf("[prepare] MISSING %s\n", h); miss++; }
  if (!t || miss) gSystem->Exit(1);
}
EOF
root -l -b -q "check.C(\"prepared.root\")" || die "prepared file is incomplete; log: ${W}/prepare.log"

mv prepared.root "${OUT}"
cp "${GEN}/gen.txt" "${OUT%.root}.gen.txt"
echo "[prepare] -> ${OUT}   (log kept in ${W}/prepare.log)"
