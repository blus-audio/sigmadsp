#!/bin/bash
set -euo pipefail

# This script is self-contained and does not require a clone of the repository.
# It can simply be downloaded and executed, e.g.:
#
#   curl -fsSL https://raw.githubusercontent.com/elagil/sigmadsp/main/uninstall.sh -o uninstall.sh &&
#   chmod +x uninstall.sh &&
#   ./uninstall.sh

# The name of the python package to uninstall
SIGMADSP_EXECUTABLE=sigmadsp

# The name of the sigmadsp-backend service
SIGMADSP_BACKEND=sigmadsp-backend

# The user, which runs the sigmadsp-backend systemd service.
SIGMADSP_SERVICE_USER="${SIGMADSP_SERVICE_USER:-$(id -un)}"

# The folder, where all sigmadsp configuration goes
SIGMADSP_CONFIGURATION_FOLDER=/var/lib/$SIGMADSP_EXECUTABLE

# Parse arguments. Interactive mode is the default; '-y'/'--yes' runs
# non-interactively, answering all questions with their safe defaults ('no').
NONINTERACTIVE=0
for uninstall_argument in "$@"; do
    case $uninstall_argument in
        -y | --yes) NONINTERACTIVE=1 ;;
        *) echo "! Unknown argument: '$uninstall_argument'. Use '-y' or '--yes' for non-interactive mode." >&2 && exit 2 ;;
    esac
done

# Ask the user a yes/no question. Returns zero for yes, one for no.
# In non-interactive runs ('-y'/'--yes' flag or no terminal attached), the
# answer is automatically 'no'.
function yes_or_no {
    while true; do
        if [ "${NONINTERACTIVE:-0}" -eq 1 ] || [ ! -t 0 ]; then
            echo "> Answering 'n' automatically (non-interactive): $*"
            return 1
        fi

        read -r -p "$* [y/n]: " yn
        case $yn in
            [Yy]*) return 0 ;;
            [Nn]*) return 1 ;;
            *) echo "Please answer 'y' or 'n'." ;;
        esac
    done
}

# Makes sure that sudo works without an interactive password prompt.
# Passwordless sudo is used, if available. In non-interactive runs, the sudo
# credential cache can be refreshed with the password from SIGMADSP_SUDO_PASSWORD.
function refresh_sudo_credentials {
    sudo -n true 2> /dev/null && return 0

    if [ -n "${SIGMADSP_SUDO_PASSWORD:-}" ]; then
        printf '%s\n' "$SIGMADSP_SUDO_PASSWORD" | sudo -S -v 2> /dev/null
    else
        echo "! sudo needs a password, but 'SIGMADSP_SUDO_PASSWORD' is not set." >&2
        echo "! Interactive sudo may prompt now." >&2
        return 1
    fi
}

# Stops and disables the sigmadsp backend service. Missing services are tolerated.
function stop_and_disable_sigmadsp_service {
    echo "=== Stopping and disabling existing '$SIGMADSP_BACKEND' service."
    sudo systemctl stop "$SIGMADSP_BACKEND" 2> /dev/null || true
    sudo systemctl disable "$SIGMADSP_BACKEND" 2> /dev/null || true
}

refresh_sudo_credentials

### Uninstall happens below
echo "=== Uninstall $SIGMADSP_EXECUTABLE."

# Stop the service before anything else is removed.
stop_and_disable_sigmadsp_service

if [ -f "/etc/systemd/system/$SIGMADSP_BACKEND.service" ]; then
    if yes_or_no "Delete service configuration '/etc/systemd/system/$SIGMADSP_BACKEND.service'?"; then
        sudo rm "/etc/systemd/system/$SIGMADSP_BACKEND.service"
    fi
fi

sudo systemctl daemon-reload

if [ -f "/usr/lib/systemd/system/$SIGMADSP_BACKEND.service" ]; then
    if yes_or_no "Delete legacy service configuration '/usr/lib/systemd/system/$SIGMADSP_BACKEND.service'?"; then
        sudo rm "/usr/lib/systemd/system/$SIGMADSP_BACKEND.service"
    fi
fi

pipx uninstall "$SIGMADSP_EXECUTABLE" || echo "! '$SIGMADSP_EXECUTABLE' was not installed with pipx."

if [ -d "$SIGMADSP_CONFIGURATION_FOLDER" ]; then
    if yes_or_no "Delete configuration folder '$SIGMADSP_CONFIGURATION_FOLDER'?"; then
        sudo rm -rf "$SIGMADSP_CONFIGURATION_FOLDER"
    fi
fi

sudo systemctl daemon-reload

echo "=== Uninstalled $SIGMADSP_EXECUTABLE."
