#!/bin/bash

# Print the vendorId that AXIS OS 13 Developer Mode accepts for unsigned apps.
#
# On AXIS OS 13 an unsigned app installs only if its manifest vendorId matches
# the one the device's Developer Mode app was issued for. That app serves a page
# at /local/developer_mode/index.html whose "Prepare an unsigned ACAP
# application" section shows the manifest snippet with the vendorId. This script
# reads the value from that snippet.
#
# Exit status:
#   0 = vendorId printed on stdout (and nothing else)
#   1 = .env missing
#   2 = page not reachable: Developer Mode is not set up on the device
#   3 = page reachable but no vendorId found in it
#   4 = device refused the credentials in .env (not a Developer Mode problem)

if [ ! -e ./.env ]; then
  echo ".env missing" >&2
  exit 1
fi

. ./.env

URL="http://${DEVICE}/local/developer_mode/index.html"

tmp=$(mktemp)
trap 'rm -f "${tmp}"' EXIT
status=$(curl --no-progress-meter --anyauth -u "${WEB_USER}:${WEB_PASS}" \
  -o "${tmp}" -w '%{http_code}' "${URL}")
page=$(cat "${tmp}")

# A credential failure is not a Developer Mode failure: send the user to .env.
if [ "${status}" = "401" ] || [ "${status}" = "403" ]; then
  echo "HTTP ${status} from ${URL}: check DEVICE, WEB_USER and WEB_PASS in .env" >&2
  exit 4
fi
if [ "${status}" != "200" ]; then
  echo "Cannot access ${URL}" >&2
  echo "Developer Mode is not set up on the device. Ask the user to set it up:" >&2
  echo "https://developer.axis.com/acap/get-started/set-up-developer-environment/set-up-device-advanced/#developer-mode" >&2
  exit 2
fi

# Take the value from the "vendorId": "<10 hex>" line of the manifest snippet,
# not from the prose above it, so a wording change there cannot break this.
vendor_id=$(printf '%s\n' "${page}" \
  | sed 's/&#34;\|&quot;/"/g' \
  | grep -oE '"vendorId"[[:space:]]*:[[:space:]]*"[A-Fa-f0-9]{10}"' \
  | head -n 1 \
  | grep -oE '[A-Fa-f0-9]{10}"$' \
  | tr -d '"')

if [ -z "${vendor_id}" ]; then
  echo "No vendorId found in ${URL}" >&2
  exit 3
fi

echo "${vendor_id}"
