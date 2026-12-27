#!/bin/bash
set -euo pipefail

# This script is self-contained and does not require a clone of the repository.
# It can simply be downloaded and executed:
#
#   curl -fsSL https://raw.githubusercontent.com/elagil/sigmadsp/main/install.sh -o install.sh &&
#   chmod +x install.sh &&
#   ./install.sh
#
# It installs the Python package from PyPI and sets up the backend service.

# The name of the python package to install
SIGMADSP_EXECUTABLE=sigmadsp

# The name of the sigmadsp-backend service
SIGMADSP_BACKEND=sigmadsp-backend

# The user, which runs the sigmadsp-backend systemd service. This user must
# have access to the required SPI/I2C and GPIO devices (e.g. via the 'spi',
# 'i2c' and 'gpio' groups). Defaults to the user, which runs this script.
SIGMADSP_SERVICE_USER="${SIGMADSP_SERVICE_USER:-$(id -un)}"

# The folder, where all sigmadsp configuration goes
SIGMADSP_CONFIGURATION_FOLDER=/var/lib/$SIGMADSP_EXECUTABLE

# The main settings file name. This file is stored within the configuration folder.
SIGMADSP_CONFIGURATION_FILE=config.yaml

# The default DSP type. This is written into the configuration file.
SIGMADSP_DSP_TYPE=adau14xx

# The default DSP protocol (spi or i2c). This is written into the configuration file.
SIGMADSP_DSP_PROTOCOL=spi

# The default communication bus; for Raspberry Pi, you'll want bus 0 for SPI and bus 1 for I2C. This is written into the configuration file.
SIGMADSP_BUS_NUMBER=0

# The default device address (0 for SPI; for I2C, 0x38 is the default for ADAU145x, 0x34 is the default for ADAU1701). This is written into the configuration file.
SIGMADSP_DEVICE_ADDRESS=0

# The default parameter file name. This file stores DSP application parameters.
SIGMADSP_PARAMETER_FILE=current.params

# A temporary folder, used during installation
SIGMADSP_TEMP_FOLDER=/tmp

# The default parameter file path. This file stores DSP application parameters.
sigmadsp_parameter_path="$SIGMADSP_CONFIGURATION_FOLDER/$SIGMADSP_PARAMETER_FILE"

# The main settings file path.
sigmadsp_config_path="$SIGMADSP_CONFIGURATION_FOLDER/$SIGMADSP_CONFIGURATION_FILE"

# Parse arguments. Interactive mode is the default; '-y'/'--yes' runs
# non-interactively, answering all questions with their safe defaults ('no').
NONINTERACTIVE=0
for install_argument in "$@"; do
    case $install_argument in
        -y | --yes) NONINTERACTIVE=1 ;;
        *) echo "! Unknown argument: '$install_argument'. Use '-y' or '--yes' for non-interactive mode." >&2 && exit 2 ;;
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

# Enables SPI and I2C peripherals and loads the device tree overlays live,
# so that no reboot is required. Missing 'raspi-config' is tolerated, so that
# this script also works on other hardware or CI machines.
function enable_peripherals {
    echo "=== Enable SPI and I2C peripherals."
    if ! command -v raspi-config > /dev/null; then
        echo "! 'raspi-config' not found. Enable SPI/I2C manually, if on Raspberry Pi hardware."
        return 0
    fi

    sudo raspi-config nonint do_spi 1
    sudo raspi-config nonint do_i2c 1

    sudo dtparam spi=on 2> /dev/null || echo "! Could not load SPI overlay at runtime. It may already be loaded."
    sudo dtparam i2c_arm=on 2> /dev/null || echo "! Could not load I2C overlay at runtime. It may already be loaded."
}

# Creates a new sigmadsp configuration file. This overwrites an old file with the same name.
function create_new_config_file {
    echo "> Create new configuration for '$SIGMADSP_EXECUTABLE' in '$sigmadsp_config_path'."
    sudo mkdir -p "$SIGMADSP_CONFIGURATION_FOLDER"
    sudo chown "$SIGMADSP_SERVICE_USER" "$SIGMADSP_CONFIGURATION_FOLDER"

    cat > "$SIGMADSP_TEMP_FOLDER/$SIGMADSP_CONFIGURATION_FILE" << EOF
# This $SIGMADSP_CONFIGURATION_FILE file contains all settings that can be changed on the $SIGMADSP_BACKEND.

# The IP address and port, on which the $SIGMADSP_BACKEND listens for requests from SigmaStudio.
host:
  # The default value "0.0.0.0" allows listening on any address.
  ip: "0.0.0.0"
  port: 8087

# Settings for the $SIGMADSP_BACKEND.
backend:
  # The port, on which the $SIGMADSP_BACKEND is reachable.
  port: 50051

parameters:
  # The parameter file path, which contains DSP application parameters,
  # such as cell names, addresses and other information. This parameter file is required
  # for the backend, in order to be able to control DSP functionality at runtime, e.g. volume.
  path: "$sigmadsp_parameter_path"

dsp:
  # The type of the DSP to control with the $SIGMADSP_BACKEND service.
  # Can be "adau14xx" or "adau1x0x".
  type: "$SIGMADSP_DSP_TYPE"
  # The protocol used to communicate.
  # Can be "spi" or "i2c"
  protocol: "$SIGMADSP_DSP_PROTOCOL"
  bus_number: "$SIGMADSP_BUS_NUMBER"
  device_address: "$SIGMADSP_DEVICE_ADDRESS"

  pins:
    # The DSP's hardware reset pin.
    reset:
      number: 17
      active_high: false
      initial_state: true
      mode: "output"

    # The self-boot pin, enabling the DSP to load its application from external flash when set.
    self_boot:
      number: 22
      active_high: true
      initial_state: true
      mode: "output"
EOF

    sudo mv "$SIGMADSP_TEMP_FOLDER/$SIGMADSP_CONFIGURATION_FILE" "$sigmadsp_config_path"
    sudo chown "$SIGMADSP_SERVICE_USER" "$sigmadsp_config_path"
}

refresh_sudo_credentials

echo "=== Install required packages."
sudo apt-get update
sudo apt-get install -y pipx python3-dev build-essential

# Use updated paths in current and future shells. Sourcing '~/.bashrc' would
# not work in non-interactive shells, hence the explicit PATH extension.
pipx ensurepath || echo "! 'pipx ensurepath' failed. Check the PATH manually."
export PATH="$HOME/.local/bin:$PATH"

echo "=== Install '$SIGMADSP_EXECUTABLE' from PyPI."
pipx install "$SIGMADSP_EXECUTABLE" --force

# Optional: stop and disable any old existing service.
stop_and_disable_sigmadsp_service

# Remove service units of older installations, if they exist.
if [ -f "/usr/lib/systemd/system/$SIGMADSP_BACKEND.service" ]; then
    sudo rm "/usr/lib/systemd/system/$SIGMADSP_BACKEND.service"
fi

enable_peripherals

echo "=== Check for the configured peripheral device."
case "$SIGMADSP_DSP_PROTOCOL" in
    spi) peripheral_pattern='/dev/spidev*' ;;
    i2c) peripheral_pattern='/dev/i2c-*' ;;
esac

if ! compgen -G "$peripheral_pattern" > /dev/null; then
    if [ "$NONINTERACTIVE" -eq 1 ]; then
        echo "! No bus device matching '$peripheral_pattern' found. Continuing in non-interactive mode."
    else
        echo "! No bus device matching '$peripheral_pattern' found. The configured '$SIGMADSP_DSP_PROTOCOL' bus is required by the '$SIGMADSP_BACKEND'." >&2
        exit 1
    fi
fi

if [ -f "$sigmadsp_config_path" ]; then
    echo "=== Existing configuration found for '$SIGMADSP_EXECUTABLE' in '$sigmadsp_config_path'."
    if [ "$NONINTERACTIVE" -eq 1 ]; then
        echo "> Keep existing configuration (non-interactive mode)."
    elif yes_or_no "Backup and overwrite existing configuration?"; then
        sudo mv "$sigmadsp_config_path" "$sigmadsp_config_path.bak"
        create_new_config_file
    else
        echo "> Keep existing configuration."
    fi
else
    create_new_config_file
fi

# Ensure that the service user can read and write the configuration folder,
# even for existing configurations.
sudo chown "$SIGMADSP_SERVICE_USER" "$SIGMADSP_CONFIGURATION_FOLDER"
sudo chown "$SIGMADSP_SERVICE_USER" "$sigmadsp_config_path" 2> /dev/null || true

echo "=== Setup '$SIGMADSP_BACKEND' service."
refresh_sudo_credentials

# The service executable was previously installed with the Python package.
SIGMADSP_SERVICE_LOCATION="$(command -v "$SIGMADSP_BACKEND")"

if [ -z "$SIGMADSP_SERVICE_LOCATION" ]; then
    echo "! Could not find '$SIGMADSP_BACKEND' in PATH: '$PATH'." >&2
    exit 1
fi

echo "> Found service executable at '$SIGMADSP_SERVICE_LOCATION'."

# Create systemd config for the service.
# Admin-installed services belong to /etc/systemd/system.
cat > "$SIGMADSP_TEMP_FOLDER/$SIGMADSP_BACKEND.service" << EOF
[Unit]
Description=The $SIGMADSP_EXECUTABLE backend service
Wants=network-online.target
After=network.target network-online.target
[Service]
Type=simple
User=$SIGMADSP_SERVICE_USER
Restart=on-failure
RestartSec=5
ExecStart=$SIGMADSP_SERVICE_LOCATION -s $sigmadsp_config_path
StandardOutput=journal
StandardError=journal
[Install]
WantedBy=multi-user.target
EOF

sudo install -m 644 "$SIGMADSP_TEMP_FOLDER/$SIGMADSP_BACKEND.service" "/etc/systemd/system/$SIGMADSP_BACKEND.service"

sudo systemctl daemon-reload
sudo systemctl restart "$SIGMADSP_BACKEND"
sudo systemctl enable "$SIGMADSP_BACKEND"

echo "=== Finished installation of '$SIGMADSP_EXECUTABLE' and its backend service '$SIGMADSP_BACKEND'."
