#!/bin/bash

# Install an .eap on the device through VAPIX applications/upload.cgi.
#
# The device's reply is printed as is. The exit status says whether the install
# happened, because curl alone exits 0 for any HTTP reply, including an error page.
#
# Exit status:
#   0 = installed (HTTP 200 and the device did not answer "Error: <code>")
#   1 = usage, .env missing, or the .eap file not found
#   2 = device not reachable (curl failed: wrong DEVICE, network, timeout)
#   3 = HTTP status other than 200 (401/403: check WEB_USER/WEB_PASS in .env)
#   4 = the device refused the package with "Error: <code>" (e.g. Error: 27, vendorId mismatch)

usage() {
  echo "Usage: $0 <eap file>"
  exit 1
}

if [ ! -e ./.env ]; then
  echo ".env missing"
  exit 1
fi

if [ "$#" -ne 1 ]; then
  usage
fi

. ./.env

PKG=$1

if [ ! -f "${PKG}" ]; then
  echo "No such file: ${PKG} (list build/*.eap and pass the name that is there)" >&2
  exit 1
fi

URL="http://${DEVICE}/axis-cgi/applications/upload.cgi"

tmp=$(mktemp)
trap 'rm -f "${tmp}"' EXIT

status=$(curl --no-progress-meter --anyauth -u "${WEB_USER}:${WEB_PASS}" \
  -F "packfile=@${PKG}" -o "${tmp}" -w '%{http_code}' "${URL}")
rc=$?
cat "${tmp}"

if [ "${rc}" -ne 0 ]; then
  echo "Upload failed: could not reach ${URL} (curl exit ${rc})" >&2
  exit 2
fi
if [ "${status}" != "200" ]; then
  echo "Upload failed: HTTP ${status} from ${URL}" >&2
  if [ "${status}" = "401" ] || [ "${status}" = "403" ]; then
    echo "Check DEVICE, WEB_USER and WEB_PASS in .env" >&2
  fi
  exit 3
fi
if grep -qi 'error' "${tmp}"; then
  echo "Upload failed: the device refused the package (reply above)" >&2
  exit 4
fi

echo "Installed ${PKG}"
