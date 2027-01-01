#!/bin/bash
# run_gen.sh -- grid job: generate one block of GENIE events with gevgen.
# Arguments (passed by submit_gen.sh):
#   $1 flux file   name in $CONDOR_DIR_INPUT (shipped) or in $NUISANCE/data/flux
#   $2 flux hist   histogram name in the flux file
#   $3 targets     GENIE target list, e.g. 1000060120[0.9231],1000010010[0.0769]
#   $4 erange      emin,emax (GeV)
#   $5 pdg         neutrino PDG code
#   $6 nevents     events in this job
#   $7 seed        base seed (job k uses seed+k)
#   $8 outdir      /pnfs output directory (ghep/ and logs/ inside)
#   $9 tag         output name prefix
#   $10 xsec       spline file: name in $CONDOR_DIR_INPUT, a /cvmfs path, or "auto"
set -o pipefail
FLUXFILE=$1; FLUXHIST=$2; TARGETS=$3; ERANGE=$4; PDG=$5; NEV=$6; SEED0=$7; OUTDIR=$8; TAG=$9; XSEC=${10:-auto}
K=${PROCESS:-0}; RUN=$((100000 + K)); SEED=$((SEED0 + K))
echo "[gen] host=$(hostname) process=${K} run=${RUN} seed=${SEED} nev=${NEV} targets=${TARGETS} flux=${FLUXFILE},${FLUXHIST}"

STACKDIR=$(ls -d "${INPUT_TAR_DIR_LOCAL}"/*/ | head -1)
source "${STACKDIR}/setup.sh" || exit 10
command -v gevgen >/dev/null || { echo "[gen] gevgen not found in the stack"; exit 10; }
[ -n "${GENIE_XSEC_TUNE}" ] || { echo "[gen] GENIE_XSEC_TUNE not set (ups genie_xsec)"; exit 10; }

WD="${_CONDOR_SCRATCH_DIR:-$PWD}/work"; mkdir -p "${WD}" && cd "${WD}" || exit 9

# --- flux. NUISANCE flux files hold flux per GeV (what PrepareGENIE expects). gevgen
# multiplies a variable-width histogram (e.g. the T2K flux: 0.05 and 1 GeV bins) by the
# bin widths before sampling, and uniform bins (MINERvA) need nothing, so the same file
# is correct for both. Do not use the files in data/flux/bin_content_is_rate here.
if [ -f "${CONDOR_DIR_INPUT}/${FLUXFILE}" ]; then FLUXPATH="${CONDOR_DIR_INPUT}/${FLUXFILE}"
else FLUXPATH="${NUISANCE}/data/flux/${FLUXFILE}"; fi
[ -f "${FLUXPATH}" ] || { echo "[gen] flux file not found: ${FLUXPATH}"; exit 11; }

# --- splines: every target must be present for this neutrino
TGT_PDGS=$(echo "${TARGETS}" | tr ',' '\n' | sed 's/\[.*//')
has_all_targets() {
  local f=$1 t
  for t in ${TGT_PDGS}; do
    grep -q -m1 "nu:${PDG};tgt:${t};" <(zcat -f "$f") || return 1   # no pipe: pipefail + grep -q
  done
}
if [ "${XSEC}" = "auto" ]; then
  XSEC=""
  for c in gxspl-FNALsmall.xml gxspl-NUsmall.xml gxspl-FNALbig.xml.gz gxspl-NUbig.xml.gz; do
    f="${GENIEXSECPATH}/${c}"
    [ -f "$f" ] || continue
    if has_all_targets "$f"; then XSEC="$f"; break; fi
    echo "[gen] ${c}: does not contain all of ${TGT_PDGS//$'\n'/ } for nu:${PDG}"
  done
  [ -n "${XSEC}" ] || { echo "[gen] no ups spline file in ${GENIEXSECPATH} has all targets; pass one with -x"; exit 12; }
elif [ -f "${CONDOR_DIR_INPUT}/${XSEC}" ]; then XSEC="${CONDOR_DIR_INPUT}/${XSEC}"; fi
[ -f "${XSEC}" ] || { echo "[gen] spline file not found: ${XSEC}"; exit 12; }
has_all_targets "${XSEC}" || { echo "[gen] ${XSEC} lacks one of the targets"; exit 12; }
if [[ "${XSEC}" == *.gz ]]; then zcat "${XSEC}" > splines.xml || exit 12; XSECUSE="${PWD}/splines.xml"; else XSECUSE="${XSEC}"; fi
echo "[gen] splines: ${XSEC}  tune: ${GENIE_XSEC_TUNE}"

# --- generate
# In GENIE v3, gevgen -o is the full output file name (not a prefix), so pass ${OUT}.
# Messenger_laconic.xml keeps warnings and errors but drops the per-event printout
# (otherwise ~17 million log lines per 50000 events).
OUT="${TAG}.${RUN}.ghep.root"
MSG=(); [ -f "${GENIE}/config/Messenger_laconic.xml" ] && MSG=(--message-thresholds Messenger_laconic.xml)
gevgen -n "${NEV}" -p "${PDG}" -t "${TARGETS}" -e "${ERANGE}" -f "${FLUXPATH},${FLUXHIST}" \
       -r "${RUN}" --seed "${SEED}" --cross-sections "${XSECUSE}" --tune "${GENIE_XSEC_TUNE}" \
       "${MSG[@]}" -o "${OUT}" > gevgen.log 2>&1
RC=$?
if [ "${RC}" -ne 0 ]; then STATUS="gevgen FAILED (rc=${RC})"
elif [ ! -s "${OUT}" ]; then STATUS="gevgen finished but wrote no ${OUT}"
else STATUS="ok"; fi
# the verdict and the work-directory listing go into the log copied to /pnfs
{ echo "[gen] status: ${STATUS}"; ls -l; } >> gevgen.log
tail -25 gevgen.log
gzip -c gevgen.log > "${OUT%.root}.log.gz" && ifdh cp "${OUT%.root}.log.gz" "${OUTDIR}/logs/${OUT%.root}.log.gz"
[ "${STATUS}" = "ok" ] || { echo "[gen] ${STATUS}; output not copied"; exit 13; }

ifdh cp "${OUT}" "${OUTDIR}/ghep/${OUT}" || exit 14
echo "[gen] done: ${OUTDIR}/ghep/${OUT}"
