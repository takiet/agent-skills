#!/bin/bash

# Check SSH access to an installed app without running any of its binaries:
# log in as the app's SSH user (acap-<appName>) and list the installed package
# directory. The listing is saved to the `output` file.
#
# Used to verify the SSH path for an existing app whose own binary does not
# exit on its own. Install the app and run setup_ssh.sh first.

usage() {
  echo "Usage: $0 <appName>"
  echo
  echo "<appName> : the installed ACAP app whose SSH user and package directory to check"
  exit 1
}

if [ ! -e ./.env ]; then
  echo ".env missing"
  exit 1
fi

if [ "$#" -ne 1 ] || [[ "$1" =~ ^- ]]; then
  usage
fi

. ./.env

if [ -z "${SSH_PASS}" ]; then
  echo "SSH_PASS is empty in .env — choose a password there, then run setup_ssh.sh"
  exit 1
fi

export SSHPASS=${SSH_PASS}

# Derived after sourcing, so a stale .env that still defines APP_NAME/SSH_USER
# cannot override the name given on the command line.
APP_NAME=$1
SSH_USER=acap-${APP_NAME}

# Host key checking is disabled (see README): the device's host key changes on
# reflash/reinstall, so we neither store nor verify it. This drops MITM
# protection — only use on a trusted network.
sshpass -e ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
  "${SSH_USER}@${DEVICE}" "ls -l /usr/local/packages/${APP_NAME}/" > output
