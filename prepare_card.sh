#!/bin/bash
# prepare_card.sh <template card> <GENIE ghep input file(s)> <output card>
# Fills the @INPUT_GHEP@ placeholder in a card template.
# A joint sample (name ending in _joint, e.g. T2K_NuMu_CC0pi_OC_XSec_2DPcos_joint) takes
# one file per sub-sample: give them comma-separated, in the sample's order
# (e.g. O.root,C.root); they are written into the card ';'-separated, as NUISANCE expects.
set -eo pipefail
[ $# -eq 3 ] || { echo "usage: $0 <template.xml> <ghep_input.root>[,<ghep_input2.root>...] <out.xml>"; exit 1; }
tmpl=$1; input=$2; out=$3
[ -f "${tmpl}" ]  || { echo "no such card: ${tmpl}"; exit 1; }
grep -q "@INPUT_GHEP@" "${tmpl}" || { echo "[prepare_card] ${tmpl} has no @INPUT_GHEP@ placeholder"; exit 1; }
IFS=, read -r -a files <<< "${input}"
for f in "${files[@]}"; do [ -f "${f}" ] || echo "[prepare_card] warning: ${f} does not exist (yet)"; done
if grep -q '<sample[^>]*name="[^"]*_joint"' "${tmpl}"; then
  [ ${#files[@]} -ge 2 ] || { echo "[prepare_card] ${tmpl} has a joint sample: give one input per sub-sample, comma-separated"; exit 1; }
else
  [ ${#files[@]} -eq 1 ] || { echo "[prepare_card] ${tmpl} has no joint sample but ${#files[@]} inputs were given"; exit 1; }
fi
value=$(IFS=';'; echo "${files[*]}")
sed "s#@INPUT_GHEP@#${value}#g" "${tmpl}" > "${out}"
echo "[prepare_card] ${out} <- ${tmpl} with input ${value}"
