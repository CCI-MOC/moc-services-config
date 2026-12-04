#!/bin/bash

set -eu

if [[ -t 1 ]]; then
  RED=$(tput setaf 1)
  GREEN=$(tput setaf 2)
  RESET=$(tput sgr0)
else
  RED=
  GREEN=
  RESET=
fi

overlays=($(find overlays -type f -name kustomization.yaml -printf "%h\n"))
errfile=$(mktemp kustomizeXXXXXX)
rc=0
trap 'rm -f "$errfile"' EXIT INT TERM QUIT

for overlay in "${overlays[@]}"; do
  printf "Building %s..." "$overlay"
  if kustomize build --enable-helm "$overlay" >/dev/null 2>"$errfile"; then
    printf "%sokay%s\n" "$GREEN" "$RESET"
  else
    printf "%sfailed%s\n" "$RED" "$RESET"
    cat "$errfile" >&2
    rc=1
  fi
done

exit $rc
