#!/bin/bash

# Check that ./.env exists and that every variable the scripts need is set.
#
# Run this first, before any setup step: every other script sources ./.env, and
# finding out it is missing halfway through setup wastes the work done so far.
# Only variable names are printed, never their values.
#
# Exit status: 0 = ready, 1 = .env missing, 2 = variables empty.

if [ ! -e ./.env ]; then
  echo ".env missing in $(pwd)"
  echo "Copy .env.example from the building-acap skill to the project root as .env and fill it in."
  exit 1
fi

. ./.env

missing=()
for var in DEVICE WEB_USER WEB_PASS SSH_PASS; do
  if [ -z "${!var}" ]; then
    missing+=("$var")
  fi
done

if [ "${#missing[@]}" -ne 0 ]; then
  echo "Empty in .env: ${missing[*]}"
  exit 2
fi

echo ".env OK"
