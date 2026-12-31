#!/bin/bash
# submit_gen.sh -- generate GENIE input events on the grid with the stack's GENIE.
# Run on a dunegpvm (host shell, NOT inside the container), with a valid token:
#   htgettoken -a htvaultprod.fnal.gov -i dune
#
#   grid/submit_gen.sh [options] <tarball> <njobs> <events_per_job> <tag>
#
# Options:
#   -P preset     flux + target + energy range of an external dataset (default minerva_le_ch):
#                   minerva_le_ch  minerva_le_flux.root,numu_fhc         CH  0-100 GeV
#                   t2k_nd280_c    t2kflux_2016_plus250kA.root,enu_nd280_numu  C  0-30 GeV
#                   t2k_nd280_o    t2kflux_2016_plus250kA.root,enu_nd280_numu  O  0-30 GeV
#                 -f/-t/-e/-p below override single settings of the preset.
#   -f file,hist  flux histogram. A bare file name is looked up in the tarball's
#                 $NUISANCE/data/flux/; a local path is shipped with the job.
#   -t targets    GENIE target list with mass fractions, e.g. 1000060120[1.0]
#   -e emin,emax  neutrino energy range in GeV
#   -p pdg        neutrino PDG code (default 14)
#   -x xsec.xml   GENIE spline file. A local path is shipped with the job; a /cvmfs
#                 path is used directly. Default: the first ups genie_xsec spline file
#                 (FNALsmall, NUsmall, FNALbig, NUbig) that contains every target.
#   -s seed       base random seed (default 20261124); job k uses seed+k, run 100000+k
#
# Output: /pnfs/dune/scratch/users/$USER/geninputs/<tag>_<date>/ghep/<tag>.<run>.ghep.root
# then, in the container: grid/prepare_input.sh <that directory> <output.root>
# Example: 20 jobs x 50000 events of T2K ND280 numu on carbon
#   grid/submit_gen.sh -P t2k_nd280_c /exp/dune/app/users/$USER/coverage-stack.tar.gz 20 50000 t2k_nd280_c
set -eo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
usage() { sed -n '2,27p' "$0"; exit 1; }

PRESET="minerva_le_ch"; O_FLUX=""; O_TARGETS=""; O_ERANGE=""; PDG=14; XSEC=""; SEED=20261124
while getopts "P:f:t:e:p:x:s:" opt; do
  case "${opt}" in
    P) PRESET=${OPTARG} ;; f) O_FLUX=${OPTARG} ;; t) O_TARGETS=${OPTARG} ;; e) O_ERANGE=${OPTARG} ;;
    p) PDG=${OPTARG} ;;    x) XSEC=${OPTARG} ;;   s) SEED=${OPTARG} ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[ $# -eq 4 ] || usage

case "${PRESET}" in
  minerva_le_ch) FLUX="minerva_le_flux.root,numu_fhc";            TARGETS="1000060120[0.9231],1000010010[0.0769]"; ERANGE="0,100" ;;
  t2k_nd280_c)   FLUX="t2kflux_2016_plus250kA.root,enu_nd280_numu"; TARGETS="1000060120[1.0]";                      ERANGE="0,30" ;;
  t2k_nd280_o)   FLUX="t2kflux_2016_plus250kA.root,enu_nd280_numu"; TARGETS="1000080160[1.0]";                      ERANGE="0,30" ;;
  *) echo "unknown preset '${PRESET}' (minerva_le_ch, t2k_nd280_c, t2k_nd280_o)"; exit 1 ;;
esac
FLUX=${O_FLUX:-${FLUX}}; TARGETS=${O_TARGETS:-${TARGETS}}; ERANGE=${O_ERANGE:-${ERANGE}}

TARBALL=$(readlink -f "$1"); NJOBS=$2; NEV=$3; TAG=$4
[ -f "${TARBALL}" ] || { echo "no tarball ${TARBALL}"; exit 1; }
for v in NJOBS NEV PDG SEED; do [[ "${!v}" =~ ^-?[0-9]+$ ]] || { echo "${v} must be an integer"; exit 1; }; done
[[ "${FLUX}" == *,* ]] || { echo "-f needs file,hist"; exit 1; }
[[ "${ERANGE}" =~ ^[0-9.]+,[0-9.]+$ ]] || { echo "-e needs emin,emax"; exit 1; }

EXTRA=()
FLUXFILE=${FLUX%,*}; FLUXHIST=${FLUX##*,}; FLUXREC=${FLUXFILE}
if [ -f "${FLUXFILE}" ]; then
  FLUXREC=$(readlink -f "${FLUXFILE}")
  EXTRA+=(-f "dropbox://$(readlink -f "${FLUXFILE}")"); FLUXFILE=$(basename "${FLUXFILE}")
fi
if [ -n "${XSEC}" ] && [ -f "${XSEC}" ] && [[ "${XSEC}" != /cvmfs/* ]]; then
  EXTRA+=(-f "dropbox://$(readlink -f "${XSEC}")"); XSEC=$(basename "${XSEC}")
fi

OUTDIR="/pnfs/dune/scratch/users/${USER}/geninputs/${TAG}_$(date +%Y%m%d_%H%M)"
mkdir -p "${OUTDIR}/ghep" "${OUTDIR}/logs"
{ # record how these events were made, next to them
  echo "date            $(date -u +%FT%TZ)"
  echo "tarball         ${TARBALL}  md5 $(md5sum "${TARBALL}" | cut -d' ' -f1)"
  echo "preset          ${PRESET}$( [ -n "${O_FLUX}${O_TARGETS}${O_ERANGE}" ] && echo ' (overridden by -f/-t/-e)')"
  echo "flux            ${FLUXREC},${FLUXHIST}"
  echo "targets         ${TARGETS}"
  echo "energy_range    ${ERANGE}"
  echo "probe           ${PDG}"
  echo "xsec            ${XSEC:-auto (ups genie_xsec)}"
  echo "jobs            ${NJOBS}"
  echo "events_per_job  ${NEV}"
  echo "seed            ${SEED} (+job index); run 100000 + job index"
} > "${OUTDIR}/gen.txt"

jobsub_submit -G dune -N "${NJOBS}" \
  --memory=4000MB --disk=10GB --expected-lifetime=8h \
  --resource-provides=usage_model=DEDICATED,OPPORTUNISTIC \
  --singularity-image /cvmfs/singularity.opensciencegrid.org/fermilab/fnal-wn-sl7:latest \
  --tar_file_name "dropbox://${TARBALL}" \
  "${EXTRA[@]}" \
  "file://${REPO}/grid/run_gen.sh" "${FLUXFILE}" "${FLUXHIST}" "${TARGETS}" "${ERANGE}" "${PDG}" \
  "${NEV}" "${SEED}" "${OUTDIR}" "${TAG}" "${XSEC:-auto}"

echo "[submit] ${PRESET}: ${NJOBS} jobs x ${NEV} events (${TARGETS}, ${FLUXFILE},${FLUXHIST}, ${ERANGE} GeV) -> ${OUTDIR}"
echo "[submit] when finished (in the container): grid/prepare_input.sh ${OUTDIR} <output.root>"
